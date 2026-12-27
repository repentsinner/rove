import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:logging/logging.dart';

import '../../services/timer_factory.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'machine_power_state.dart';

final _log = Logger('MachinePowerCubit');

/// Drives the single Machine Power control (§spec:machine-enable-power-control).
///
/// Owns the single-gesture Enable sequence in Dart, not the bridge: send
/// [EStopResetCommand], observe the live status stream until E-stop clears,
/// then send [MachineOnCommand] and hold until the live state confirms
/// power-on. A timeout waiting for the clear is the hardware-E-stop-blocked
/// condition (a latched physical E-stop never clears) — surfaced as
/// [MachinePowerEStopBlocked], not a silent failure. Disable sends
/// [MachineOffCommand].
///
/// The mode reflects live machine power state derived from the capability
/// set carried by [SystemLifecycleCubit] — `canPowerOff` → on (Disable),
/// `canPowerOn` → off/E-stop (Enable). The cubit never assumes a value
/// from the last command sent; cooperative power changes (native GUI,
/// pendant) move the state on the next status report (mirrors §spec:linuxcnc-jog-control mode
/// ownership).
class MachinePowerCubit extends Cubit<MachinePowerState> {
  final SystemLifecycleCubit _systemLifecycleCubit;
  final CommunicationRepository _communicationRepository;
  final TimerFactory _timerFactory;

  /// How long Enable waits for each expected state transition (E-stop clear,
  /// then power-on) before giving up. A latched physical E-stop never clears,
  /// so a timeout on the first wait is reported as [MachinePowerEStopBlocked];
  /// a timeout on the second falls back to the live-derived mode.
  final Duration _eStopClearTimeout;

  StreamSubscription<SystemLifecycleState>? _lifecycleSubscription;

  MachinePowerCubit({
    required SystemLifecycleCubit systemLifecycleCubit,
    required CommunicationRepository communicationRepository,
    TimerFactory timerFactory = const DefaultTimerFactory(),
    Duration eStopClearTimeout = const Duration(seconds: 10),
  }) : _eStopClearTimeout = eStopClearTimeout,
       _systemLifecycleCubit = systemLifecycleCubit,
       _communicationRepository = communicationRepository,
       _timerFactory = timerFactory,
       super(
         machinePowerMode(
           enabling: false,
           eStopBlocked: false,
           capabilities: systemLifecycleCubit.state.lifecycle.capabilities,
         ),
       ) {
    _lifecycleSubscription = _systemLifecycleCubit.stream.listen(
      _onLifecycleChanged,
    );
  }

  static bool _isEStopped(SystemLifecycleState s) =>
      s.lifecycle.safetyState is SafetyEStop;

  static bool _isLinkOpen(SystemLifecycleState s) => s.lifecycle.isLinkOpen;

  /// Whether [s] permits the Enable gesture's commands: an open link whose
  /// controller offers power-on, which includes clearing a software E-stop.
  static bool _mayPowerOn(SystemLifecycleState s) =>
      _isLinkOpen(s) &&
      s.lifecycle.capabilities.contains(MachineCapability.canPowerOn);

