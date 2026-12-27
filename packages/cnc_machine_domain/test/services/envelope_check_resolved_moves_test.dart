import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// Length of one side of the recorded square, in millimetres.
const _side = 5.0;

/// The recorded square: incremental, so it ends where it started.
const _square = 'G21\nG91\n(square)\nG1 X-5 F600\nG1 Y-5\nG1 X5\nG1 Y5\nG90\n';

/// File lines of the square's moves and the X offset each leaves the tool
/// at, relative to the start.
const _squareMoves = {4: -_side, 5: -_side, 6: 0.0, 7: 0.0};

const _step = 10.0;
const _stepCount = 10;
const _shortAxisTravel = 50.0;

/// The pre-run envelope check reads the moves the parser resolves through
/// the distance mode and the units (§spec:work-envelope-protection). The
/// parser and the checker are both the real components.
void main() {
  final checker = EnvelopeViolationChecker();

  /// Machine envelope X[-300, 0], Y[-200, 0], Z[-50, 0].
  final envelope = WorkEnvelope(
    bounds: BoundingBox(
      minBounds: vm.Vector3(-300, -200, -50),
      maxBounds: vm.Vector3(0, 0, 0),
    ),
  );

  /// Machine envelope whose X axis is [_shortAxisTravel] long.
  final shortX = WorkEnvelope(
    bounds: BoundingBox(
      minBounds: vm.Vector3(-_shortAxisTravel, -200, -50),
      maxBounds: vm.Vector3(0, 0, 0),
    ),
  );

  /// The lines of [program] that leave [envelope] when it starts with the
  /// tool at [origin], which is also the work origin unless [start] names
  /// another start position.
  List<int> violatingLines(
    String program,
    WorkEnvelope envelope,
    Point origin, {
    GCodeParser? parser,
    Point? start,
  }) {
    final path = (parser ?? GCodeParser()).parseString(program);
    final report = checker.check(
      path: path,
      envelope: envelope,
      wco: origin,
      startPosition: start ?? origin,
    );
    return report.violations.map((v) => v.lineNumber).toList();
  }

  group('an incremental square', () {
    // Every whole-millimetre origin from two sides inside the X max edge
    // to one side past it.
    for (var originX = -2 * _side; originX <= _side; originX++) {
      test('from an origin at X$originX is checked where it goes', () {
        final expected = [
          for (final MapEntry(key: line, value: dx) in _squareMoves.entries)
            if (originX + dx > 0) line,
        ];
        expect(
          violatingLines(_square, envelope, Point.xyz(originX, -100, -10)),
          expected,
        );
      });
    }

    test('from the max edge minus one side passes', () {
      expect(
        violatingLines(_square, envelope, Point.xyz(-_side, -_side, -10)),
        isEmpty,
      );
    });
  });

  group('incremental moves that each stay inside the travel', () {
    final program = [
      'G91',
      for (var i = 0; i < _stepCount; i++) 'G1 X$_step',
    ].join('\n');

    // Every whole-millimetre origin along the short axis.
    for (var originX = -_shortAxisTravel; originX <= 0; originX++) {
      test('from X$originX are refused from the move that crosses', () {
        final expected = [
          for (var k = 1; k <= _stepCount; k++)
            if (originX + k * _step > 0) k + 1,
        ];
        expect(
          violatingLines(program, shortX, Point.xyz(originX, -100, -10)),
          expected,
        );
      });
    }
  });

  test('a CAM-style modal run is refused at the modal line', () {
    const program = 'G1 X0 Y0 F500\nX60\nY60\n';
    // From X-50: X0 lands on the min edge, X60 leaves the max by 10.
    expect(violatingLines(program, shortX, Point.xyz(-50, -100, -10)), [2, 3]);
  });

  group('a G53 move', () {
    // The work origin sits 2 mm above the Z min, so a G53 word read as a
    // work coordinate lands on the other side of the envelope.
    final origin = Point.xyz(-100, -100, -48);

    test('inside the travel in machine coordinates passes', () {
      expect(violatingLines('G53 G0 Z-5\n', envelope, origin), isEmpty);
    });

    test('past the max in machine coordinates is refused', () {
      expect(violatingLines('G53 G0 Z5\n', envelope, origin), [1]);
    });

    test('leaves the other axes in work coordinates', () {
      expect(violatingLines('G53 G0 Z-5\nG0 X150\n', envelope, origin), [2]);
    });
  });

  test('an arc from a G53 position to a work one is checked at its end', () {
    // The arc starts at machine Y-150, which read as a work coordinate lies
    // past the Y min. Its end is machine X-110 Y-90, inside the travel.
    final origin = Point.xyz(-100, -100, -10);
    const start = 'G53 G0 X-20 Y-150 Z-10\n';
    expect(
      violatingLines('${start}G2 X-10 Y10 Z0 I0 J10 F500\n', envelope, origin),
      isEmpty,
    );
    // An end at machine X10 is past the max.
    expect(
      violatingLines('${start}G2 X110 Y10 Z0 I0 J10 F500\n', envelope, origin),
      [2],
    );
  });

  test('an axis a probe left unknown is not checked, and others are', () {
    const program = 'G38.2 Z-10 F100\nG91 G0 Z-500\nG0 X500\n';
    expect(violatingLines(program, envelope, Point.xyz(-100, -100, -10)), [3]);
  });

  test('G91 then G90 in one program', () {
    const program = 'G91\nG1 X-3\nG1 X-3\nG90\nG1 X-6\nG1 X-4\n';
    // From X-295: -298, -301 (past the min), then absolute -301, -299.
    expect(violatingLines(program, envelope, Point.xyz(-295, -100, -10)), [
      3,
      5,
    ]);
  });

  /// @spec §spec:pre-run-validation — an incremental move lands where the
  /// start puts it, whatever the work origin.
  group('from the start position', () {
    final workOrigin = Point.xyz(-150, -100, -25);

    test('a G91 square from a start near the max edge is refused', () {
      // Its first move leaves X at the start minus one side, and its third
      // returns to the start, so a start past the edge fails both.
      expect(
        violatingLines(
          _square,
          envelope,
          workOrigin,
          start: Point.xyz(_side, -100, -10),
        ),
        [6, 7],
      );
    });

    test('a G91 square from mid-travel passes', () {
      expect(
        violatingLines(
          _square,
          envelope,
          workOrigin,
          start: Point.xyz(-150, -100, -10),
        ),
        isEmpty,
      );
    });

    test('an arc from the start is checked by its extent from the start', () {
      // A half circle of radius 10 bulging toward +X from a start 5 mm
      // inside the X max edge.
      const program = 'G91\nG2 X0 Y-20 I0 J-10 F500\n';
      expect(
        violatingLines(
          program,
          envelope,
          workOrigin,
          start: Point.xyz(-5, -100, -10),
        ),
        [2],
      );
    });

    test('a G91 leg then a G90 leg places each by its own frame', () {
      const program = 'G91\nG1 X-20 F500\nG90\nG1 X200\n';
      // From a start at X-10 the leg ends at -30. X200 from the work
      // origin at -150 ends at 50, past the max.
      expect(
        violatingLines(
          program,
          envelope,
          workOrigin,
          start: Point.xyz(-10, -100, -10),
        ),
        [4],
      );
    });

    test('a start on the max edge, read past it by rounding, passes', () {
      // A controller reports a position on the edge with a rounding residue
      // past it, so a move back to the start is no move past the edge.
      const residue = 2.706168622523819e-16;
      expect(
        violatingLines(
          _square,
          envelope,
          workOrigin,
          start: Point.xyz(residue, -100, -10),
        ),
        isEmpty,
      );
    });

    test('without a start an axis no word has named is not checked', () {
      final path = GCodeParser().parseString('G91 G0 X500\n');
      final report = checker.check(
        path: path,
        envelope: envelope,
        wco: workOrigin,
      );
      expect(report.violations, isEmpty);
    });
  });

  test('G20 with G91 accumulates inches', () {
    const program = 'G20 G91\nG1 X1\nG1 X1\n';
    // From X-30: -4.6 mm, then +20.8 mm, past the max.
    expect(violatingLines(program, shortX, Point.xyz(-30, -100, -10)), [3]);
  });

  test('a program with no mode words starts in the modes it is given', () {
    const program = 'G1 X1\nG1 X1\n';
    final origin = Point.xyz(-30, -100, -10);
    expect(
      violatingLines(
        program,
        shortX,
        origin,
        parser: GCodeParser(
          startDistanceMode: .incremental,
          startUnits: .inches,
        ),
      ),
      [2],
    );
    expect(violatingLines(program, shortX, origin), isEmpty);
  });
}
