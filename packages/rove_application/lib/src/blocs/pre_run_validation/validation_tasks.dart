import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, ImplicitStateWarning;

import '../../services/controller_state_comparison.dart';
import '../../services/implicit_state_validation.dart';
import 'pre_run_validation_state.dart';

/// What pre-run validation tells the operator, as functions of what it
/// found (§spec:pre-run-validation). `PreRunValidationCubit` holds the
/// facts they read, keeps the lists that are worth keeping, and publishes
/// the tasks.

/// Findings of the envelope check carry no controller error code.
const int _noErrorCode = -1;

/// The blocking findings for the [violations] of an envelope check, in
/// their order.
///
/// A finding's line places its annotation in the program, and its motion
/// index tints the toolpath.
List<ValidationError> envelopeFindings(List<SegmentViolation> violations) => [
  for (final violation in violations)
    ValidationError(
      lineIndex: violation.lineNumber - 1,
      motionIndex: violation.segmentIndex,
      commandText: 'line ${violation.lineNumber}',
      errorCode: _noErrorCode,
      severity: .blocking,
      stage: .envelope,
      description: _describeViolation(violation),
    ),
];

String _describeViolation(SegmentViolation violation) {
  final overruns = [
    for (final axis in violation.violatedAxes)
      _describeOverrun(violation, axis),
  ];
  return 'Exceeds work envelope: ${overruns.join('; ')}';
}

/// Names the bound [axis] passes, where the machine would be and by how
/// much, or the overrun alone when the violation does not carry the bound.
String _describeOverrun(SegmentViolation violation, Axis axis) {
  final name = axis.name.toUpperCase();
  final overage = _millimeters(violation.overageAmounts[axis]);
  final direction = violation.overageDirections[axis];
  final actual = violation.actualCoordinates[axis];
  final boundary = violation.boundaryValues[axis];
  if (direction == null || actual == null || boundary == null) {
    return '$name: $overage over';
  }
  final side = switch (direction) {
    .aboveMax => 'above max',
    .belowMin => 'below min',
  };
  return '$name $side: ${_millimeters(actual)} '
      '(limit: ${_millimeters(boundary)}, over by $overage)';
}

String _millimeters(double? value) => '${value?.toStringAsFixed(3) ?? '?'}mm';

/// The report whose findings hold in [state]: the settled one, or what a
/// running validation has found so far.
ValidationReport reportOf(PreRunValidationState state) => switch (state) {
  PreRunValidationCompleted(:final report) => report,
  PreRunValidationRunning(:final partialReport) => partialReport,
  PreRunValidationIdle() ||
  PreRunValidationReading() ||
  PreRunValidationUnreadable() => ValidationReport.empty,
};

/// The tasks for the findings in [report].
///
/// The controller's parser and its interpreter share one task: grblHAL's
/// check mode and LinuxCNC's RS274 interpreter both validate the program
/// against the controller's own semantics
/// (§spec:controller-interpreter-validation).
List<UserTask> findingTasks(ValidationReport report) {
  List<ValidationError> of(Set<ValidationStage> stages) => [
    for (final error in report.errors)
      if (stages.contains(error.stage)) error,
  ];

  final characters = of(const {.characters});
  final envelope = of(const {.envelope});
  final controller = of(const {.parser, .interpreter});
  return [
    if (characters.isNotEmpty)
      UserTaskFactory.validationRefusedCharacters(findings: characters),
    if (envelope.isNotEmpty)
      UserTaskFactory.validationEnvelopeViolation(violations: envelope),
    if (controller.isNotEmpty)
      UserTaskFactory.validationParserError(errors: controller),
  ];
}

/// The tasks for the modal state the program assumes, as [warnings] name
/// it.
///
/// [modalState] is null while the controller's is unknown, and then every
/// assumption shows. Otherwise an assumption the controller confirms needs
/// no action and is dropped, one it contradicts goes to a task of its own,
/// and one it cannot report, such as the feed rate, stays a warning, so no
/// field shows twice.
List<UserTask> implicitStateTasks({
  required List<ImplicitStateWarning> warnings,
  required ActiveCodes? modalState,
  required String? filename,
  required String? controllerName,
}) {
  if (modalState == null) {
    return buildImplicitStateUserTasks(warnings: warnings, filename: filename);
  }
  final comparisons = compareControllerState(
    warnings: warnings,
    activeCodes: modalState,
  );
  return [
    ...buildImplicitStateUserTasks(
      warnings: [
        for (final comparison in comparisons)
          if (comparison.severity == .unverified) comparison.warning,
      ],
      filename: filename,
      hasControllerState: true,
    ),
    ...buildControllerComparisonUserTasks(
      comparisons: comparisons,
      filename: filename,
      controllerName: controllerName,
    ),
  ];
}

/// Every task that holds in [state], what keeps the program from being
/// checked first: a program that could not be read, a controller service
/// too old to check it ([serviceOutdated]), then the [findings] and the
/// [implicitState] assumptions.
List<UserTask> conditionTasks({
  required PreRunValidationState state,
  required bool serviceOutdated,
  required List<UserTask> findings,
  required List<UserTask> implicitState,
}) => [
  if (state case PreRunValidationUnreadable(:final file))
    UserTaskFactory.validationProgramUnreadable(filename: file.filename),
  if (serviceOutdated) UserTaskFactory.validationServiceOutdated(),
  ...findings,
  ...implicitState,
];
