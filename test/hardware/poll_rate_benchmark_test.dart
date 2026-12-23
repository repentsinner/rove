@Tags(['hardware'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'controller_test_fixture.dart';

/// Hardware regression test: verify the controller sustains 8ms (125Hz)
/// status polling with acceptable response loss.
///
/// The 8ms interval targets one status update per 120Hz display frame.
/// Loss under 30% is acceptable — missed responses are replaced by the
/// next request 8ms later. Loss above 30% indicates the controller or
/// network cannot sustain the configured rate.
void main() {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (record) =>
        print('${record.level.name}: ${record.loggerName}: ${record.message}'),
  );

  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  const pollIntervalMs = 8;
  const samples = 200;
  const maxAcceptableLossPercent = 30.0;

  test(
    '8ms status polling stays below $maxAcceptableLossPercent% loss',
    () async {
      final ws = await WebSocket.connect(controllerUrl);

      // Counts reports, not frames: a frame can carry several reports, or
      // part of one.
      final responses = <DateTime>[];
      final sub = ws.listen(
        wholeLines((line) {
          if (line.startsWith('<')) responses.add(DateTime.now());
        }),
      );

      // Let auto-reports settle
      await Future<void>.delayed(const Duration(seconds: 1));
      responses.clear();

      // Send 0x87 at the configured interval
      final sendTimes = <DateTime>[];
      for (var i = 0; i < samples; i++) {
        sendTimes.add(DateTime.now());
        ws.add(Uint8List.fromList([0x87]));
        await Future<void>.delayed(
          const Duration(milliseconds: pollIntervalMs),
        );
      }

      // Drain stragglers
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final received = responses.length;
      final lossPercent = (samples - received) / samples * 100;

      // Log for visibility
      print(
        'Poll rate benchmark: $received/$samples responses '
        '(${lossPercent.toStringAsFixed(1)}% loss) '
        'at ${pollIntervalMs}ms interval',
      );

      expect(
        lossPercent,
        lessThan(maxAcceptableLossPercent),
        reason:
            '8ms polling loss ${lossPercent.toStringAsFixed(1)}% '
            'exceeds $maxAcceptableLossPercent% threshold — '
            'controller cannot sustain configured poll rate',
      );

      await sub.cancel();
      await ws.close();
    },
  );
}
