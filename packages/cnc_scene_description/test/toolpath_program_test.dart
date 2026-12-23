import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

const _text = 'G0 X0 Y0 Z5\nG1 X10 F300\n';

void main() {
  /// @spec §spec:off-isolate-geometry — the program crosses to the worker as its text and start modes, which the worker parses
  group('ToolpathProgram', () {
    test('parses its text in its start modes', () {
      const program = ToolpathProgram(
        text: _text,
        startDistanceMode: .absolute,
        startUnits: .inches,
      );

      final parsed = program.parse();
      final expected = GCodeParser(startUnits: .inches).parseString(_text);

      expect(parsed.totalOperations, expected.totalOperations);
      expect(
        parsed.motionCommands.map((c) => c.position),
        expected.motionCommands.map((c) => c.position),
      );
    });

    test('equals a program of the same text and start modes', () {
      const program = ToolpathProgram(
        text: _text,
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );
      final sameText = ToolpathProgram(
        text: String.fromCharCodes(_text.codeUnits),
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

      expect(sameText, program);
      expect(sameText.hashCode, program.hashCode);
    });

    test('differs from a program in other start modes or text', () {
      const program = ToolpathProgram(
        text: _text,
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

      expect(
        program,
        isNot(
          const ToolpathProgram(
            text: _text,
            startDistanceMode: .incremental,
            startUnits: .millimeters,
          ),
        ),
      );
      expect(
        program,
        isNot(
          const ToolpathProgram(
            text: _text,
            startDistanceMode: .absolute,
            startUnits: .inches,
          ),
        ),
      );
      expect(
        program,
        isNot(
          const ToolpathProgram(
            text: '${_text}G1 X20\n',
            startDistanceMode: .absolute,
            startUnits: .millimeters,
          ),
        ),
      );
      expect(
        program,
        isNot(
          const ToolpathProgram(
            text: _text,
            startDistanceMode: .absolute,
            startUnits: .millimeters,
            signature: FrameSignature(.work, .work, .startRelative),
          ),
        ),
      );
    });
  });

  /// @spec §spec:reference-frame-transforms — the worker builds the frame signature the scene asked for
  group('ToolpathSource signature', () {
    const flat = FrameSignature(.work, .work, .startRelative);
    const program = ToolpathProgram(
      text: 'G0 X0 Y0\nG1 X10 F300\n',
      startDistanceMode: .absolute,
      startUnits: .millimeters,
      signature: flat,
    );

    test('a program draws the work signature unless it names another', () {
      const work = ToolpathProgram(
        text: _text,
        startDistanceMode: .absolute,
        startUnits: .millimeters,
      );

      expect(work.signature, FrameSignature.work);
    });

    test('survives a rebuild from the program, as the worker rebuilds it', () {
      const sent = ToolpathSource(program: program, style: ToolpathStyle());
      // The worker keeps the program and rebuilds the source from it.
      final rebuilt = ToolpathSource(program: sent.program, style: sent.style);

      expect(rebuilt.signature, flat);
      expect(
        rebuilt.buildSegments(program.parse()).map((l) => (l.start, l.end)),
        hasLength(1),
      );
    });
  });
}
