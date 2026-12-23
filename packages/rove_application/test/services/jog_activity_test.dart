import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:test/test.dart';

/// @spec §spec:jogging — a jog is active from the decision to send it until
/// the record shows the machine at rest after it
void main() {
  test('a send that throws releases its claim', () async {
    final activity = JogActivity(FakeLinkMotionRecord());

    await expectLater(
      activity.whileSending<bool>(() async => throw StateError('link down')),
      throwsStateError,
    );

    expect(activity.active, isFalse);
  });

  test('a claim makes a jog active until its send completes, and the record '
      'keeps it active after', () async {
    final record = FakeLinkMotionRecord();
    final activity = JogActivity(record);
    var activeDuringSend = false;

    await activity.whileSending(() async {
      activeDuringSend = activity.active;
      record.jogInMotion = true;
      return true;
    });

    expect(activeDuringSend, isTrue);
    expect(activity.active, isTrue);
    record.jogInMotion = false;
    expect(activity.active, isFalse);
  });
}
