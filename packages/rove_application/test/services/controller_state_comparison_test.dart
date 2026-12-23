import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/src/services/controller_state_comparison.dart';
import 'package:test/test.dart';

void main() {
  group('compareControllerState', () {
    test('downgrades warning when controller matches assumption', () {
      // Program assumes G90 (default) — controller confirms G90.
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.distanceMode,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 5,
          message:
              'Distance mode not explicitly set before first motion '
              'at line 6. Assumes G90 (absolute).',
        ),
      ];
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'G54']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.confirmed);
      expect(results.first.warning.field, ModalField.distanceMode);
    });

    test('escalates warning when controller conflicts with assumption', () {
      // Program assumes G90 (default) — controller reports G91.
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.distanceMode,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 5,
          message:
              'Distance mode not explicitly set before first motion '
              'at line 6. Assumes G90 (absolute).',
        ),
      ];
      final activeCodes = ActiveCodes(gCodes: ['G91', 'G21', 'G54']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'G91');
    });

    test('escalates unit mode conflict', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.units,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 2,
          message: 'Unit mode not explicitly set.',
        ),
      ];
      // Controller in inches, program assumes millimeters
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G20']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'G20');
    });

    test('confirms unit mode match', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.units,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 2,
          message: 'Unit mode not explicitly set.',
        ),
      ];
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.confirmed);
    });

    test('handles plane select comparison', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.planeSelect,
          risk: ImplicitStateRisk.moderate,
          firstMotionLineIndex: 3,
          message: 'Plane selection not explicitly set.',
        ),
      ];
      // G18 = XZ plane, default is G17 = XY plane
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'G18']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'G18');
    });

    test('handles feed rate mode comparison', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.feedRateMode,
          risk: ImplicitStateRisk.moderate,
          firstMotionLineIndex: 3,
          message: 'Feed rate mode not explicitly set.',
        ),
      ];
      // G93 = inverse time, default is G94
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'G93']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'G93');
    });

    test('handles WCS comparison', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.wcs,
          risk: ImplicitStateRisk.moderate,
          firstMotionLineIndex: 3,
          message: 'WCS not explicitly set.',
        ),
      ];
      // G55 active, default assumption is G54
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'G55']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'G55');
    });

    test('handles spindle mode comparison via M codes', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.spindleMode,
          risk: ImplicitStateRisk.low,
          firstMotionLineIndex: 3,
          message: 'Spindle not explicitly set.',
        ),
      ];
      // M5 = spindle off (matches default)
      final activeCodes = ActiveCodes(gCodes: ['G90'], mCodes: ['M5', 'M9']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.confirmed);
    });

    test('escalates spindle conflict when M3 active', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.spindleMode,
          risk: ImplicitStateRisk.low,
          firstMotionLineIndex: 3,
          message: 'Spindle not explicitly set.',
        ),
      ];
      final activeCodes = ActiveCodes(gCodes: ['G90'], mCodes: ['M3', 'M9']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'M3');
    });

    test('returns unverified when field not in active codes', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.toolNumber,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 3,
          message: 'Tool not explicitly set.',
        ),
      ];
      // Tool number not reported in $G codes
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.unverified);
    });

    test('handles multiple warnings', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.distanceMode,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 5,
          message: 'Distance mode implicit.',
        ),
        const ImplicitStateWarning(
          field: ModalField.units,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 5,
          message: 'Units implicit.',
        ),
        const ImplicitStateWarning(
          field: ModalField.wcs,
          risk: ImplicitStateRisk.moderate,
          firstMotionLineIndex: 5,
          message: 'WCS implicit.',
        ),
      ];
      // G90 matches, G20 conflicts with G21 assumption, G54 matches
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G20', 'G54']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(3));
      expect(results[0].severity, ComparisonSeverity.confirmed); // G90
      expect(results[1].severity, ComparisonSeverity.conflict); // G20
      expect(results[2].severity, ComparisonSeverity.confirmed); // G54
    });

    test('returns empty list for empty warnings', () {
      final results = compareControllerState(
        warnings: [],
        activeCodes: ActiveCodes(gCodes: ['G90']),
      );
      expect(results, isEmpty);
    });

    test('handles tool number from T word in active codes', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.toolNumber,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 3,
          message: 'Tool not explicitly set.',
        ),
      ];
      // $G reports T1 — tool 1 active, default is T0
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'T1']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      // T1 != T0 (default) — conflict
      expect(results.first.severity, ComparisonSeverity.conflict);
      expect(results.first.controllerValue, 'T1');
    });

    test('confirms tool T0 matches default assumption', () {
      final warnings = [
        const ImplicitStateWarning(
          field: ModalField.toolNumber,
          risk: ImplicitStateRisk.critical,
          firstMotionLineIndex: 3,
          message: 'Tool not explicitly set.',
        ),
      ];
      final activeCodes = ActiveCodes(gCodes: ['G90', 'G21', 'T0']);

      final results = compareControllerState(
        warnings: warnings,
        activeCodes: activeCodes,
      );

      expect(results, hasLength(1));
      expect(results.first.severity, ComparisonSeverity.confirmed);
    });
  });

  group('ComparisonSeverity', () {
    test('ordering: conflict > unverified > confirmed', () {
      expect(
        ComparisonSeverity.conflict.index,
        lessThan(ComparisonSeverity.unverified.index),
      );
      expect(
        ComparisonSeverity.unverified.index,
        lessThan(ComparisonSeverity.confirmed.index),
      );
    });
  });
}
