import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_application/src/blocs/link_keyed.dart';
import 'package:test/test.dart';

const _url = 'ws://controller.test';
const _connected = CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// What the holder reads before a controller has sent a number.
const _none = -1;

/// Holds the last number a controller sent.
class _Holder extends Cubit<int> with LinkKeyed<int> {
  _Holder(this.link, {bool follow = true}) : super(_none) {
    if (follow) followLink();
  }

  @override
  final ConnectionStateProvider link;

  /// The connection states the hook was called with.
  final List<CncConnectionState> linkChanges = [];

  @override
  void onLinkChanged(CncConnectionState connectionState) =>
      linkChanges.add(connectionState);

  void frame(int value) => emit(value);
}

/// A controller fact equal by value, as a controller reports it again on
/// every snapshot, each time as a new instance.
final class _Reading {
  const _Reading(this.value);

  final int value;

  @override
  bool operator ==(Object other) => other is _Reading && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

/// Holds the last reading a controller sent.
class _ReadingHolder extends Cubit<_Reading> with LinkKeyed<_Reading> {
  _ReadingHolder(this.link) : super(const _Reading(_none)) {
    followLink();
  }

  @override
  final ConnectionStateProvider link;

  void frame(_Reading reading) => emit(reading);
}

/// A link whose state changes with no stream event, as a reader sees it
/// between the owner's change and the delivery of that change.
class _SilentLink implements ConnectionStateProvider {
  @override
  CncConnectionState connectionState = _connected;

  @override
  int linkGeneration = 1;

  @override
  Stream<CncConnectionState> get connectionStateStream => const Stream.empty();
}

/// @spec §spec:derived-state — a holder of controller facts keyed by the
/// link generation takes no frame from a closed link and shows nothing of
/// one link on the next.
void main() {
  late FakeConnectionStateProvider link;
  late _Holder holder;
  late List<int> emitted;

  setUp(() {
    link = FakeConnectionStateProvider();
    holder = _Holder(link);
    emitted = [];
    holder.stream.listen(emitted.add);
  });

  tearDown(() async {
    await holder.close();
    await link.close();
  });

  test('reads the state it was constructed with as unknown', () {
    expect(holder.state, _none);
  });

  test('holds a frame of the open link', () async {
    link.emit(_connected);
    holder.frame(7);
    await pumpEventQueue();

    expect(holder.state, 7);
    expect(emitted, [7]);
  });

  test('holds a frame from the handshake on, through to connected', () {
    link.emit(const CncProbing(url: _url));
    holder.frame(7);
    link
      ..emit(const CncVerifyingAccess(url: _url))
      ..emit(_connected);

    expect(holder.state, 7);
  });

  test('ignores a frame that arrives while the link is closed', () async {
    holder.frame(7);
    link.emit(const CncTcpConnecting(url: _url));
    holder.frame(8);
    await pumpEventQueue();

    expect(holder.state, _none);
    expect(emitted, isEmpty);
  });

  test('reads unknown once the link closes, and tells its listeners', () async {
    link.emit(_connected);
    holder.frame(7);
    link.emit(const CncDisconnected());
    await pumpEventQueue();

    expect(holder.state, _none);
    expect(emitted, [7, _none]);
  });

  test('a frame after the close does not bring the facts back', () async {
    link.emit(_connected);
    holder.frame(7);
    link.emit(const CncDisconnected());
    holder.frame(7);
    await pumpEventQueue();

    expect(holder.state, _none);
    expect(emitted, [7, _none]);

    // The next link reads nothing of the last one.
    link.emit(_connected);
    expect(holder.state, _none);
  });

  test('a failed attempt holds nothing for the next one', () {
    link.emit(const CncProbing(url: _url));
    holder.frame(7);
    link.emit(const CncConnectionError(reason: .noResponse));
    expect(holder.state, _none);

    link.emit(const CncProbing(url: _url));
    expect(holder.state, _none);
  });

  test('compares the key at the read, before the link has told it of a '
      'change', () async {
    final silent = _SilentLink();
    final reader = _Holder(silent);
    addTearDown(reader.close);
    reader.frame(7);
    expect(reader.state, 7);

    silent.connectionState = const CncDisconnected();
    expect(reader.state, _none);

    // Another link, with no close seen between the two.
    silent
      ..connectionState = _connected
      ..linkGeneration = 2;
    expect(reader.state, _none);
    reader.frame(8);
    expect(reader.state, 8);
  });

  test('emits nothing when the link changes and it holds no fact', () async {
    link
      ..emit(_connected)
      ..emit(const CncDisconnected())
      ..emit(_connected);
    await pumpEventQueue();

    expect(emitted, isEmpty);
  });

  test('runs the link-change hook for each connection state, after the '
      'held state is checked against it', () {
    link.emit(_connected);
    holder.frame(7);
    link.emit(const CncDisconnected());

    expect(holder.linkChanges, [_connected, const CncDisconnected()]);
  });

  test('a holder that does not follow the link fails at its first '
      'emit', () async {
    final unwired = _Holder(link, follow: false);
    addTearDown(unwired.close);

    expect(() => unwired.frame(7), throwsA(isA<AssertionError>()));
  });

  /// @spec §spec:memoized-derivations — a memo keyed by the identity of a
  /// held fact misses only when the fact changes
  test('keeps the held instance when a frame repeats an equal state', () async {
    final readings = _ReadingHolder(link);
    addTearDown(readings.close);
    final heard = <_Reading>[];
    readings.stream.listen(heard.add);
    link.emit(_connected);

    // Built separately so the two are equal but not identical, as a
    // controller's snapshots are.
    final first = _Reading(DateTime(2000).year);
    final repeat = _Reading(DateTime(2000).year);
    readings
      ..frame(first)
      ..frame(repeat);
    await pumpEventQueue();

    expect(readings.state, same(first));
    expect(heard, hasLength(1));
  });
}