  /// Sends [command], and completes false when the link refuses it or does
  /// not complete the send within [_eStopClearTimeout], so no send holds
  /// Enabling.
  Future<bool> _send(MachineCommand command) {
    final completer = Completer<bool>();
    final timer = _timerFactory.create(_eStopClearTimeout, () {
      if (completer.isCompleted) return;
      _log.warning('Enable command not sent in time (command: $command)');
      completer.complete(false);
    });
    unawaited(
      _communicationRepository
          .sendCommand(command)
          .then(
            (sent) {
              if (!completer.isCompleted) completer.complete(sent);
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!completer.isCompleted) {
                completer.completeError(error, stackTrace);
              }
            },
          ),
    );
    return completer.future.whenComplete(timer.cancel);
  }

  static bool _isPowered(SystemLifecycleState s) =>
      s.lifecycle.capabilities.contains(MachineCapability.canPowerOff);

  /// Whether an Enable gesture is in progress. The control shows
  /// [MachinePowerEnabling] while it is and the live capabilities still
  /// offer power-on.
  bool _enableRequested = false;

  /// Whether the last Enable found a physical E-stop holding the machine.
  bool _eStopBlocked = false;

  /// Bring the machine to its operable state in one gesture (§spec:machine-enable-power-control).
  ///
  /// Sends [EStopResetCommand], waits for the live state to clear E-stop,
  /// then sends [MachineOnCommand] and holds [MachinePowerEnabling] until the
  /// live state confirms power-on. If E-stop does not clear within
  /// [_eStopClearTimeout] a physical E-stop holds the machine: report it via
  /// [MachinePowerEStopBlocked] and do not power on. A closed link ends the
  /// gesture at once, and a send failure ends it too, so the control never
  /// wedges in Enabling.
  Future<void> enable() async {
    if (_enableRequested || !_mayPowerOn(_systemLifecycleCubit.state)) return;
    _enableRequested = true;
    _eStopBlocked = false;
    _derive();

    try {
      if (!await _send(const EStopResetCommand())) return;

      final cleared = await _waitForState(
        (s) => !_isEStopped(s),
        _eStopClearTimeout,
      );
      if (isClosed || !_isLinkOpen(_systemLifecycleCubit.state)) return;
      if (!cleared) {
        _log.warning(
          'E-stop did not clear within ${_eStopClearTimeout.inSeconds}s — '
          'a physical E-stop holds the machine',
        );
        _eStopBlocked = true;
        return;
      }

      // The controller may have withdrawn power-on while the E-stop
      // cleared.
      if (!_mayPowerOn(_systemLifecycleCubit.state)) return;
      if (!await _send(const MachineOnCommand())) return;

      // A timeout ends the gesture, so the control can never wedge in
      // Enabling; the mode then follows the live capabilities.
      await _waitForState(_isPowered, _eStopClearTimeout);
    } on Object catch (error, stackTrace) {
      _log.warning('Enable sequence failed', error, stackTrace);
    } finally {
      _enableRequested = false;
      if (!isClosed) _derive();
    }
  }

  /// De-energize the drives without asserting E-stop — the routine disable
  /// (§spec:machine-enable-power-control). The mode follows the live state reported after power-off.
  Future<void> disable() async {
    try {
      await _communicationRepository.sendCommand(const MachineOffCommand());
    } on Object catch (error, stackTrace) {
      _log.warning('Disable failed', error, stackTrace);
    }
  }

  /// Wait for the live lifecycle state to satisfy [test] on an open link,
  /// or time out.
  ///
  /// Returns true if satisfied before [timeout], and false on timeout or
  /// when the link closes first: a closed link reports no safety state, and
  /// a command sent to it goes nowhere. Always tears down its subscription
  /// and timer on completion, so closing the cubit mid-wait cannot leak
  /// either (the timer bounds the wait).
  Future<bool> _waitForState(
    bool Function(SystemLifecycleState) test,
    Duration timeout,
  ) {
    bool? outcome(SystemLifecycleState s) {
      if (!_isLinkOpen(s)) return false;
      if (test(s)) return true;
      return null;
    }

    final now = outcome(_systemLifecycleCubit.state);
    if (now != null) return Future.value(now);

    final completer = Completer<bool>();
    final timer = _timerFactory.create(timeout, () {
      if (!completer.isCompleted) completer.complete(false);
    });
    late final StreamSubscription<SystemLifecycleState> subscription;
    subscription = _systemLifecycleCubit.stream.listen((lifecycleState) {
      final result = outcome(lifecycleState);
      if (result != null && !completer.isCompleted) completer.complete(result);
    });
    return completer.future.whenComplete(() {
      timer.cancel();
      subscription.cancel();
    });
  }

  void _onLifecycleChanged(SystemLifecycleState lifecycleState) => _derive();

  /// Derives the mode from the Enable request and the live state.
  ///
  /// Enabling shows while the request is in progress and the live
  /// capabilities still offer power-on, so a closed link or a cooperative
  /// power-on ends it at once. [MachinePowerEStopBlocked] holds until the
  /// live state shows E-stop released.
  void _derive() {
    final lifecycleState = _systemLifecycleCubit.state;
    final capabilities = lifecycleState.lifecycle.capabilities;
    if (!_isEStopped(lifecycleState)) _eStopBlocked = false;
    final next = machinePowerMode(
      enabling: _enableRequested,
      eStopBlocked: _eStopBlocked,
      capabilities: capabilities,
    );
    if (next != state) emit(next);
  }

  @override
  Future<void> close() async {
    await _lifecycleSubscription?.cancel();
    return super.close();
  }
}
