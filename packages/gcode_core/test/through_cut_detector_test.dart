import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:through-cut-depth-correction — Through-cut detection identifies the Z plane where
  /// through cuts occur, clustering moves at or near AABB zMin.
  group('ThroughCutDetector', () {
    group('detectThroughCutPlane', () {
      test('returns null for empty path', () {
        final path = GCodePath(
          motionCommands: [],
          bounds: BoundingBox.empty(),
          totalOperations: 0,
        );

        final result = ThroughCutDetector.detect(path);

        expect(result, isNull);
      });

      test('returns null for path with no Z movement (2D path)', () {
        final commands = [
          _cmd(.linearMove, 10, 0, 0, line: 1),
          _cmd(.linearMove, 10, 10, 0, line: 2),
          _cmd(.linearMove, 0, 10, 0, line: 3),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNull);
      });

      test('detects single through-cut Z plane at AABB zMin', () {
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -12.7, line: 2), // plunge to through-cut
          _cmd(.linearMove, 100, 0, -12.7, line: 3), // cut at zMin
          _cmd(.linearMove, 100, 100, -12.7, line: 4), // cut at zMin
          _cmd(.rapidMove, 100, 100, 5, line: 5), // retract
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        expect(result!.zPlane, closeTo(-12.7, 0.001));
        expect(result.commandIndices, containsAll([1, 2, 3]));
        // Rapid move that doesn't reach zMin should not be included
        expect(result.commandIndices, isNot(contains(0)));
        expect(result.commandIndices, isNot(contains(4)));
      });

      test('clusters moves within default tolerance band', () {
        // G-code floating-point imprecision: some commands at -12.7,
        // others at -12.699 or -12.701
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -12.700, line: 2),
          _cmd(.linearMove, 50, 0, -12.699, line: 3),
          _cmd(.linearMove, 100, 0, -12.701, line: 4),
          _cmd(.rapidMove, 100, 0, 5, line: 5),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        // All three cutting moves should be in the through-cut cluster
        expect(result!.commandIndices.length, equals(3));
        expect(result.commandIndices, containsAll([1, 2, 3]));
      });

      test('uses custom tolerance band', () {
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -12.7, line: 2), // zMin
          _cmd(.linearMove, 50, 0, -12.5, line: 3), // 0.2mm above zMin
          _cmd(.linearMove, 100, 0, -12.0, line: 4), // 0.7mm above zMin
          _cmd(.rapidMove, 100, 0, 5, line: 5),
        ];
        final path = _pathFromCommands(commands);

        // Default tolerance (0.01mm) excludes -12.5 and -12.0
        final narrow = ThroughCutDetector.detect(path);
        expect(narrow, isNotNull);
        expect(narrow!.commandIndices, equals([1]));

        // Wide tolerance (0.3mm) includes -12.5 but not -12.0
        final wide = ThroughCutDetector.detect(path, tolerance: 0.3);
        expect(wide, isNotNull);
        expect(wide!.commandIndices, containsAll([1, 2]));
        expect(wide.commandIndices, isNot(contains(3)));
      });

      test('includes plunge moves that reach the through-cut band', () {
        // A plunge move ends at zMin — its endpoint is in the band
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -12.7, line: 2), // plunge to zMin
          _cmd(.linearMove, 100, 0, -12.7, line: 3), // cut at zMin
          _cmd(.rapidMove, 100, 0, 5, line: 4), // retract
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        // The plunge move (index 1) ends at zMin, so it is included
        expect(result!.commandIndices, contains(1));
        expect(result.commandIndices, contains(2));
      });

      test('handles arcs at through-cut depth', () {
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -10, line: 2),
          _cmd(.clockwiseArc, 10, 0, -10, line: 3, cx: 5, cy: 0),
          _cmd(.linearMove, 20, 0, -10, line: 4),
          _cmd(.rapidMove, 20, 0, 5, line: 5),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        expect(result!.commandIndices, containsAll([1, 2, 3]));
      });

      test('distinguishes through-cuts from shallow pockets', () {
        // Shallow pocket at -5mm, through-cut at -12.7mm
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          // Shallow pocket
          _cmd(.linearMove, 0, 0, -5, line: 2),
          _cmd(.linearMove, 20, 0, -5, line: 3),
          _cmd(.linearMove, 20, 20, -5, line: 4),
          _cmd(.rapidMove, 20, 20, 5, line: 5),
          // Through-cut
          _cmd(.linearMove, 50, 0, -12.7, line: 6),
          _cmd(.linearMove, 100, 0, -12.7, line: 7),
          _cmd(.rapidMove, 100, 0, 5, line: 8),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        expect(result!.zPlane, closeTo(-12.7, 0.001));
        // Shallow pocket commands should NOT be included
        expect(result.commandIndices, isNot(contains(1)));
        expect(result.commandIndices, isNot(contains(2)));
        expect(result.commandIndices, isNot(contains(3)));
        // Through-cut commands should be included
        expect(result.commandIndices, containsAll([5, 6]));
      });

      test('returns null when zMin equals zMax (flat path)', () {
        final commands = [
          _cmd(.linearMove, 0, 0, 0, line: 1),
          _cmd(.linearMove, 10, 0, 0, line: 2),
          _cmd(.linearMove, 10, 10, 0, line: 3),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNull);
      });

      test('handles negative-only Z range', () {
        // All cuts below zero — common for CNC where Z0 = stock top
        final commands = [
          _cmd(.rapidMove, 0, 0, 0, line: 1),
          _cmd(.linearMove, 0, 0, -3, line: 2), // shallow pass
          _cmd(.linearMove, 50, 0, -3, line: 3),
          _cmd(.rapidMove, 50, 0, 0, line: 4),
          _cmd(.linearMove, 0, 0, -6, line: 5), // through-cut
          _cmd(.linearMove, 50, 0, -6, line: 6),
          _cmd(.rapidMove, 50, 0, 0, line: 7),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        expect(result!.zPlane, equals(-6));
        expect(result.commandIndices, containsAll([4, 5]));
      });

      test('provides command count for operator display', () {
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -10, line: 2),
          _cmd(.linearMove, 50, 0, -10, line: 3),
          _cmd(.linearMove, 100, 0, -10, line: 4),
          _cmd(.rapidMove, 100, 0, 5, line: 5),
        ];
        final path = _pathFromCommands(commands);

        final result = ThroughCutDetector.detect(path);

        expect(result, isNotNull);
        expect(result!.commandCount, equals(3));
      });
    });

    group('isCommandInThroughCutBand', () {
      test('returns true for command index in result', () {
        final commands = [
          _cmd(.rapidMove, 0, 0, 5, line: 1),
          _cmd(.linearMove, 0, 0, -10, line: 2),
          _cmd(.linearMove, 50, 0, -10, line: 3),
          _cmd(.rapidMove, 50, 0, 5, line: 4),
        ];
        final path = _pathFromCommands(commands);
        final result = ThroughCutDetector.detect(path)!;

        expect(result.containsCommand(1), isTrue);
        expect(result.containsCommand(2), isTrue);
        expect(result.containsCommand(0), isFalse);
        expect(result.containsCommand(3), isFalse);
      });
    });
  });
}

/// Helper to create a GCodeParserCommand.
GCodeParserCommand _cmd(
  GCodeParserCommandType type,
  double x,
  double y,
  double z, {
  required int line,
  double? cx,
  double? cy,
  double feedRate = 1000,
}) {
  return GCodeParserCommand(
    type: type,
    position: vm.Vector3(x, y, z),
    center: cx != null ? vm.Vector3(cx, cy ?? 0, z) : null,
    feedRate: feedRate,
    lineNumber: line,
  );
}

/// Helper to build a GCodePath from commands with correct bounds.
GCodePath _pathFromCommands(List<GCodeParserCommand> commands) {
  if (commands.isEmpty) {
    return GCodePath(
      motionCommands: commands,
      bounds: BoundingBox.empty(),
      totalOperations: 0,
    );
  }

  var bounds = BoundingBox.fromPoint(commands.first.position);
  for (final cmd in commands.skip(1)) {
    bounds = bounds.includePoint(cmd.position);
  }

  return GCodePath(
    motionCommands: commands,
    bounds: bounds,
    totalOperations: commands.length,
  );
}
