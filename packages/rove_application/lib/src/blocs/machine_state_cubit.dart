import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import '../services/status_report_watchdog.dart';
import 'link_keyed.dart';

final _log = Logger('MachineStateCubit');

/// Cubit for managing core machine state (operational state, modes, flags)
/// Focused single-responsibility component for machine state transitions
///
/// The machine state is a fact of the link it was reported on
/// ([LinkKeyed]). It reads [MachineStateInitial] while the link is closed
/// and on a link that has not reported yet, and a report that arrives
/// while the link is closed changes neither it nor the watchdog.
class MachineStateCubit extends Cubit<MachineStateState>
    with LinkKeyed<MachineStateState> {
  final MachineMessageDistributor _messageDistributor;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  final StatusReportWatchdog _watchdog;

  /// Whether this cubit made [_watchdog]. One handed in belongs to whoever
  /// made it, who disposes it.
  final bool _ownsWatchdog;
  StreamSubscription<StatusUpdate>? _statusSubscription;

  /// [watchdog] watches the reports this cubit receives. The cubit starts
  /// and stops it, and its maker disposes it. With none given, the cubit
  /// makes its own and disposes it on close.
  MachineStateCubit(
    this._messageDistributor, {
    required ConnectionStateProvider link,
    StatusReportWatchdog? watchdog,
  }) : _link = link,
       _watchdog =
           watchdog ??
           StatusReportWatchdog(
             readLinkGeneration: () => link.openLinkGeneration,
           ),
       _ownsWatchdog = watchdog == null,
       super(const MachineStateInitial()) {
    followLink();
    _initializeStatusStream();
  }

  /// The status report watchdog instance.
  ///
  /// Consumers (e.g. [SystemLifecycleCubit]) subscribe to
  /// [StatusReportWatchdog.signals] to detect transport health degradation.
  // ignore: prefer_void_public_cubit_methods
  StatusReportWatchdog get watchdog => _watchdog;

  /// Update from a domain [StatusUpdate] (pre-mapped from protocol).
  ///
  /// The homed state and the pendant mode are taken as the backend
  /// reports them: the backend holds each between the reports that change
  /// it, and clears it when the controller restarts, so null is unknown.
  void updateFromStatusUpdate(StatusUpdate update) {
    emit(
      MachineStateUpdated(
        status: update.status,
        safetyState: update.safetyState,
        activityState: update.activityState,
        capabilities: update.capabilities,
        mpgMode: update.mpgMode,
        isHomed: update.isHomed,
      ),
    );
  }

  /// Initialize subscription to status updates from message distributor
  void _initializeStatusStream() {
    _statusSubscription = _messageDistributor.statusUpdates.listen(
      (statusUpdate) {
        _watchdog.reportReceived();
        updateFromStatusUpdate(statusUpdate);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Status stream transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Status stream protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Status stream command rejected: ${error.message}');
          default:
            _log.severe('Status stream error: $error');
        }
      },
    );
  }

  /// Start the status report watchdog.
  ///
  /// Called when the system becomes operational and expects regular
  /// status reports from the controller.
  void startWatchdog() {
    _watchdog.start();
  }

  /// Stop the status report watchdog.
  ///
  /// The lifecycle calls this on every way out of the operational phase,
  /// the only phase that expects status reports.
  void stopWatchdog() {
    _watchdog.stop();
  }

  @override
  Future<void> close() {
    _statusSubscription?.cancel();
    if (_ownsWatchdog) {
      _watchdog.dispose();
    } else {
      // Its maker disposes it, and no report reaches it from here on.
      _watchdog.stop();
    }

    return super.close();
  }
}

/// States for core machine state management
@immutable
sealed class MachineStateState extends Equatable {
  const MachineStateState();

  @override
  List<Object?> get props => [];
}

final class MachineStateInitial extends MachineStateState {
  const MachineStateInitial();
}

final class MachineStateUpdated extends MachineStateState {
  final MachineStatus status;
  final SafetyState safetyState;
  final ActivityState activityState;
  final Set<MachineCapability> capabilities;
  final bool? mpgMode;

  /// Machine-level homed status (§spec:first-vertical-slice). Null when the backend does
  /// not report it (grblHAL).
  final bool? isHomed;

  const MachineStateUpdated({
    required this.status,
    this.safetyState = const SafetyOk(),
    this.activityState = const ActivityIdle(),
    this.capabilities = const {},
    this.mpgMode,
    this.isHomed,
  });

  @override
  List<Object?> get props => [
    status,
    safetyState,
    activityState,
    capabilities,
    mpgMode,
    isHomed,
  ];
}
