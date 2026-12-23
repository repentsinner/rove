import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:program-execution — an alarm and an e-stop halt a run as
/// they are reported, and a machine reported off halts it once no e-stop
/// has followed.
/// @spec §spec:layer-purity-enforcement — the wait comes in through a
/// port, so the watch creates no timer.
void main() {
  const window = Duration(milliseconds: 250);
  const ok = SafetyOk();
  const alarm = SafetyAlarm(code: 9);
  const eStop = SafetyEStop(recovery: EStopRecovery.reset);
  const off = SafetySleep();

  late bool runInProgress;
  late List<({MachineHalt halt, int? alarmCode})> halts;

  /// The waits the watch opened and has not closed, each with its delay.
  late List<({Duration delay, void Function() fire})> waits;
  late int waitsOpened;
  late MachineHaltWatch watch;

  setUp(() {
    runInProgress = true;
    halts = [];
    waits = [];
    waitsOpened = 0;
    watch = MachineHaltWatch(
      schedule: (delay, callback) {
        waitsOpened++;
        final wait = (delay: delay, fire: callback);
        waits.add(wait);
        return () => waits.remove(wait);
      },
      onHalt: (halt, {alarmCode}) =>
          halts.add((halt: halt, alarmCode: alarmCode)),
    );
  });

  /// Hands the watch [safety], with whether a run is in progress now.
  bool observe(SafetyState safety) =>
      watch.observe(safety, runInProgress: runInProgress);

  test('a machine in order is no halt, and its activity is to be judged', () {
    expect(observe(ok), isFalse);
    expect(observe(const SafetyDoor(substate: DoorSubstate.holding)), isFalse);

    expect(halts, isEmpty);
    expect(waits, isEmpty);
  });

  test('an alarm is a halt as it is reported, with its code', () {
    expect(observe(alarm), isTrue);

    expect(halts, [(halt: MachineHalt.alarm, alarmCode: 9)]);
  });

  test('an alarm with no code is a halt with none', () {
    observe(const SafetyAlarm());

    expect(halts, [(halt: MachineHalt.alarm, alarmCode: null)]);
  });

  test('an e-stop is a halt as it is reported', () {
    expect(observe(eStop), isTrue);

    expect(halts, [(halt: MachineHalt.eStop, alarmCode: null)]);
  });

  test('a halt is reported whether or not a run is in progress', () {
    runInProgress = false;

    expect(observe(alarm), isTrue);
    expect(observe(eStop), isTrue);

    expect(halts, hasLength(2));
  });

  group('the machine reported off', () {
    test('under a run is no halt yet, and its activity is not judged', () {
      expect(observe(off), isTrue);

      expect(halts, isEmpty);
      expect(waits.single.delay, window);
    });

    test('is a halt once the wait has passed', () {
      observe(off);

      waits.single.fire();

      expect(halts, [(halt: MachineHalt.machineOff, alarmCode: null)]);
    });

    test('waits as long as the watch was told to', () {
      const longer = Duration(seconds: 1);
      Duration? asked;
      MachineHaltWatch(
        schedule: (delay, callback) {
          asked = delay;
          return () {};
        },
        onHalt: (halt, {alarmCode}) {},
        settleWindow: longer,
      ).observe(off, runInProgress: true);

      expect(asked, longer);
    });

    test('opens one wait however often it is reported', () {
      observe(off);
      observe(off);
      observe(off);

      expect(waitsOpened, 1);
    });

    test('with no run in progress opens no wait, and its activity is to be '
        'judged', () {
      runInProgress = false;

      expect(observe(off), isFalse);

      expect(waits, isEmpty);
    });

    test('followed by an e-stop is the e-stop, and the wait is over', () {
      observe(off);
      observe(eStop);

      expect(halts, [(halt: MachineHalt.eStop, alarmCode: null)]);
      expect(waits, isEmpty);
    });

    test('followed by a machine in order is no halt, and the wait is '
        'over', () {
      observe(off);
      observe(ok);

      expect(halts, isEmpty);
      expect(waits, isEmpty);
    });

    test('again after its wait has passed opens another', () {
      observe(off);
      waits.single.fire();
      waits.clear();

      observe(off);

      expect(waitsOpened, 2);
    });

    test('again after the machine came back opens another', () {
      observe(off);
      observe(ok);
      observe(off);

      expect(waitsOpened, 2);
      expect(waits, hasLength(1));
    });

    // The run the wait was opened under is over, so the halt it would
    // report has no run to end.
    test('whose wait its reader ended reports no halt, and a later one '
        'waits afresh', () {
      observe(off);
      watch.endWait();
      expect(waits, isEmpty);

      observe(off);

      expect(waitsOpened, 2);
      expect(halts, isEmpty);
    });
  });

  test('ending a wait that is not open does nothing', () {
    watch.endWait();

    expect(waits, isEmpty);
    expect(waitsOpened, 0);
  });
}
