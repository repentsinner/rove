import 'package:bloc/bloc.dart';
import 'package:rove_application/src/blocs/state_changes.dart';
import 'package:test/test.dart';

class _Counter extends Cubit<int> {
  _Counter() : super(0);

  void set(int value) => emit(value);
}

/// @spec §spec:derived-state — a consumer reads an edge of another
/// component's fact from the owner's pair, not from a copy it keeps.
void main() {
  test('pairs each state with the one it replaced, from the state found '
      'on subscribing', () async {
    final owner = _Counter()..set(3);
    addTearDown(owner.close);
    final seen = <(int, int)>[];
    final subscription = owner.changes.listen(
      (change) => seen.add((change.currentState, change.nextState)),
    );
    addTearDown(subscription.cancel);

    owner
      ..set(4)
      ..set(5);
    await pumpEventQueue();

    expect(seen, [(3, 4), (4, 5)]);
  });

  test('gives each subscriber the pair from its own subscription', () async {
    final owner = _Counter();
    addTearDown(owner.close);
    final early = <(int, int)>[];
    final later = <(int, int)>[];
    final first = owner.changes.listen(
      (change) => early.add((change.currentState, change.nextState)),
    );
    addTearDown(first.cancel);
    owner.set(1);
    await pumpEventQueue();

    final second = owner.changes.listen(
      (change) => later.add((change.currentState, change.nextState)),
    );
    addTearDown(second.cancel);
    owner.set(2);
    await pumpEventQueue();

    expect(early, [(0, 1), (1, 2)]);
    expect(later, [(1, 2)]);
  });

  test('delivers each pair in the turn the owner delivers its state', () async {
    final owner = _Counter();
    addTearDown(owner.close);
    final order = <String>[];
    final pairs = owner.changes.listen((_) => order.add('pair'));
    addTearDown(pairs.cancel);
    final states = owner.stream.listen((_) => order.add('state'));
    addTearDown(states.cancel);

    owner.set(1);
    await pumpEventQueue();

    expect(order, ['pair', 'state']);
  });
}
