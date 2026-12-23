import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

/// @spec §spec:mdi-console — the parser the app holds exposes a single
/// backend-neutral console stream that carries the contributions of
/// whichever backend a link belongs to.
void main() {
  test('carries each backend\'s console messages on one stream', () async {
    final link = FakeConnectionStateProvider.opened();
    final parser = SessionMessageParser(
      TestBackends(link: () => link).sessionsWith(
        grblHal: BackendParts(
          messageParser: GrblHalBackendParser(
            GrblMessageParser(GrblRealtimeReportParser()),
            FakeAlarmErrorMetadataRepository(),
            link: link,
            pendantMode: () => null,
          ),
        ),
      ),
    );
    addTearDown(parser.dispose);

    final emitted = <String>[];
    final sub = parser.consoleMessages.listen((m) => emitted.add(m.value));

    // On a grblHAL link the line goes to the grblHAL parser.
    parser.parse(
      const ControllerMessage(
        content: 'error:20',
        type: ControllerMessageType.error,
      ),
    );
    // On a LinuxCNC link the frame goes to the LinuxCNC parser.
    link
      ..emit(const CncDisconnected())
      ..emit(
        const CncConnected(
          url: FakeConnectionStateProvider.openedUrl,
          machineStatus: MachineStatus.idle,
          backend: ControllerBackend.linuxCnc,
        ),
      );
    parser.parse(
      ControllerMessage(
        content: jsonEncode(LinuxCncScenarios.withErrors().toProto3Json()),
        type: ControllerMessageType.other,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    // grbl's raw error line plus LinuxCNC's two drained messages.
    expect(
      emitted,
      containsAll(<String>[
        'error:20',
        'joint 1 on limit switch error',
        'Probe tripped during non-probe move.',
      ]),
    );
  });
}
