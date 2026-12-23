import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:test/test.dart';

const _url = 'ws://controller.test';
const _connected = CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// @spec §spec:derived-state — the link owns the connection state, and a
/// reader takes it from the owner when it reads.
void main() {
  group('CncConnectionState.linkOpen', () {
    test('holds from the open socket until the link closes', () {
      const open = <CncConnectionState>[
        CncProbing(url: _url),
        CncVerifyingAccess(url: _url),
        _connected,
      ];
      const closed = <CncConnectionState>[
        CncDisconnected(),
        CncTcpConnecting(url: _url),
        CncConnectionError(reason: ConnectionErrorReason.noResponse),
      ];
      expect([for (final state in open) state.linkOpen], everyElement(isTrue));
      expect([
        for (final state in closed) state.linkOpen,
      ], everyElement(isFalse));
    });
  });

  group('CncConnectionState.url', () {
    test('is the address of every state that has one', () {
      const withAddress = <CncConnectionState>[
        CncTcpConnecting(url: _url),
        CncProbing(url: _url),
        CncVerifyingAccess(url: _url),
        _connected,
        CncConnectionError(reason: ConnectionErrorReason.noResponse, url: _url),
      ];
      expect([for (final state in withAddress) state.url], everyElement(_url));
    });

    test('is null with no link and for an error that names no address', () {
      expect(const CncDisconnected().url, isNull);
      expect(
        const CncConnectionError(
          reason: ConnectionErrorReason.transportFailed,
        ).url,
        isNull,
      );
    });
  });

  group('openLinkGeneration', () {
    test('is null while the link is closed', () {
      final link = FakeConnectionStateProvider();
      expect(link.openLinkGeneration, isNull);

      link.emit(const CncTcpConnecting(url: _url));
      expect(link.openLinkGeneration, isNull);
    });

    test('is one generation for the whole of a link', () {
      final link = FakeConnectionStateProvider()
        ..emit(const CncProbing(url: _url));
      final generation = link.openLinkGeneration;
      expect(generation, isNotNull);

      link.emit(const CncVerifyingAccess(url: _url));
      expect(link.openLinkGeneration, generation);
      link.emit(_connected);
      expect(link.openLinkGeneration, generation);
    });

    test('increases with each link', () {
      final link = FakeConnectionStateProvider()..emit(_connected);
      final first = link.openLinkGeneration!;

      link.emit(const CncDisconnected());
      expect(link.openLinkGeneration, isNull);

      link.emit(_connected);
      expect(link.openLinkGeneration, greaterThan(first));
    });
  });

  group('FakeConnectionStateProvider', () {
    test('holds the state it last emitted', () {
      final link = FakeConnectionStateProvider();
      expect(link.connectionState, const CncDisconnected());

      final seen = <CncConnectionState>[];
      link.connectionStateStream.listen(seen.add);
      link.emit(_connected);

      expect(link.connectionState, _connected);
      expect(seen, [_connected]);
    });

    test('opened starts on an open link', () {
      final link = FakeConnectionStateProvider.opened();
      expect(link.connectionState, isA<CncConnected>());
      expect(link.openLinkGeneration, isNotNull);
    });
  });
}
