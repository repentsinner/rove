import 'package:flutter_test/flutter_test.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

/// §spec:task-action-button-roles — a task-action button's role resolves from the action's
/// identity, never from the card it sits in. [roleFor] pattern-matches the
/// domain action (its `applicationActionId` or machine-command type) onto a
/// §spec:action-button-semantic-roles [ButtonRole], so a task-card Start Job reads amber exactly like the
/// Run Job button and a task-card Connect reads accent-blue like the session
/// Connect button.
void main() {
  UserTaskAction appAction(ApplicationActionId id) => UserTaskAction(
    id: id.name,
    label: id.name,
    type: UserTaskActionType.applicationAction,
    applicationActionId: id,
  );

  UserTaskAction machineAction(MachineCommand command) => UserTaskAction(
    id: 'cmd',
    label: 'cmd',
    type: UserTaskActionType.machineCommand,
    command: command,
  );

  UserTaskAction navigateAction(String id) =>
      UserTaskAction(id: id, label: id, type: UserTaskActionType.navigate);

  group('applicationAction identities', () {
    test('Start Job is unattended motion (launches an autonomous cut)', () {
      expect(
        roleFor(appAction(ApplicationActionId.startJob)),
        ButtonRole.unattendedMotion,
      );
    });

    test('Resume tool change is unattended motion (releases the run)', () {
      expect(
        roleFor(appAction(ApplicationActionId.resumeToolChange)),
        ButtonRole.unattendedMotion,
      );
    });

    test('Connect is a primary action (no machine motion)', () {
      expect(
        roleFor(appAction(ApplicationActionId.connect)),
        ButtonRole.primaryAction,
      );
    });

    test('Clear G92 offset is a primary action (no machine motion)', () {
      expect(
        roleFor(appAction(ApplicationActionId.clearG92Offset)),
        ButtonRole.primaryAction,
      );
    });

    test('Home is a bounded reposition, as the Home Machine button is', () {
      expect(
        roleFor(appAction(ApplicationActionId.homeMachine)),
        ButtonRole.repositionMotion,
      );
    });
  });

  group('machineCommand identities', () {
    test('Home (\$H) is a bounded reposition (repositionMotion)', () {
      expect(
        roleFor(machineAction(const HomingCommand())),
        ButtonRole.repositionMotion,
      );
    });

    test('Unlock (\$X) is neutral, matching its only other UI usage', () {
      // $X appears nowhere else as a styled button; non-motion machine
      // commands fall back to neutral (§spec:task-action-button-roles).
      expect(roleFor(machineAction(const UnlockCommand())), ButtonRole.neutral);
    });

    test('Reset is neutral (no motion, no other styled UI usage)', () {
      expect(
        roleFor(machineAction(const SoftResetCommand())),
        ButtonRole.neutral,
      );
    });

    test('Resume hold (cycle start) releases motion — unattended', () {
      expect(
        roleFor(machineAction(const CycleStartCommand())),
        ButtonRole.unattendedMotion,
      );
    });
  });

  group('navigate and dismiss', () {
    test('Open Settings navigates — primary action', () {
      expect(
        roleFor(navigateAction('open_settings')),
        ButtonRole.primaryAction,
      );
    });

    test('Open Explorer navigates — primary action', () {
      expect(
        roleFor(navigateAction('open_files_and_jobs')),
        ButtonRole.primaryAction,
      );
    });

    test('Dismiss is neutral', () {
      expect(roleFor(dismissAction), ButtonRole.neutral);
    });
  });
}
