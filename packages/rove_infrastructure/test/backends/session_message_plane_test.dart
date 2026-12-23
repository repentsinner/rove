import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

const _url = 'ws://controller.test';
const _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

CncConnected _connected(ControllerBackend backend) => CncConnected(
  url: _url,
  machineStatus: MachineStatus.idle,
  backend: backend,
);

/// A plane that records what reaches it.
class _RecordingPlane implements MessagePlane {
  final List<String> inboundMessages = [];
  final List<BackendWireCommand> outboundCommands = [];
  int attached = 0;
  int resets = 0;

  @override
  int controllerStartCount = 0;

  @override
  double? millimetresPerMachineUnit;

  @override
  bool? machineUnitsReported;

  @override
  void attachLink(void Function(String line) sendLine) => attached++;

  @override
  ControllerMessage inbound(String rawMessage) {
    inboundMessages.add(rawMessage);
    return ControllerMessage(
      content: rawMessage,
      type: ControllerMessageType.status,
    );
  }

  @override
  Future<bool> outbound(
    BackendWireCommand wire,
    MessageOrigin origin, {
    required void Function() send,
    MachineCommand? command,
  }) {
    outboundCommands.add(wire);
    send();
    return Future.value(true);
  }

  @override
  void reset() => resets++;
}

void main() {
  /// @spec §spec:backend-seam — the plane the app holds outlives every
  /// link and holds no backend's behaviour: it hands each message to the
  /// plane of the open link's session.
  group('SessionMessagePlane', () {
    late FakeConnectionStateProvider link;
    late _RecordingPlane grblHal;
    late _RecordingPlane linuxCnc;
    late SessionMessagePlane plane;

    setUp(() {
      link = FakeConnectionStateProvider();
      grblHal = _RecordingPlane();
      linuxCnc = _RecordingPlane();
      plane = SessionMessagePlane(
        sessions: TestBackends(link: () => link).sessionsWith(
          grblHal: BackendParts(messagePlane: grblHal),
          linuxCnc: BackendParts(messagePlane: linuxCnc),
        ),
      );
    });

    /// @spec §spec:backend-detection
    group('hands an inbound message', () {
      test('to the plane of the open link\'s session, whatever the '
          'message holds', () {
        link.emit(_connected(ControllerBackend.grblHal));

        final message = plane.inbound('{"type":"hello"}');

        expect(grblHal.inboundMessages, ['{"type":"hello"}']);
        expect(linuxCnc.inboundMessages, isEmpty);
        expect(message.type, ControllerMessageType.status);
      });

      test('to the plane of the other backend on a link it holds', () {
        link.emit(_connected(ControllerBackend.linuxCnc));

        plane.inbound('ok');

        expect(linuxCnc.inboundMessages, ['ok']);
        expect(grblHal.inboundMessages, isEmpty);
      });

      /// @spec §spec:backend-detection — while the probe owns a link, no
      /// backend receives its traffic.
      test('to no plane while a probe owns the link', () {
        link.emit(const CncProbing(url: _url));

        final message = plane.inbound('<Idle|MPos:0.000,0.000,0.000>');

        expect(message.type, ControllerMessageType.other);
        expect(grblHal.inboundMessages, isEmpty);
        expect(linuxCnc.inboundMessages, isEmpty);
      });
    });

    group('sends an outbound command', () {
      const wire = TextWireCommand('G0 X1');

      test('through the connected link\'s plane', () async {
        link.emit(_connected(ControllerBackend.linuxCnc));
        var sends = 0;

        final sent = await plane.outbound(
          wire,
          MessageOrigin.system,
          send: () => sends++,
        );

        expect(sent, isTrue);
        expect(sends, 1);
        expect(linuxCnc.outboundCommands, [wire]);
        expect(grblHal.outboundCommands, isEmpty);
      });

      test('nowhere while no link is connected', () async {
        final sent = await plane.outbound(
          wire,
          MessageOrigin.system,
          send: () => fail('nothing is sent with no link connected'),
        );

        expect(sent, isFalse);
      });
    });

    /// A session can hold the link before its handshake has connected
    /// it. It takes the link's messages then, and no command.
    group('for a session still in its handshake', () {
      late LinkSessionHolder sessions;

      setUp(() {
        sessions = LinkSessionHolder(
          drivers: ControllerBackendDrivers([
            StubControllerBackendDriver(
              ControllerBackend.grblHal,
              messagePlane: grblHal,
            ),
            StubControllerBackendDriver(
              ControllerBackend.linuxCnc,
              messagePlane: linuxCnc,
            ),
          ]),
          transport: const AbsentTransport(),
        );
        plane = SessionMessagePlane(sessions: sessions);
        sessions.adopt(ControllerBackend.grblHal, connected: false);
      });

      test('hands an inbound message to its plane', () {
        plane.inbound('ok');

        expect(grblHal.inboundMessages, ['ok']);
      });

      test('refuses an outbound command', () async {
        final sent = await plane.outbound(
          const TextWireCommand('G0 X1'),
          MessageOrigin.system,
          send: () => fail('nothing is sent before the link connects'),
        );

        expect(sent, isFalse);
        expect(grblHal.outboundCommands, isEmpty);
      });
    });

    test('gives the link to the plane of the open session, and resets '
        'it', () {
      link.emit(_connected(ControllerBackend.grblHal));
      plane
        ..attachLink((_) {})
        ..reset();

      expect([grblHal.attached, linuxCnc.attached], [1, 0]);
      expect([grblHal.resets, linuxCnc.resets], [1, 0]);
    });

    test('gives the link to the plane of each session built after it '
        'was attached', () {
      plane.attachLink((_) {});
      expect(grblHal.attached, 0);

      link.emit(_connected(ControllerBackend.grblHal));
      plane.inbound('ok');
      link
        ..emit(const CncDisconnected())
        ..emit(_connected(ControllerBackend.grblHal));
      plane.inbound('ok');

      expect(grblHal.attached, 2);
    });

    test('counts the controller starts of the open link\'s plane', () {
      link.emit(_connected(ControllerBackend.grblHal));
      plane.inbound('ok');
      grblHal.controllerStartCount = 2;
      linuxCnc.controllerStartCount = 1;

      expect(plane.controllerStartCount, 2);
    });

    /// @spec §spec:memoized-derivations — a reader compares two readings
    /// of the count, so it spans links: a closed link takes nothing off
    /// it.
    test('keeps the controller starts of a closed link in the count', () {
      link.emit(_connected(ControllerBackend.grblHal));
      plane.inbound('ok');
      grblHal.controllerStartCount = 2;
      expect(plane.controllerStartCount, 2);

      link.emit(const CncDisconnected());
      expect(plane.controllerStartCount, 2);

      // The test's plane serves the next session too, and still reads 2.
      link.emit(_connected(ControllerBackend.grblHal));
      plane.inbound('ok');
      expect(plane.controllerStartCount, 4);
    });

    test('reports the units the open link\'s plane holds', () {
      link.emit(_connected(ControllerBackend.linuxCnc));
      expect(plane.machineUnitsReported, isNull);
      expect(plane.millimetresPerMachineUnit, isNull);

      linuxCnc
        ..machineUnitsReported = true
        ..millimetresPerMachineUnit = 25.4;

      expect(plane.machineUnitsReported, isTrue);
      expect(plane.millimetresPerMachineUnit, 25.4);
    });

    /// @spec §spec:backend-detection — while no session exists the port
    /// behaves as on a closed link.
    group('with no link open', () {
      test('types no message and reaches no plane', () {
        final message = plane.inbound('<Idle|MPos:0.000,0.000,0.000>');

        expect(message.type, ControllerMessageType.other);
        expect(message.content, '<Idle|MPos:0.000,0.000,0.000>');
        expect(grblHal.inboundMessages, isEmpty);
        expect(linuxCnc.inboundMessages, isEmpty);
      });

      test('reports no units, though a plane of a closed link held '
          'some', () {
        link.emit(_connected(ControllerBackend.linuxCnc));
        linuxCnc
          ..machineUnitsReported = true
          ..millimetresPerMachineUnit = 25.4;
        expect(plane.machineUnitsReported, isTrue);

        link.emit(const CncDisconnected());

        expect(plane.machineUnitsReported, isNull);
        expect(plane.millimetresPerMachineUnit, isNull);
      });

      test('resets the plane a test gave when its link closes', () {
        link.emit(_connected(ControllerBackend.grblHal));
        plane.inbound('ok');
        expect(grblHal.resets, 0);

        link.emit(const CncDisconnected());
        plane.reset();

        expect(grblHal.resets, 1);
      });
    });
  });

  /// @spec §spec:backend-seam — the same port over the sessions of the
  /// drivers the app registers.
  group('SessionMessagePlane over the registered drivers', () {
    late FakeConnectionStateProvider link;
    late SessionMessagePlane plane;

    setUp(() {
      link = FakeConnectionStateProvider();
      plane = SessionMessagePlane(
        sessions: TestBackends(link: () => link).sessions,
      );
    });

    test('counts a grblHAL banner as a controller start, and keeps the '
        'count when the link closes', () {
      link.emit(_connected(ControllerBackend.grblHal));

      plane.inbound(_banner);
      expect(plane.controllerStartCount, 1);

      link.emit(const CncDisconnected());
      expect(plane.controllerStartCount, 1);

      link.emit(_connected(ControllerBackend.grblHal));
      expect(plane.controllerStartCount, 1);
      plane.inbound(_banner);
      expect(plane.controllerStartCount, 2);
    });

    test('holds the units of a LinuxCNC status frame for the open link', () {
      link.emit(_connected(ControllerBackend.linuxCnc));

      plane.inbound(
        jsonEncode(
          (LinuxCncScenarios.idle()..stat.linearUnits = 1).toProto3Json(),
        ),
      );
      expect(plane.machineUnitsReported, isTrue);

      link.emit(const CncDisconnected());
      expect(plane.machineUnitsReported, isNull);
    });
  });
}
