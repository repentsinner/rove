import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        ActivityIdle,
        ActivityState,
        MachineCapability,
        MessageDistributor,
        SafetyOk,
        SafetyState,
        SystemLifecycle,
        SystemLifecyclePolicy,
        SystemPhase;
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart'
    show
        CncConnected,
        CncConnectionError,
        CncConnectionState,
        CncDisconnected,
        ControllerBackend;
import 'package:rove_domain/rove_domain.dart'
    show
        CommandRejection,
        CommunicationRepository,
        MachineProfile,
        ProfileRepository,
        ProtocolFailure,
        TransportFailure,
        UserTaskFactory,
        UserTasksRepository;

import '../../services/controller_fact_refresh.dart';
import '../../services/machine_initialization_service.dart';
import '../../services/status_report_watchdog.dart';
import '../../services/timer_factory.dart';
import '../connection/connection_bloc.dart';
import '../machine_configuration_cubit.dart';
import '../machine_state_cubit.dart';
import 'system_lifecycle_state.dart';

final _log = Logger('SystemLifecycleCubit');

/// Consolidates connection status, machine state, and initialization progress
/// into a single [SystemLifecycle] signal.
///
/// Consumers subscribe to this cubit instead of independently querying
/// [ConnectionBloc], [MachineStateCubit], and
/// [MachineInitializationService].
///
/// Also exposes [connect] and [disconnect] commands so UI code does not
/// need direct access to [ConnectionBloc].
///
/// Owns lifecycle side effects: the post-connect fixture-offset query,
/// and recording the detected backend on the active profile. The cubits
/// that hold controller facts are keyed by the link and read as unknown
/// once it closes, so the lifecycle clears none of them
/// (§spec:derived-state).
///
/// The phase is a derived value (§spec:derived-state). This cubit gathers
/// the facts, asks [SystemLifecyclePolicy.phase], and performs the effects
/// of entering the phase it returns. It decides nothing itself, so every
/// path into a phase runs the same entry effects.
class SystemLifecycleCubit extends Cubit<SystemLifecycleState> {
  final ConnectionBloc _connectionBloc;
  final MachineStateCubit _machineStateCubit;
  final MachineInitializationService _initService;
  final UserTasksRepository _userTasksRepository;
  final TimerFactory _timerFactory;

  /// The refreshes of cached controller facts owed, sent while the
  /// controller is settled and at rest (§spec:derived-state).
  late final ControllerFactRefresh _factRefresh;

  // ── Optional cubit dependencies for lifecycle side effects ──────
  final MachineConfigurationCubit? _configurationCubit;

  /// The owner of the active profile, read each time the state is built.
  final ProfileRepository? _profileRepository;

  StreamSubscription<CncConnectionState>? _connectionSub;
  StreamSubscription<MachineStateState>? _machineStateSub;
  StreamSubscription<bool?>? _reportInchesSub;
  StreamSubscription<WatchdogSignal>? _watchdogSub;
  StreamSubscription<bool>? _staleSignalledSub;
  StreamSubscription<MachineProfile?>? _activeProfileSub;
  Timer? _readinessTimer;

  /// Whether this link has asked to record its detected backend. The link
  /// emits connected on every status change, and one write per link is
  /// enough.
  bool _backendRecordedOnLink = false;

  /// Whether the readiness timer ran out on the wait in progress. Cleared
  /// whenever that wait ends.
  bool _readinessTimeoutElapsed = false;

  /// Whether the init service lifecycle is managed by this cubit.
  bool _initServiceManaged = false;

  static const _readinessTimeout = Duration(seconds: 3);

