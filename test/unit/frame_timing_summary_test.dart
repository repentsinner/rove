import 'package:flutter_test/flutter_test.dart';

import '../../tools/frame_timing_summary.dart';

Duration _ms(num millis) => Duration(microseconds: (millis * 1000).round());

/// One run's report data with every figure set to [value].
Map<String, dynamic> _run(double value) {
  final run = <String, dynamic>{};
  for (final figure in frameTimingFigures) {
    final (group, key) = figure;
    final figures =
        run.putIfAbsent(group, () => <String, dynamic>{})
            as Map<String, dynamic>;
    figures[key] = value;
  }

  return run;
}

void main() {
  /// @spec §spec:frame-budget-ratchet — timing tier: GPU percentiles per run, the median of several runs
  group('Frame timing summary', () {
    test('percentiles pick the same rank as Flutter frame timings', () {
      final sorted = [for (var i = 1; i <= 11; i++) i.toDouble()];

      expect(percentileOf(sorted, 0.9), 10);
      expect(percentileOf(sorted, 0.99), 11);
      expect(percentileOf(sorted, 0.5), 6);
    });

    test('GPU frame times summarize at the 90th and 99th percentiles', () {
      final times = [for (var i = 100; i >= 1; i--) _ms(i / 10)];

      final summary = gpuFrameTimingSummary(times);

      expect(summary['90th_percentile_gpu_frame_time_millis'], 9.0);
      expect(summary['99th_percentile_gpu_frame_time_millis'], 9.9);
      expect(summary['average_gpu_frame_time_millis'], closeTo(5.05, 1e-9));
      expect(summary['frame_count'], 100);
    });

    test('a run with no GPU-timed frames reports no GPU percentiles', () {
      final summary = gpuFrameTimingSummary(const []);

      expect(summary['frame_count'], 0);
      expect(
        summary.containsKey('90th_percentile_gpu_frame_time_millis'),
        false,
      );
    });

    test('frames the sampler missed are reported with the GPU times', () {
      expect(gpuFrameTimingSummary([_ms(1)])['unsampled_frame_count'], 0);
      expect(
        gpuFrameTimingSummary([
          _ms(1),
        ], unsampledFrames: 7)['unsampled_frame_count'],
        7,
      );
      expect(
        gpuFrameTimingSummary(
          const [],
          unsampledFrames: 3,
        )['unsampled_frame_count'],
        3,
      );
    });

    test('each run is described by its frame counts', () {
      final run = <String, dynamic>{
        flutterFrameTimingKey: {'frame_count': 2400},
        gpuFrameTimingKey: {'frame_count': 2390, 'unsampled_frame_count': 4},
      };

      expect(
        describeRun(run),
        '2400 Flutter frames, 2390 GPU-timed frames, 4 unsampled',
      );
    });

    test('the median of the runs is reported for every figure', () {
      final summary = medianOfRuns([_run(3), _run(1), _run(2)]);

      expect(summary.keys, frameTimingFigures.map(figureName));
      expect(summary.values, everyElement(2.0));
    });

    test('an even number of runs reports the mean of the middle two', () {
      final summary = medianOfRuns([_run(1), _run(4), _run(2), _run(3)]);

      expect(summary.values, everyElement(2.5));
    });

    test('a figure missing from any run is reported as missing', () {
      final partial = _run(1);
      (partial['gpu_frame_timing'] as Map<String, dynamic>).clear();

      final summary = medianOfRuns([_run(1), partial]);

      expect(
        summary['gpu_frame_timing.90th_percentile_gpu_frame_time_millis'],
        isNull,
      );
      expect(
        summary['frame_timing.90th_percentile_frame_build_time_millis'],
        1.0,
      );
    });
  });
}
