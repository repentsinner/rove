import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'performance_metrics.dart' show PerformanceLevel;

/// How evenly status reports arrived over a window (§spec:link-quality).
@immutable
class LinkMeasures extends Equatable {
  const LinkMeasures({
    required this.reportRate,
    required this.medianGap,
    required this.p99Gap,
    required this.maxGap,
    required this.answeredFraction,
  });

  /// Measures the window of length [window] that ends at [now], from the
  /// times of its [reports], oldest first, and the number of status
  /// requests sent in it.
  factory LinkMeasures.over({
    required List<DateTime> reports,
    required int requestsSent,
    required DateTime now,
    required Duration window,
  }) {
    final gaps = [
      for (var i = 1; i < reports.length; i++)
        reports[i].difference(reports[i - 1]),
    ]..sort();
    final silence = reports.isEmpty ? window : now.difference(reports.last);

    return LinkMeasures(
      reportRate:
          reports.length *
          Duration.microsecondsPerSecond /
          window.inMicroseconds,
      medianGap: _percentile(gaps, 0.5),
      p99Gap: _percentile(gaps, 0.99),
      maxGap: gaps.isEmpty || silence > gaps.last ? silence : gaps.last,
      answeredFraction: requestsSent == 0
          ? null
          : (reports.length / requestsSent).clamp(0.0, 1.0),
    );
  }

  /// Reports received per second.
  final double reportRate;

  /// The interval between consecutive reports. Null with fewer than two.
  final Duration? medianGap;
  final Duration? p99Gap;

  /// The longest interval, counting the silence since the last report.
  final Duration maxGap;

  /// Reports received divided by status requests sent, or null when none
  /// was sent. A request without a report of its own was dropped or
  /// answered together with its neighbors; which one is not known.
  final double? answeredFraction;

  /// The nearest-rank [fraction] percentile of [sorted].
  static Duration? _percentile(List<Duration> sorted, double fraction) =>
      sorted.isEmpty ? null : sorted[(sorted.length * fraction).ceil() - 1];

  @override
  List<Object?> get props => [
    reportRate,
    medianGap,
    p99Gap,
    maxGap,
    answeredFraction,
  ];
}

/// What is wrong with a poor link, beyond its rate
/// (§spec:performance-indicator).
@immutable
sealed class LinkFault extends Equatable {
  const LinkFault();
}

/// Reports stop arriving for [length] at a time.
final class LinkStalls extends LinkFault {
  const LinkStalls(this.length);

  final Duration length;

  @override
  List<Object> get props => [length];
}

/// Only [fraction] of status requests drew a report of their own.
final class LinkUnanswered extends LinkFault {
  const LinkUnanswered(this.fraction);

  final double fraction;

  @override
  List<Object> get props => [fraction];
}

/// The level of the machine link (§spec:link-quality).
///
/// A function of the latest measures and of the level before them: the
/// level worsens at once and improves only after a better level has held
/// for [improvementHold].
@immutable
class LinkQuality extends Equatable {
  const LinkQuality._({
    required this.reportRate,
    required this.measures,
    required this.level,
    this.fault,
    DateTime? healthySince,
    DateTime? notPoorSince,
  }) : _healthySince = healthySince,
       _notPoorSince = notPoorSince;

  /// A link too new to measure. It reads as healthy at its target rate.
  const LinkQuality.starting(double targetRate)
    : reportRate = targetRate,
      measures = null,
      level = PerformanceLevel.excellent,
      fault = null,
      _healthySince = null,
      _notPoorSince = null;

  /// The quality at [now], given the [previous] one and new [measures] of
  /// a link that aims for [targetRate] reports per second.
  factory LinkQuality.next({
    required LinkQuality previous,
    required LinkMeasures measures,
    required double targetRate,
    required DateTime now,
  }) {
    final interval = Duration(
      microseconds: (Duration.microsecondsPerSecond / targetRate).round(),
    );
    final gapLevel = _gapLevel(measures.p99Gap, interval);
    final answered = measures.answeredFraction;
    final answeredLevel = answered == null
        ? PerformanceLevel.excellent
        : PerformanceLevel.ofShare(answered);
    final measured = PerformanceLevel.ofShare(
      measures.reportRate / targetRate,
    ).worse(gapLevel).worse(answeredLevel);

    final healthySince = measured == PerformanceLevel.excellent
        ? previous._healthySince ?? now
        : null;
    final notPoorSince = measured == PerformanceLevel.poor
        ? null
        : previous._notPoorSince ?? now;
    bool held(DateTime? since) =>
        since != null && now.difference(since) >= improvementHold;

    // Worsens at once, and improves to the best level held long enough.
    final level = switch (previous.level) {
      final before when measured.index >= before.index => measured,
      _ when held(healthySince) => PerformanceLevel.excellent,
      _ when held(notPoorSince) => PerformanceLevel.good,
      final before => before,
    };

    return LinkQuality._(
      reportRate: measures.reportRate,
      measures: measures,
      level: level,
      fault: switch (measures.p99Gap) {
        _ when level != PerformanceLevel.poor => null,
        _ when measured != PerformanceLevel.poor => previous.fault,
        final gap? when gapLevel == PerformanceLevel.poor => LinkStalls(gap),
        _ when answeredLevel == PerformanceLevel.poor => LinkUnanswered(
          answered!,
        ),
        _ => null,
      },
      healthySince: healthySince,
      notPoorSince: notPoorSince,
    );
  }

  /// How long a better level holds before the link takes it.
  static const improvementHold = Duration(seconds: 10);

  /// The longest 99th-percentile gap of a healthy and of a degraded link,
  /// in status intervals.
  static const _healthyGapIntervals = 4;
  static const _degradedGapIntervals = 10;

  /// Reports received per second.
  final double reportRate;

  /// The latest measures, or null while the link is too new to measure.
  final LinkMeasures? measures;

  final PerformanceLevel level;

  /// What made the link poor, as last measured while it was. Null when the
  /// link is not poor, or when its rate alone made it so.
  final LinkFault? fault;

  /// Since when every reading has been healthy, and since when none has
  /// been poor. Null when the latest reading was not.
  final DateTime? _healthySince;
  final DateTime? _notPoorSince;

  /// Too few reports to have a gap says nothing about gaps. The rate and
  /// the answered fraction judge such a link.
  static PerformanceLevel _gapLevel(Duration? gap, Duration interval) =>
      switch (gap) {
        null => PerformanceLevel.excellent,
        _ when gap <= interval * _healthyGapIntervals =>
          PerformanceLevel.excellent,
        _ when gap <= interval * _degradedGapIntervals => PerformanceLevel.good,
        _ => PerformanceLevel.poor,
      };

  @override
  List<Object?> get props => [
    reportRate,
    measures,
    level,
    fault,
    _healthySince,
    _notPoorSince,
  ];
}
