import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ToolSection', () {
    test('value equality', () {
      const a = ToolSection(
        toolNumber: 1,
        startLine: 1,
        endLine: 10,
        pointsOfInterest: [],
        startTimeSeconds: 0.0,
        endTimeSeconds: 42.5,
      );
      const b = ToolSection(
        toolNumber: 1,
        startLine: 1,
        endLine: 10,
        pointsOfInterest: [],
        startTimeSeconds: 0.0,
        endTimeSeconds: 42.5,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('durationSeconds returns difference of end and start time', () {
      const section = ToolSection(
        toolNumber: 2,
        startLine: 5,
        endLine: 20,
        pointsOfInterest: [],
        startTimeSeconds: 10.0,
        endTimeSeconds: 35.0,
      );
      expect(section.durationSeconds, closeTo(25.0, 1e-6));
    });

    test('lineCount returns inclusive count', () {
      const section = ToolSection(
        toolNumber: 1,
        startLine: 3,
        endLine: 7,
        pointsOfInterest: [],
        startTimeSeconds: 0.0,
        endTimeSeconds: 1.0,
      );
      expect(section.lineCount, equals(5));
    });
  });

  group('segmentToolSections', () {
    test('single-tool program produces one section', () {
      final lines = ['G0 X0 Y0 Z5', 'G1 X10 F100', 'G1 Y10', 'M30'];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      expect(sections, hasLength(1));
      expect(sections[0].toolNumber, equals(0)); // default tool
      expect(sections[0].startLine, equals(1));
      expect(sections[0].endLine, equals(4));
      expect(sections[0].pointsOfInterest, isEmpty);
    });

    test('two M6 tool changes produce three sections', () {
      final lines = [
        'T1 M6', // line 1
        'G0 X0 Y0 Z5', // line 2
        'G1 X10 F100', // line 3
        'T2 M6', // line 4
        'G1 X20', // line 5
        'T3 M6', // line 6
        'G1 X30', // line 7
        'M30', // line 8
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      expect(sections, hasLength(3));

      expect(sections[0].toolNumber, equals(1));
      expect(sections[0].startLine, equals(1));
      expect(sections[0].endLine, equals(3));

      expect(sections[1].toolNumber, equals(2));
      expect(sections[1].startLine, equals(4));
      expect(sections[1].endLine, equals(5));

      expect(sections[2].toolNumber, equals(3));
      expect(sections[2].startLine, equals(6));
      expect(sections[2].endLine, equals(8));
    });

    test('POIs are distributed to the correct section', () {
      final lines = [
        'T1 M6', // line 1 — tool change POI, section 1
        'G0 X10 F100', // line 2
        'M0', // line 3 — pause POI, section 1
        'G1 X20', // line 4
        'T2 M6', // line 5 — tool change POI, section 2
        'G1 X30', // line 6
        'M30', // line 7
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      expect(sections, hasLength(2));

      // Section 1 gets the M6 at line 1 and M0 at line 3
      final s1Pois = sections[0].pointsOfInterest;
      expect(s1Pois, hasLength(2));
      expect(s1Pois[0].type, equals(PointOfInterestType.toolChange));
      expect(s1Pois[1].type, equals(PointOfInterestType.pause));

      // Section 2 gets the M6 at line 5
      final s2Pois = sections[1].pointsOfInterest;
      expect(s2Pois, hasLength(1));
      expect(s2Pois[0].type, equals(PointOfInterestType.toolChange));
    });

    test('empty program produces empty list', () {
      final path = _parsePath([]);
      final sections = segmentToolSections(path, totalLines: 0);
      expect(sections, isEmpty);
    });

    test('program with only comments produces empty list', () {
      final lines = ['; comment only', '(another comment)'];
      final path = _parsePath(lines);
      final sections = segmentToolSections(path, totalLines: lines.length);
      expect(sections, isEmpty);
    });

    test('tool number tracks T word preceding M6', () {
      final lines = [
        'G0 X0 Y0', // line 1
        'T5 M6', // line 2 — changes to tool 5
        'G1 X10 F100', // line 3
        'M30', // line 4
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      expect(sections, hasLength(2));
      expect(sections[0].toolNumber, equals(0)); // default before T5 M6
      expect(sections[1].toolNumber, equals(5));
    });

    test('M6 at first line uses tool from that line', () {
      final lines = [
        'T3 M6', // line 1
        'G1 X10 F100', // line 2
        'M30', // line 3
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      // M6 on line 1 starts the program — one section with T3
      expect(sections, hasLength(1));
      expect(sections[0].toolNumber, equals(3));
      expect(sections[0].startLine, equals(1));
    });

    test('consecutive M6 lines create one-line sections', () {
      final lines = [
        'T1 M6', // line 1
        'T2 M6', // line 2
        'G1 X10 F100', // line 3
        'M30', // line 4
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      expect(sections, hasLength(2));
      expect(sections[0].toolNumber, equals(1));
      expect(sections[0].startLine, equals(1));
      expect(sections[0].endLine, equals(1));
      expect(sections[1].toolNumber, equals(2));
      expect(sections[1].startLine, equals(2));
      expect(sections[1].endLine, equals(4));
    });

    test('T word without M6 does not create a section boundary', () {
      final lines = [
        'G0 X0 Y0', // line 1
        'T5', // line 2 — T word but no M6
        'G1 X10 F100', // line 3
        'M30', // line 4
      ];
      final path = _parsePath(lines);

      final sections = segmentToolSections(path, totalLines: lines.length);

      // No M6 means single section; T5 is just a tool select (no change)
      expect(sections, hasLength(1));
      expect(sections[0].toolNumber, equals(0));
    });
  });
}

/// Helper: parse lines into a [GCodePath] using [GCodeParser].
GCodePath _parsePath(List<String> lines) {
  final parser = GCodeParser();
  return parser.parseString(lines.join('\n'));
}
