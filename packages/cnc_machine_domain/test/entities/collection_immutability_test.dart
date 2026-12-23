import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('MachineProfile collection immutability', () {
    test('namedDestinations list is unmodifiable', () {
      final destinations = <NamedDestination>[];
      final profile = MachineProfile(
        id: '1',
        name: 'test',
        controllerAddress: 'ws://test',
        namedDestinations: destinations,
      );

      destinations.add(
        NamedDestination(
          id: 'dest1',
          label: 'Home',
          coordinates: Point.xyz(0, 0, 0),
        ),
      );
      expect(profile.namedDestinations, isEmpty);

      expect(
        () => profile.namedDestinations.add(
          NamedDestination(
            id: 'dest2',
            label: 'Other',
            coordinates: Point.xyz(1, 1, 1),
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('fixtureLabels map is unmodifiable', () {
      final labels = {0: 'Vise', 1: 'Clamp'};
      final profile = MachineProfile(
        id: '1',
        name: 'test',
        controllerAddress: 'ws://test',
        fixtureLabels: labels,
      );

      labels[2] = 'New';
      expect(profile.fixtureLabels, hasLength(2));

      expect(() => profile.fixtureLabels[2] = 'New', throwsUnsupportedError);
    });
  });

  group('UserTask collection immutability', () {
    test('additionalActions list is unmodifiable', () {
      final extras = [
        const UserTaskAction(id: 'act1', label: 'Do thing', type: .dismiss),
      ];
      final task = UserTask(
        id: 'task1',
        type: .error,
        source: .machineState,
        title: 'Test',
        description: 'Test task',
        defaultAction: dismissAction,
        additionalActions: extras,
      );

      extras.add(
        const UserTaskAction(id: 'act2', label: 'Other', type: .dismiss),
      );
      expect(task.additionalActions, hasLength(1));

      expect(
        () => task.additionalActions.add(
          const UserTaskAction(id: 'act3', label: 'Another', type: .dismiss),
        ),
        throwsUnsupportedError,
      );
    });
  });

  group('ValidationReport collection immutability', () {
    test('errors list is unmodifiable', () {
      final errors = [
        const ValidationError(
          lineIndex: 0,
          commandText: 'G0 X10',
          errorCode: 22,
          severity: .blocking,
          stage: .envelope,
        ),
      ];
      final report = ValidationReport(errors: errors);

      errors.add(
        const ValidationError(
          lineIndex: 1,
          commandText: 'G1 Y20',
          errorCode: 33,
          severity: .warning,
          stage: .parser,
        ),
      );
      expect(report.errors, hasLength(1));

      expect(
        () => report.errors.add(
          const ValidationError(
            lineIndex: 2,
            commandText: 'G2 X0 Y0',
            errorCode: 34,
            severity: .info,
            stage: .envelope,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}
