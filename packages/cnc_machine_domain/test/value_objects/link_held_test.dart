import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:test/test.dart';

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// @spec §spec:derived-state — a controller fact is keyed by the link
/// generation and compared at read.
void main() {
  late FakeConnectionStateProvider link;
  late LinkHeld<String> held;

  setUp(() {
    link = FakeConnectionStateProvider.opened();
    held = LinkHeld<String>(link);
  });

  test('reads what was held on the open link', () {
    expect(held.open, isNull);

    held.hold('idle');
    expect(held.open, 'idle');
  });

  test('reads nothing while the link is closed and on the next link', () {
    held.hold('idle');

    link.emit(const CncDisconnected());
    expect(held.open, isNull);

    link.emit(_reconnected);
    expect(held.open, isNull);
  });

  test('drops a value that arrives with no link open', () {
    link.emit(const CncDisconnected());
    held.hold('idle');
    link.emit(_reconnected);

    expect(held.open, isNull);
  });

  test('forget drops the value on the open link', () {
    held
      ..hold('idle')
      ..forget();

    expect(held.open, isNull);
  });

  group('openOr', () {
    var made = 0;
    String create() => 'record ${++made}';

    setUp(() => made = 0);

    test('makes one value for a link and returns it again', () {
      expect(held.openOr(create), 'record 1');
      expect(held.openOr(create), 'record 1');
      expect(held.open, 'record 1');
    });

    test('makes another value for the next link', () {
      held.openOr(create);
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);

      expect(held.open, isNull);
      expect(held.openOr(create), 'record 2');
    });

    test('makes nothing while the link is closed', () {
      link.emit(const CncDisconnected());

      expect(held.openOr(() => fail('made a value')), isNull);
    });
  });

  test('keyedBy reads the generation from the function it is given', () {
    int? generation = 1;
    final keyed = LinkHeld<String>.keyedBy(() => generation)..hold('idle');
    expect(keyed.open, 'idle');

    generation = 2;
    expect(keyed.open, isNull);
  });
}
