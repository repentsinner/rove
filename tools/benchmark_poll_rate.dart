/// Benchmark: find the maximum status poll rate a grblHAL controller can sustain.
///
/// Sends 0x87 (complete report request) at decreasing intervals from 50ms
/// down to 1ms. At each interval, sends 200 requests and measures how many
/// responses arrive within the interval window. Reports the response rate
/// and average round-trip latency.
///
/// Usage:
///   dart run tools/benchmark_poll_rate.dart [ws://host:port]
///
/// Default: ws://192.168.5.1:81
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

const defaultUrl = 'ws://192.168.5.1:81';
const requestByte = 0x87; // grblHAL complete report request
const samplesPerInterval = 200;

// Test intervals in milliseconds, descending
const testIntervals = [50, 25, 16, 12, 10, 8, 6, 4, 3, 2, 1];

Future<void> main(List<String> args) async {
  final url = args.isNotEmpty ? args[0] : defaultUrl;

  stdout.writeln('Connecting to $url ...');
  final ws = await WebSocket.connect(url);
  stdout.writeln('Connected.\n');

  // Drain any startup messages
  final responses = <DateTime>[];
  late StreamSubscription<dynamic> sub;
  sub = ws.listen((data) {
    if (data is String && data.startsWith('<')) {
      responses.add(DateTime.now());
    }
  });

  // Wait for any auto-reports to settle
  await Future<void>.delayed(const Duration(seconds: 1));

  stdout.writeln(
    'Interval(ms)  Sent  Received  Loss%  Avg RTT(ms)  Max RTT(ms)',
  );
  stdout.writeln('-' * 70);

  for (final intervalMs in testIntervals) {
    responses.clear();
    final sendTimes = <DateTime>[];
    final interval = Duration(milliseconds: intervalMs);

    // Send samples at the target interval
    for (var i = 0; i < samplesPerInterval; i++) {
      sendTimes.add(DateTime.now());
      ws.add(Uint8List.fromList([requestByte]));
      await Future<void>.delayed(interval);
    }

    // Wait for stragglers — give 2x the interval or at least 50ms
    final drain = Duration(milliseconds: (intervalMs * 2).clamp(50, 500));
    await Future<void>.delayed(drain);

    final received = responses.length;
    final sent = samplesPerInterval;
    final lossPercent = ((sent - received) / sent * 100).toStringAsFixed(1);

    // Estimate RTT: pair each response with the nearest preceding send
    final rtts = <double>[];
    var sendIdx = 0;
    for (final responseTime in responses) {
      // Find the latest send that was before this response
      while (sendIdx < sendTimes.length - 1 &&
          sendTimes[sendIdx + 1].isBefore(responseTime)) {
        sendIdx++;
      }
      if (sendIdx < sendTimes.length) {
        final rtt =
            responseTime.difference(sendTimes[sendIdx]).inMicroseconds / 1000.0;
        if (rtt >= 0) rtts.add(rtt);
      }
    }

    final avgRtt = rtts.isEmpty
        ? '-'
        : (rtts.reduce((a, b) => a + b) / rtts.length).toStringAsFixed(1);
    final maxRtt = rtts.isEmpty
        ? '-'
        : rtts.reduce((a, b) => a > b ? a : b).toStringAsFixed(1);

    stdout.writeln(
      '${intervalMs.toString().padLeft(12)}  '
      '${sent.toString().padLeft(4)}  '
      '${received.toString().padLeft(8)}  '
      '${lossPercent.padLeft(5)}  '
      '${avgRtt.toString().padLeft(11)}  '
      '${maxRtt.toString().padLeft(11)}',
    );
  }

  stdout.writeln('\nDone.');
  await sub.cancel();
  await ws.close();
  exit(0);
}
