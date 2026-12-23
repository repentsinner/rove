import 'dart:convert';

import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';
import 'package:linuxcnc_protocol/testing.dart';
import 'package:test/test.dart';

/// Fixed so a failure replays: the failure names its seed and position.
const List<int> _seeds = [1, 2, 3, 5, 8, 13, 21, 34];
const int _inputsPerSeed = 2500;

/// Inputs at the edges of a bridge frame, checked on every run whatever
/// the seeds generate.
const List<String> _edgeCases = [
  '',
  ' ',
  '{',
  '}',
  '{}',
  '[]',
  'null',
  '0',
  '"status"',
  '{"type":null}',
  '{"type":1}',
  '{"type":[]}',
  '{"type":{}}',
  '{"type":"status"}',
  '{"type":"status","stat":null}',
  '{"type":"status","stat":[]}',
  '{"type":"status","stat":{"joint":{}}}',
  '{"type":"status","stat":{"actual_position":"x"}}',
  '{"type":"status","errors":[null]}',
  '{"type":"status","sampled_values":[]}',
  '{"type":"hello","protocol_versions":"1"}',
  '{"type":"hello","protocol_versions":[1.5]}',
  '{"type":"hello","protocol_versions":[99999999999999999999]}',
  '{"type":"command_ack","serial":-1}',
  '{"type":"command_ack","serial":4294967296}',
  '{"type":"error","error":{}}',
  '{"type":"unknown"}',
];

void main() {
  /// @spec §spec:seam-correctness-testing — the bridge frame parser returns
  /// for any input string and never throws.
  group('LinuxCncMessageParser is total', () {
    final realLines = LinuxCncScenarios.wireFrames();
    final parsers = <String, void Function(String)>{
      'parse': LinuxCncMessageParser.parse,
      'looksLikeBridgeFrame': LinuxCncMessageParser.looksLikeBridgeFrame,
    };

    for (final MapEntry(key: name, value: parse) in parsers.entries) {
      test('$name returns for every edge case', () {
        final thrown = <String>[];
        for (final input in _edgeCases) {
          try {
            parse(input);
          } on Object catch (error) {
            thrown.add('${HostileInputs.describe(input)} threw $error');
          }
        }

        expect(thrown, isEmpty);
      });

      for (final seed in _seeds) {
        test('$name returns for every input of seed $seed', () {
          final failure = HostileInputs.firstThrow(
            parse,
            seed: seed,
            count: _inputsPerSeed,
            realLines: realLines,
          );

          expect(failure, isNull, reason: failure);
        });
      }
    }
  });

  /// @spec §spec:seam-correctness-testing — input that is not a bridge
  /// frame parses to null, the parser's not-recognized result.
  group('unrecognized bridge input', () {
    test('every real frame parses, so the damage is what gets tested', () {
      final unparsed = LinuxCncScenarios.wireFrames().where(
        (frame) => LinuxCncMessageParser.parse(frame) == null,
      );

      expect(unparsed, isEmpty);
    });

    test('a frame with an unknown type parses to null', () {
      expect(LinuxCncMessageParser.parse('{"type":"unknown"}'), isNull);
    });
  });

  /// @spec §spec:seam-correctness-testing — a failing input replays from
  /// its seed.
  group('HostileInputs', () {
    test('generates the same sequence for the same seed', () {
      List<String> sequence() => HostileInputs(
        _seeds.first,
        realLines: LinuxCncScenarios.wireFrames(),
      ).take(_inputsPerSeed).toList();

      expect(sequence(), sequence());
    });

    test('mistypes a value while keeping a frame valid JSON', () {
      final frames = LinuxCncScenarios.wireFrames();
      final inputs = HostileInputs(
        _seeds.first,
        realLines: frames,
      ).take(_inputsPerSeed);

      // Valid JSON objects that are not the frames they came from: the
      // inputs that reach the parser's type handling.
      final mistyped = inputs.where(
        (input) =>
            !frames.contains(input) && input.startsWith('{') && _isJson(input),
      );

      expect(mistyped, isNotEmpty);
    });
  });
}

bool _isJson(String input) {
  try {
    jsonDecode(input);
    return true;
  } on FormatException {
    return false;
  }
}
