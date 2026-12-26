import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

const _interval = Duration(milliseconds: 8);
const _window = Duration(seconds: 2);
final _end = DateTime(2026);

/// Report times over one window ending at [_end]: one per interval, less
/// those that fall in one of [stalls] equal silences of [stall].
List<DateTime> _reports({int stalls = 0, Duration stall = Duration.zero}) {
  final start = _end.subtract(_window);
  final period = stalls == 0 ? _window : _window ~/ stalls;
  return [
    for (var t = _interval; t <= _window; t += _interval)
      if (stalls == 0 ||
          t.inMicroseconds % period.inMicroseconds >= stall.inMicroseconds)
        start.add(t),
  ];
}

LinkMeasures _measure(List<DateTime> reports, {int requests = 250}) =>
    LinkMeasures.over(
      reports: reports,
      requestsSent: requests,
      now: _end,
      window: _window,
    );

/// Measures at a steady [gap], [rate] and [answered], for level tests.
LinkMeasures _steady({double rate = 125, int gap = 8, double? answered = 1}) =>
    LinkMeasures(
      reportRate: rate,
      medianGap: _interval,
      p99Gap: Duration(milliseconds: gap),
      maxGap: Duration(milliseconds: gap),
      answeredFraction: answered,
    );

LinkQuality _next(LinkQuality previous, LinkMeasures measures, DateTime now) =>
    LinkQuality.next(
      previous: previous,
      measures: measures,
      targetRate: 125,
      now: now,
    );

