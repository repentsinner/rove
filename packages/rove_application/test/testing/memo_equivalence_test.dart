import 'dart:async';

import 'package:rove_application/testing.dart';
import 'package:test/test.dart';

/// The inputs of a toy derivation: a program that may be unselected, a
/// feed scale, and a controller identity that a disconnect clears.
typedef _Inputs = ({int? program, int scale, int? controller});

const _initial = (program: 1, scale: 1, controller: 1);

const _valueCount = 5;

final _inputs = <MemoInput<_Inputs, Object?>>[
  MemoInput<_Inputs, int?>(
    'program',
    draw: (r) => r.nextInt(_valueCount),
    write: (s, v) => (program: v, scale: s.scale, controller: s.controller),
    absent: (value: null),
  ),
  MemoInput<_Inputs, int>(
    'scale',
    draw: (r) => 1 + r.nextInt(_valueCount),
    write: (s, v) => (program: s.program, scale: v, controller: s.controller),
  ),
];

final _link = MemoLink<_Inputs>(
  disconnect: (s) => (program: s.program, scale: s.scale, controller: null),
  reconnect: (s, r) =>
      (program: s.program, scale: s.scale, controller: 1 + r.nextInt(9)),
);

/// The derivation: absent when either the program or the controller is.
int? _derive(_Inputs s) {
  final program = s.program;
  final controller = s.controller;
  if (program == null || controller == null) return null;
  return (program * 100 + controller) * s.scale;
}

/// A memo keyed by the whole input record.
class _KeyedMemo {
  _Inputs? _key;
  int? _result;

  int? read(_Inputs inputs) {
    if (inputs != _key) {
      _key = inputs;
      _result = _derive(inputs);
    }
    return _result;
  }
}

/// A memo whose key leaves out the feed scale.
class _ScaleBlindMemo {
  ({int? program, int? controller})? _key;
  int? _result;

  int? read(_Inputs inputs) {
    final key = (program: inputs.program, controller: inputs.controller);
    if (key != _key) {
      _key = key;
      _result = _derive(inputs);
    }
    return _result;
  }
}

/// A memo that keeps its result while the program is absent, as a cache
/// cleared only on some paths does.
class _KeepsResultWhenAbsentMemo {
  final _keyed = _KeyedMemo();
  int? _last;

  int? read(_Inputs inputs) {
    if (inputs.program == null) return _last;
    return _last = _keyed.read(inputs);
  }
}

/// A memo that keeps its result across a disconnect.
class _KeepsResultWhenDisconnectedMemo {
  final _keyed = _KeyedMemo();
  int? _last;

  int? read(_Inputs inputs) {
    if (inputs.controller == null) return _last;
    return _last = _keyed.read(inputs);
  }
}

/// A component that starts a derivation per input change and uses a
/// result only when its key matches the current inputs.
class _KeyCheckingDerivation implements LongRunningDerivation<_Inputs, int> {
  _KeyCheckingDerivation(this._derive);

  final Future<int> Function(_Inputs) _derive;
  _Inputs? _current;

  @override
  int? result;

  @override
  void apply(_Inputs inputs) {
    _current = inputs;
    result = null;
    unawaited(
      _derive(inputs).then((r) {
        if (inputs == _current) result = r;
      }),
    );
  }
}

/// A component that uses whichever result arrives last.
class _LastArrivalDerivation implements LongRunningDerivation<_Inputs, int> {
  _LastArrivalDerivation(this._derive);

  final Future<int> Function(_Inputs) _derive;

  @override
  int? result;

  @override
  void apply(_Inputs inputs) {
    result = null;
    unawaited(_derive(inputs).then((r) => result = r));
  }
}

/// A component that discards every result.
class _DiscardingDerivation implements LongRunningDerivation<_Inputs, int> {
  _DiscardingDerivation(this._derive);

  final Future<int> Function(_Inputs) _derive;

  @override
  int? get result => null;

