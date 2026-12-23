import 'dart:async';
import 'dart:math';

/// Number of randomised input changes an equivalence check drives when the
/// caller names no other count.
const int memoCheckSteps = 200;

/// One key component of a memoized derivation: an input it reads, the
/// values a check draws for it, and how a value is written into the inputs.
///
/// [S] is the caller's record of every input the derivation reads, and [V]
/// is this component's value type.
final class MemoInput<S, V> {
  /// Describes the input [name], drawing values with [draw] and writing
  /// one into the inputs with [write].
  ///
  /// [absent] is the value that stands for the input being missing, such
  /// as `(value: null)` for a program not selected. Leave it out for an
  /// input that is always present.
  const MemoInput(
    this.name, {
    required this.draw,
    required this.write,
    this.absent,
  });

  /// Names the input in a divergence report.
  final String name;

  /// Draws a present value for the input.
  final V Function(Random random) draw;

  /// Returns [inputs] with this input set to a value.
  final S Function(S inputs, V value) write;

  /// Holds the value that stands for the input being missing.
  final ({V value})? absent;

  // These run inside the class so `V` is the component's own type, which
  // keeps a list of components with different value types sound.
  _Change<S> _drawn(S inputs, Random random) {
    final value = draw(random);
    return (inputs: write(inputs, value), change: '$name = $value');
  }

  _Change<S> _absent(S inputs) =>
      (inputs: write(inputs, absent!.value), change: '$name absent');
}

/// The link facts a memoized derivation reads, as a disconnect and a
/// reconnect to a controller.
final class MemoLink<S> {
  /// Describes the link through [disconnect] and [reconnect].
  const MemoLink({required this.disconnect, required this.reconnect});

  /// Returns [inputs] with every link fact absent.
  final S Function(S inputs) disconnect;

  /// Returns [inputs] with the facts of a controller drawn from [random].
  final S Function(S inputs, Random random) reconnect;
}

/// A memoized result that differs from a fresh computation over the same
/// inputs.
final class MemoDivergence implements Exception {
  /// Records the divergence found at [step] of the check seeded by [seed].
  const MemoDivergence({
    required this.seed,
    required this.step,
    required this.change,
    required this.memo,
    required this.fresh,
  });

  /// Seeds the sequence, so a check run with it replays the failure.
  final int seed;

  /// Counts the input changes applied before the comparison; 0 is the
  /// initial inputs.
  final int step;

  /// Names the input change the step applied.
  final String change;

  /// Holds the result the memo returned.
  final Object? memo;

  /// Holds the result of the fresh computation.
  final Object? fresh;

  @override
  String toString() =>
      'MemoDivergence: memo differs from a fresh computation '
      '(seed $seed, step $step, after $change)\n'
      '  memo:  $memo\n'
      '  fresh: $fresh';
}

/// Checks a memoized derivation against a fresh computation over a
/// seeded, randomised sequence of input changes (§spec:memoized-derivations).
///
/// [memo] applies the inputs to the component under test and returns the
/// result it holds. [fresh] computes the same derivation from scratch.
/// After the [initial] inputs and after each change, the two results are
/// compared with [equals], which defaults to `==`.
///
/// The sequence draws [steps] changes over every component in [inputs].
/// It always includes each input with an `absent` value becoming absent
/// and returning, and, when [link] is given, a disconnect followed by a
/// reconnect.
///
/// Throws [MemoDivergence] at the first step where the results differ.
/// The error names the seed, the step, the change, and both results.
///
/// ```dart
/// test('the cache matches a fresh build', () {
///   final cache = SpanCache();
///   checkMemoEquivalence<({String line, Theme theme}), List<Span>>(
///     seed: 1,
///     initial: (line: 'G0 X0', theme: light),
///     inputs: [
///       MemoInput('line', draw: (r) => lines[r.nextInt(lines.length)],
///           write: (s, v) => (line: v, theme: s.theme)),
///       MemoInput('theme', draw: (r) => r.nextBool() ? light : dark,
///           write: (s, v) => (line: s.line, theme: v)),
///     ],
///     memo: (s) => cache.spans(s.line, s.theme),
///     fresh: (s) => buildSpans(s.line, s.theme),
///     equals: listEquals,
///   );
/// });
/// ```
void checkMemoEquivalence<S, R>({
  required int seed,
  required S initial,
  required List<MemoInput<S, Object?>> inputs,
  required R Function(S inputs) memo,
  required R Function(S inputs) fresh,
  MemoLink<S>? link,
  bool Function(R memo, R fresh)? equals,
  int steps = memoCheckSteps,
}) {
  final same = equals ?? (R a, R b) => a == b;
  final random = Random(seed);
  final plan = _plan(random, inputs, link, steps);

  void compare(S state, int step, String change) {
    final held = memo(state);
    final expected = fresh(state);
    if (!same(held, expected)) {
      throw MemoDivergence(
        seed: seed,
        step: step,
        change: change,
        memo: held,
        fresh: expected,
      );
    }
  }

  var state = initial;
  compare(state, 0, 'initial inputs');
  for (var i = 0; i < plan.length; i++) {
    final next = plan[i](state, random);
    state = next.inputs;
    compare(state, i + 1, next.change);
  }
}

