import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// A move that opens with a comment, and leaves the envelope below.
const _program = '(header)\n(rough) G0 Z-80\nG1 X-10 F100\n';

/// Every reader of a program finds the code a sender sends, so a move after
/// a comment on its line is previewed, counted, and checked
/// (§spec:program-execution, §spec:pre-run-validation).
void main() {
  test('the envelope check reports a move that follows a comment on its '
      'line', () {
    final path = GCodeParser().parseString(_program);
    final envelope = WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3(-300, -200, -50),
        maxBounds: vm.Vector3(0, 0, 0),
      ),
    );

    final report = EnvelopeViolationChecker().check(
      path: path,
      envelope: envelope,
      wco: Point.xyz(0, 0, 0),
    );

    expect(path.motionCommands.map((c) => c.lineNumber), [2, 3]);
    expect(report.violations.first.lineNumber, 2);
  });

  test('a file counts a line that holds code after a comment', () {
    final file = GCodeFile.fromContent(filename: 'job.nc', content: _program);

    expect(file.lineCount, 2);
  });
}
