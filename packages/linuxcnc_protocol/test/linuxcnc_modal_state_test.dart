import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:test/test.dart';

/// @spec §spec:wire-protocol — the bridge transcribes `stat.gcodes`,
/// `stat.mcodes` and `stat.settings` verbatim; the view names them. Slot 0
/// of the code tuples is the sequence number, a G slot holds its code
/// times ten, and -1 marks an empty group.
void main() {
  group('stat.activeGCodes', () {
    test('names each group code, skipping the sequence number', () {
      final stat = LinuxCncStat(
        gcodes: const [
          3068, 10, -1, 170, 400, 200, 910, 940, 591, 430, 990, 640, -1, //
          970, 911, 80, 922,
        ],
      );

      expect(stat.activeGCodes, [
        'G1',
        'G17',
        'G40',
        'G20',
        'G91',
        'G94',
        'G59.1',
        'G43',
        'G99',
        'G64',
        'G97',
        'G91.1',
        'G8',
        'G92.2',
      ]);
    });

    test('names G0 from a zero', () {
      expect(LinuxCncStat(gcodes: const [1, 0]).activeGCodes, ['G0']);
    });

    test('is unknown when the snapshot carries no codes', () {
      // An empty list is the proto3 default: a bridge without the field.
      expect(LinuxCncStat().activeGCodes, isNull);
    });
  });

  group('stat.activeMCodes', () {
    test('names the written slots, skipping the sequence number', () {
      final stat = LinuxCncStat(
        mcodes: const [3068, -1, 3, -1, 7, 8, 48, -1, 53, 0],
      );

      // Slot 9 is never written by the interpreter, so its 0 is no M0.
      expect(stat.activeMCodes, ['M3', 'M7', 'M8', 'M48', 'M53']);
    });

    test('is empty when the snapshot carries no codes', () {
      expect(LinuxCncStat().activeMCodes, isEmpty);
    });
  });

  group('stat.interpreterFeedRate and interpreterSpindleSpeed', () {
    test('read the feed and speed settings', () {
      final stat = LinuxCncStat(settings: const [3068, 800, 18000, 0.05, 0]);

      expect(stat.interpreterFeedRate, 800);
      expect(stat.interpreterSpindleSpeed, 18000);
    });

    test('are unknown when the snapshot carries no settings', () {
      expect(LinuxCncStat().interpreterFeedRate, isNull);
      expect(LinuxCncStat().interpreterSpindleSpeed, isNull);
    });
  });
}