  SystemLifecycleCubit({
    required ConnectionBloc connectionBloc,
    required MachineStateCubit machineStateCubit,
    required MachineInitializationService machineInitializationService,
    required UserTasksRepository userTasksRepository,
    CommunicationRepository? communicationRepository,
    MessageDistributor? messageDistributor,
    TimerFactory timerFactory = const DefaultTimerFactory(),
    MachineConfigurationCubit? configurationCubit,
    ProfileRepository? profileRepository,
  }) : _connectionBloc = connectionBloc,
       _machineStateCubit = machineStateCubit,
       _initService = machineInitializationService,
       _userTasksRepository = userTasksRepository,
       _timerFactory = timerFactory,
       _configurationCubit = configurationCubit,
       _profileRepository = profileRepository,
       super(SystemLifecycleState(SystemLifecycle.disconnected())) {
    _factRefresh = ControllerFactRefresh(
      communicationRepository: communicationRepository,
      distributor: messageDistributor,
      mayQuery: () => _mayQuery(state),
      link: connectionBloc,
    );
    _connectionSub = _connectionBloc.stream.listen(
      _onConnectionStateChanged,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Connection stream transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Connection stream protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Connection stream command rejected: ${error.message}');
          default:
            _log.severe('Connection state stream error', error);
        }
      },
    );
    // The capabilities read the configuration's `$13`, so a change to it
    // derives them again without waiting for a report that differs.
    _reportInchesSub = _configurationCubit?.stream
        .map((_) => _configurationCubit.currentConfiguration?.reportInches)
        .distinct()
        .listen((_) => _onMachineStateChanged(_machineStateCubit.state));
    _machineStateSub = _machineStateCubit.stream.listen(
      _onMachineStateChanged,
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Machine state transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Machine state protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Machine state command rejected: ${error.message}');
          default:
            _log.severe('Machine state stream error', error);
        }
      },
    );
    // The watchdog reads the phase here, from its owner, each time it
    // decides staleness (§spec:derived-state).
    _machineStateCubit.watchdog.bindPhase(() => state.lifecycle.phase);
    _watchdogSub = _machineStateCubit.watchdog.signals.listen(
      _onWatchdogSignal,
    );
    _staleSignalledSub = _machineStateCubit.watchdog.staleSignalledChanges
        .listen((_) => _syncTransportStaleTask());
    // The state carries the active profile's name, read from the
    // repository when the state is built, so a profile change rebuilds it
    // on an open link (§spec:derived-state).
    _activeProfileSub = _profileRepository?.activeProfileStream.listen(
      (_) => _onActiveProfileChanged(),
    );
  }

  /// The refreshes of cached controller facts. A consumer that reads a
  /// fact the controller owns owes a refresh here, or waits for one
  /// (§spec:derived-state).
  // ignore: prefer_void_public_cubit_methods
  ControllerFactRefresh get factRefresh => _factRefresh;

  // -- Public commands (UI-facing) --

  /// Request a connection to the given URL.
  ///
  /// Forwards to [ConnectionBloc] and lets the stream subscription
  /// drive phase transitions.
  void connect(String url) {
    _connectionBloc.add(ConnectRequested(url));
  }

  /// Request disconnection.
  ///
  /// Forwards to [ConnectionBloc] and lets the stream subscription
  /// drive phase transitions.
  void disconnect() {
    _connectionBloc.add(const DisconnectRequested());
  }

  /// Ends the readiness wait and emits the disconnected phase, carrying
  /// [connectionErrorReason] for the status bar. Every path to that phase
  /// goes through here.
  void _enterDisconnected({String? connectionErrorReason}) {
    _cancelReadinessTimer();
    _emitPhase(
      SystemLifecycleState(
        SystemLifecycle.disconnected(),
        connectionErrorReason: connectionErrorReason,
      ),
    );
  }

  /// Start managing the [MachineInitializationService] lifecycle.
  ///
  /// Wires the initialization's progress to the phase, then starts
  /// watching the connection stream. Call once during app startup.
  void startInitServiceLifecycle() {
    if (_initServiceManaged) return;
    _initServiceManaged = true;
    _initService.onProgress = _reEvaluate;
    _initService.startWatching();
  }

  /// Stop managing the [MachineInitializationService] lifecycle.
  void stopInitServiceLifecycle() {
    if (!_initServiceManaged) return;
    _initServiceManaged = false;
    _initService.stopWatching();
  }

  // -- Private --

  /// Emit [nextState] and run the effects of the phase change it makes.
  ///
  /// [SystemLifecyclePolicy.phase] is the one authority on which phase
  /// follows which; its exhaustive test holds it to the transitions the
  /// lifecycle allows.
  void _emitPhase(SystemLifecycleState nextState) {
    final previous = state;
    emit(nextState);
    _onPhaseTransition(previous.lifecycle.phase, nextState.lifecycle.phase);

    // The fixture offsets and modal state are owed when the link is
    // operational and the initialization queries are answered, whichever
    // comes later. A controller that refuses those queries refuses these
    // too, so asking earlier draws an error.
    if (_isSettled(nextState) && !_isSettled(previous)) {
      _factRefresh
        ..oweOffsets()
        ..oweParserState();
    }

    _factRefresh.evaluate();
  }

  /// Whether [lifecycleState] is operational with nothing owed.
  static bool _isSettled(SystemLifecycleState lifecycleState) =>
      lifecycleState.lifecycle.isOperational &&
      !lifecycleState.initializationOwed;

  /// Whether the controller answers a refresh query now: it is settled,
  /// and at rest ([SystemLifecycle.isAtRest]), so it reads the line and
  /// answers it at once. grblHAL answers every such query in alarm, and
  /// leaves lines unread through a hold, a door, a tool change, and a
  /// homing cycle.
  static bool _mayQuery(SystemLifecycleState lifecycleState) =>
      _isSettled(lifecycleState) && lifecycleState.lifecycle.isAtRest;

  /// Trigger side effects on phase transitions.
  void _onPhaseTransition(SystemPhase from, SystemPhase to) {
    // Status reports are expected only while operational, so the
    // watchdog stops on every way out of it.
    if (to != SystemPhase.operational && from == SystemPhase.operational) {
      _machineStateCubit.stopWatchdog();
    }

    // First time entering operational in this connection session
    if (to == SystemPhase.operational && from != SystemPhase.operational) {
      _onBecameOperational();
    }
  }

  /// Side effects when the system first becomes operational.
  void _onBecameOperational() {
    _machineStateCubit.startWatchdog();

    _log.info('Operational (url: ${state.url}, device: ${state.deviceInfo})');
  }

  void _onConnectionStateChanged(CncConnectionState connectionState) {
    if (connectionState case CncConnected(:final backend)) {
      if (!_backendRecordedOnLink) {
        // owns: whether this cubit recorded the backend on this link
        _backendRecordedOnLink = true;
        _recordDetectedBackend(backend);
      }
    } else {
      // owns: whether this cubit recorded the backend on this link
      _backendRecordedOnLink = false;
    }
    _applyPhase(connectionState);
  }

  /// Record the detected backend on the active profile (§spec:backend-detection) —
  /// informational display data, never a connection selector.
  ///
  /// The profile is read from the repository at the write and changes only
  /// there, so a refused write leaves nothing behind and the next
  /// connection tries again.
  void _recordDetectedBackend(ControllerBackend backend) {
    final repository = _profileRepository;
    final profile = repository?.activeProfile;
    if (repository == null || profile == null) return;
    if (profile.detectedBackend == backend) return;

    unawaited(
      repository
          .updateProfile(
            profile.id,
            (current) => current.copyWith(detectedBackend: backend),
          )
          .then<void>(
            (_) {},
            onError: (Object error) =>
                _log.warning('Failed to record detected backend', error),
          ),
    );
  }

  /// Rebuild the state for the active profile on an open link. A closed
  /// link carries no profile name.
  void _onActiveProfileChanged() {
    if (isClosed || state.lifecycle.phase == SystemPhase.disconnected) return;
    _reEvaluate();
  }

  /// The active profile's name, as the repository holds it.
  String? get _profileName => _profileRepository?.activeProfile?.name;

  void _onMachineStateChanged(MachineStateState machineState) {
    // The machine state is a phase input only on a connected link.
    final currentPhase = state.lifecycle.phase;
    if (currentPhase == .disconnected || currentPhase == .connecting) {
      return;
    }

    _reEvaluate();
  }

  /// Re-derive the phase from the facts as their owners hold them.
  void _reEvaluate() => _applyPhase(_connectionBloc.state);

  /// Derive the phase from [connection] and the other facts, and perform
  /// the effects of entering it.
  void _applyPhase(CncConnectionState connection) {
    final next = SystemLifecyclePolicy.phase(
      connection: connection,
      initializationComplete: _initService.isInitializationComplete,
      machineStateKnown: _machineStateCubit.state is MachineStateUpdated,
      readinessTimeoutElapsed: _readinessTimeoutElapsed,
      current: state.lifecycle.phase,
    );

    // The readiness timer runs exactly while the phase waits for the
    // controller's first report.
    if (next == SystemPhase.initializing) {
      _readinessTimer ??= _timerFactory.create(
        _readinessTimeout,
        _onReadinessTimeout,
      );
    } else {
      _cancelReadinessTimer();
    }

    switch (next) {
      case SystemPhase.disconnected:
        _enterDisconnected(
          // A lost link carries its reason as a failed attempt does, so
          // the status bar can tell either from a requested disconnect.
          connectionErrorReason: switch (connection) {
            CncConnectionError(:final reason) => reason.name,
            CncDisconnected(:final reason) => reason,
            _ => null,
          },
        );

      case SystemPhase.connecting:
        _emitPhase(
          SystemLifecycleState(
            SystemLifecycle.connecting(),
            profileName: _profileName,
            url: connection.url,
          ),
        );

      case SystemPhase.initializing:
        _emitPhase(_initializingState(url: connection.url));

      case SystemPhase.operational:
        _transitionToOperational(
          url: connection.url,
          deviceInfo: switch (connection) {
            CncConnected(:final deviceInfo) => deviceInfo,
            _ => null,
          },
        );
    }
  }

  /// Extract decomposed state from [MachineStateCubit], if available.
  (SafetyState, ActivityState, Set<MachineCapability>)
  get _currentDecomposedState => switch (_machineStateCubit.state) {
    MachineStateUpdated(
      :final safetyState,
      :final activityState,
      :final capabilities,
    ) =>
      (safetyState, activityState, capabilities),
    _ => (const SafetyOk(), const ActivityIdle(), const <MachineCapability>{}),
  };

  /// Build a [SystemLifecycleState] for the initializing phase,
  /// carrying machine state mode flags from [MachineStateCubit].
  SystemLifecycleState _initializingState({required String? url}) {
    final mpg = _currentMpgMode;
    final (safety, activity, _) = _currentDecomposedState;
    return SystemLifecycleState(
      SystemLifecycle.initializing(),
      profileName: _profileName,
      url: url,
      lastKnownSafetyState: safety,
      initializationCommandGated: _initService.isCommandGated,
      initializationOwed: !_initService.isInitializationComplete,
      lastKnownActivityState: activity,
      mpgMode: mpg,
      isHomed: _currentIsHomed,
    );
  }

  /// The pendant mode from [MachineStateCubit].
  bool? get _currentMpgMode => switch (_machineStateCubit.state) {
    MachineStateUpdated(:final mpgMode) => mpgMode,
    _ => null,
  };

  /// Machine-level homed status from [MachineStateCubit] (§spec:first-vertical-slice).
  bool? get _currentIsHomed => switch (_machineStateCubit.state) {
    MachineStateUpdated(:final isHomed) => isHomed,
    _ => null,
  };

  void _onReadinessTimeout() {
    _readinessTimer = null;
    _readinessTimeoutElapsed = true;
    _log.info('Readiness timeout');
    _reEvaluate();
  }

  void _onWatchdogSignal(WatchdogSignal signal) {
    switch (signal) {
      case WatchdogStale():
        _log.warning('Status report watchdog: transport stale');

      case WatchdogRecovered(:final gapDuration):
        _log.info(
          'Status report watchdog: recovered after '
          '${gapDuration.inMilliseconds}ms',
        );

        // Trigger lightweight re-sync when gap exceeds reconciliation
        // threshold (§spec:post-gap-resync) — modal state, offsets, or settings may
        // have changed while reports were not arriving.
        final threshold = _machineStateCubit.watchdog.reconciliationThreshold;
        if (gapDuration >= threshold) {
          _triggerResync();
        }
    }
  }

  /// Hands over the stale-transport task while the watchdog's published
  /// staleness holds (§spec:derived-state). The watchdog publishes false
  /// when reports resume and when the watch stops, so the task follows
  /// every way out of staleness. The lifecycle is the one reporter of
  /// this source; [ConnectionBloc] reports the link's event tasks under
  /// [UserTaskSource.cncConnection].
  void _syncTransportStaleTask() {
    _userTasksRepository.replaceConditionTasks(.cncCommunication, [
      if (_machineStateCubit.watchdog.staleSignalled)
        UserTaskFactory.transportStale(),
    ]);
  }

  /// Owes a re-sync of the modal state, the fixture offsets, and the
  /// settings after a gap exceeding the reconciliation threshold
  /// (§spec:post-gap-resync). The re-sync stays owed until the controller
  /// is at rest to answer it.
  void _triggerResync() {
    _log.info(
      'Post-gap re-sync owed (parser state, fixture offsets, settings)',
    );
    _factRefresh
      ..oweOffsets()
      ..oweParserState()
      ..oweSettings();
  }

  void _transitionToOperational({
    required String? url,
    required String? deviceInfo,
  }) {
    final (safety, activity, reported) = _currentDecomposedState;
    final mpg = _currentMpgMode;
    final owed = !_initService.isInitializationComplete;
    // The configuration holds the one copy of `$13`.
    final inches =
        _configurationCubit?.currentConfiguration?.reportInches ?? false;

    _emitPhase(
      SystemLifecycleState(
        SystemLifecycle.operational(
          safetyState: safety,
          activityState: activity,
          capabilities: SystemLifecyclePolicy.capabilities(
            reported: reported,
            configurationOwed: owed,
            reportInches: inches,
          ),
        ),
        profileName: _profileName,
        url: url,
        deviceInfo: deviceInfo,
        // The Core Machine Status panel reads the top-level lastKnown
        // fields, not the operational variant — carry them here too, as
        // _initializingState does, or the panel shows "Connect to machine
        // for state information" while operational.
        lastKnownSafetyState: safety,
        initializationCommandGated: _initService.isCommandGated,
        initializationOwed: owed,
        withheldCapabilities: SystemLifecyclePolicy.withheld(
          reported: reported,
          configurationOwed: owed,
          reportInches: inches,
        ),
        lastKnownActivityState: activity,
        mpgMode: mpg,
        isHomed: _currentIsHomed,
      ),
    );
  }

  /// End the readiness wait, and with it the fact that it ran out.
  void _cancelReadinessTimer() {
    _readinessTimer?.cancel();
    _readinessTimer = null;
    _readinessTimeoutElapsed = false;
  }

  @override
  Future<void> close() {
    _connectionSub?.cancel();
    _machineStateSub?.cancel();
    _reportInchesSub?.cancel();
    _watchdogSub?.cancel();
    _staleSignalledSub?.cancel();
    _activeProfileSub?.cancel();
    _cancelReadinessTimer();
    _factRefresh.dispose();
    if (_initServiceManaged) {
      _initService.stopWatching();
    }

    return super.close();
  }
}
