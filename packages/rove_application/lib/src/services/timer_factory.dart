import 'dart:async';

/// Abstraction over [Timer] creation for deterministic testing.
///
/// Production code uses [DefaultTimerFactory], which delegates to
/// `dart:async` [Timer]. Tests use [TestTimerFactory], which exposes
/// [elapse] for synchronous time control without `fakeAsync`.
///
/// Aligns with the clock injection pattern in [StatusReportWatchdog].
abstract class TimerFactory {
  /// Create a one-shot timer that calls [callback] after [duration].
  Timer create(Duration duration, void Function() callback);

  /// Create a periodic timer that calls [callback] every [duration].
  Timer createPeriodic(Duration duration, void Function(Timer) callback);
}

/// Production [TimerFactory] that delegates to `dart:async` [Timer].
class DefaultTimerFactory implements TimerFactory {
  const DefaultTimerFactory();

  @override
  Timer create(Duration duration, void Function() callback) =>
      Timer(duration, callback);

  @override
  Timer createPeriodic(Duration duration, void Function(Timer) callback) =>
      Timer.periodic(duration, callback);
}

/// Test [TimerFactory] that captures timers for deterministic control.
///
/// Usage:
/// ```dart
/// final timerFactory = TestTimerFactory();
/// final bloc = HomingBloc(timerFactory: timerFactory, ...);
/// bloc.add(HomingRequested());
/// timerFactory.elapse(Duration(seconds: 120)); // fires timeout
/// ```
class TestTimerFactory implements TimerFactory {
  final List<_TestTimer> _pendingTimers = [];

  @override
  Timer create(Duration duration, void Function() callback) {
    final timer = _TestTimer(duration, callback, periodic: false);
    _pendingTimers.add(timer);
    return timer;
  }

  @override
  Timer createPeriodic(Duration duration, void Function(Timer) callback) {
    final timer = _TestTimer.periodic(duration, callback);
    _pendingTimers.add(timer);
    return timer;
  }

  /// Advance time by [duration], firing all timers whose deadline has passed.
  ///
  /// Timers are fired in deadline order. Periodic timers re-arm after firing.
  void elapse(Duration duration) {
    _elapsed += duration;
    _firePending();
  }

  Duration _elapsed = Duration.zero;

  void _firePending() {
    // Repeatedly scan for the earliest ready timer until none remain.
    // Periodic timers re-arm after firing and may fire again in the
    // same elapse() call.
    for (;;) {
      _pendingTimers.removeWhere((t) => !t.isActive);
      _pendingTimers.sort((a, b) => a._deadline.compareTo(b._deadline));

      final idx = _pendingTimers.indexWhere(
        (t) => t.isActive && t._deadline <= _elapsed,
      );
      if (idx < 0) break;

      final timer = _pendingTimers[idx];
      timer._fire();
      if (!timer._isPeriodic) {
        _pendingTimers.removeAt(idx);
      } else {
        timer._deadline += timer._duration;
      }
    }
  }
}

class _TestTimer implements Timer {
  final Duration _duration;
  final void Function()? _callback;
  final void Function(Timer)? _periodicCallback;
  final bool _isPeriodic;
  Duration _deadline;
  bool _isActive = true;
  int _tick = 0;

  _TestTimer(this._duration, this._callback, {required bool periodic})
    : _isPeriodic = periodic,
      _periodicCallback = null,
      _deadline = _duration;

  _TestTimer.periodic(this._duration, this._periodicCallback)
    : _isPeriodic = true,
      _callback = null,
      _deadline = _duration;

  void _fire() {
    if (!_isActive) return;
    _tick++;
    if (_isPeriodic) {
      _periodicCallback?.call(this);
    } else {
      _callback?.call();
      _isActive = false;
    }
  }

  @override
  void cancel() {
    _isActive = false;
  }

  @override
  bool get isActive => _isActive;

  @override
  int get tick => _tick;
}
