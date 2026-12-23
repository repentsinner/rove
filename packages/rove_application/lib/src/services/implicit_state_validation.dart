import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';

import 'controller_state_comparison.dart';

/// Risk level display names.
const _riskLabels = {
  ImplicitStateRisk.critical: 'Critical',
  ImplicitStateRisk.moderate: 'Moderate',
  ImplicitStateRisk.low: 'Low',
};

/// Spell out 0–9, digits for 10+.
String _spellCount(int n) => switch (n) {
  0 => 'Zero',
  1 => 'One',
  2 => 'Two',
  3 => 'Three',
  4 => 'Four',
  5 => 'Five',
  6 => 'Six',
  7 => 'Seven',
  8 => 'Eight',
  9 => 'Nine',
  _ => '$n',
};

/// Build UserTasks for implicit state warnings (no controller available).
///
/// Returns a single warning-level UserTask summarizing all implicit
/// assumptions, or an empty list if there are none.
List<UserTask> buildImplicitStateUserTasks({
  required List<ImplicitStateWarning> warnings,
  String? filename,
  bool hasControllerState = false,
}) {
  if (warnings.isEmpty) return const [];

  final programLabel = filename ?? 'The program';
  // Offline: informational context. Online (unverified only): actionable.
  final type = hasControllerState ? UserTaskType.warning : UserTaskType.info;

  final lines = StringBuffer();
  for (final w in warnings) {
    final risk = _riskLabels[w.risk] ?? w.risk.name;
    lines.writeln('$risk: ${w.message}');
  }

  return [
    UserTask(
      id: UserTaskIds.validationImplicitState,
      type: type,
      source: UserTaskSource.programValidation,
      title:
          '${_spellCount(warnings.length)} Implicit '
          '${warnings.length == 1 ? 'Assumption' : 'Assumptions'}',
      description:
          '$programLabel does not explicitly set the following '
          'modal state before first motion. Verify the machine matches '
          'these assumptions before running.\n${lines.toString().trimRight()}',
      payload: ModalFieldsPayload(fields: [for (final w in warnings) w.field]),
      defaultAction: dismissAction,
    ),
  ];
}

/// Build UserTasks for controller state conflicts.
///
/// Returns a single error-level UserTask listing all conflicts,
/// or an empty list if there are no conflicts.
List<UserTask> buildControllerComparisonUserTasks({
  required List<ControllerStateComparison> comparisons,
  String? filename,
  String? controllerName,
}) {
  final conflicts = comparisons
      .where((c) => c.severity == ComparisonSeverity.conflict)
      .toList();

  if (conflicts.isEmpty) return const [];

  final programLabel = filename ?? 'the program';
  final machineLabel = controllerName ?? 'The controller';

  final lines = StringBuffer();
  for (final c in conflicts) {
    final risk = _riskLabels[c.warning.risk] ?? c.warning.risk.name;
    lines.writeln(
      '$risk: ${c.warning.message} '
      '$machineLabel reports ${c.controllerValue}.',
    );
  }

  return [
    UserTask(
      id: UserTaskIds.validationImplicitStateConflict,
      type: UserTaskType.warning,
      source: UserTaskSource.programValidation,
      title:
          '${_spellCount(conflicts.length)} State '
          '${conflicts.length == 1 ? 'Conflict' : 'Conflicts'}',
      description:
          '$machineLabel\'s active state conflicts with what $programLabel '
          'assumes. These mismatches may cause incorrect behavior.\n'
          '${lines.toString().trimRight()}',
      payload: ModalFieldsPayload(
        fields: [for (final c in conflicts) c.warning.field],
      ),
      defaultAction: dismissAction,
    ),
  ];
}
