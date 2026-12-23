// ignore_for_file: prefer-match-file-name

import 'dart:convert';
import 'dart:io';

/// Summarizes frame timing runs as the median of several runs
/// (§spec:frame-budget-ratchet).
///
/// Each argument is the report data of one run of
/// `integration_test/frame_timing_test.dart`, as `flutter drive` writes it
/// to `build/integration_response_data.json`. Prints each figure the timing
/// tier compares and writes them as JSON to the `--out` path when given.
///
/// Usage: dart run tools/frame_timing_summary.dart [--out summary.json]
///   run1.json run2.json ...
void main(List<String> args) {
  final arguments = List.of(args);
  String? outPath;
  final outFlag = arguments.indexOf('--out');
  if (outFlag >= 0 && outFlag + 1 < arguments.length) {
    outPath = arguments[outFlag + 1];
    arguments.removeRange(outFlag, outFlag + 2);
  }
  if (arguments.isEmpty) {
    stderr.writeln(
      'Usage: dart run tools/frame_timing_summary.dart '
      '[--out summary.json] run1.json [run2.json ...]',
    );
    exitCode = 64;

    return;
  }

  final runs = [
    for (final path in arguments)
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>,
  ];
  final summary = medianOfRuns(runs);

  for (final (index, run) in runs.indexed) {
    stdout.writeln('Run ${index + 1}: ${describeRun(run)}');
  }
  stdout.writeln('Median of ${runs.length} run(s), milliseconds:');
  for (final MapEntry(:key, :value) in summary.entries) {
    stdout.writeln('  $key  ${value?.toStringAsFixed(3) ?? 'not reported'}');
  }
  if (outPath != null) {
    File(outPath).writeAsStringSync(
      const JsonEncoder.withIndent(
        '  ',
      ).convert({'runs': runs.length, 'figures': summary}),
    );
  }
}

/// Report data key of the Flutter frame timing summary.
const flutterFrameTimingKey = 'frame_timing';

/// Report data key of the GPU frame timing summary.
const gpuFrameTimingKey = 'gpu_frame_timing';

/// The figures the timing tier compares, as (report key, figure) pairs.
const frameTimingFigures = [
  (flutterFrameTimingKey, '90th_percentile_frame_build_time_millis'),
  (flutterFrameTimingKey, '99th_percentile_frame_build_time_millis'),
  (flutterFrameTimingKey, '90th_percentile_frame_rasterizer_time_millis'),
  (flutterFrameTimingKey, '99th_percentile_frame_rasterizer_time_millis'),
  (gpuFrameTimingKey, '90th_percentile_gpu_frame_time_millis'),
  (gpuFrameTimingKey, '99th_percentile_gpu_frame_time_millis'),
];

/// The name a summary reports [figure] under: `<report key>.<figure>`.
String figureName((String, String) figure) => '${figure.$1}.${figure.$2}';

/// The 100*[p]-th percentile of [sorted], ascending, by the rank rule
/// Flutter's frame timing summary uses, so GPU and Flutter percentiles
/// compare like for like.
///
/// Mirrors `_findPercentile` in `FrameTimingSummarizer`
/// (`packages/flutter_test/lib/src/frame_timing_summarizer.dart`, Flutter
/// 3.50.0): the element at index `((length - 1) * p).round()`, with no
/// interpolation. Check it when the pinned Flutter changes.
double percentileOf(List<double> sorted, double p) =>
    sorted[((sorted.length - 1) * p).round()];

const _microsecondsPerMillisecond = 1000.0;

/// One run's GPU frame times as report data. [unsampledFrames] counts the
/// frame ids missing between samples: frames that aged out of the
/// renderer's history before a read, or that it reported untimed. A run
/// with no GPU-timed frames, such as one on a software renderer, reports
/// only its counts.
Map<String, num> gpuFrameTimingSummary(
  List<Duration> times, {
  int unsampledFrames = 0,
}) {
  final millis = [
    for (final time in times) time.inMicroseconds / _microsecondsPerMillisecond,
  ]..sort();
  if (millis.isEmpty) {
    return {'frame_count': 0, 'unsampled_frame_count': unsampledFrames};
  }

  return {
    'average_gpu_frame_time_millis':
        millis.reduce((a, b) => a + b) / millis.length,
    '90th_percentile_gpu_frame_time_millis': percentileOf(millis, 0.90),
    '99th_percentile_gpu_frame_time_millis': percentileOf(millis, 0.99),
    'worst_gpu_frame_time_millis': millis.last,
    'frame_count': millis.length,
    'unsampled_frame_count': unsampledFrames,
  };
}

/// One line on what [run] measured, so a run that lost frames shows.
String describeRun(Map<String, dynamic> run) {
  final flutter = run[flutterFrameTimingKey] as Map<String, dynamic>?;
  final gpu = run[gpuFrameTimingKey] as Map<String, dynamic>?;

  return '${flutter?['frame_count'] ?? 0} Flutter frames, '
      '${gpu?['frame_count'] ?? 0} GPU-timed frames, '
      '${gpu?['unsampled_frame_count'] ?? 'unknown'} unsampled';
}

/// The median across [runs] of each of [frameTimingFigures], keyed by
/// [figureName]. A figure missing from any run is null, so a run that lost
/// a measurement cannot pass for a complete one.
Map<String, double?> medianOfRuns(List<Map<String, dynamic>> runs) => {
  for (final figure in frameTimingFigures)
    figureName(figure): _median([
      for (final run in runs)
        ((run[figure.$1] as Map<String, dynamic>?)?[figure.$2] as num?)
            ?.toDouble(),
    ]),
};

double? _median(List<double?> values) {
  if (values.isEmpty || values.contains(null)) return null;
  final sorted = values.cast<double>()..sort();
  final middle = sorted.length ~/ 2;

  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}
