import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:grblhal_protocol/testing.dart';
import 'package:test/test.dart';

/// Fixed so a failure replays: the failure names its seed and position.
const List<int> _seeds = [1, 2, 3, 5, 8, 13, 21, 34];
const int _inputsPerSeed = 2500;

/// Inputs at the edges of each message shape, checked on every run
/// whatever the seeds generate.
const List<String> _edgeCases = [
  '',
  ' ',
  '\n',
  '<',
  '>',
  '<>',
  '<|>',
  '<:>',
  '<Idle',
  '<Idle|',
  '<Idle|MPos:>',
  '<Idle|MPos:,,>',
  '<Idle|Bf:>',
  '<Idle|FS:>',
  '<Idle|Ov:,,>',
  '<Idle|WCS:G>',
  '<Idle|Pn:|A:>',
  '[',
  ']',
  '[]',
  '[:]',
  '[GC:]',
  '[PRB:]',
  '[PRB::]',
  '[TLO:]',
  '[G54:]',
  '[G:1,2,3]',
  '[VER:]',
  '[VER]',
  '[OPT:]',
  '[OPT',
  '[NEWOPT:]',
  '[AXS:]',
  '[SETTING:]',
  '[SETTING:|||||||||]',
  '[SETTINGGROUP:||]',
  '[ALARMCODE:]',
  '[ERRORCODE:|]',
  '[MSG',
  r'$',
  r'$=',
  r'$0=',
  r'$=0',
  r'$99999999999999999999=1',
  'error:',
  'error:x',
  'error:99999999999999999999',
  'ALARM:',
  'ALARM:-1',
  'Grbl',
  'GrblHAL ',
];

/// Every bracketed line cut short straight after its colon, as a reset
/// cuts a line the controller was writing.
final List<String> _cutAfterColon = [
  for (final prefix in GrblMessagePrefix.values) '[${prefix.prefix}:',
];

void main() {
  /// @spec §spec:seam-correctness-testing — the grblHAL protocol parsers
  /// return for any input string and never throw.
  group('grblHAL protocol parsers are total', () {
    final parsers = <String, void Function(String)>{
      'GrblMessageParser.parseMessage': (input) {
        // A fresh parser per input: a throw shall not depend on what an
        // earlier input left behind.
        GrblMessageParser(GrblRealtimeReportParser())
          ..parseMessage(content: input)
          ..consumePendingRealtimeReport();
      },
      'GrblRealtimeReportParser.parseRealtimeReport':
          GrblRealtimeReportParser().parseRealtimeReport,
      'GrblStringMessage.classify': GrblStringMessage.classify,
      'DeviceInfoParser.tryParse': DeviceInfoParser.tryParse,
      'GrblPin.tryParse': GrblPin.tryParse,
      'GrblPinState.tryParse': GrblPinState.tryParse,
      'SettingMetadata.parseFromExtendedLine':
          SettingMetadata.parseFromExtendedLine,
      'SettingGroup.parseFromGroupLine': SettingGroup.parseFromGroupLine,
    };

    for (final MapEntry(key: name, value: parse) in parsers.entries) {
      test('$name returns for every edge case', () {
        final thrown = <String>[];
        for (final input in [..._edgeCases, ..._cutAfterColon]) {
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
            realLines: grblSampleLines,
          );

          expect(failure, isNull, reason: failure);
        });
      }
    }

    test('a parser returns for a whole hostile session', () {
      // One parser across the sequence: state an input leaves behind shall
      // not make a later input throw.
      final parser = GrblMessageParser(GrblRealtimeReportParser());
      final failure = HostileInputs.firstThrow(
        (input) {
          parser
            ..parseMessage(content: input)
            ..consumePendingRealtimeReport();
        },
        seed: _seeds.first,
        count: _inputsPerSeed,
        realLines: grblSampleLines,
      );

      expect(failure, isNull, reason: failure);
    });
  });

  /// @spec §spec:seam-correctness-testing — unrecognized grblHAL input
  /// surfaces as an explicit result.
  group('unrecognized grblHAL input', () {
    test('parses to an unknown-message result carrying the input', () {
      const input = 'not a grblHAL line';
      final result = GrblMessageParser(
        GrblRealtimeReportParser(),
      ).parseMessage(content: input);

      expect(
        result.value,
        isA<UnknownMessageResult>().having(
          (unknown) => unknown.content,
          'content',
          input,
        ),
      );
    });
  });

  /// @spec §spec:seam-correctness-testing — a bracketed line a reset cut
  /// short is no message of its kind.
  group('a bracketed line cut before its closing bracket', () {
    for (final input in ['[MSG:', '[MSG:Disab', '[GC:', '[GC:G0 G54']) {
      test('"$input" parses to an unknown-message result', () {
        final result = GrblMessageParser(
          GrblRealtimeReportParser(),
        ).parseMessage(content: input);

        expect(
          result.value,
          isA<UnknownMessageResult>().having(
            (unknown) => unknown.content,
            'content',
            input,
          ),
        );
      });
    }
  });

  /// @spec §spec:seam-correctness-testing — a failing input replays from
  /// its seed.
  group('HostileInputs', () {
    test('generates the same sequence for the same seed', () {
      List<String> sequence() => HostileInputs(
        _seeds.first,
        realLines: grblSampleLines,
      ).take(_inputsPerSeed).toList();

      expect(sequence(), sequence());
    });

    test('reports the seed, position, and input of the first throw', () {
      const position = 7;
      var calls = 0;
      final failure = HostileInputs.firstThrow(
        (input) {
          if (calls++ == position) throw const FormatException('boom');
        },
        seed: _seeds.first,
        count: _inputsPerSeed,
        realLines: grblSampleLines,
      );
      final input = HostileInputs(
        _seeds.first,
        realLines: grblSampleLines,
      ).take(position + 1).last;

      expect(failure, contains('seed ${_seeds.first}, input $position'));
      expect(failure, contains('FormatException: boom'));
      expect(failure, contains(HostileInputs.describe(input)));
    });

    test('describes unprintable code units as escapes', () {
      const tab = 0x09;
      const delete = 0x7f;
      final input = String.fromCharCodes([tab, 'x'.codeUnitAt(0), delete]);

      expect(HostileInputs.describe(input), r'\u0009x\u007f');
    });
  });
}
