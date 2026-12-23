import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// One value of every [SafetyState] subtype and its variants. The switch
/// in [_safetyKind] has no default, so a new subtype fails to compile
/// until it is enumerated here.
final List<SafetyState?> _safeties = [
  null,
  const SafetyOk(),
  const SafetyAlarm(),
  const SafetyAlarm(code: 9),
  for (final recovery in EStopRecovery.values) ...[
    SafetyEStop(recovery: recovery),
    SafetyEStop(recovery: recovery, inputAsserted: true),
  ],
  for (final substate in DoorSubstate.values) SafetyDoor(substate: substate),
  const SafetySleep(),
];

/// One value of every [ActivityState] subtype and its variants, checked
/// the same way by [_activityKind].
final List<ActivityState?> _activities = [
  null,
  const ActivityIdle(),
  for (final context in ExecutionContext.values)
    ActivityExecuting(context: context),
  for (final phase in HoldPhase.values) ActivityHolding(phase: phase),
  const ActivityJogging(),
  const ActivityHoming(),
  const ActivityChecking(),
  const ActivityToolChanging(),
  const ActivityWaiting(),
  for (final reason in WaitReason.values) ActivityWaiting(waitReason: reason),
];

const _homedFacts = <bool?>[null, false, true];
const _answers = <HomeAnswer?>[null, ...HomeAnswer.values];

enum _Kind { ok, alarm, eStop, door, sleep, unknown }

_Kind _safetyKind(SafetyState? safety) => switch (safety) {
  null => _Kind.unknown,
  SafetyOk() => _Kind.ok,
  SafetyAlarm() => _Kind.alarm,
  SafetyEStop() => _Kind.eStop,
  SafetyDoor() => _Kind.door,
  SafetySleep() => _Kind.sleep,
};

enum _Activity { idle, homing, other, unknown }

_Activity _activityKind(ActivityState? activity) => switch (activity) {
  null => _Activity.unknown,
  ActivityIdle() => _Activity.idle,
  ActivityHoming() => _Activity.homing,
  ActivityExecuting() ||
  ActivityHolding() ||
  ActivityJogging() ||
  ActivityChecking() ||
  ActivityToolChanging() ||
  ActivityWaiting() => _Activity.other,
};

/// Whether [phase] is an attempt in progress.
bool _inProgress(HomingPhase phase) => switch (phase) {
  HomingPhase.requested || HomingPhase.homing => true,
  HomingPhase.idle || HomingPhase.completed || HomingPhase.failed => false,
};

typedef _Row = ({
  HomingPhase current,
  SafetyState? safety,
  ActivityState? activity,
  bool? homed,
  HomeAnswer? answer,
  bool homedTrailsAnswer,
});

Iterable<_Row> _rows() sync* {
  for (final current in HomingPhase.values) {
    for (final safety in _safeties) {
      for (final activity in _activities) {
        for (final homed in _homedFacts) {
          for (final answer in _answers) {
            for (final homedTrailsAnswer in [false, true]) {
              yield (
                current: current,
                safety: safety,
                activity: activity,
                homed: homed,
                answer: answer,
                homedTrailsAnswer: homedTrailsAnswer,
              );
            }
          }
        }
      }
    }
  }
}

HomingPhase _next(_Row row, {bool linkOpen = true}) => HomingPolicy.next(
  current: row.current,
  linkOpen: linkOpen,
  safety: row.safety,
  activity: row.activity,
  homed: row.homed,
  answer: row.answer,
  homedTrailsAnswer: row.homedTrailsAnswer,
);

HomingPhase _step({
  required HomingPhase current,
  SafetyState? safety = const SafetyOk(),
  ActivityState? activity = const ActivityIdle(),
  bool? homed,
  HomeAnswer? answer,
  bool homedTrailsAnswer = true,
}) => HomingPolicy.next(
  current: current,
  linkOpen: true,
  safety: safety,
  activity: activity,
  homed: homed,
  answer: answer,
  homedTrailsAnswer: homedTrailsAnswer,
);

