import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/profile_document_saver.dart';
import '../../use_cases/profile_management_use_case.dart';
import '../event_journal/event_journal.dart';
import 'profile_management_event.dart';
import 'profile_management_state.dart';

/// BLoC for managing machine profiles.
///
/// The profile repository owns the profiles and the active profile. The
/// bloc writes through [ProfileManagementUseCase] and holds only its own
/// operation state; every profile list and active profile it emits is read
/// from the repository, and each repository emission rebuilds the state,
/// so a write made elsewhere is never overwritten by a stale copy
/// (§spec:derived-state).
final _log = Logger('ProfileManagementBloc');

class ProfileManagementBloc
    extends Bloc<ProfileManagementEvent, ProfileManagementState> {
  final ProfileManagementUseCase _profileManagementUseCase;
  final EventJournal _journal;

  /// Reads the lifecycle as its cubit holds it when an operation is asked
  /// for (§spec:state-management).
  final SystemLifecycle Function() _readLifecycle;

  /// Saves an exported document where the operator chooses. Null where
  /// the app has no save dialog, and an export then reports it.
  final ProfileDocumentSaver? _documentSaver;

  // Stream subscriptions for repository updates
  StreamSubscription<dynamic>? _profilesStreamSubscription;
  StreamSubscription<dynamic>? _activeProfileStreamSubscription;

  // The operations whose failures the bloc reports, one task each.
  static const _loadOperation = 'load profiles';
  static const _createOperation = 'create profile';
  static const _updateOperation = 'update profile';
  static const _switchOperation = 'switch profile';
  static const _copyOperation = 'copy profile';
  static const _deleteOperation = 'delete profile';
  static const _exportOperation = 'export profile';
  static const _importOperation = 'import profile';
  static const _createDestinationOperation = 'create destination';
  static const _updateDestinationOperation = 'update destination';
  static const _deleteDestinationOperation = 'delete destination';
  static const _reorderDestinationsOperation = 'reorder destinations';
  static const _updateWellKnownOperation = 'update well-known destination';

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [ProfileManagementState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    ProfileManagementState current,
    ProfileManagementState next,
  ) => switch (current) {
    ProfileManagementInitial() =>
      next is ProfileManagementLoading ||
          next is ProfileManagementLoaded ||
          next is ProfileManagementEmpty,
    ProfileManagementLoading() =>
      next is ProfileManagementLoaded || next is ProfileManagementEmpty,
    ProfileManagementEmpty() =>
      next is ProfileManagementLoading ||
          next is ProfileManagementOperationInProgress ||
          next is ProfileManagementLoaded,
    ProfileManagementLoaded() =>
      next is ProfileManagementLoading ||
          next is ProfileManagementOperationInProgress ||
          next is ProfileManagementLoaded,
    // An operation's own states also take the repository's data in place
    // when it changes underneath them.
    ProfileManagementOperationInProgress() =>
      next is ProfileManagementOperationInProgress ||
          next is ProfileManagementLoaded ||
          next is ProfileManagementEmpty,
  };

  void _emitValidated(
    Emitter<ProfileManagementState> emit,
    ProfileManagementState nextState,
  ) {
    if (nextState == state) return;
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid ProfileManagementBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid ProfileManagementBloc transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  ProfileManagementBloc(
    this._profileManagementUseCase,
    this._journal, {
    required SystemLifecycle Function() readLifecycle,
    ProfileDocumentSaver? documentSaver,
  }) : _readLifecycle = readLifecycle,
       _documentSaver = documentSaver,
       super(const ProfileManagementInitial()) {
    // Register event handlers
    on<ProfileManagementLoadRequested>(_onLoadRequested);
    on<ProfileManagementRepositoryChanged>(_onRepositoryChanged);

    // One mutation at a time, in arrival order: each starts from what the
    // one before left, and their status states do not interleave.
    on<ProfileManagementMutation>(
      _onMutation,
      transformer: (events, mapper) => events.asyncExpand(mapper),
    );

    // Listen to repository streams for reactive updates
    _subscribeToRepositoryStreams();

    // Auto-load profiles on initialization
    Future.delayed(Duration.zero, () {
      if (!isClosed) {
        add(const ProfileManagementLoadRequested());
      }
    });
  }

  Future<void> _onMutation(
    ProfileManagementMutation event,
    Emitter<ProfileManagementState> emit,
  ) => switch (event) {
    ProfileManagementCreateRequested() => _onCreateRequested(event, emit),
    ProfileManagementUpdateRequested() => _onUpdateRequested(event, emit),
    ProfileManagementSwitchRequested() => _onSwitchRequested(event, emit),
    ProfileManagementCopyRequested() => _onCopyRequested(event, emit),
    ProfileManagementDeleteRequested() => _onDeleteRequested(event, emit),
    ProfileManagementExportRequested() => _onExportRequested(event, emit),
    ProfileManagementImportRequested() => _onImportRequested(event, emit),
    DestinationCreateRequested() => _onDestinationCreateRequested(event, emit),
    DestinationUpdateRequested() => _onDestinationUpdateRequested(event, emit),
    DestinationDeleteRequested() => _onDestinationDeleteRequested(event, emit),
    DestinationReorderRequested() => _onDestinationReorderRequested(
      event,
      emit,
    ),
    WellKnownDestinationToggleRequested() => _onWellKnownToggle(event, emit),
    WellKnownDestinationCoordinatesUpdated() => _onWellKnownCoordinatesUpdate(
      event,
      emit,
    ),
    WellKnownDestinationLabelUpdated() => _onWellKnownLabelUpdate(event, emit),
  };

  /// Whether the bloc is settled over profiles, so an operation on them
  /// may start.
  bool get _readyForOperation => state is ProfileManagementLoaded;

  /// Rebuild the state from the repository whenever it emits.
  void _subscribeToRepositoryStreams() {
    _profilesStreamSubscription = _profileManagementUseCase.profilesStream
        .listen(
          (_) => _onRepositoryEmission(),
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Profiles stream transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Profiles stream protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Profiles stream command rejected: ${error.message}',
                );
              default:
                _log.severe('Profiles stream error', error);
            }
          },
        );

    _activeProfileStreamSubscription = _profileManagementUseCase
        .activeProfileStream
        .listen(
          (_) => _onRepositoryEmission(),
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Active profile transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Active profile protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Active profile command rejected: '
                  '${error.message}',
                );
              default:
                _log.severe('Active profile stream error', error);
            }
          },
        );
  }

  void _onRepositoryEmission() {
    if (!isClosed) add(const ProfileManagementRepositoryChanged());
  }

  /// The profiles as the repository holds them.
  List<MachineProfile> get _profiles => _profileManagementUseCase.profiles;

  /// The active profile as the repository holds it.
  MachineProfile? get _activeProfile => _profileManagementUseCase.activeProfile;

  /// The settled state for what the repository holds.
  ProfileManagementState _settled() => _profiles.isEmpty
      ? const ProfileManagementEmpty()
      : ProfileManagementLoaded(
          profiles: _profiles,
          activeProfile: _activeProfile,
        );

  /// The profile [profileId] as the repository holds it.
  MachineProfile _profileById(String profileId) => _profiles.firstWhere(
    (p) => p.id == profileId,
    orElse: () => throw Exception('Profile not found'),
  );

  /// Carry the repository's data into the current state, keeping the
  /// operation the state describes.
  void _onRepositoryChanged(
    ProfileManagementRepositoryChanged event,
    Emitter<ProfileManagementState> emit,
  ) {
    final profiles = _profiles;
    final activeProfile = _activeProfile;
    final next = switch (state) {
      ProfileManagementOperationInProgress(:final operation) =>
        ProfileManagementOperationInProgress(
          operation: operation,
          profiles: profiles,
          activeProfile: activeProfile,
        ),
      ProfileManagementLoaded() => ProfileManagementLoaded(
        profiles: profiles,
        activeProfile: activeProfile,
      ),
      ProfileManagementInitial() ||
      ProfileManagementLoading() ||
      ProfileManagementEmpty() => _settled(),
    };
    _emitValidated(emit, next);
  }

  // The scene reads its destinations from RouteManagementCubit, and the
  // active profile's clearance offset and operator side from the profile
  // repository, so this bloc gives the scene nothing.

  /// Load profiles from repository
  Future<void> _onLoadRequested(
    ProfileManagementLoadRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      _supersedeOperationFailure(_loadOperation);
      _emitValidated(emit, const ProfileManagementLoading());

      final result = await _profileManagementUseCase.loadProfiles();

      switch (result) {
        case ProfileManagementErrorResult(:final message):
          _reportError(_loadOperation, 'Failed to load profiles', message);
          // Continue with empty state if no profiles exist
          _emitValidated(emit, const ProfileManagementEmpty());

          return;
        case ProfileManagementEmptyResult():
          _emitValidated(emit, const ProfileManagementEmpty());

          return;
        case ProfileManagementSuccessResult():
          _emitValidated(emit, _settled());
      }
    } on Exception catch (e) {
      _log.severe('Failed to load profiles', e);
      _reportError(
        _loadOperation,
        'Profile loading failed',
        'Failed to load machine profiles: $e',
      );
      _emitValidated(emit, const ProfileManagementEmpty());
    }
  }

  /// The operation-in-progress state for [operation] over what the
  /// repository holds.
  ProfileManagementOperationInProgress _inProgress(String operation) =>
      ProfileManagementOperationInProgress(
        operation: operation,
        profiles: _profiles,
        activeProfile: _activeProfile,
      );

  /// Publishes [message] as the operation's outcome, which a toast delivers
  /// (§spec:event-journal), and returns the state over what the repository
  /// holds. The outcome is an event, so no state holds it.
  ProfileManagementState _succeeded(String message) {
    if (message.isNotEmpty) {
      _journal.publish(
        OperatorEvent(
          subject: const EventSubject(EventKind.profileOperation),
          source: .profileManager,
          summary: message,
          deliver: true,
        ),
      );
    }

    return _settled();
  }

  /// Return to what the repository holds after an operation threw.
  void _restoreAfterFailure(Emitter<ProfileManagementState> emit) {
    _emitValidated(emit, _settled());
  }

  /// Create a new profile
  Future<void> _onCreateRequested(
    ProfileManagementCreateRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      _supersedeOperationFailure(_createOperation);
      _emitValidated(emit, _inProgress('Creating profile...'));

      final result = await _profileManagementUseCase.createProfile(
        name: event.name,
        controllerAddress: event.controllerAddress,
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(_createOperation, 'Failed to create profile', message);
        _emitValidated(emit, _settled());

        return;
      }

      final success = result as ProfileManagementSuccessResult;
      _emitValidated(emit, _succeeded(success.operationMessage ?? ''));
    } on Exception catch (e) {
      _log.severe('Failed to create profile', e);
      _reportError(
        _createOperation,
        'Profile creation failed',
        'Failed to create profile: $e',
      );
      _emitValidated(emit, _settled());
    }
  }

  /// Update an existing profile
  Future<void> _onUpdateRequested(
    ProfileManagementUpdateRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_updateOperation);

      _profileById(event.profileId);

      _emitValidated(emit, _inProgress('Updating profile...'));

      final result = await _profileManagementUseCase.updateProfile(
        event.profileId,
        event.change,
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(_updateOperation, 'Failed to update profile', message);
        _emitValidated(emit, _settled());

        return;
      }

      final success = result as ProfileManagementSuccessResult;
      _emitValidated(emit, _succeeded(success.operationMessage ?? ''));
    } on Exception catch (e) {
      _log.severe('Failed to update profile', e);
      _reportError(
        _updateOperation,
        'Profile update failed',
        'Failed to update profile: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Switch to a different profile
  Future<void> _onSwitchRequested(
    ProfileManagementSwitchRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_switchOperation);
      if (_refusedForLiveSession(_switchOperation, 'Profile Not Switched')) {
        return;
      }

      final result = await _profileManagementUseCase.switchProfile(
        event.profileId,
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(_switchOperation, 'Failed to switch profile', message);
        _emitValidated(emit, _settled());

        return;
      }

      _emitValidated(emit, _settled());
    } on Exception catch (e) {
      _log.severe('Failed to switch profile', e);
      _reportError(
        _switchOperation,
        'Profile switch failed',
        'Failed to switch profile: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Copy a profile with a new name
  Future<void> _onCopyRequested(
    ProfileManagementCopyRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_copyOperation);

      _emitValidated(emit, _inProgress('Copying profile...'));

      final result = await _profileManagementUseCase.copyProfile(
        sourceProfileId: event.sourceProfileId,
        newName: event.newName,
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(_copyOperation, 'Failed to copy profile', message);
        _emitValidated(emit, _settled());

        return;
      }

      final success = result as ProfileManagementSuccessResult;
      _emitValidated(emit, _succeeded(success.operationMessage ?? ''));
    } on Exception catch (e) {
      _log.severe('Failed to copy profile', e);
      _reportError(
        _copyOperation,
        'Profile copy failed',
        'Failed to copy profile: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Delete a profile
  Future<void> _onDeleteRequested(
    ProfileManagementDeleteRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_deleteOperation);
      // Deleting the active profile makes another one active.
      if (event.profileId == _profileManagementUseCase.activeProfile?.id &&
          _refusedForLiveSession(_deleteOperation, 'Profile Not Deleted')) {
        return;
      }

      _profileById(event.profileId);

      _emitValidated(emit, _inProgress('Deleting profile...'));

      final result = await _profileManagementUseCase.deleteProfile(
        event.profileId,
      );

      switch (result) {
        case ProfileManagementErrorResult(:final message):
          _reportError(_deleteOperation, 'Failed to delete profile', message);
          _emitValidated(emit, _settled());

          return;
        case ProfileManagementEmptyResult():
          _emitValidated(emit, const ProfileManagementEmpty());

          return;
        case ProfileManagementSuccessResult(:final operationMessage):
          _emitValidated(emit, _succeeded(operationMessage ?? ''));
      }
    } on Exception catch (e) {
      _log.severe('Failed to delete profile', e);
      _reportError(
        _deleteOperation,
        'Profile deletion failed',
        'Failed to delete profile: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Export a profile to file format
  Future<void> _onExportRequested(
    ProfileManagementExportRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_exportOperation);

      final result = await _profileManagementUseCase.exportProfile(
        event.profileId,
      );

      switch (result) {
        case ProfileExportError(:final message):
          _reportError(_exportOperation, 'Failed to export profile', message);
          _emitValidated(emit, _settled());

          return;
        case ProfileExportSuccess(:final document, :final filename):
          final saver = _documentSaver;
          if (saver == null) {
            _reportError(
              _exportOperation,
              'Failed to export profile',
              'This build has no way to save a file.',
            );
            return;
          }
          // The document goes straight to the save, so no state holds it
          // (§spec:derived-state). A cancelled dialog says nothing.
          final savedAs = await saver.save(document, filename);
          if (savedAs != null) {
            _emitValidated(
              emit,
              _succeeded('Exported the profile to $savedAs'),
            );
          }
      }
    } on Exception catch (e) {
      _log.severe('Failed to export profile', e);
      _reportError(
        _exportOperation,
        'Profile export failed',
        'Failed to export profile: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Import a profile from file data
  Future<void> _onImportRequested(
    ProfileManagementImportRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      _supersedeOperationFailure(_importOperation);
      _emitValidated(emit, _inProgress('Importing profile...'));

      final result = await _profileManagementUseCase.importProfile(
        event.document,
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(_importOperation, 'Failed to import profile', message);
        _emitValidated(emit, _settled());

        return;
      }

      final success = result as ProfileManagementSuccessResult;
      _emitValidated(emit, _succeeded(success.operationMessage ?? ''));
    } on Exception catch (e) {
      _log.severe('Failed to import profile', e);
      _reportError(
        _importOperation,
        'Profile import failed',
        'Failed to import profile: $e',
      );
      _emitValidated(emit, _settled());
    }
  }

  /// Publishes that [operation] failed. Its task stays until the operator
  /// acknowledges it or [operation] is attempted again
  /// (§spec:derived-state).
  void _reportError(String operation, String title, String description) {
    final task = UserTask(
      id: UserTaskIds.profileOperationFailedFor(operation),
      type: .error,
      source: .profileManager,
      title: title,
      description: description,
      defaultAction: dismissAction,
    );
    _journal.publish(
      OperatorEvent(
        subject: EventSubject(EventKind.operation, task.id),
        source: .profileManager,
        summary: '$title: $description',
        attention: task,
      ),
    );
  }

  /// Refuses [operation], which changes the active profile, unless the
  /// lifecycle lets the active profile change, and reports why under
  /// [title]. Returns whether it refused.
  ///
  /// The active profile names the controller a session is bound to, so it
  /// is fixed from the connection attempt until the link closes
  /// (§spec:profile-readiness). The profile controls read the same answer
  /// from the lifecycle.
  bool _refusedForLiveSession(String operation, String title) {
    if (_readLifecycle().mayChangeActiveProfile) return false;
    _reportError(
      operation,
      title,
      'The active profile is fixed while a controller is connected or '
      'connecting. Disconnect, then try again.',
    );

    return true;
  }

  /// Supersedes the failure of [operation] when it is attempted again. The
  /// task of a different operation has its own subject and stays.
  void _supersedeOperationFailure(String operation) {
    _journal.supersedeTask(
      UserTaskIds.profileOperationFailedFor(operation),
      source: .profileManager,
      summary: 'Profiles: retried $operation',
    );
  }

  // Destination Management Event Handlers
  //
  // Each handler reads the profile from the repository at the write, so a
  // change written by another component since the last emission is kept.

  /// Create a new destination in a profile
  Future<void> _onDestinationCreateRequested(
    DestinationCreateRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_createDestinationOperation);

      _profileById(event.profileId);

      _emitValidated(emit, _inProgress('Adding destination...'));

      final destination = NamedDestination.create(
        label: event.name,
        coordinates: event.position,
      );

      final result = await _profileManagementUseCase.updateProfile(
        event.profileId,
        (current) => current.addNamedDestination(destination),
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(
          _createDestinationOperation,
          'Failed to create destination',
          message,
        );
        _emitValidated(emit, _settled());

        return;
      }

      _emitValidated(
        emit,
        _succeeded('Destination "${event.name}" added successfully'),
      );
    } on Exception catch (e) {
      _log.severe('Failed to create destination', e);
      _reportError(
        _createDestinationOperation,
        'Destination creation failed',
        'Failed to create destination: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Update an existing destination
  Future<void> _onDestinationUpdateRequested(
    DestinationUpdateRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_updateDestinationOperation);

      final profile = _profileById(event.profileId);

      final destination = profile.getNamedDestinationById(event.destinationId);
      if (destination == null) {
        throw Exception('Destination not found');
      }

      _emitValidated(emit, _inProgress('Updating destination...'));

      final result = await _profileManagementUseCase.updateProfile(
        event.profileId,
        (current) {
          final held = current.getNamedDestinationById(event.destinationId);
          if (held == null) throw Exception('Destination not found');

          return current.updateNamedDestination(
            event.destinationId,
            held.copyWith(
              label: event.name,
              coordinates: event.position,
              enabled: event.enabled,
            ),
          );
        },
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(
          _updateDestinationOperation,
          'Failed to update destination',
          message,
        );
        _emitValidated(emit, _settled());

        return;
      }

      _emitValidated(
        emit,
        _succeeded('Destination "${destination.label}" updated successfully'),
      );
    } on Exception catch (e) {
      _log.severe('Failed to update destination', e);
      _reportError(
        _updateDestinationOperation,
        'Destination update failed',
        'Failed to update destination: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Delete a destination from a profile
  Future<void> _onDestinationDeleteRequested(
    DestinationDeleteRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_deleteDestinationOperation);

      final profile = _profileById(event.profileId);

      final destinationToDelete = profile.getNamedDestinationById(
        event.destinationId,
      );
      if (destinationToDelete == null) {
        throw Exception('Destination not found');
      }

      _emitValidated(emit, _inProgress('Deleting destination...'));

      final result = await _profileManagementUseCase.updateProfile(
        event.profileId,
        (current) => current.removeNamedDestination(event.destinationId),
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(
          _deleteDestinationOperation,
          'Failed to delete destination',
          message,
        );
        _emitValidated(emit, _settled());

        return;
      }

      _emitValidated(
        emit,
        _succeeded(
          'Destination "${destinationToDelete.label}" deleted successfully',
        ),
      );
    } on Exception catch (e) {
      _log.severe('Failed to delete destination', e);
      _reportError(
        _deleteDestinationOperation,
        'Destination deletion failed',
        'Failed to delete destination: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  /// Reorder destinations in a profile
  Future<void> _onDestinationReorderRequested(
    DestinationReorderRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_reorderDestinationsOperation);

      _profileById(event.profileId);

      // No need for loading state for reordering as it's typically quick
      final result = await _profileManagementUseCase.updateProfile(
        event.profileId,
        (current) =>
            current.reorderNamedDestinations(event.oldIndex, event.newIndex),
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(
          _reorderDestinationsOperation,
          'Failed to reorder destinations',
          message,
        );
        _emitValidated(emit, _settled());

        return;
      }

      _emitValidated(emit, _settled());
    } on Exception catch (e) {
      _log.severe('Failed to reorder destinations', e);
      _reportError(
        _reorderDestinationsOperation,
        'Destination reorder failed',
        'Failed to reorder destinations: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  // ── Well-known destination handlers ──────────────────────────────────

  /// Toggle a well-known destination's enabled state.
  Future<void> _onWellKnownToggle(
    WellKnownDestinationToggleRequested event,
    Emitter<ProfileManagementState> emit,
  ) async {
    await _updateWellKnown(
      event.profileId,
      event.kind,
      (wk) => wk.copyWith(enabled: event.enabled),
      emit,
    );
  }

  /// Update a well-known destination's coordinates.
  Future<void> _onWellKnownCoordinatesUpdate(
    WellKnownDestinationCoordinatesUpdated event,
    Emitter<ProfileManagementState> emit,
  ) async {
    await _updateWellKnown(
      event.profileId,
      event.kind,
      (wk) => wk.copyWith(coordinates: event.coordinates),
      emit,
    );
  }

  /// Update a well-known destination's label.
  Future<void> _onWellKnownLabelUpdate(
    WellKnownDestinationLabelUpdated event,
    Emitter<ProfileManagementState> emit,
  ) async {
    await _updateWellKnown(
      event.profileId,
      event.kind,
      (wk) => wk.copyWith(label: event.label),
      emit,
    );
  }

  /// Shared helper for well-known destination updates.
  Future<void> _updateWellKnown(
    String profileId,
    WellKnownDestinationKind kind,
    WellKnownDestination Function(WellKnownDestination) transform,
    Emitter<ProfileManagementState> emit,
  ) async {
    try {
      if (!_readyForOperation) return;
      _supersedeOperationFailure(_updateWellKnownOperation);

      _profileById(profileId);

      final result = await _profileManagementUseCase.updateProfile(
        profileId,
        (current) => current.updateWellKnownDestination(
          transform(current.wellKnownDestinations[kind]!),
        ),
      );

      if (result case ProfileManagementErrorResult(:final message)) {
        _reportError(
          _updateWellKnownOperation,
          'Failed to update well-known destination',
          message,
        );
        _emitValidated(emit, _settled());
        return;
      }

      _emitValidated(emit, _settled());
    } on Exception catch (e) {
      _log.severe('Failed to update well-known destination', e);
      _reportError(
        _updateWellKnownOperation,
        'Well-known destination update failed',
        'Failed to update well-known destination: $e',
      );
      _restoreAfterFailure(emit);
    }
  }

  @override
  Future<void> close() async {
    await _profilesStreamSubscription?.cancel();
    await _activeProfileStreamSubscription?.cancel();

    return super.close();
  }
}
