import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/src/services/controller_state_comparison.dart';
import 'package:rove_application/src/services/implicit_state_validation.dart';
import 'package:test/test.dart';

void main() {
  group('ImplicitStateValidation', () {
    group('buildImplicitStateUserTasks', () {
      test('creates warning UserTask for implicit assumptions', () {
        final warnings = [
          const ImplicitStateWarning(
            field: ModalField.distanceMode,
            risk: ImplicitStateRisk.critical,
            firstMotionLineIndex: 5,
            message:
                'Distance mode not explicitly set before first motion '
                'at line 6. Assumes G90 (absolute).',
          ),
          const ImplicitStateWarning(
            field: ModalField.units,
            risk: ImplicitStateRisk.critical,
            firstMotionLineIndex: 5,
            message:
                'Unit mode not explicitly set before first motion '
                'at line 6. Assumes G21 (millimeters).',
          ),
        ];

        final tasks = buildImplicitStateUserTasks(warnings: warnings);

        expect(tasks, hasLength(1));
        expect(tasks.first.id, UserTaskIds.validationImplicitState);
        expect(tasks.first.type, UserTaskType.info);
        expect(tasks.first.source, UserTaskSource.programValidation);
        expect(tasks.first.title, 'Two Implicit Assumptions');
        expect(tasks.first.description, contains('G90'));
        expect(tasks.first.description, contains('G21'));
        expect(
          tasks.first.payload,
          ModalFieldsPayload(fields: const [.distanceMode, .units]),
        );
      });

      test('returns empty list for no warnings', () {
        final tasks = buildImplicitStateUserTasks(warnings: []);
        expect(tasks, isEmpty);
      });

      test('includes risk level in description', () {
        final warnings = [
          const ImplicitStateWarning(
            field: ModalField.distanceMode,
            risk: ImplicitStateRisk.critical,
            firstMotionLineIndex: 0,
            message:
                'Distance mode not explicitly set before first motion '
                'at line 1. Assumes G90 (absolute).',
          ),
        ];

        final tasks = buildImplicitStateUserTasks(warnings: warnings);
        expect(tasks.first.description, contains('Critical'));
      });
    });

    group('buildControllerComparisonUserTasks', () {
      test('creates error UserTask for conflicts', () {
        final comparisons = [
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.distanceMode,
              risk: ImplicitStateRisk.critical,
              firstMotionLineIndex: 5,
              message: 'Distance mode implicit.',
            ),
            severity: ComparisonSeverity.conflict,
            controllerValue: 'G91',
          ),
        ];

        final tasks = buildControllerComparisonUserTasks(
          comparisons: comparisons,
        );

        expect(tasks, hasLength(1));
        expect(tasks.first.id, UserTaskIds.validationImplicitStateConflict);
        expect(tasks.first.type, UserTaskType.warning);
        expect(
          tasks.first.payload,
          ModalFieldsPayload(fields: const [.distanceMode]),
        );
      });

      test('returns empty list when all confirmed', () {
        final comparisons = [
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.distanceMode,
              risk: ImplicitStateRisk.critical,
              firstMotionLineIndex: 5,
              message: 'Distance mode implicit.',
            ),
            severity: ComparisonSeverity.confirmed,
            controllerValue: 'G90',
          ),
        ];

        final tasks = buildControllerComparisonUserTasks(
          comparisons: comparisons,
        );

        expect(tasks, isEmpty);
      });

      test('returns empty list when all unverified', () {
        final comparisons = [
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.feedRate,
              risk: ImplicitStateRisk.low,
              firstMotionLineIndex: 5,
              message: 'Feed rate implicit.',
            ),
            severity: ComparisonSeverity.unverified,
          ),
        ];

        final tasks = buildControllerComparisonUserTasks(
          comparisons: comparisons,
        );

        expect(tasks, isEmpty);
      });

      test('includes controller value in conflict description', () {
        final comparisons = [
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.units,
              risk: ImplicitStateRisk.critical,
              firstMotionLineIndex: 2,
              message: 'Units implicit.',
            ),
            severity: ComparisonSeverity.conflict,
            controllerValue: 'G20',
          ),
        ];

        final tasks = buildControllerComparisonUserTasks(
          comparisons: comparisons,
        );

        expect(tasks.first.description, contains('G20'));
      });

      test('multiple conflicts listed in single task', () {
        final comparisons = [
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.distanceMode,
              risk: ImplicitStateRisk.critical,
              firstMotionLineIndex: 5,
              message: 'Distance mode implicit.',
            ),
            severity: ComparisonSeverity.conflict,
            controllerValue: 'G91',
          ),
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.units,
              risk: ImplicitStateRisk.critical,
              firstMotionLineIndex: 5,
              message: 'Units implicit.',
            ),
            severity: ComparisonSeverity.conflict,
            controllerValue: 'G20',
          ),
          const ControllerStateComparison(
            warning: ImplicitStateWarning(
              field: ModalField.wcs,
              risk: ImplicitStateRisk.moderate,
              firstMotionLineIndex: 5,
              message: 'WCS implicit.',
            ),
            severity: ComparisonSeverity.confirmed,
            controllerValue: 'G54',
          ),
        ];

        final tasks = buildControllerComparisonUserTasks(
          comparisons: comparisons,
        );

        // Only one UserTask for all conflicts
        expect(tasks, hasLength(1));
        expect(tasks.first.description, contains('G91'));
        expect(tasks.first.description, contains('G20'));
      });
    });
  });
}
