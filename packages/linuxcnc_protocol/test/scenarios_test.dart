/// @spec §spec:wire-protocol — typed machine-state scenarios (the inputs for the
/// §spec:first-vertical-slice state-adapter tests) expose the expected native semantics
/// through the stat view extensions.
library;

import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:test/test.dart';

void main() {
  test('idle: positions, limits, states, homed flags', () {
    final snapshot = LinuxCncScenarios.idle();
    final stat = snapshot.stat;

    expect(stat.actualPosition, hasLength(9));
    expect(stat.actualPosition[0], -12.5);
    expect(stat.g5xOffset[1], -1200.0);
    expect(stat.g5xIndex, 1);
    expect(stat.taskStateValue, LinuxCncTaskState.on);
    expect(stat.taskModeValue, LinuxCncTaskMode.manual);
    expect(stat.interpStateValue, LinuxCncInterpState.idle);
    expect(stat.axisMask, 7);
    expect(stat.joints, 4);
    expect(stat.allJointsHomed, isTrue);
    expect(stat.axis[0].minPositionLimit, -1235.0);
    expect(stat.axis[2].minPositionLimit, -150.0);
    expect(stat.echoSerialNumber, 41);
    expect(snapshot.errors, isEmpty);
  });

  test('running: program progress and spindle', () {
    final stat = LinuxCncScenarios.running().stat;

    expect(stat.taskModeValue, LinuxCncTaskMode.auto);
    expect(stat.interpStateValue, LinuxCncInterpState.reading);
    expect(stat.file, '/home/cnc/nc_files/panel.ngc');
    expect(stat.currentLine, 128);
    expect(stat.motionLine, 124);
    expect(stat.feedrate, 0.85);
    expect(stat.spindle.first.speed, 18000.0);
  });

  test('estop: e-stop is distinct from a mere off state', () {
    final stat = LinuxCncScenarios.estop().stat;

    expect(stat.taskStateValue, LinuxCncTaskState.estop);
    expect(stat.estop, 1);
    expect(stat.enabled, 0);
  });

  test('unhomed: homed flags clear', () {
    final stat = LinuxCncScenarios.unhomed().stat;

    expect(stat.allJointsHomed, isFalse);
    expect(stat.homed.every((flag) => flag == 0), isTrue);
    expect(stat.joint.every((joint) => joint.homed == 0), isTrue);
  });

  test('onLimit: per-joint limit mask', () {
    final stat = LinuxCncScenarios.onLimit().stat;

    expect(stat.limit[1], 2); // joint 1 max hard limit
  });

  test('withErrors: drained error-channel messages', () {
    final snapshot = LinuxCncScenarios.withErrors();

    expect(snapshot.errors, hasLength(2));
    expect(snapshot.errors[0].kind, LinuxCncErrorKind.operatorError);
    expect(snapshot.errors[0].isError, isTrue);
    expect(snapshot.errors[0].text, contains('limit switch'));
    expect(snapshot.errors[1].kind, LinuxCncErrorKind.nmlText);
    expect(snapshot.errors[1].isError, isFalse);
  });
}