/// @spec §spec:homing, §spec:derived-state — the homing phase is a pure
/// function of the attempt's phase and the controller's reports, and one
/// predicate decides whether homing may be requested.
void main() {
  group('next, over every input', () {
    test('a closed link is idle', () {
      for (final row in _rows()) {
        expect(_next(row, linkOpen: false), HomingPhase.idle, reason: '$row');
      }
    });

    test('with no attempt in progress, only a reported cycle is tracked', () {
      for (final row in _rows().where((r) => !_inProgress(r.current))) {
        final cycle = _activityKind(row.activity) == _Activity.homing;
        expect(
          _next(row),
          cycle ? HomingPhase.homing : HomingPhase.idle,
          reason: '$row',
        );
      }
    });

    test('an attempt fails exactly when the controller refuses it, an '
        'e-stop or an alarm in the cycle stops it, or it reports the '
        'machine unhomed after it with no homed flag to come', () {
      for (final row in _rows().where((r) => _inProgress(r.current))) {
        final seen = row.current == HomingPhase.homing;
        final kind = _safetyKind(row.safety);
        final atRest =
            _activityKind(row.activity) == _Activity.idle && kind == _Kind.ok;
        final failed =
            row.answer == HomeAnswer.rejected ||
            kind == _Kind.eStop ||
            (seen && kind == _Kind.alarm) ||
            ((seen || row.answer == HomeAnswer.accepted) &&
                atRest &&
                row.homed == false &&
                !row.homedTrailsAnswer);
        expect(
          _next(row) == HomingPhase.failed,
          failed,
          reason: '$row -> ${_next(row)}',
        );
      }
    });

    test('an attempt completes only at rest after the cycle was seen or '
        'answered, with the machine not reported unhomed', () {
      for (final row in _rows().where(
        (r) => _next(r) == HomingPhase.completed,
      )) {
        expect(_inProgress(row.current), isTrue, reason: '$row');
        expect(_activityKind(row.activity), _Activity.idle, reason: '$row');
        expect(_safetyKind(row.safety), _Kind.ok, reason: '$row');
        expect(row.homed, isNot(isFalse), reason: '$row');
        expect(
          row.current == HomingPhase.homing ||
              row.answer == HomeAnswer.accepted,
          isTrue,
          reason: '$row',
        );
      }
    });

    test('an attempt that neither fails nor completes is homing once the '
        'cycle is reported, and otherwise stays where it was', () {
      for (final row in _rows().where((r) => _inProgress(r.current))) {
        final next = _next(row);
        if (next == HomingPhase.failed || next == HomingPhase.completed) {
          continue;
        }
        final cycle = _activityKind(row.activity) == _Activity.homing;
        expect(next, cycle ? HomingPhase.homing : row.current, reason: '$row');
      }
    });

    test('every at-rest homed report after a seen cycle completes it', () {
      for (final row in _rows().where(
        (r) =>
            r.current == HomingPhase.homing &&
            _activityKind(r.activity) == _Activity.idle &&
            _safetyKind(r.safety) == _Kind.ok &&
            r.homed != false &&
            r.answer != HomeAnswer.rejected,
      )) {
        expect(_next(row), HomingPhase.completed, reason: '$row');
      }
    });
  });

  group('next, named cases', () {
    test('a request is not complete on an idle machine homed before it', () {
      expect(
        _step(current: HomingPhase.requested, homed: true),
        HomingPhase.requested,
      );
    });

    test('a refused home fails the request', () {
      expect(
        _step(current: HomingPhase.requested, answer: HomeAnswer.rejected),
        HomingPhase.failed,
      );
    });

    test('an accepted home completes a cycle too short to be reported', () {
      expect(
        _step(
          current: HomingPhase.requested,
          homed: true,
          answer: HomeAnswer.accepted,
        ),
        HomingPhase.completed,
      );
    });

    test('a request stays requested in the alarm it was made from', () {
      expect(
        _step(
          current: HomingPhase.requested,
          safety: const SafetyAlarm(code: 11),
        ),
        HomingPhase.requested,
      );
    });

    test('where the homed flag trails the answer, an idle unhomed machine '
        'waits for it', () {
      expect(
        _step(current: HomingPhase.homing, homed: false),
        HomingPhase.homing,
      );
      expect(
        _step(
          current: HomingPhase.homing,
          homed: false,
          answer: HomeAnswer.accepted,
        ),
        HomingPhase.homing,
      );
    });

    test('where the homed flag does not trail the answer, an idle unhomed '
        'machine after the cycle has failed to home', () {
      expect(
        _step(
          current: HomingPhase.homing,
          homed: false,
          homedTrailsAnswer: false,
        ),
        HomingPhase.failed,
      );
    });

    // LinuxCNC's bridge answers after the snapshot that shows the outcome,
    // and a machine at its switches homes between two snapshots.
    test('where the homed flag does not trail the answer, an accepted home '
        'with the machine idle and homed completes with no cycle seen', () {
      expect(
        _step(
          current: HomingPhase.requested,
          homed: true,
          answer: HomeAnswer.accepted,
          homedTrailsAnswer: false,
        ),
        HomingPhase.completed,
      );
    });

    test('where the homed flag does not trail the answer, an accepted home '
        'with the machine idle and unhomed has failed to home', () {
      expect(
        _step(
          current: HomingPhase.requested,
          homed: false,
          answer: HomeAnswer.accepted,
          homedTrailsAnswer: false,
        ),
        HomingPhase.failed,
      );
    });

    test('a cycle that goes idle homed is complete', () {
      expect(
        _step(current: HomingPhase.homing, homed: true),
        HomingPhase.completed,
      );
    });

    test('an alarm during the cycle fails it', () {
      expect(
        _step(
          current: HomingPhase.homing,
          safety: const SafetyAlarm(code: 8),
          homed: false,
        ),
        HomingPhase.failed,
      );
    });
  });

  group('canHome', () {
    const withCanHome = {MachineCapability.canHome};

    test('every input combination', () {
      for (final systemPhase in SystemPhase.values) {
        for (final safety in _safeties) {
          for (final capabilities in [<MachineCapability>{}, withCanHome]) {
            for (final homing in HomingPhase.values) {
              for (final pendant in [false, true]) {
                final expected =
                    homing == HomingPhase.idle &&
                    !pendant &&
                    switch (systemPhase) {
                      SystemPhase.operational => capabilities.contains(
                        MachineCapability.canHome,
                      ),
                      // Homing is the recovery from the alarm that gates
                      // initialization.
                      SystemPhase.initializing =>
                        _safetyKind(safety) == _Kind.alarm,
                      SystemPhase.disconnected ||
                      SystemPhase.connecting => false,
                    };
                expect(
                  HomingPolicy.canHome(
                    systemPhase: systemPhase,
                    safety: safety,
                    capabilities: capabilities,
                    homing: homing,
                    pendantHoldsInput: pendant,
                  ),
                  expected,
                  reason: '$systemPhase $safety $capabilities $homing $pendant',
                );
              }
            }
          }
        }
      }
    });

    test('initializing in alarm allows homing', () {
      expect(
        HomingPolicy.canHome(
          systemPhase: SystemPhase.initializing,
          safety: const SafetyAlarm(code: 11),
          capabilities: const {},
          homing: HomingPhase.idle,
          pendantHoldsInput: false,
        ),
        isTrue,
      );
    });

    test('initializing in alarm with a pendant holding the input refuses '
        'homing', () {
      expect(
        HomingPolicy.canHome(
          systemPhase: SystemPhase.initializing,
          safety: const SafetyAlarm(code: 11),
          capabilities: const {},
          homing: HomingPhase.idle,
          pendantHoldsInput: true,
        ),
        isFalse,
      );
    });

    test('initializing without an alarm refuses homing', () {
      expect(
        HomingPolicy.canHome(
          systemPhase: SystemPhase.initializing,
          safety: const SafetyOk(),
          capabilities: const {},
          homing: HomingPhase.idle,
          pendantHoldsInput: false,
        ),
        isFalse,
      );
    });
  });
}
