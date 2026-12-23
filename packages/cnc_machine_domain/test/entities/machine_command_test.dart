import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

/// @spec §spec:machine-enable-power-control — typed machine-power commands. Each is a 1:1 primitive
/// translated per backend; they carry no payload, so equality is by type.
void main() {
  group('machine-power commands (§spec:machine-enable-power-control)', () {
    test('EStopResetCommand is a BufferedCommand', () {
      expect(const EStopResetCommand(), isA<BufferedCommand>());
    });

    test('MachineOnCommand is a BufferedCommand', () {
      expect(const MachineOnCommand(), isA<BufferedCommand>());
    });

    test('MachineOffCommand is a BufferedCommand', () {
      expect(const MachineOffCommand(), isA<BufferedCommand>());
    });

    test('EStopResetCommand equality by type', () {
      expect(const EStopResetCommand(), equals(const EStopResetCommand()));
      expect(const EStopResetCommand().props, isEmpty);
    });

    test('MachineOnCommand equality by type', () {
      expect(const MachineOnCommand(), equals(const MachineOnCommand()));
      expect(const MachineOnCommand().props, isEmpty);
    });

    test('MachineOffCommand equality by type', () {
      expect(const MachineOffCommand(), equals(const MachineOffCommand()));
      expect(const MachineOffCommand().props, isEmpty);
    });

    test('the three power commands are distinct types', () {
      expect(
        const EStopResetCommand(),
        isNot(equals(const MachineOnCommand())),
      );
      expect(
        const MachineOnCommand(),
        isNot(equals(const MachineOffCommand())),
      );
      expect(
        const MachineOffCommand(),
        isNot(equals(const EStopResetCommand())),
      );
    });
  });

  // Typed program commands (§spec:linuxcnc-program-execution). Open carries a controller path; run
  // optionally carries a 1-based line; the rest are payload-free.
  group('program commands (§spec:linuxcnc-program-execution)', () {
    test('all program commands are BufferedCommands', () {
      expect(const ProgramOpenCommand('/p.ngc'), isA<BufferedCommand>());
      expect(const ProgramRunCommand(), isA<BufferedCommand>());
      expect(const ProgramPauseCommand(), isA<BufferedCommand>());
      expect(const ProgramResumeCommand(), isA<BufferedCommand>());
      expect(const ProgramStopCommand(), isA<BufferedCommand>());
      expect(const InterpreterResetCommand(), isA<BufferedCommand>());
    });

    test('ProgramOpenCommand equality is by path', () {
      expect(
        const ProgramOpenCommand('/a.ngc'),
        equals(const ProgramOpenCommand('/a.ngc')),
      );
      expect(
        const ProgramOpenCommand('/a.ngc'),
        isNot(equals(const ProgramOpenCommand('/b.ngc'))),
      );
      expect(const ProgramOpenCommand('/a.ngc').props, ['/a.ngc']);
    });

    test('ProgramRunCommand equality is by fromLine', () {
      expect(const ProgramRunCommand(), equals(const ProgramRunCommand()));
      expect(
        const ProgramRunCommand(fromLine: 5),
        equals(const ProgramRunCommand(fromLine: 5)),
      );
      expect(
        const ProgramRunCommand(fromLine: 5),
        isNot(equals(const ProgramRunCommand())),
      );
      expect(const ProgramRunCommand().props, [null]);
    });

    test('payload-free program commands have empty props', () {
      expect(const ProgramPauseCommand().props, isEmpty);
      expect(const ProgramResumeCommand().props, isEmpty);
      expect(const ProgramStopCommand().props, isEmpty);
      expect(const InterpreterResetCommand().props, isEmpty);
    });
  });

  // Typed work-offset commands (§spec:work-coordinate-control). Setting work
  // zero and selecting a WCS are domain commands translated per backend,
  // not grbl wire strings hand-built in the UI.
  group('work-offset commands (§spec:work-coordinate-control)', () {
    test('SetWorkZeroCommand is a BufferedCommand', () {
      expect(
        SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g54),
        isA<BufferedCommand>(),
      );
    });

    test('SelectWorkCoordinateSystemCommand is a BufferedCommand', () {
      expect(
        const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g55),
        isA<BufferedCommand>(),
      );
    });

    test('SetWorkZeroCommand equality is by axes and wcs', () {
      expect(
        SetWorkZeroCommand(
          axes: {Axis.x, Axis.y},
          wcs: WorkCoordinateSystem.g54,
        ),
        equals(
          SetWorkZeroCommand(
            axes: {Axis.x, Axis.y},
            wcs: WorkCoordinateSystem.g54,
          ),
        ),
      );
      expect(
        SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g54),
        isNot(
          equals(
            SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g55),
          ),
        ),
      );
      expect(
        SetWorkZeroCommand(axes: {Axis.x}, wcs: WorkCoordinateSystem.g54),
        isNot(
          equals(
            SetWorkZeroCommand(axes: {Axis.y}, wcs: WorkCoordinateSystem.g54),
          ),
        ),
      );
    });

    test('SelectWorkCoordinateSystemCommand equality is by wcs', () {
      expect(
        const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g56),
        equals(
          const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g56),
        ),
      );
      expect(
        const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g56),
        isNot(
          equals(
            const SelectWorkCoordinateSystemCommand(WorkCoordinateSystem.g57),
          ),
        ),
      );
    });
  });
}
