import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide MachineConfiguration, Result;
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:test/test.dart';

/// One backend's wire messages for the facts the contract asserts.
class ParserContractMessages {
  const ParserContractMessages({
    required this.idleStatus,
    required this.idleMachinePosition,
    required this.buildInfo,
    required this.controllerVersion,
    required this.foreignStatus,
  });

  /// A status message reporting an idle machine at [idleMachinePosition].
  final String idleStatus;
  final Point idleMachinePosition;

  /// The message a controller reports its build with, naming
  /// [controllerVersion].
  final String buildInfo;
  final String controllerVersion;

  /// A status message in another backend's wire format.
  final String foreignStatus;
}

/// What a caller above the seam may rely on from any
/// [BackendMessageParser], whichever backend it serves.
void backendMessageParserContract(
  String backendName,
  BackendMessageParser Function() create,
  ParserContractMessages messages,
) {
  /// @spec §spec:seam-correctness-testing — one parser contract, run by
  /// every backend's parser.
  group('BackendMessageParser contract: $backendName', () {
    late BackendMessageParser parser;

    setUp(() => parser = create());

    List<MachineUpdate> parse(String content) => parser.parse(
      ControllerMessage(content: content, type: ControllerMessageType.other),
    );

    test('an idle status message yields one idle StatusUpdate', () {
      final status = parse(messages.idleStatus).whereType<StatusUpdate>();

      expect(status, hasLength(1));
      expect(status.single.status, MachineStatus.idle);
      expect(status.single.safetyState, const SafetyOk());
      expect(status.single.activityState, const ActivityIdle());
    });

    test('a status message reports the machine position it carries', () {
      final coordinates = parse(
        messages.idleStatus,
      ).whereType<CoordinateUpdate>();

      expect(coordinates, isNotEmpty);
      expect(coordinates.last.machinePosition, messages.idleMachinePosition);
    });

    test('a build message yields system info naming the version', () {
      final info = parse(messages.buildInfo).whereType<SystemInfoUpdate>();

      expect(info, hasLength(1));
      expect(
        info.single.systemInfo.values,
        contains(contains(messages.controllerVersion)),
      );
    });

    test('the same status message parses to the same updates each time', () {
      final first = parse(messages.idleStatus);
      final second = parse(messages.idleStatus);

      expect(second, first);
    });

    test('another backend\'s status message yields no machine state', () {
      final updates = parse(messages.foreignStatus);

      expect(updates.whereType<StatusUpdate>(), isEmpty);
      expect(updates.whereType<CoordinateUpdate>(), isEmpty);
    });

    test('a message no controller sends is reported as unrecognized', () {
      const content = 'not a controller message';

      expect(parse(content), const [
        UnrecognizedMessageUpdate(content: content),
      ]);
    });

    test('the console stream takes more than one listener', () {
      // The console and the routing parser both listen to it.
      expect(parser.consoleMessages.isBroadcast, isTrue);
    });
  });
}

String _wire(Object message) => jsonEncode((message as dynamic).toProto3Json());

const String _linuxCncVersion = '2.9.8';
const String _grblVersion = '1.1f.20250131';

final String _linuxCncIdleStatus = _wire(LinuxCncScenarios.idle());
const String _grblIdleStatus = '<Idle|MPos:1.000,2.000,3.000|FS:0,0>';

void main() {
  backendMessageParserContract(
    'grblHAL',
    () {
      final parser = GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        FakeAlarmErrorMetadataRepository(),
        link: FakeConnectionStateProvider.opened(),
        pendantMode: () => null,
      );
      addTearDown(parser.dispose);
      return parser;
    },
    ParserContractMessages(
      idleStatus: _grblIdleStatus,
      idleMachinePosition: Point.create(x: 1, y: 2, z: 3),
      buildInfo: '[VER:$_grblVersion:]',
      controllerVersion: _grblVersion,
      foreignStatus: _linuxCncIdleStatus,
    ),
  );

  backendMessageParserContract(
    'LinuxCNC',
    () => LinuxCncBackendParser(link: FakeConnectionStateProvider.opened()),
    ParserContractMessages(
      idleStatus: _linuxCncIdleStatus,
      // The pose `LinuxCncScenarios.idle` reports.
      idleMachinePosition: Point.create(x: -12.5, y: -3.25, z: -40),
      buildInfo: _wire(
        lcnc.BridgeHello(
          type: 'hello',
          server: 'linuxcnc-ws',
          serverVersion: '0.1.0',
          linuxcncVersion: _linuxCncVersion,
          protocolVersions: [1],
        ),
      ),
      controllerVersion: _linuxCncVersion,
      foreignStatus: _grblIdleStatus,
    ),
  );
}
