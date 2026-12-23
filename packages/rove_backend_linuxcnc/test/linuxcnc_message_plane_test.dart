import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_message_plane.dart';
import 'package:test/test.dart';

String _statusFrame({required double linearUnits}) => jsonEncode(
  (LinuxCncScenarios.idle()..stat.linearUnits = linearUnits).toProto3Json(),
);

void main() {
  /// @spec §spec:backend-seam — the bridge separates its planes, so
  /// LinuxCNC's plane passes messages through and keeps only the units.
  group('LinuxCncMessagePlane', () {
    late FakeConnectionStateProvider link;
    late MessagePlane plane;

    setUp(() {
      link = FakeConnectionStateProvider.opened();
      plane = LinuxCncMessagePlane(
        openLinkGeneration: () => link.openLinkGeneration,
      );
    });

    test('passes an inbound frame through with no type of its own', () {
      final frame = _statusFrame(linearUnits: 1);

      final message = plane.inbound(frame);

      expect(message.content, frame);
      expect(message.type, ControllerMessageType.other);
      expect(message, ControllerMessage(content: frame, type: .other));
    });

    test('sends an outbound command at once and reports it sent', () async {
      var sends = 0;

      final sent = await plane.outbound(
        const TextWireCommand('{"command":"status"}'),
        MessageOrigin.system,
        send: () => sends++,
      );

      expect(sent, isTrue);
      expect(sends, 1);
    });

    test('lets a failed send propagate', () {
      expect(
        () => plane.outbound(
          const TextWireCommand('{}'),
          MessageOrigin.system,
          send: () => throw Exception('closed'),
        ),
        throwsException,
      );
    });

    /// @spec §spec:derived-state — the units are a fact of the link.
    group('holds the units the controller reports', () {
      test('as unknown before a status frame', () {
        expect(plane.machineUnitsReported, isNull);
        expect(plane.millimetresPerMachineUnit, isNull);
      });

      test('as reported once a status frame carries them', () {
        plane.inbound(_statusFrame(linearUnits: 1));

        expect(plane.machineUnitsReported, isTrue);
        expect(plane.millimetresPerMachineUnit, 1.0);
      });

      test('as not reported once a status frame carries none', () {
        plane
          ..inbound(_statusFrame(linearUnits: 1))
          ..inbound(_statusFrame(linearUnits: 0));

        expect(plane.machineUnitsReported, isFalse);
        expect(plane.millimetresPerMachineUnit, isNull);
      });

      test('unchanged by a frame that is no status frame', () {
        plane
          ..inbound(_statusFrame(linearUnits: 1))
          ..inbound('{"reply":{"ok":true}}')
          ..inbound('not json');

        expect(plane.machineUnitsReported, isTrue);
      });

      test('as unknown on the next link', () {
        plane.inbound(_statusFrame(linearUnits: 1));
        link
          ..emit(const CncDisconnected())
          ..emit(
            const CncConnected(
              url: 'ws://test:5710',
              machineStatus: MachineStatus.idle,
              backend: ControllerBackend.linuxCnc,
            ),
          );

        expect(plane.machineUnitsReported, isNull);
      });
    });

    test('counts no controller start, and attaching and resetting do '
        'nothing', () {
      plane
        ..attachLink((_) => fail('LinuxCNC sends no line of its own'))
        ..inbound(_statusFrame(linearUnits: 1))
        ..reset();

      expect(plane.controllerStartCount, 0);
      expect(plane.machineUnitsReported, isTrue);
    });
  });
}
