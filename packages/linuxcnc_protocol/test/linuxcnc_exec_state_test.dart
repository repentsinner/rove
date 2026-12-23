import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:test/test.dart';

/// @spec §spec:wire-protocol — `EMC_TASK_EXEC` (`stat.exec_state`) is named
/// here without changing vocabulary; values transcribed from emc.hh.
void main() {
  group('LinuxCncExecState.fromValue', () {
    test('maps each native EMC_TASK_EXEC int', () {
      expect(LinuxCncExecState.fromValue(1), LinuxCncExecState.error);
      expect(LinuxCncExecState.fromValue(2), LinuxCncExecState.done);
      expect(
        LinuxCncExecState.fromValue(3),
        LinuxCncExecState.waitingForMotion,
      );
      expect(
        LinuxCncExecState.fromValue(4),
        LinuxCncExecState.waitingForMotionQueue,
      );
      expect(LinuxCncExecState.fromValue(5), LinuxCncExecState.waitingForIo);
      expect(
        LinuxCncExecState.fromValue(7),
        LinuxCncExecState.waitingForMotionAndIo,
      );
      expect(LinuxCncExecState.fromValue(8), LinuxCncExecState.waitingForDelay);
      expect(
        LinuxCncExecState.fromValue(9),
        LinuxCncExecState.waitingForSystemCmd,
      );
      expect(
        LinuxCncExecState.fromValue(10),
        LinuxCncExecState.waitingForSpindleOriented,
      );
    });

    test('value 6 is skipped in the source → unknown', () {
      expect(LinuxCncExecState.fromValue(6), isNull);
    });

    test('unknown value → null', () {
      expect(LinuxCncExecState.fromValue(99), isNull);
    });
  });

  group('stat.execStateValue', () {
    test('idle stat reads EXEC_DONE', () {
      expect(
        LinuxCncScenarios.idle().stat.execStateValue,
        LinuxCncExecState.done,
      );
    });

    test('unknown raw exec_state → null', () {
      final stat = LinuxCncScenarios.idle().stat..execState = 99;
      expect(stat.execStateValue, isNull);
    });
  });
}
