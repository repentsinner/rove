import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:derived-state — a fact held with the generation of the
/// link it was received on reads as absent on any other link.
void main() {
  late LinkFact<String> fact;

  setUp(() => fact = LinkFact<String>());

  test('holds nothing at first', () {
    expect(fact.read(1), isNull);
    expect(fact.read(null), isNull);
  });

  test('reads the value on the link it was held under', () {
    fact.hold('idle', 1);
    expect(fact.read(1), 'idle');
  });

  test('reads as absent on another link and on a closed link', () {
    fact.hold('idle', 1);
    expect(fact.read(2), isNull);
    expect(fact.read(null), isNull);
    // The value is still the first link's.
    expect(fact.read(1), 'idle');
  });

  test('a later hold replaces the value and its link', () {
    fact
      ..hold('idle', 1)
      ..hold('run', 2);
    expect(fact.read(1), isNull);
    expect(fact.read(2), 'run');
  });

  test('forget drops the value', () {
    fact
      ..hold('idle', 1)
      ..forget();
    expect(fact.read(1), isNull);
  });
}