void main() {
  /// @spec §spec:link-quality — rate, gap and answered fraction over a window
  group('LinkMeasures', () {
    test('an even link reads its rate, its interval and all answered', () {
      final measures = _measure(_reports());
      expect(measures.reportRate, 125);
      expect(measures.medianGap, _interval);
      expect(measures.p99Gap, _interval);
      expect(measures.maxGap, _interval);
      expect(measures.answeredFraction, 1);
    });

    test('a stall twice a second sets the 99th-percentile gap and leaves '
        'the median', () {
      final measures = _measure(
        _reports(stalls: 4, stall: const Duration(milliseconds: 100)),
      );
      expect(measures.medianGap, _interval);
      expect(measures.p99Gap!.inMilliseconds, inInclusiveRange(96, 112));
    });

    test('one stall shows in the maximum and not the 99th percentile', () {
      final measures = _measure(
        _reports(stalls: 1, stall: const Duration(milliseconds: 100))
          ..insert(0, _end.subtract(_window)),
      );
      expect(measures.p99Gap, _interval);
      expect(measures.maxGap.inMilliseconds, inInclusiveRange(96, 112));
    });

    test('a silence still running counts in the maximum gap', () {
      final cut = _end.subtract(const Duration(milliseconds: 400));
      final measures = _measure(
        _reports().where((t) => !t.isAfter(cut)).toList(),
      );
      expect(measures.maxGap, const Duration(milliseconds: 400));
      expect(measures.answeredFraction, 0.8);
    });

    test('a silent window has a rate of zero and no gaps', () {
      final measures = _measure(const []);
      expect(measures.reportRate, 0);
      expect(measures.medianGap, isNull);
      expect(measures.p99Gap, isNull);
      expect(measures.answeredFraction, 0);
    });

    test('with no request sent there is no answered fraction', () {
      expect(_measure(_reports(), requests: 0).answeredFraction, isNull);
    });

    test('more reports than requests is all answered', () {
      expect(_measure(_reports(), requests: 200).answeredFraction, 1);
    });
  });

  /// @spec §spec:link-quality — each measure maps to a level and the link
  /// takes the worst
  group('LinkQuality level', () {
    PerformanceLevel level(LinkMeasures measures) =>
        _next(const LinkQuality.starting(125), measures, _end).level;

    test('follows the 99th-percentile gap in intervals', () {
      expect(level(_steady(gap: 32)), PerformanceLevel.excellent);
      expect(level(_steady(gap: 33)), PerformanceLevel.good);
      expect(level(_steady(gap: 80)), PerformanceLevel.good);
      expect(level(_steady(gap: 81)), PerformanceLevel.poor);
    });

    test('follows the report rate', () {
      expect(level(_steady(rate: 119)), PerformanceLevel.excellent);
      expect(level(_steady(rate: 116)), PerformanceLevel.good);
      expect(level(_steady(rate: 112)), PerformanceLevel.poor);
    });

    test('follows the answered fraction', () {
      expect(level(_steady(answered: 0.95)), PerformanceLevel.excellent);
      expect(level(_steady(answered: 0.92)), PerformanceLevel.good);
      expect(level(_steady(answered: 0.89)), PerformanceLevel.poor);
      expect(level(_steady(answered: null)), PerformanceLevel.excellent);
    });

    test('names the stall that made the link poor, then the fraction', () {
      LinkFault? fault(LinkMeasures measures) =>
          _next(const LinkQuality.starting(125), measures, _end).fault;
      expect(
        fault(_steady(gap: 100, answered: 0.8)),
        const LinkStalls(Duration(milliseconds: 100)),
      );
      expect(fault(_steady(answered: 0.8)), const LinkUnanswered(0.8));
      expect(fault(_steady(gap: 40)), isNull);
      expect(fault(_steady(rate: 100)), isNull);
    });
  });

  /// @spec §spec:link-quality — fast to warn, slow to clear
  group('LinkQuality hold', () {
    DateTime at(double seconds) =>
        _end.add(Duration(milliseconds: (seconds * 1000).round()));
    final poor = _next(
      const LinkQuality.starting(125),
      _steady(gap: 100),
      at(0),
    );

    test('worsens at once', () {
      expect(poor.level, PerformanceLevel.poor);
    });

    test('improves only after ten seconds of a better level', () {
      var quality = _next(poor, _steady(), at(1));
      expect(quality.level, PerformanceLevel.poor);
      expect(quality.fault, const LinkStalls(Duration(milliseconds: 100)));
      expect(quality.measures?.p99Gap, _interval);
      quality = _next(quality, _steady(), at(10.9));
      expect(quality.level, PerformanceLevel.poor);
      quality = _next(quality, _steady(), at(11));
      expect(quality.level, PerformanceLevel.excellent);
      expect(quality.fault, isNull);
    });

    test('a stall during the wait starts it again', () {
      var quality = _next(poor, _steady(), at(1));
      quality = _next(quality, _steady(gap: 120), at(9));
      expect(quality.fault, const LinkStalls(Duration(milliseconds: 120)));
      quality = _next(quality, _steady(), at(10));
      quality = _next(quality, _steady(), at(19.9));
      expect(quality.level, PerformanceLevel.poor);
      expect(
        _next(quality, _steady(), at(20)).level,
        PerformanceLevel.excellent,
      );
    });

    test('each better level waits its own ten seconds', () {
      var quality = _next(poor, _steady(gap: 40), at(1));
      quality = _next(quality, _steady(), at(5));
      quality = _next(quality, _steady(), at(11));
      expect(quality.level, PerformanceLevel.good);
      expect(
        _next(quality, _steady(), at(15)).level,
        PerformanceLevel.excellent,
      );
    });
  });

  /// @spec §spec:performance-indicator — disclosure by level
  group('CalculatedPerformanceMetrics indicator', () {
    CalculatedPerformanceMetrics metrics({
      double fps = 60,
      LinkMeasures? link,
    }) => CalculatedPerformanceMetrics(
      rates: {const VisualizerSource(): fps},
      link: link == null
          ? null
          : _next(const LinkQuality.starting(125), link, _end),
    );

    test('healthy shows no text', () {
      expect(metrics(link: _steady()).formatIndicatorText(), '');
      expect(metrics().formatIndicatorText(), '');
    });

    test('nothing measured yet is healthy', () {
      final empty = CalculatedPerformanceMetrics.empty();
      expect(empty.overallPerformanceLevel, PerformanceLevel.excellent);
      expect(empty.formatIndicatorText(), '');
    });

    test('a degraded link shows its rate', () {
      expect(
        metrics(link: _steady(rate: 116)).formatIndicatorText(),
        'Link 116 Hz',
      );
    });

    test('a poor link shows its rate and what is wrong', () {
      expect(
        metrics(link: _steady(rate: 104, gap: 100)).formatIndicatorText(),
        'Link 104 Hz · stalls 100 ms',
      );
      expect(
        metrics(link: _steady(answered: 0.8)).formatIndicatorText(),
        'Link 125 Hz · \u200780% answered',
      );
    });

    test('a silent link is poor', () {
      final silent = metrics(link: _measure(const []));
      expect(silent.overallPerformanceLevel, PerformanceLevel.poor);
      expect(silent.formatIndicatorText(), contains('answered'));
    });

    test('a slow frame rate shows itself, and the link wins a tie', () {
      expect(
        metrics(fps: 40, link: _steady()).formatIndicatorText(),
        '\u200740 FPS',
      );
      expect(
        metrics(fps: 40, link: _steady(gap: 100)).formatIndicatorText(),
        startsWith('Link'),
      );
      expect(
        metrics(fps: 40, link: _steady(gap: 40)).formatIndicatorText(),
        '\u200740 FPS',
      );
    });

    test('the text keeps its length as a rate loses a digit', () {
      expect(
        metrics(link: _steady(rate: 99)).formatIndicatorText().length,
        metrics(link: _steady(rate: 104)).formatIndicatorText().length,
      );
    });

    test('hover shows every figure while healthy', () {
      final text = metrics(link: _steady()).formatDetails();
      for (final figure in [
        '\u200760 FPS',
        '125 Hz',
        'Median',
        '99th',
        'Longest',
        '100%',
      ]) {
        expect(text, contains(figure));
      }
    });

    test('hover shows no link figure without a link', () {
      expect(metrics().formatDetails(), isNot(contains('Hz')));
    });
  });
}
