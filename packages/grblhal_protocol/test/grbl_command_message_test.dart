import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:protocol — GrblCommandMessage encodes real-time and text commands
  group('GrblCommandMessage', () {
    group('GrblStatusRequest', () {
      test('should be a real-time command with correct raw bytes', () {
        const command = GrblStatusRequest();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.isTextCommand, isFalse);
        expect(command.toRawBytes(), equals([0x80]));
        expect(command.toGrblString(), isNull);
      });

      test('should have correct string representation', () {
        const command = GrblStatusRequest();
        expect(command.toString(), equals('GrblStatusRequest()'));
      });
    });

    group('GrblSettingsRequest', () {
      test('should be a text command with correct string format', () {
        const command = GrblSettingsRequest();

        expect(command.isTextCommand, isTrue);
        expect(command.isRealTimeCommand, isFalse);
        expect(command.toGrblString(), equals('\$\$'));
        expect(command.toRawBytes(), isNull);
      });

      test('should have correct string representation', () {
        const command = GrblSettingsRequest();
        expect(command.toString(), equals('GrblSettingsRequest()'));
      });
    });

    group('GrblBuildInfoRequest', () {
      test('should be a text command with correct string format', () {
        const command = GrblBuildInfoRequest();

        expect(command.isTextCommand, isTrue);
        expect(command.isRealTimeCommand, isFalse);
        expect(command.toGrblString(), equals('\$I'));
        expect(command.toRawBytes(), isNull);
      });
    });

    group('GrblFixtureOffsetsRequest', () {
      test('should be a text command rendering \$#', () {
        const command = GrblFixtureOffsetsRequest();

        expect(command.isTextCommand, isTrue);
        expect(command.isRealTimeCommand, isFalse);
        expect(command.toGrblString(), equals('\$#'));
        expect(command.toRawBytes(), isNull);
      });

      test('should have correct string representation', () {
        const command = GrblFixtureOffsetsRequest();
        expect(command.toString(), equals('GrblFixtureOffsetsRequest()'));
      });
    });

    group('GrblSettingUpdate', () {
      test('should format setting update correctly', () {
        const command = GrblSettingUpdate(settingNumber: 10, value: '511');

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('\$10=511'));
        expect(command.toString(), equals('GrblSettingUpdate(\$10=511)'));
      });

      test('should be equal when parameters match', () {
        const command1 = GrblSettingUpdate(settingNumber: 10, value: '511');
        const command2 = GrblSettingUpdate(settingNumber: 10, value: '511');
        const command3 = GrblSettingUpdate(settingNumber: 11, value: '511');

        expect(command1, equals(command2));
        expect(command1, isNot(equals(command3)));
      });
    });

    group('GrblSettingQuery', () {
      test('should format setting query correctly', () {
        const command = GrblSettingQuery(10);

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('\$10'));
        expect(command.toString(), equals('GrblSettingQuery(\$10)'));
      });
    });

    group('GrblExtensionSettingsRequest', () {
      test('should format extension settings request correctly', () {
        const command = GrblExtensionSettingsRequest(
          GrblExtensionCode.settingsMetadata,
        );

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('\$ES'));
        expect(
          command.toString(),
          equals('GrblExtensionSettingsRequest(\$ES)'),
        );
      });

      test('should support all extension codes', () {
        const testCases = {
          GrblExtensionCode.settingsMetadata: 'ES',
          GrblExtensionCode.settingsGroups: 'EG',
          GrblExtensionCode.alarmMetadata: 'EA',
          GrblExtensionCode.errorMetadata: 'EE',
          GrblExtensionCode.alarmGroups: 'EAG',
          GrblExtensionCode.errorGroups: 'EEG',
        };

        for (final entry in testCases.entries) {
          final command = GrblExtensionSettingsRequest(entry.key);
          expect(
            command.toGrblString(),
            equals('\$${entry.value}'),
            reason: 'Failed for ${entry.key}',
          );
        }
      });
    });

    group('Real-time Commands', () {
      test('GrblFeedHoldCommand should use correct real-time byte', () {
        const command = GrblFeedHoldCommand();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.toRawBytes(), equals([0x21])); // '!' ASCII
        expect(command.toGrblString(), isNull);
      });

      test('GrblCycleStartCommand should use correct real-time byte', () {
        const command = GrblCycleStartCommand();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.toRawBytes(), equals([0x7E])); // '~' ASCII
        expect(command.toGrblString(), isNull);
      });

      test('GrblSoftResetCommand should use correct real-time byte', () {
        const command = GrblSoftResetCommand();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.toRawBytes(), equals([0x18])); // Ctrl-X ASCII
        expect(command.toGrblString(), isNull);
      });

      test('GrblJogCancelCommand should use correct real-time byte', () {
        const command = GrblJogCancelCommand();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.toRawBytes(), equals([0x85])); // Jog cancel ASCII
        expect(command.toGrblString(), isNull);
      });

      test('GrblCompleteReportCommand should use correct real-time byte', () {
        const command = GrblCompleteReportCommand();

        expect(command.isRealTimeCommand, isTrue);
        expect(command.toRawBytes(), equals([0x87]));
        expect(command.toGrblString(), isNull);
      });
    });

    group('System Commands', () {
      test('GrblUnlockCommand should format correctly', () {
        const command = GrblUnlockCommand();

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('\$X'));
      });

      test('GrblHomingCommand should format correctly', () {
        const command = GrblHomingCommand();

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('\$H'));
      });

      test('GrblSystemCommand should format generic command correctly', () {
        const command = GrblSystemCommand('M114');

        expect(command.isTextCommand, isTrue);
        expect(command.toGrblString(), equals('M114'));
        expect(command.toString(), equals('GrblSystemCommand(M114)'));
      });
    });

    group('Sealed Class Hierarchy', () {
      test('real-time commands should inherit from GrblRealtimeCommand', () {
        const statusRequest = GrblStatusRequest();
        const jogCancel = GrblJogCancelCommand();
        const softReset = GrblSoftResetCommand();

        expect(
          statusRequest,
          isA<GrblRealtimeCommand>().having(
            (c) => c.isRealTimeCommand,
            'isRealTimeCommand',
            isTrue,
          ),
        );
        expect(
          jogCancel,
          isA<GrblRealtimeCommand>().having(
            (c) => c.isRealTimeCommand,
            'isRealTimeCommand',
            isTrue,
          ),
        );
        expect(
          softReset,
          isA<GrblRealtimeCommand>().having(
            (c) => c.isRealTimeCommand,
            'isRealTimeCommand',
            isTrue,
          ),
        );
      });

      test('buffered commands should inherit from GrblBufferedCommand', () {
        const settingsRequest = GrblSettingsRequest();
        const homingCommand = GrblHomingCommand();
        const systemCommand = GrblSystemCommand('G1 X10');

        expect(
          settingsRequest,
          isA<GrblBufferedCommand>().having(
            (c) => c.isTextCommand,
            'isTextCommand',
            isTrue,
          ),
        );
        expect(
          homingCommand,
          isA<GrblBufferedCommand>().having(
            (c) => c.isTextCommand,
            'isTextCommand',
            isTrue,
          ),
        );
        expect(
          systemCommand,
          isA<GrblBufferedCommand>().having(
            (c) => c.isTextCommand,
            'isTextCommand',
            isTrue,
          ),
        );
      });

      test('real-time commands should never provide text format', () {
        const realtimeCommands = [
          GrblStatusRequest(),
          GrblJogCancelCommand(),
          GrblFeedHoldCommand(),
          GrblCycleStartCommand(),
          GrblSoftResetCommand(),
          GrblCompleteReportCommand(),
        ];

        for (final command in realtimeCommands) {
          expect(
            command.toGrblString(),
            isNull,
            reason: '${command.runtimeType} should not provide text format',
          );
          expect(
            command.toRawBytes(),
            isNotNull,
            reason: '${command.runtimeType} should provide raw bytes',
          );
        }
      });

      test('buffered commands should never provide raw bytes format', () {
        const bufferedCommands = [
          GrblSettingsRequest(),
          GrblHomingCommand(),
          GrblUnlockCommand(),
          GrblSystemCommand('G1 X10'),
          GrblExtensionSettingsRequest(GrblExtensionCode.settingsMetadata),
        ];

        for (final command in bufferedCommands) {
          expect(
            command.toGrblString(),
            isNotNull,
            reason: '${command.runtimeType} should provide text format',
          );
          expect(
            command.toRawBytes(),
            isNull,
            reason: '${command.runtimeType} should not provide raw bytes',
          );
        }
      });
    });

    group('Equality', () {
      test('identical commands should be equal', () {
        const command1 = GrblStatusRequest();
        const command2 = GrblStatusRequest();

        expect(command1, equals(command2));
        expect(command1.hashCode, equals(command2.hashCode));
      });

      test('different command types should not be equal', () {
        const statusRequest = GrblStatusRequest();
        const settingsRequest = GrblSettingsRequest();

        expect(statusRequest, isNot(equals(settingsRequest)));
      });
    });
  });
}
