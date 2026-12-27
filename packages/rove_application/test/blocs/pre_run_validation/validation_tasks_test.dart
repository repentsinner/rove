import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' hide ActiveCodes;
import 'package:rove_application/src/blocs/pre_run_validation/pre_run_validation_state.dart';
import 'package:rove_application/src/blocs/pre_run_validation/validation_tasks.dart';
import 'package:test/test.dart';

const _filename = 'part.nc';

final _file = GCodeFile.fromContent(filename: _filename, content: 'G0 X1');

ValidationError _finding(ValidationStage stage, {String text = 'finding'}) =>
    ValidationError(
      lineIndex: 0,
      commandText: 'line 1',
      errorCode: -1,
      severity: .blocking,
      stage: stage,
      description: text,
    );

const _distance = ImplicitStateWarning(
  field: .distanceMode,
  risk: .critical,
  firstMotionLineIndex: 5,
  message: 'Assumes G90 (absolute).',
);

const _feed = ImplicitStateWarning(
  field: .feedRate,
  risk: .critical,
  firstMotionLineIndex: 5,
  message: 'Assumes a feed rate.',
);

List<String> _ids(List<UserTask> tasks) => [for (final task in tasks) task.id];

void main() {
  group('envelopeFindings', () {
    test('names the line, the motion and the overrun of each axis', () {
      final findings = envelopeFindings([
        SegmentViolation(
          segmentIndex: 7,
          lineNumber: 12,
          violatedAxes: {.x, .z},
          overageAmounts: {.x: 1.5, .z: 2},
          overageDirections: {.x: .aboveMax, .z: .belowMin},
          actualCoordinates: {.x: 101.5, .z: -52},
          boundaryValues: {.x: 100, .z: -50},
        ),
      ]);

      expect(findings, [
        const ValidationError(
          lineIndex: 11,
          motionIndex: 7,
          commandText: 'line 12',
          errorCode: -1,
          severity: .blocking,
          stage: .envelope,
          description:
              'Exceeds work envelope: '
              'X above max: 101.500mm (limit: 100.000mm, over by 1.500mm); '
              'Z below min: -52.000mm (limit: -50.000mm, over by 2.000mm)',
        ),
      ]);
    });

    test('keeps the order of the violations', () {
      SegmentViolation at(int line) => SegmentViolation(
        segmentIndex: line,
        lineNumber: line,
        violatedAxes: {.y},
        overageAmounts: {.y: 1},
      );

      expect(
        [
          for (final finding in envelopeFindings([at(3), at(1)]))
            finding.lineIndex,
        ],
        [2, 0],
      );
    });

    // Each of the three facts is needed to name a bound.
    for (final (missing, directions, actuals, bounds)
        in <
          (
            String,
            Map<Axis, BoundDirection>,
            Map<Axis, double>,
            Map<Axis, double>,
          )
        >[
          ('direction', {}, {.y: 9}, {.y: 8}),
          ('coordinate', {.y: .aboveMax}, {}, {.y: 8}),
          ('boundary', {.y: .aboveMax}, {.y: 9}, {}),
        ]) {
      test('without a $missing gives the overrun alone', () {
        final [finding] = envelopeFindings([
          SegmentViolation(
            segmentIndex: 0,
            lineNumber: 1,
            violatedAxes: {.y},
            overageAmounts: {.y: 1},
            overageDirections: directions,
            actualCoordinates: actuals,
            boundaryValues: bounds,
          ),
        ]);

        expect(finding.description, 'Exceeds work envelope: Y: 1.000mm over');
      });
    }

    test('marks an overrun nobody measured', () {
      final findings = envelopeFindings([
        SegmentViolation(
          segmentIndex: 0,
          lineNumber: 1,
          violatedAxes: {.x, .y},
          overageAmounts: const {},
          overageDirections: {.x: .aboveMax},
          actualCoordinates: {.x: 9},
          boundaryValues: {.x: 8},
        ),
      ]);

      expect(
        findings.single.description,
        'Exceeds work envelope: '
        'X above max: 9.000mm (limit: 8.000mm, over by ?mm); Y: ?mm over',
      );
    });

    test('of no violation are none', () {
      expect(envelopeFindings(const []), isEmpty);
    });
  });

  group('findingTasks', () {
    test('of an empty report are none', () {
      expect(findingTasks(ValidationReport.empty), isEmpty);
    });

    for (final (stage, id) in <(ValidationStage, String)>[
      (.characters, UserTaskIds.validationRefusedCharacters),
      (.envelope, UserTaskIds.validationEnvelopeViolation),
      (.parser, UserTaskIds.validationParserError),
      (.interpreter, UserTaskIds.validationParserError),
    ]) {
      test('give a ${stage.name} finding its task', () {
        final tasks = findingTasks(
          ValidationReport(errors: [_finding(stage, text: 'the reason')]),
        );

        expect(_ids(tasks), [id]);
        expect(tasks.single.description, contains('the reason'));
      });
    }

    test('put the characters first, then the envelope, then the parser', () {
      final tasks = findingTasks(
        ValidationReport(
          errors: [
            _finding(.interpreter, text: 'from the interpreter'),
            _finding(.parser, text: 'from the parser'),
            _finding(.envelope, text: 'from the envelope'),
            _finding(.characters, text: 'from the characters'),
          ],
        ),
      );

      expect(_ids(tasks), [
        UserTaskIds.validationRefusedCharacters,
        UserTaskIds.validationEnvelopeViolation,
        UserTaskIds.validationParserError,
      ]);
      expect(tasks[0].description, isNot(contains('from the envelope')));
      expect(tasks[1].description, isNot(contains('from the parser')));
      expect(
        tasks[2].description,
        allOf(contains('from the interpreter'), contains('from the parser')),
      );
    });
  });

  group('implicitStateTasks', () {
    List<UserTask> tasksFor(
      List<ImplicitStateWarning> warnings, {
      ActiveCodes? modalState,
    }) => implicitStateTasks(
      warnings: warnings,
      modalState: modalState,
      filename: _filename,
      controllerName: 'Mill',
    );

    test('of a program that assumes nothing are none', () {
      expect(tasksFor(const []), isEmpty);
      expect(
        tasksFor(const [], modalState: ActiveCodes(gCodes: const ['G91'])),
        isEmpty,
      );
    });

    test('with the modal state unknown name every assumption', () {
      final [task] = tasksFor(const [_distance, _feed]);

      expect(task.id, UserTaskIds.validationImplicitState);
      expect(task.type, UserTaskType.info);
      expect(
        task.payload,
        ModalFieldsPayload(fields: const [.distanceMode, .feedRate]),
      );
      expect(task.description, contains(_filename));
    });

    test('drop an assumption the controller confirms', () {
      final [task] = tasksFor(const [
        _distance,
        _feed,
      ], modalState: ActiveCodes(gCodes: const ['G90']));

      expect(task.id, UserTaskIds.validationImplicitState);
      expect(task.type, UserTaskType.warning);
      expect(task.payload, ModalFieldsPayload(fields: const [.feedRate]));
      expect(task.description, contains(_filename));
    });

    test('move a conflict to a task of its own', () {
      final tasks = tasksFor(const [
        _distance,
        _feed,
      ], modalState: ActiveCodes(gCodes: const ['G91']));

      expect(_ids(tasks), [
        UserTaskIds.validationImplicitState,
        UserTaskIds.validationImplicitStateConflict,
      ]);
      expect(tasks[0].payload, ModalFieldsPayload(fields: const [.feedRate]));
      expect(
        tasks[1].payload,
        ModalFieldsPayload(fields: const [.distanceMode]),
      );
      expect(
        tasks[1].description,
        allOf(contains(_filename), contains('Mill')),
      );
    });
  });

  group('reportOf', () {
    final report = ValidationReport(errors: [_finding(.envelope)]);

    test('is the report a completed validation settled on', () {
      expect(
        reportOf(PreRunValidationCompleted(program: _file, report: report)),
        same(report),
      );
    });

    test('is what a running validation has found so far', () {
      expect(
        reportOf(
          PreRunValidationRunning(
            program: _file,
            activeStage: .parser,
            partialReport: report,
          ),
        ),
        same(report),
      );
    });

    test('is empty in every state with no verdict', () {
      for (final state in <PreRunValidationState>[
        const PreRunValidationIdle(),
        const PreRunValidationReading(),
        PreRunValidationUnreadable(_file),
      ]) {
        expect(reportOf(state), same(ValidationReport.empty));
      }
    });
  });

  group('conditionTasks', () {
    final finding = findingTasks(
      ValidationReport(errors: [_finding(.envelope)]),
    );
    final assumption = implicitStateTasks(
      warnings: const [_distance],
      modalState: null,
      filename: _filename,
      controllerName: null,
    );

    test('put what stops the check before what it found', () {
      expect(
        _ids(
          conditionTasks(
            state: PreRunValidationUnreadable(_file),
            serviceOutdated: true,
            findings: finding,
            implicitState: assumption,
          ),
        ),
        [
          UserTaskIds.validationProgramUnreadable,
          UserTaskIds.validationServiceOutdated,
          UserTaskIds.validationEnvelopeViolation,
          UserTaskIds.validationImplicitState,
        ],
      );
    });

    test('name the program that could not be read', () {
      final [task] = conditionTasks(
        state: PreRunValidationUnreadable(_file),
        serviceOutdated: false,
        findings: const [],
        implicitState: const [],
      );

      expect(task.description, contains(_filename));
    });

    test('of a readable program with no finding are none', () {
      expect(
        conditionTasks(
          state: const PreRunValidationIdle(),
          serviceOutdated: false,
          findings: const [],
          implicitState: const [],
        ),
        isEmpty,
      );
    });
  });
}
