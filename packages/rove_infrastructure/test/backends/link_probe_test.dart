import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_probe.dart';
import 'package:test/test.dart';

class _MockTransport extends Mock implements TransportService {}

/// @spec §spec:backend-detection — the probe owns a link until a backend
/// identifies the peer. It sends the drivers' prompts and nothing of its
/// own, and gives what it reads to every driver's fingerprint.
void main() {
  late _MockTransport transport;

  setUp(() {
    transport = _MockTransport();
    when(() => transport.sendRawBytes(any())).thenReturn(null);
    when(() => transport.sendMessage(any())).thenReturn(null);
  });

  LinkProbe probeOver(
    StubControllerBackendDriver grblHal,
    StubControllerBackendDriver linuxCnc,
  ) => LinkProbe(ControllerBackendDrivers([grblHal, linuxCnc]));

  group('prompting', () {
    test('sends each driver\'s prompt in its wire form, and nothing '
        'else', () {
      probeOver(
        StubControllerBackendDriver(
          ControllerBackend.grblHal,
          identificationPrompt: const BinaryWireCommand([0x87]),
        ),
        StubControllerBackendDriver(
          ControllerBackend.linuxCnc,
          identificationPrompt: const TextWireCommand('who'),
        ),
      ).prompt(transport);

      verify(() => transport.sendRawBytes([0x87])).called(1);
      verify(() => transport.sendMessage('who')).called(1);
      verifyNoMoreInteractions(transport);
    });

    test('sends nothing for a driver whose controller speaks first', () {
      probeOver(
        StubControllerBackendDriver(ControllerBackend.grblHal),
        StubControllerBackendDriver(ControllerBackend.linuxCnc),
      ).prompt(transport);

      verifyZeroInteractions(transport);
    });
  });

  group('reading', () {
    late StubControllerBackendDriver grblHal;
    late StubControllerBackendDriver linuxCnc;
    late LinkProbe probe;

    setUp(() {
      grblHal = StubControllerBackendDriver(
        ControllerBackend.grblHal,
        identifies: (frame) => frame.contains('g'),
      );
      linuxCnc = StubControllerBackendDriver(
        ControllerBackend.linuxCnc,
        identifies: (frame) => frame.contains('l'),
      );
      probe = probeOver(grblHal, linuxCnc);
    });

    test('builds one fingerprint for each driver', () {
      expect(grblHal.fingerprints, 1);
      expect(linuxCnc.fingerprints, 1);
    });

    test('gives every frame to every fingerprint, as it came', () {
      probe
        ..read(' x\r\n')
        ..read('y');

      expect(grblHal.fingerprinted, [' x\r\n', 'y']);
      expect(linuxCnc.fingerprinted, [' x\r\n', 'y']);
    });

    test('finds the peer unidentified while no fingerprint identifies '
        'it', () {
      expect(probe.read('x'), isA<ProbeUnidentified>());
      expect(probe.read('y'), isA<ProbeUnidentified>());
    });

    test('names the driver whose fingerprint identified the peer, with '
        'what that fingerprint carried', () {
      final reading = probe.read('l-hello');

      expect(
        reading,
        isA<ProbeIdentified>()
            .having((r) => r.driver, 'driver', same(linuxCnc))
            .having((r) => r.identification.carried, 'carried', 'l-hello'),
      );
    });

    test('identifies on a later frame, after frames that identified '
        'nothing', () {
      probe.read('x');

      expect(
        probe.read('g'),
        isA<ProbeIdentified>().having((r) => r.driver, 'driver', same(grblHal)),
      );
    });

    test('finds the peer ambiguous when two fingerprints identify the '
        'same frame', () {
      expect(probe.read('gl'), isA<ProbeAmbiguous>());
    });

    test('still gives the frame to the later fingerprint when an earlier '
        'one identified it', () {
      probe.read('g');

      expect(linuxCnc.fingerprinted, ['g']);
    });
  });

  group('whether the peer has spoken', () {
    late LinkProbe probe;

    setUp(() {
      probe = probeOver(
        StubControllerBackendDriver(ControllerBackend.grblHal),
        StubControllerBackendDriver(ControllerBackend.linuxCnc),
      );
    });

    test('reads false before any frame, and after frames that hold '
        'nothing', () {
      expect(probe.sawTraffic, isFalse);

      probe
        ..read('')
        ..read(' \r\n');

      expect(probe.sawTraffic, isFalse);
    });

    test('reads true once a frame holds anything', () {
      probe.read('ok\r\n');

      expect(probe.sawTraffic, isTrue);
    });
  });
}