/// A component that starts a long-running derivation when its inputs
/// change and uses the result when it arrives.
abstract interface class LongRunningDerivation<S, R> {
  /// Reads new inputs, and may start a derivation over them.
  void apply(S inputs);

  /// Returns the result the component uses, or null while it holds none.
  R? get result;
}

/// Checks that a long-running derivation uses only a result that matches
/// its current inputs, with results delivered out of order
/// (§spec:memoized-derivations, Long-running derivations).
///
/// [subject] builds the component under test around `derive`, which
/// stands in for the background work: the component calls it with the
/// inputs it started from. The check holds each derivation and completes
/// it later, in random order, with [fresh] of those inputs.
///
/// After every input change and every delivery, the component's result
/// shall be null or equal to [fresh] of the current inputs. Once every
/// derivation has finished, the component shall hold [fresh] of the
/// final inputs. [inputs], [link], [steps] and [equals] work as in
/// [checkMemoEquivalence].
///
/// Throws [MemoDivergence] at the first step that breaks either rule.
Future<void> checkLongRunningDerivation<S, R extends Object>({
  required int seed,
  required S initial,
  required List<MemoInput<S, Object?>> inputs,
  required LongRunningDerivation<S, R> Function(
    Future<R> Function(S inputs) derive,
  )
  subject,
  required R Function(S inputs) fresh,
  MemoLink<S>? link,
  bool Function(R used, R fresh)? equals,
  int steps = memoCheckSteps,
}) async {
  final same = equals ?? (R a, R b) => a == b;
  final random = Random(seed);
  final pending = <({S inputs, Completer<R> done})>[];
  final component = subject((started) {
    final done = Completer<R>();
    pending.add((inputs: started, done: done));
    return done.future;
  });

  var state = initial;
  var step = 0;

  void compare(String change, {required bool settled}) {
    final used = component.result;
    final expected = fresh(state);
    final stale = used != null && !same(used, expected);
    if (stale || (settled && used == null)) {
      throw MemoDivergence(
        seed: seed,
        step: step,
        change: change,
        memo: used,
        fresh: expected,
      );
    }
  }

  Future<void> deliver(int index) async {
    final run = pending.removeAt(index);
    run.done.complete(fresh(run.inputs));
    // A zero delay runs after every queued microtask, so the component has
    // handled the result before the comparison.
    await Future<void>.delayed(Duration.zero);
  }

  component.apply(state);
  compare('initial inputs', settled: false);

  // Before each input change, held derivations finish one at a time with
  // even odds, so they overlap and finish out of order.
  for (final change in _plan(random, inputs, link, steps)) {
    while (pending.isNotEmpty && random.nextBool()) {
      step++;
      await deliver(random.nextInt(pending.length));
      compare('delivery of a result started earlier', settled: false);
    }
    step++;
    final next = change(state, random);
    state = next.inputs;
    component.apply(state);
    compare(next.change, settled: false);
  }

  while (pending.isNotEmpty) {
    step++;
    await deliver(random.nextInt(pending.length));
    compare('delivery of a result started earlier', settled: false);
  }
  compare('every derivation finished', settled: true);
}

typedef _Change<S> = ({S inputs, String change});

typedef _Action<S> = _Change<S> Function(S inputs, Random random);

/// Returns [steps] random changes with the required transitions inserted:
/// each input with an absent value going absent and later returning, and
/// a disconnect followed later by a reconnect.
List<_Action<S>> _plan<S>(
  Random random,
  List<MemoInput<S, Object?>> inputs,
  MemoLink<S>? link,
  int steps,
) {
  assert(inputs.isNotEmpty || link != null, 'a memo reads some input');
  final absentable = [
    for (final i in inputs)
      if (i.absent != null) i,
  ];
  _Change<S> disconnect(S s, Random _) =>
      (inputs: link!.disconnect(s), change: 'disconnect');
  _Change<S> reconnect(S s, Random r) =>
      (inputs: link!.reconnect(s, r), change: 'reconnect');

  final kinds = <_Action<S>>[
    for (final i in inputs) i._drawn,
    for (final i in absentable) (s, _) => i._absent(s),
    if (link != null) ...[disconnect, reconnect],
  ];
  final plan = [
    for (var i = 0; i < steps; i++) kinds[random.nextInt(kinds.length)],
  ];

  void inOrder(_Action<S> first, _Action<S> then) {
    final at = random.nextInt(plan.length + 1);
    plan.insert(at, first);
    plan.insert(at + 1 + random.nextInt(plan.length - at), then);
  }

  for (final i in absentable) {
    inOrder((s, _) => i._absent(s), i._drawn);
  }
  if (link != null) inOrder(disconnect, reconnect);
  return plan;
}