  @override
  void apply(_Inputs inputs) => unawaited(_derive(inputs));
}

/// A total derivation for the long-running checks, whose results are
/// never null.
int _total(_Inputs s) =>
    ((s.program ?? 0) * 100 + (s.controller ?? 0)) * s.scale;

void main() {
  const seeds = [1, 2, 3, 4, 5];

  void check(
    int? Function(_Inputs) memo, {
    int seed = 1,
    int steps = memoCheckSteps,
    List<MemoInput<_Inputs, Object?>>? inputs,
    bool linked = true,
  }) => checkMemoEquivalence<_Inputs, int?>(
    seed: seed,
    initial: _initial,
    inputs: inputs ?? _inputs,
    link: linked ? _link : null,
    memo: memo,
    fresh: _derive,
    steps: steps,
  );

  group('checkMemoEquivalence', () {
    test('passes a memo keyed by every input', () {
      for (final seed in seeds) {
        check(_KeyedMemo().read, seed: seed);
      }
    });

    test('catches a memo whose key leaves out an input', () {
      expect(
        () => check(_ScaleBlindMemo().read),
        throwsA(
          isA<MemoDivergence>()
              .having((e) => e.seed, 'seed', 1)
              .having((e) => e.step, 'step', greaterThan(0))
              .having((e) => e.change, 'change', startsWith('scale = ')),
        ),
      );
    });

    test('names the seed, step, change and both results', () {
      try {
        check(_ScaleBlindMemo().read, seed: 7);
        fail('expected a divergence');
      } on MemoDivergence catch (e) {
        expect(
          e.toString(),
          allOf(
            contains('seed 7'),
            contains('step ${e.step}'),
            contains('after ${e.change}'),
            contains('memo:  ${e.memo}'),
            contains('fresh: ${e.fresh}'),
          ),
        );
      }
    });

    // No random steps: only the transitions the check always inserts run,
    // so these catch the defects whatever the seed draws. Each leaves out
    // the other transition, which would also make the result absent.
    test('always drives an input absent and back', () {
      for (final seed in seeds) {
        expect(
          () => check(
            _KeepsResultWhenAbsentMemo().read,
            seed: seed,
            steps: 0,
            linked: false,
          ),
          throwsA(
            isA<MemoDivergence>().having(
              (e) => e.change,
              'change',
              'program absent',
            ),
          ),
        );
      }
    });

    test('always drives a disconnect then a reconnect', () {
      for (final seed in seeds) {
        expect(
          () => check(
            _KeepsResultWhenDisconnectedMemo().read,
            seed: seed,
            steps: 0,
            inputs: [_inputs.last],
          ),
          throwsA(
            isA<MemoDivergence>().having(
              (e) => e.change,
              'change',
              'disconnect',
            ),
          ),
        );
      }
    });
  });

  group('checkLongRunningDerivation', () {
    Future<void> checkRuns(
      LongRunningDerivation<_Inputs, int> Function(
        Future<int> Function(_Inputs),
      )
      subject, {
      int seed = 1,
    }) => checkLongRunningDerivation<_Inputs, int>(
      seed: seed,
      initial: _initial,
      inputs: _inputs,
      link: _link,
      subject: subject,
      fresh: _total,
    );

    test('passes a component that checks each result key', () async {
      for (final seed in seeds) {
        await checkRuns(_KeyCheckingDerivation.new, seed: seed);
      }
    });

    test('catches a component that uses a stale result', () async {
      await expectLater(
        checkRuns(_LastArrivalDerivation.new),
        throwsA(
          isA<MemoDivergence>().having(
            (e) => e.change,
            'change',
            'delivery of a result started earlier',
          ),
        ),
      );
    });

    test('catches a component that never uses a result', () async {
      await expectLater(
        checkRuns(_DiscardingDerivation.new),
        throwsA(
          isA<MemoDivergence>().having(
            (e) => e.change,
            'change',
            'every derivation finished',
          ),
        ),
      );
    });
  });
}
