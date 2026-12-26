import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'link_quality.dart';
import 'performance_source.dart';

/// Calculated performance metrics from the performance monitoring system
///
/// Contains actual rates calculated from events, along with performance analysis.
@immutable
class CalculatedPerformanceMetrics extends Equatable {
  final Map<PerformanceSource, double> rates;

  /// The quality of the machine link, or null while no link is open.
  final LinkQuality? link;

  CalculatedPerformanceMetrics({
    required Map<PerformanceSource, double> rates,
    this.link,
  }) : rates = Map.unmodifiable(rates);

  /// Create empty metrics
  CalculatedPerformanceMetrics.empty()
    : rates = Map.unmodifiable(const {}),
      link = null;

  /// Create metrics
  factory CalculatedPerformanceMetrics.create(
    Map<PerformanceSource, double> rates, {
    LinkQuality? link,
  }) {
    return CalculatedPerformanceMetrics(rates: rates, link: link);
  }

  /// Get rate for a specific source, or 0.0 if not available
  double getRate(PerformanceSource source) => rates[source] ?? 0.0;

  /// Get all active sources (sources with rate > 0) in explicit display order
  List<PerformanceSource> get activeSources {
    // Define explicit priority order: visualizer first, communication second
    const orderedSources = [VisualizerSource(), CommunicationSource()];

    return orderedSources
        .where(
          (source) => rates.containsKey(source) && (rates[source] ?? 0) > 0,
        )
        .toList();
  }

  /// Check if we have data for a specific source
  bool hasDataFor(PerformanceSource source) => rates.containsKey(source);

  /// The level of the frame rate. No frame rate is nothing to judge.
  PerformanceLevel get _frameLevel => switch (rates[_visualizer] ?? 0) {
    final fps when fps > 0 => _visualizer.getPerformanceLevel(fps),
    _ => PerformanceLevel.excellent,
  };

  PerformanceLevel get _linkLevel => link?.level ?? PerformanceLevel.excellent;

  /// The worst of the frame-rate level and the link level
  /// (§spec:performance-indicator).
  PerformanceLevel get overallPerformanceLevel => _linkLevel.worse(_frameLevel);

  /// The text beside the indicator: nothing while healthy, the one measure
  /// that set the level when degraded, and what is wrong with it when poor
  /// (§spec:performance-indicator).
  ///
  /// When the link and the frame rate are equally bad, the link shows,
  /// because control outranks display smoothness.
  String formatIndicatorText() {
    final link = this.link;
    if (overallPerformanceLevel == PerformanceLevel.excellent) return '';
    if (link == null || _frameLevel.index > link.level.index) {
      return _formatRate(getRate(_visualizer), _visualizer);
    }

    final rate = 'Link ${_formatRate(link.reportRate, _communication)}';
    return switch (link.fault) {
      LinkStalls(:final length) => '$rate · stalls ${_formatGap(length)}',
      LinkUnanswered(:final fraction) =>
        '$rate · ${_formatShare(fraction)} answered',
      null => rate,
    };
  }

  /// Every figure, one to a line, for the indicator's hover. A link figure
  /// not yet measured shows as a dash, so no line comes or goes.
  String formatDetails() {
    final link = this.link;
    final measures = link?.measures;
    String gap(Duration? value) => value == null ? '–' : _formatGap(value);
    final answered = measures?.answeredFraction;

    return [
      'Frame rate: ${_formatRate(getRate(_visualizer), _visualizer)}',
      if (link != null) ...[
        'Status reports: ${_formatRate(link.reportRate, _communication)}',
        'Median gap: ${gap(measures?.medianGap)}',
        '99th percentile gap: ${gap(measures?.p99Gap)}',
        'Longest gap: ${gap(measures?.maxGap)}',
        'Requests answered: '
            '${answered == null ? '–' : _formatShare(answered)}',
      ],
    ].join('\n');
  }

  static const _visualizer = VisualizerSource();
  static const _communication = CommunicationSource();

  /// Digits every figure reserves, so crossing 100 moves nothing
  /// (§spec:live-value-layout-stability).
  static const _figureWidth = 3;

  /// A space as wide as a digit in tabular figures.
  static const _figureSpace = '\u2007';

  static String _figure(num value) =>
      value.round().toString().padLeft(_figureWidth, _figureSpace);

  static String _formatRate(double rate, PerformanceSource source) =>
      '${_figure(rate)} ${source.units}';

  static String _formatGap(Duration gap) =>
      '${_figure(gap.inMicroseconds / Duration.microsecondsPerMillisecond)} ms';

  static String _formatShare(double share) =>
      '${_figure((share * 100).floor())}%';

  /// Get status description for all sources
  String get statusDescription {
    if (activeSources.isEmpty) return 'No active performance sources';

    final descriptions = activeSources.map((source) {
      final rate = getRate(source);
      final level = source.getPerformanceLevel(rate);

      return '${source.name}: ${level.name}';
    });

    return descriptions.join(', ');
  }

  @override
  List<Object?> get props => [rates, link];

  @override
  String toString() => 'CalculatedPerformanceMetrics(rates: $rates)';
}
