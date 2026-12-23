import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/g92_program_lint.dart';
import '../../use_cases/file_management_use_case.dart';
import '../event_journal/event_journal.dart';
import '../program_execution/program_execution_bloc.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'file_management_event.dart';
import 'file_management_state.dart';

/// Directory-backed file-management bloc (§spec:program-library).
///
/// Loads the current backend's program directory via [ProgramDirectorySource]
/// (grblHAL local filesystem or LinuxCNC bridge — backend invisible above the
/// seam) into [FileManagementState.entries]. Selecting an entry fetches its
/// bytes and runs them through the select-and-process path, which lands the
/// file in [FileRepository], where [ProgramExecutionUseCase] finds it.
///
/// [FileRepository] owns the selected program. The state's
/// [FileManagementState.selectedFile] is the repository's value, read at
/// construction and each time the repository reports a change
/// ([FileManagementSelectionChanged]), so the Explorer, Run Job, the
/// guidance ladder and the start gate name one program
/// (§spec:derived-state).
///
/// Refreshes the listing when the active profile changes (e.g. the operator
/// picks a folder in Settings) and when the connection becomes operational
/// (the backend's directory root — for LinuxCNC, the controller's — becomes
/// resolvable).
class FileManagementBloc
    extends Bloc<FileManagementEvent, FileManagementState> {
  final ProgramDirectorySource _programDirectorySource;
  final FileManagementUseCase _fileManagementUseCase;
  final UserTasksRepository _userTasksRepository;
  final EventJournal _journal;
  final ProfileRepository _profileRepository;
  final ConnectionStateProvider _link;
  final SystemLifecycleCubit? _systemLifecycleCubit;
  final MessageDistributor? _messageDistributor;
  final CommunicationRepository? _communicationRepository;
  final ProgramExecutionBloc? _programExecution;
  StreamSubscription<ProgramExecutionState>? _runSub;

  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<MachineProfile?>? _profileSub;
  StreamSubscription<LoadedProgramUpdate>? _loadedProgramSub;
  StreamSubscription<GCodeFile?>? _selectionSub;

  /// The program the bloc last answered a request for, with the key the
  /// answer holds under (§spec:memoized-derivations): the directory-relative
  /// path fetched, null when the controller reported no program the
  /// directory holds, the program folder it was read from, and the
  /// selection count the request left. It is held under the link it was
  /// asked on.
  ///
  /// The controller reports its open file on every snapshot, and a report
  /// that matches this key is already answered, by the selection or by the
  /// fetch in flight for it. A report on another link, a program folder
  /// changed, a selection made or cleared since, and a report of another
  /// program or of none each make another key, so the next report of the
  /// program fetches it again (§spec:linuxcnc-program-execution). The key
  /// holds what [ProgramLibraryPolicy.resultStanding] compares, so a fetch
  /// whose result is dropped leaves no answer that still matches.
  final LinkFact<({String? path, String? programDirectory, int selection})>
  _answered = LinkFact();

  /// Counts the selections and clears the operator or the controller has
  /// asked for. A fetch commits its program only while its count is the
  /// latest.
  int _selection = 0;

  /// Counts the listings asked for. A listing is shown only while its count
  /// is the latest.
  int _listing = 0;

  /// What a listing or a fetch reads besides the entry it names: the
  /// active profile's program folder, which a local directory is, and the
  /// link, whose controller owns a remote one. The rest of the profile is
  /// left out, so a rename or a destination edit drops no request in
  /// flight.
  ///
  /// A request carries the value it started under across its wait, and its
  /// result is used only while the value read here is equal
  /// (§spec:memoized-derivations, long-running derivations).
  ProgramRequestSource get _source => (
    programDirectory: _profileRepository.activeProfile?.programDirectory,
    link: _link.openLinkGeneration,
  );

  /// The directory-relative path last resolved, with the controller path
  /// and the root it was resolved from. The controller reports its open
  /// path on every snapshot, so a report of the same path under the same
  /// root reads the result here.
  ({String controllerPath, String? root, String? relative})? _resolved;

  /// Resolves [controllerPath] against the directory root. Returns null
  /// when the controller has no program open, or one the directory does
  /// not hold.
  String? _relativeTo(String controllerPath) {
    final root = state.directoryRoot;
    final resolved = _resolved;
    if (resolved != null &&
        resolved.controllerPath == controllerPath &&
        resolved.root == root) {
      return resolved.relative;
    }
    final relative = _relativeToRoot(controllerPath, root);
    _resolved = (
      controllerPath: controllerPath,
      root: root,
      relative: relative,
    );
    return relative;
  }

  /// Whether the listing follows an operational lifecycle. A LinuxCNC
  /// directory's root resolves from the controller (§spec:program-library),
  /// so the listing reloads each time the lifecycle is operational and this
  /// is false, and a controller-owned listing clears when it is not.
  bool _listedOperational = false;

  static const _loadDirectoryOperation = 'load program directory';
  static const _clearSelectionOperation = 'clear selection';
  static const _openProgramOperation = 'open program';
  static const _selectProgramOperation = 'select program';

  FileManagementBloc({
    required ProgramDirectorySource programDirectorySource,
    required FileManagementUseCase fileManagementUseCase,
    required UserTasksRepository userTasksRepository,
    required EventJournal eventJournal,
    required ProfileRepository profileRepository,
    required ConnectionStateProvider link,
    SystemLifecycleCubit? systemLifecycleCubit,
    MessageDistributor? messageDistributor,
    CommunicationRepository? communicationRepository,
    ProgramExecutionBloc? programExecution,
  }) : _programDirectorySource = programDirectorySource,
       _fileManagementUseCase = fileManagementUseCase,
       _userTasksRepository = userTasksRepository,
       _journal = eventJournal,
       _profileRepository = profileRepository,
       _link = link,
       _systemLifecycleCubit = systemLifecycleCubit,
       _messageDistributor = messageDistributor,
       _communicationRepository = communicationRepository,
       _programExecution = programExecution,
       super(
         _showing(
           fileManagementUseCase.selectedProgram,
           FileManagementState(
             canModifyFileList: _mayChange(
               systemLifecycleCubit?.state,
               programExecution?.state,
             ),
           ),
         ),
       ) {
    on<FileManagementLoadDirectory>(_onLoadDirectory);
    on<FileManagementSelectEntry>(_onSelectEntry);
    on<FileManagementProgramReported>(_onProgramReported);
    on<FileManagementClearSelection>(_onClearSelection);
    on<FileManagementConnectionLost>(_onConnectionLost);
    on<FileManagementSelectionChanged>(_onSelectionChanged);

    _lifecycleSub = _systemLifecycleCubit?.stream.listen(_onLifecycleChanged);
    // A run holds its program from its start until it ends, and the file
    // list follows the run's phase (§spec:program-library).
    _runSub = _programExecution?.stream.listen((_) => _syncCanModify());

    // The repository says when its selection changed, whoever changed it.
    _selectionSub = _fileManagementUseCase.selectedProgramChanges.listen(
      (_) => add(const FileManagementSelectionChanged()),
    );

    // Project the loaded program from the controller's reported open file
    // (LinuxCNC `stat.file`, §spec:linuxcnc-program-execution). grblHAL never
    // emits it. A program opened on the controller — by Rove, the native GUI,
    // a pendant, or re-derived on reconnect — fetches and renders here.
    _loadedProgramSub = _messageDistributor?.loadedProgramUpdates.listen(
      (update) => add(FileManagementProgramReported(update.path)),
    );

    // Refresh the listing when the active profile (and so the grblHAL program
    // directory) changes.
    _profileSub = _profileRepository.activeProfileStream.listen(
      (_) => add(const FileManagementLoadDirectory()),
    );

    // Initial load.
    add(const FileManagementLoadDirectory());
  }

  /// Returns [base] showing [selected], the program the file repository
  /// holds, with the modal snapshots of that program.
  ///
  /// The snapshots read the whole program, so a [base] that already shows
  /// [selected] is returned as it is.
  static FileManagementState _showing(
    GCodeFile? selected,
    FileManagementState base,
  ) {
    if (identical(selected, base.selectedFile)) return base;
    if (selected == null) {
      return base.copyWith(clearSelectedFile: true, modalSnapshots: const []);
    }
    return base.copyWith(
      selectedFile: selected,
      modalSnapshots: GCodeModalStateTracker.buildSnapshots(
        selected.content.split('\n'),
      ),
    );
  }

  /// Shows the repository's selection when it differs from the one shown.
  ///
  /// This handler is the one writer of [FileManagementState.selectedFile]
  /// and its modal snapshots after construction. Every other handler emits
  /// only its own fields, so a refused select or clear leaves the program
  /// the repository still holds on show.
  void _onSelectionChanged(
    FileManagementSelectionChanged event,
    Emitter<FileManagementState> emit,
  ) {
    final next = _showing(_fileManagementUseCase.selectedProgram, state);
    if (!identical(next, state)) emit(next);
  }

  /// Load (or refresh) the current backend's program directory listing.
  Future<void> _onLoadDirectory(
    FileManagementLoadDirectory event,
    Emitter<FileManagementState> emit,
  ) async {
    _supersedeOperationFailure(_loadDirectoryOperation);
    _listedOperational = _isOperational;
    final request = ++_listing;
    final source = _source;
    bool stands() =>
        _resultStands(latest: request == _listing, source: source, emit: emit);
    emit(state.copyWith(isLoading: true));

    final ProgramDirectoryListing listing;
    try {
      listing = await _programDirectorySource.list();
    } on ProgramDirectoryException catch (error) {
      if (!stands()) return;
      emit(
        state.copyWith(
          isLoading: false,
          entries: const [],
          directoryUnset: false,
          directoryAwaitingConnection: false,
        ),
      );
      _reportOperationFailure(_loadDirectoryOperation, error.message);
      return;
    }
    if (!stands()) return;

    emit(
      state.copyWith(
        isLoading: false,
        entries: listing.entries,
        directoryUnset: listing.isUnset,
        directoryAwaitingConnection: listing.isAwaitingConnection,
        directoryOperatorSettable: listing.operatorSettable,
        directoryRoot: listing.root,
        clearDirectoryRoot: listing.root == null,
      ),
    );
  }

  /// Returns whether the result of a listing or a fetch that started under
  /// [source] is the one to show or report
  /// ([ProgramLibraryPolicy.resultStanding]). [latest] is whether no newer
  /// request of its kind has started.
  ///
  /// A result of another directory ends the loading it began, because the
  /// change that outdated it asks again. A superseded one leaves the
  /// state to the newer request.
  bool _resultStands({
    required bool latest,
    required ProgramRequestSource source,
    required Emitter<FileManagementState> emit,
  }) {
    final standing = ProgramLibraryPolicy.resultStanding(
      latest: latest,
      asked: source,
      current: _source,
    );
    switch (standing) {
      case .stands:
        return true;
      case .superseded:
        return false;
      case .sourceChanged:
        emit(state.copyWith(isLoading: false));
        return false;
    }
  }

  /// Select a directory entry the operator chose in the Explorer.
  ///
  /// Delegates to the shared fetch-select-render path — the same path the
  /// controller-projected loaded program ([_onProgramReported]) uses, so an
  /// operator pick and an externally-opened program render identically
  /// (§spec:linuxcnc-program-execution).
  ///
  /// In a directory the controller owns, the pick is a command instead: the
  /// controller opens the program, and its report of the open program
  /// fetches and renders it through [_onProgramReported]. Rendering the pick
  /// directly would show a program the controller has not opened, and the
  /// controller's next report would replace it.
  Future<void> _onSelectEntry(
    FileManagementSelectEntry event,
    Emitter<FileManagementState> emit,
  ) async {
    if (_runHoldsProgram) {
      _reportOperationFailure(
        _selectProgramOperation,
        'Stop the job before choosing another program.',
      );
      return;
    }
    _supersedeOperationFailure(_selectProgramOperation);
    final communication = _communicationRepository;
    final root = state.directoryRoot;
    if (communication == null ||
        root == null ||
        state.directoryOperatorSettable) {
      return _fetchSelectRender(event.entry, emit);
    }
    _supersedeOperationFailure(_openProgramOperation);
    final opened = await communication.sendCommand(
      ProgramOpenCommand(_controllerPathOf(event.entry.path, root)),
    );
    if (!opened) {
      _reportOperationFailure(
        _openProgramOperation,
        'The controller did not open ${event.entry.path}.',
      );
    }
  }

  /// The controller path of the directory-relative [relative] under [root].
  static String _controllerPathOf(String relative, String root) {
    final normalizedRoot = root.endsWith('/')
        ? root.substring(0, root.length - 1)
        : root;
    return '$normalizedRoot/$relative';
  }

  /// Render the program the controller reports open (LinuxCNC `stat.file`,
  /// §spec:linuxcnc-program-execution).
  ///
  /// The loaded program is a projection of the controller's status, not of
  /// Rove's selection: when the controller opens a program — Rove-initiated,
  /// native GUI, pendant, or re-derived on reconnect — Rove fetches its bytes
  /// from `nc_files` and renders the same toolpath an operator pick would. The
  /// controller-absolute path resolves to a directory-relative entry against
  /// the program-directory root; a path outside that root (or before the root
  /// is known) is not fetchable through the browse seam and is skipped. The
  /// controller re-reports its open file every snapshot, so an unchanged path
  /// is inert — no re-fetch, no re-render.
  Future<void> _onProgramReported(
    FileManagementProgramReported event,
    Emitter<FileManagementState> emit,
  ) async {
    final relative = _relativeTo(event.controllerPath);
    final source = _source;
    final answered = _answered.read(source.link);
    if (answered != null &&
        answered.path == relative &&
        answered.programDirectory == source.programDirectory &&
        answered.selection == _selection) {
      return;
    }
    if (relative == null) {
      // Nothing to fetch, and the operator's selection stands
      // (§spec:program-library). The absent program is the report answered,
      // so the next open of a path fetches it: it may carry edited bytes.
      _answer(null, source, _selection);
      return;
    }
    // The fetch records the report as answered when it starts, whatever its
    // outcome. A path that resolves and cannot be fetched (removed file,
    // checksum mismatch, transient error) is attempted once and its failure
    // reported once, where a retry per multi-Hz snapshot would fetch and
    // report on every tick.
    await _fetchSelectRender(
      ProgramDirectoryEntry(path: relative, size: 0),
      emit,
      controllerPath: event.controllerPath,
    );
  }

  /// Fetch [entry]'s bytes, then process and render them.
  ///
  /// Preserves the existing render pipeline: the fetched [GCodeFile] runs
  /// through [FileManagementUseCase.selectFile] so `GCodeProcessorRepository`
  /// fires and the file lands in [FileRepository] for the run flow. Modal
  /// snapshots follow, and the G92 lint follows the selection. Records
  /// [entry]'s path as the request answered, so the controller's report of
  /// the same program on this link asks for nothing more.
  ///
  /// [controllerPath] is the open program the controller reported, when the
  /// fetch follows that report. The selection carries it, so a
  /// controller-paced run is projected onto these bytes only while the
  /// controller reports that program open (§spec:execution-pacing).
  Future<void> _fetchSelectRender(
    ProgramDirectoryEntry entry,
    Emitter<FileManagementState> emit, {
    String? controllerPath,
  }) async {
    _journal.supersedeTask(
      UserTaskIds.fileManagerFileSelectionFailed,
      source: .fileManager,
      summary: 'Started selecting ${entry.path}',
    );
    final selection = ++_selection;
    final source = _source;
    bool stands() => _resultStands(
      latest: selection == _selection,
      source: source,
      emit: emit,
    );
    _answer(entry.path, source, selection);
    emit(state.copyWith(isLoading: true));

    final GCodeFile file;
    try {
      final fetched = await _programDirectorySource.fetch(entry);
      if (!stands()) return;
      file = controllerPath == null
          ? fetched
          : fetched.copyWith(controllerPath: controllerPath);
    } on ProgramDirectoryException catch (error) {
      if (!stands()) return;
      emit(state.copyWith(isLoading: false));
      _reportSelectionFailure(entry.path, error.message);
      return;
    }

    final request = SelectFileRequest(file: file);
    final result = await _fileManagementUseCase.selectFile(request);
    // The use case leaves a superseded program unprocessed; the newer
    // selection settles the state.
    if (selection != _selection) return;

    // The selection follows the repository through its own event. A
    // program the processor could not read is still selected, a condition
    // pre-run validation reports for as long as it holds
    // (§spec:pre-run-validation).
    emit(state.copyWith(isLoading: false));
    if (result.isFailure) {
      final error = result.error;
      _reportSelectionFailure(file.filename, error.message);
    }
  }

  /// Records the request for [path] as answered under [source] and
  /// [selection]. Nothing is held while the link is closed: no report
  /// arrives then to ask.
  void _answer(String? path, ProgramRequestSource source, int selection) {
    final link = source.link;
    if (link == null) return;
    _answered.hold((
      path: path,
      programDirectory: source.programDirectory,
      selection: selection,
    ), link);
  }

  /// Clear the current file selection.
  Future<void> _onClearSelection(
    FileManagementClearSelection event,
    Emitter<FileManagementState> emit,
  ) async {
    _supersedeOperationFailure(_clearSelectionOperation);
    if (_rejectIfActive(_clearSelectionOperation)) return;
    // A fetch still in flight would select its program after the clear. The
    // count is also part of the key a controller report is answered under,
    // so the next report of an open program fetches it again.
    _selection++;
    emit(state.copyWith(isLoading: true));

    final result = await _fileManagementUseCase.clearSelection();

    // A clear the repository refused leaves its selection, and the state
    // goes on showing it.
    emit(state.copyWith(isLoading: false));
    if (result.isFailure) {
      _reportOperationFailure(_clearSelectionOperation, result.error.message);
    }
  }

  /// Whether [lifecycleState] and a run of [runState] allow file
  /// operations ([ProgramLibraryPolicy.fileListMayChange]). With no
  /// lifecycle the machine closes nothing.
  static bool _mayChange(
    SystemLifecycleState? lifecycleState,
    ProgramExecutionState? runState,
  ) => ProgramLibraryPolicy.fileListMayChange(
    mode: lifecycleState?.lifecycle.modeClassification,
    runHoldsProgram: _holdsProgram(runState),
  );

  /// Whether a run of [state] holds its program, so no other program may
  /// replace it (§spec:program-library).
  static bool _holdsProgram(ProgramExecutionState? state) =>
      state != null &&
      ProgramExecutionPolicy.runHoldsProgram(runPhaseOf(state));

  /// Whether a run in progress holds its program.
  bool get _runHoldsProgram => _holdsProgram(_programExecution?.state);

  /// Whether the lifecycle and the run allow file operations.
  bool get _canModifyFileList =>
      _mayChange(_systemLifecycleCubit?.state, _programExecution?.state);

  /// Shows whether file operations are allowed, from [lifecycleState] or
  /// the lifecycle's current state, and the run's phase.
  void _syncCanModify([SystemLifecycleState? lifecycleState]) {
    final canModify = _mayChange(
      lifecycleState ?? _systemLifecycleCubit?.state,
      _programExecution?.state,
    );
    if (canModify != state.canModifyFileList) {
      // ignore: invalid_use_of_visible_for_testing_member
      emit(state.copyWith(canModifyFileList: canModify));
    }
  }

  bool get _isOperational =>
      _systemLifecycleCubit?.state.lifecycle.isOperational ?? false;

  /// Guard: rejects file operations when the machine is active.
  /// Returns true if the event should be rejected.
  bool _rejectIfActive(String operation) {
    if (_canModifyFileList) return false;
    _reportOperationFailure(
      operation,
      'Cannot modify files while the machine is active',
    );
    return true;
  }

  /// Reads the guard and the listing's state from [lifecycleState] as a
  /// level (§spec:derived-state).
  void _onLifecycleChanged(SystemLifecycleState lifecycleState) {
    _syncCanModify(lifecycleState);

    final lifecycle = lifecycleState.lifecycle;
    final isOperational = lifecycle.isOperational;
    if (isOperational && !_listedOperational) {
      // The listing came from before the controller's directory root was
      // known; without a reload the Explorer stays empty.
      // owns: whether this bloc listed the directory while operational
      _listedOperational = true;
      add(const FileManagementLoadDirectory());
    } else if (!isOperational && _listedOperational) {
      // The next operational phase reloads the listing. A controller-owned
      // listing cannot be fetched again without the controller, so it and
      // its selection are cleared now.
      // owns: whether this bloc listed the directory while operational
      _listedOperational = false;
      if (!state.directoryOperatorSettable) {
        add(const FileManagementConnectionLost());
      }
    }
    // The hand-over names the session, which this change may have moved.
    _syncLintTask(state.selectedFile);
  }

  /// The file [_lintTask] was derived from.
  GCodeFile? _lintedFile;

  /// The G92 lint finding for [_lintedFile], null when it has none. The
  /// lint reads the whole program, so it runs once per selected file.
  UserTask? _lintTask;

  /// Hands over the G92 lint task while [selected] uses G92
  /// (§spec:derived-state). The finding is a condition of the selected
  /// file, so selecting the same program again derives the same
  /// occurrence and a dismissed task stays hidden.
  ///
  /// A selection stands across connections, so the hand-over names the
  /// session: a dismissed task shows again when a later connection
  /// becomes operational (§spec:user-tasks).
  void _syncLintTask(GCodeFile? selected) {
    if (!identical(selected, _lintedFile)) {
      _lintedFile = selected;
      _lintTask = selected == null
          ? null
          : lintG92Usage(
              content: selected.content,
              filename: selected.filename,
            );
    }
    _userTasksRepository.replaceConditionTasks(.fileManager, [
      ?_lintTask,
    ], session: _systemLifecycleCubit?.state.lifecycle.isOperational ?? false);
  }

  @override
  void onChange(Change<FileManagementState> change) {
    super.onChange(change);
    _syncLintTask(change.nextState.selectedFile);
  }

  /// Reset the listing and selection when the connection to a controller-owned
  /// directory drops (§spec:program-library). Clears the rendered program via
  /// the selection path (drops the [FileRepository] selection and the G-code
  /// processor scene) and empties the listing. A clear the repository
  /// refuses is reported, and the program it still holds stays shown,
  /// because the start gate reads the same selection. grblHAL's local
  /// directory never reaches here — [_onLifecycleChanged] clears only a
  /// listing that is not operator-settable.
  Future<void> _onConnectionLost(
    FileManagementConnectionLost event,
    Emitter<FileManagementState> emit,
  ) async {
    // A fetch still in flight would select its program after the drop.
    _selection++;
    _supersedeOperationFailure(_clearSelectionOperation);
    final result = await _fileManagementUseCase.clearSelection();
    // The listing resets. The selection is the repository's, and follows
    // it through its own event.
    emit(
      FileManagementState(
        canModifyFileList: _canModifyFileList,
        selectedFile: state.selectedFile,
        modalSnapshots: state.modalSnapshots,
      ),
    );
    if (result.isFailure) {
      _reportOperationFailure(_clearSelectionOperation, result.error.message);
    }
  }

  /// Publishes that [operation] failed. Its task stays until the operator
  /// acknowledges it or [operation] is attempted again
  /// (§spec:derived-state).
  void _reportOperationFailure(String operation, String reason) {
    final task = UserTaskFactory.fileManagerOperationFailed(operation, reason);
    _journal.publish(
      OperatorEvent(
        subject: EventSubject(EventKind.operation, task.id),
        source: .fileManager,
        summary: 'Failed to $operation: $reason',
        attention: task,
      ),
    );
  }

  /// Supersedes the failure of [operation] when it is attempted again. The
  /// task of a different operation has its own subject and stays.
  void _supersedeOperationFailure(String operation) {
    _journal.supersedeTask(
      UserTaskIds.fileManagerOperationFailedFor(operation),
      source: .fileManager,
      summary: 'Retried $operation',
    );
  }

  /// Publishes that the program [name] could not be selected, until the
  /// operator acknowledges it or selects a program again.
  void _reportSelectionFailure(String name, String reason) {
    final task = UserTaskFactory.fileManagerFileSelectionFailed(name, reason);
    _journal.publish(
      OperatorEvent(
        subject: EventSubject(EventKind.operation, task.id),
        source: .fileManager,
        summary: 'Failed to select $name: $reason',
        attention: task,
      ),
    );
  }

  /// Resolve a controller-absolute open-file [path] to a directory-relative
  /// entry path under [root] (the program-directory root), or null when [path]
  /// is not under [root] (so it is not fetchable through the browse seam) or
  /// the root is not yet known. The LinuxCNC bridge fetches `nc_files` entries
  /// by their path relative to `PROGRAM_PREFIX` (§spec:program-library).
  ///
  /// [path] is untrusted — it arrives in the controller's status frame — so the
  /// resolved relative path is rejected unless every segment is a plain in-tree
  /// name. A `..`/`.` or empty segment would prefix-match the root yet traverse
  /// out of `nc_files` (the fetch URL normalizes dot-segments, escaping the
  /// `/files/` namespace), so such a path is not fetchable and returns null.
  static String? _relativeToRoot(String path, String? root) {
    if (path.isEmpty || root == null || root.isEmpty) return null;
    final normalizedRoot = root.endsWith('/')
        ? root.substring(0, root.length - 1)
        : root;
    final prefix = '$normalizedRoot/';
    if (!path.startsWith(prefix)) return null;
    final relative = path.substring(prefix.length);
    if (relative.isEmpty) return null;
    // Reject traversal and empty segments (also covers leading/trailing and
    // doubled separators), keeping the fetch confined to the directory root.
    final segments = relative.split('/');
    if (segments.any((s) => s.isEmpty || s == '.' || s == '..')) return null;
    return relative;
  }

  @override
  Future<void> close() {
    _lifecycleSub?.cancel();
    _profileSub?.cancel();
    _loadedProgramSub?.cancel();
    _selectionSub?.cancel();
    _runSub?.cancel();
    return super.close();
  }
}
