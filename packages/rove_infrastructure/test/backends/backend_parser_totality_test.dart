import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide MachineConfiguration, Result;
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser, UnknownMessageResult;
import 'package:grblhal_protocol/testing.dart' show grblSampleLines;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_infrastructure/src/backends/session_message_parser.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

/// Fixed so a failure replays: the failure names its seed and position.
const List<int> _seeds = [1, 2, 3, 5, 8, 13, 21, 34];
const int _inputsPerSeed = 2500;

GrblHalBackendParser _grblParser() {
  final parser = GrblHalBackendParser(
    GrblMessageParser(GrblRealtimeReportParser()),
    FakeAlarmErrorMetadataRepository(),
    link: FakeConnectionStateProvider.opened(),
    pendantMode: () => null,
  );
  addTearDown(parser.dispose);
  return parser;
}

SessionMessageParser _routingParser() {
  final link = FakeConnectionStateProvider.opened();
  final parser = SessionMessageParser(
    TestBackends(
      link: () => link,
    ).sessionsWith(grblHal: BackendParts(messageParser: _grblParser())),
  );
  addTearDown(parser.dispose);
  return parser;
}

/// A message as the seam delivers it. Console echo is on by default, so
/// the parser's console path runs for every input too.
ControllerMessage _message(String content) =>
    ControllerMessage(content: content, type: ControllerMessageType.other);

void main() {
  final bridgeFrames = LinuxCncScenarios.wireFrames();
  final parsers =
      <String, (BackendMessageParser Function(), List<String> realLines)>{
        'GrblHalBackendParser': (_grblParser, grblSampleLines),
        'LinuxCncBackendParser': (
          () =>
              LinuxCncBackendParser(link: FakeConnectionStateProvider.opened()),
          bridgeFrames,
        ),
        'SessionMessageParser': (
          _routingParser,
          [...grblSampleLines, ...bridgeFrames],
        ),
      };

  /// @spec §spec:seam-correctness-testing — a backend parser returns for
  /// any input string and never throws.
  group('backend parsers are total', () {
    for (final MapEntry(key: name, value: (create, realLines))
        in parsers.entries) {
      for (final seed in _seeds) {
        test('$name returns for every input of seed $seed', () {
          // One parser for the whole sequence, as on a live connection:
          // what one message leaves behind shall not make the next throw.
          final parser = create();
          final failure = HostileInputs.firstThrow(
            (input) => parser.parse(_message(input)),
            seed: seed,
            count: _inputsPerSeed,
            realLines: realLines,
          );

          expect(failure, isNull, reason: failure);
        });
      }
    }
  });

  /// @spec §spec:seam-correctness-testing — input a backend parser does
  /// not recognize surfaces as an unrecognized-message result.
  group('unrecognized input is reported, not dropped', () {
    /// The inputs of [seed] whose result disagrees with [unrecognized]: an
    /// unrecognized input shall yield exactly one
    /// [UnrecognizedMessageUpdate] carrying it, and a recognized one none.
    List<String> misreported(
      BackendMessageParser parser, {
      required int seed,
      required List<String> realLines,
      required bool Function(String input) unrecognized,
    }) => [
      for (final input in HostileInputs(
        seed,
        realLines: realLines,
      ).take(_inputsPerSeed))
        if (!_reportsAsExpected(
          parser.parse(_message(input)),
          input,
          unrecognized: unrecognized(input),
        ))
          HostileInputs.describe(input),
    ];

    for (final seed in _seeds) {
      test('grblHAL reports every unknown line of seed $seed', () {
        final protocolParser = GrblMessageParser(GrblRealtimeReportParser());
        final misreportedInputs = misreported(
          _grblParser(),
          seed: seed,
          realLines: grblSampleLines,
          unrecognized: (input) {
            final result = protocolParser.parseMessage(content: input);
            return result.isFailure || result.value is UnknownMessageResult;
          },
        );

        expect(misreportedInputs, isEmpty);
      });

      test('LinuxCNC reports every non-frame of seed $seed', () {
        final misreportedInputs = misreported(
          LinuxCncBackendParser(link: FakeConnectionStateProvider.opened()),
          seed: seed,
          realLines: bridgeFrames,
          unrecognized: (input) =>
              lcnc.LinuxCncMessageParser.parse(input) == null,
        );

        expect(misreportedInputs, isEmpty);
      });
    }
  });
}

bool _reportsAsExpected(
  List<MachineUpdate> updates,
  String input, {
  required bool unrecognized,
}) {
  final reports = updates.whereType<UnrecognizedMessageUpdate>().toList();
  if (!unrecognized) return reports.isEmpty;
  return updates.length == 1 &&
      reports.length == 1 &&
      reports.single.content == input;
}
