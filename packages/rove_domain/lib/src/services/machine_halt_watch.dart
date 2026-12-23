import 'package:cnc_machine_domain/cnc_machine_domain.dart';

import 'program_runner.dart';

/// Reads the halt that ends a run from the safety state of each report of
/// the machine (§spec:program-execution).
///
/// An alarm and an e-stop are halts as they are reported. The machine
/// reported off is one only once [settleWindow] has passed with no e-stop
/// behind it: LinuxCNC reports the machine off for about one 30 ms frame
/// on its way into an e-stop, and the run waits out that frame to learn
/// which of the two ended it.
///
/// A [ProgramRunner] of either pacing reads its reports through one of
/// these, and decides for itself what a halt means for its run.
class MachineHaltWatch {
  final ScheduleOnce _schedule;
  final void Function(MachineHalt halt, {int? alarmCode}) _onHalt;

  /// How long the machine reported off under a run waits for an e-stop
  /// before it is a halt of its own.
  final Duration settleWindow;

  /// Closes the wait a machine reported off opened, or null with none
  /// open.
  void Function()? _closeSettleWindow;

  /// [schedule] opens the wait a machine reported off is held for
  /// (§spec:layer-purity-enforcement). [onHalt] takes each halt, with the
  /// controller's code for an alarm when it gave one.
  MachineHaltWatch({
    required ScheduleOnce schedule,
    required void Function(MachineHalt halt, {int? alarmCode}) onHalt,
    this.settleWindow = const Duration(milliseconds: 250),
  }) : _schedule = schedule,
       _onHalt = onHalt;

  /// Takes the [safety] of a report, with whether the reader has a run in
  /// progress ([runInProgress]) that a machine off could end. Returns
  /// whether the report is of a halted machine, whose activity is then not
  /// the run's to judge: an e-stop leaves the machine idle, which read as
  /// motion ending would pass for the program finishing.
  bool observe(SafetyState safety, {required bool runInProgress}) {
    if (safety is! SafetySleep) endWait();
    switch (safety) {
      case SafetyAlarm(:final code):
        _onHalt(MachineHalt.alarm, alarmCode: code);
        return true;
      case SafetyEStop():
        _onHalt(MachineHalt.eStop);
        return true;
      case SafetySleep() when runInProgress:
        _closeSettleWindow ??= _schedule(settleWindow, () {
          _closeSettleWindow = null;
          _onHalt(MachineHalt.machineOff);
        });
        return true;
      case SafetySleep() || SafetyOk() || SafetyDoor():
        return false;
    }
  }

  /// Closes the wait a machine reported off left open. The reader calls it
  /// when the run the wait was opened under is over, so the halt it would
  /// report cannot reach a later run.
  void endWait() {
    _closeSettleWindow?.call();
    _closeSettleWindow = null;
  }
}
