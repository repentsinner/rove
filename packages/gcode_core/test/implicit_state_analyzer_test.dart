import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('ImplicitStateAnalyzer', () {
    group('analyzeImplicitState', () {
      test('returns empty list when all fields are explicitly set', () {
        final lines = [
          'G21 (millimeters)',
          'G90 (absolute)',
          'G17 (XY plane)',
          'G94 (units per minute)',
          'G54 (WCS 1)',
          'T1 M6',
          'M3 S18000',
          'G0 X0 Y0 Z25 F3000',
        ];

        final warnings = analyzeImplicitState(lines);
        expect(warnings, isEmpty);
      });

      test('reports implicit distance mode as critical', () {
        final lines = ['G21', 'M3 S18000', 'G0 X0 Y0 Z25'];

        final warnings = analyzeImplicitState(lines);
        final distanceWarning = warnings.where(
          (w) => w.field == ModalField.distanceMode,
        );
        expect(distanceWarning, hasLength(1));
        expect(distanceWarning.first.risk, ImplicitStateRisk.critical);
      });

      test('reports implicit units as critical', () {
        final lines = ['G90', 'M3 S18000', 'G0 X0 Y0 Z25'];

        final warnings = analyzeImplicitState(lines);
        final unitWarning = warnings.where((w) => w.field == ModalField.units);
        expect(unitWarning, hasLength(1));
        expect(unitWarning.first.risk, ImplicitStateRisk.critical);
      });

      test('reports implicit tool number as critical', () {
        final lines = ['G21', 'G90', 'M3 S18000', 'G1 X10 F1000'];

        final warnings = analyzeImplicitState(lines);
        final toolWarning = warnings.where(
          (w) => w.field == ModalField.toolNumber,
        );
        expect(toolWarning, hasLength(1));
        expect(toolWarning.first.risk, ImplicitStateRisk.critical);
      });

      test('reports implicit plane select as moderate', () {
        final lines = ['G21', 'G90', 'T1 M6', 'M3 S18000', 'G1 X10 F1000'];

        final warnings = analyzeImplicitState(lines);
        final planeWarning = warnings.where(
          (w) => w.field == ModalField.planeSelect,
        );
        expect(planeWarning, hasLength(1));
        expect(planeWarning.first.risk, ImplicitStateRisk.moderate);
      });

      test('reports implicit feed rate mode as moderate', () {
        final lines = ['G21', 'G90', 'T1 M6', 'M3 S18000', 'G1 X10 F1000'];

        final warnings = analyzeImplicitState(lines);
        final frmWarning = warnings.where(
          (w) => w.field == ModalField.feedRateMode,
        );
        expect(frmWarning, hasLength(1));
        expect(frmWarning.first.risk, ImplicitStateRisk.moderate);
      });

      test('reports implicit WCS as moderate', () {
        final lines = ['G21', 'G90', 'T1 M6', 'M3 S18000', 'G1 X10 F1000'];

        final warnings = analyzeImplicitState(lines);
        final wcsWarning = warnings.where((w) => w.field == ModalField.wcs);
        expect(wcsWarning, hasLength(1));
        expect(wcsWarning.first.risk, ImplicitStateRisk.moderate);
      });

      test('reports implicit spindle mode as low', () {
        final lines = [
          'G21',
          'G90',
          'G17',
          'G94',
          'G54',
          'T1 M6',
          'G0 X0 Y0 Z25',
        ];

        final warnings = analyzeImplicitState(lines);
        final spindleWarning = warnings.where(
          (w) => w.field == ModalField.spindleMode,
        );
        expect(spindleWarning, hasLength(1));
        expect(spindleWarning.first.risk, ImplicitStateRisk.low);
      });

      test('reports implicit feed rate as low', () {
        final lines = [
          'G21',
          'G90',
          'G17',
          'G94',
          'G54',
          'T1 M6',
          'G0 X0 Y0 Z25',
        ];

        final warnings = analyzeImplicitState(lines);
        final feedWarning = warnings.where(
          (w) => w.field == ModalField.feedRate,
        );
        expect(feedWarning, hasLength(1));
        expect(feedWarning.first.risk, ImplicitStateRisk.low);
      });

      test('records first motion line index', () {
        final lines = ['; header comment', 'G21', 'G90', 'G0 X0 Y0'];

        final warnings = analyzeImplicitState(lines);
        // All warnings reference the first motion line
        for (final w in warnings) {
          expect(w.firstMotionLineIndex, 3);
        }
      });

      test('handles program with no motion commands', () {
        final lines = ['G21', 'G90', 'M3 S18000', 'M5'];

        final warnings = analyzeImplicitState(lines);
        // No motion command found — no implicit state risk
        expect(warnings, isEmpty);
      });

      test('stops analysis at first motion command', () {
        // G90 set after the first motion command should not count
        final lines = [
          'G21',
          'G0 X0 Y0',
          'G90', // too late — already moved
        ];

        final warnings = analyzeImplicitState(lines);
        final distanceWarning = warnings.where(
          (w) => w.field == ModalField.distanceMode,
        );
        expect(distanceWarning, hasLength(1));
      });

      test('handles empty program', () {
        final warnings = analyzeImplicitState([]);
        expect(warnings, isEmpty);
      });

      test('handles comment-only program', () {
        final lines = ['; just a comment', '(another comment)'];

        final warnings = analyzeImplicitState(lines);
        expect(warnings, isEmpty);
      });

      test('warning messages are descriptive', () {
        final lines = ['G0 X10 Y20'];

        final warnings = analyzeImplicitState(lines);
        final distanceWarning = warnings.firstWhere(
          (w) => w.field == ModalField.distanceMode,
        );
        expect(distanceWarning.message, contains('G90'));
        expect(distanceWarning.message, contains('line 1'));
      });

      test('explicit G91 before motion does not warn about distance mode', () {
        final lines = ['G91', 'G21', 'G0 X10'];

        final warnings = analyzeImplicitState(lines);
        final distanceWarning = warnings.where(
          (w) => w.field == ModalField.distanceMode,
        );
        expect(distanceWarning, isEmpty);
      });

      test('WCS G55 explicitly set does not warn', () {
        final lines = [
          'G21',
          'G90',
          'G55',
          'T1 M6',
          'M3 S18000',
          'G0 X0 Y0 Z25',
        ];

        final warnings = analyzeImplicitState(lines);
        final wcsWarning = warnings.where((w) => w.field == ModalField.wcs);
        expect(wcsWarning, isEmpty);
      });
    });
  });

  group('ImplicitStateRisk', () {
    test('ordering: critical > moderate > low', () {
      expect(
        ImplicitStateRisk.critical.index,
        lessThan(ImplicitStateRisk.moderate.index),
      );
      expect(
        ImplicitStateRisk.moderate.index,
        lessThan(ImplicitStateRisk.low.index),
      );
    });
  });

  group('WCS enum', () {
    test('parses G54-G59', () {
      expect(GCodeWCS.fromGCode('G54'), GCodeWCS.g54);
      expect(GCodeWCS.fromGCode('G55'), GCodeWCS.g55);
      expect(GCodeWCS.fromGCode('G56'), GCodeWCS.g56);
      expect(GCodeWCS.fromGCode('G57'), GCodeWCS.g57);
      expect(GCodeWCS.fromGCode('G58'), GCodeWCS.g58);
      expect(GCodeWCS.fromGCode('G59'), GCodeWCS.g59);
    });

    test('returns null for non-WCS codes', () {
      expect(GCodeWCS.fromGCode('G90'), isNull);
      expect(GCodeWCS.fromGCode('G0'), isNull);
    });
  });
}
