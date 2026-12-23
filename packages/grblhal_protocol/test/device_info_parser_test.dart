import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('DeviceInfoParser', () {
    test('parses GrblHAL welcome banner', () {
      final info = DeviceInfoParser.tryParse('GrblHAL 1.1f [FlexiHAL]');
      expect(info, isNotNull);
      expect(info!.firmware, 'GrblHAL');
      expect(info.version, '1.1f');
      expect(info.displayString, 'GrblHAL 1.1f');
    });

    test('parses standard Grbl welcome banner', () {
      final info = DeviceInfoParser.tryParse("Grbl 1.1f ['\$' for help]");
      expect(info, isNotNull);
      expect(info!.firmware, 'Grbl');
      expect(info.version, '1.1f');
      expect(info.displayString, 'Grbl 1.1f');
    });

    test('parses VER build info with board', () {
      final info = DeviceInfoParser.tryParse(
        '[VER:1.1f.20210716:Nucleo-F401RE]',
      );
      expect(info, isNotNull);
      expect(info!.version, '1.1f.20210716');
      expect(info.board, 'Nucleo-F401RE');
      expect(info.displayString, '1.1f.20210716 (Nucleo-F401RE)');
    });

    test('parses VER build info without board', () {
      final info = DeviceInfoParser.tryParse('[VER:1.1f.20210716]');
      expect(info, isNotNull);
      expect(info!.version, '1.1f.20210716');
      expect(info.board, isNull);
      expect(info.displayString, '1.1f.20210716');
    });

    test('returns null for non-device-info messages', () {
      expect(DeviceInfoParser.tryParse('ok'), isNull);
      expect(DeviceInfoParser.tryParse('<Idle|MPos:0,0,0>'), isNull);
      expect(DeviceInfoParser.tryParse('[PLUGIN:Spindle]'), isNull);
      expect(DeviceInfoParser.tryParse('error:1'), isNull);
    });

    test('parses case-insensitive GrblHAL banner', () {
      final info = DeviceInfoParser.tryParse('grblHAL 1.1f');
      expect(info, isNotNull);
      expect(info!.firmware, 'GrblHAL');
    });
  });
}
