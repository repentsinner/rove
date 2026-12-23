import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec 5.2 -- GrblMessageParser routes parsed messages to domain handlers
  group('GrblMessageParser', () {
    late GrblMessageParser parser;
    late GrblRealtimeReportParser realtimeParser;

    setUp(() {
      realtimeParser = GrblRealtimeReportParser();
      parser = GrblMessageParser(realtimeParser);
    });

    group('parseMessage', () {
      test('successfully parses valid status message', () {
        // Arrange
        const message =
            '<Idle|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final messageResult = result.value;
        expect(messageResult.type, equals(GrblMessageResultType.statusUpdate));

        final statusResult = messageResult as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.idle));
      });

      test('successfully parses run status message', () {
        // Arrange
        const message =
            '<Run|MPos:10.000,5.000,2.500|WPos:10.000,5.000,2.500|FS:500,8000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.running));
      });

      test('successfully parses hold status message', () {
        // Arrange
        const message =
            '<Hold:0|MPos:5.000,3.000,1.000|WPos:5.000,3.000,1.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.hold));
      });

      test('successfully parses jog status message', () {
        // Arrange
        const message =
            '<Jog|MPos:1.000,2.000,0.000|WPos:1.000,2.000,0.000|FS:300,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.jogging));
      });

      test('successfully parses alarm status message', () {
        // Arrange
        const message = '<Alarm|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.alarm));
      });

      test('successfully parses door status message', () {
        // Arrange
        const message =
            '<Door:1|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.door));
      });

      test('successfully parses check status message', () {
        // Arrange
        const message =
            '<Check|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.check));
      });

      test('successfully parses home status message', () {
        // Arrange
        const message =
            '<Home|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.homing));
      });

      test('successfully parses sleep status message', () {
        // Arrange
        const message = '<Sleep|WPos:0.000,0.000,0.000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.sleep));
      });

      test('handles unknown status gracefully', () {
        // Arrange
        const message =
            '<UnknownStatus|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.unknown));
      });
    });

    group('coordinate parsing from status messages', () {
      test(
        'extracts coordinates from status message with both MPos and WPos',
        () {
          // Arrange
          const message =
              '<Idle|MPos:10.000,5.000,2.500|WPos:1.000,2.000,0.500|FS:0,0>';

          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue);
          final statusResult = result.value as StatusUpdateResult;
          expect(statusResult.status, equals(MachineStatus.idle));

          // Check for pending realtime report (unified coordinate path)
          final report = parser.consumePendingRealtimeReport();
          expect(report, isNotNull);
          expect(report!.machinePosition, isNotNull);
          expect(report.workPosition, isNotNull);
          expect(report.machinePosition!.x, equals(10.0));
          expect(report.machinePosition!.y, equals(5.0));
          expect(report.machinePosition!.z, equals(2.5));
          expect(report.workPosition!.x, equals(1.0));
          expect(report.workPosition!.y, equals(2.0));
          expect(report.workPosition!.z, equals(0.5));
        },
      );

      test('extracts coordinates from status message with only MPos', () {
        // Arrange
        const message = '<Run|MPos:15.000,25.000,35.000|FS:500,8000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.running));

        // Check for pending realtime report
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.machinePosition, isNotNull);
        expect(report.workPosition, isNull);
        expect(report.machinePosition!.x, equals(15.0));
        expect(report.machinePosition!.y, equals(25.0));
        expect(report.machinePosition!.z, equals(35.0));
      });

      test('extracts coordinates from status message with only WPos', () {
        // Arrange
        const message = '<Hold:0|WPos:7.500,8.250,1.000|FS:0,0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.hold));

        // Check for pending realtime report
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.machinePosition, isNull);
        expect(report.workPosition, isNotNull);
        expect(report.workPosition!.x, equals(7.5));
        expect(report.workPosition!.y, equals(8.25));
        expect(report.workPosition!.z, equals(1.0));
      });

      test('handles 2D coordinates (missing Z) gracefully', () {
        // Arrange
        const message = '<Idle|MPos:10.000,5.000|WPos:1.000,2.000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);

        // Check for pending realtime report
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.machinePosition, isNotNull);
        expect(report.workPosition, isNotNull);
        expect(report.machinePosition!.x, equals(10.0));
        expect(report.machinePosition!.y, equals(5.0));
        expect(report.machinePosition!.z, equals(0.0)); // Default Z
        expect(report.workPosition!.x, equals(1.0));
        expect(report.workPosition!.y, equals(2.0));
        expect(report.workPosition!.z, equals(0.0)); // Default Z
      });

      test('handles malformed coordinate data gracefully', () {
        // Arrange
        const message = '<Idle|MPos:invalid,data|WPos:1.0,2.0,3.0>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.idle));

        // Check for pending realtime report
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.machinePosition, isNull); // Invalid MPos should be null
        expect(report.workPosition, isNotNull); // Valid WPos should be parsed
        expect(report.workPosition!.x, equals(1.0));
        expect(report.workPosition!.y, equals(2.0));
        expect(report.workPosition!.z, equals(3.0));
      });

      test(
        'returns null coordinates for status messages without coordinate data',
        () {
          // Arrange
          const message = '<Idle|FS:0,0>';

          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue);
          final statusResult = result.value as StatusUpdateResult;
          expect(statusResult.status, equals(MachineStatus.idle));

          // Realtime report exists but has no coordinates
          final report = parser.consumePendingRealtimeReport();
          expect(report, isNotNull);
          expect(report!.machinePosition, isNull);
          expect(report.workPosition, isNull);
        },
      );

      test(
        'consumePendingRealtimeReport returns null after being called once',
        () {
          // Arrange
          const message =
              '<Idle|MPos:10.000,5.000,2.500|WPos:1.000,2.000,0.500>';

          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue);

          // First call should return report
          final firstCall = parser.consumePendingRealtimeReport();
          expect(firstCall, isNotNull);

          // Second call should return null
          final secondCall = parser.consumePendingRealtimeReport();
          expect(secondCall, isNull);
        },
      );

      test('clears pending report on new message parse', () {
        // Arrange
        const firstMessage = '<Idle|MPos:10.000,5.000,2.500>';
        const secondMessage = '<Run|FS:500,8000>'; // No coordinates

        // Act - Parse first message
        parser.parseMessage(content: firstMessage);

        // Act - Parse second message (should clear pending report)
        final result = parser.parseMessage(content: secondMessage);

        // Assert
        expect(result.isSuccess, isTrue);

        // Realtime report should be from second message (no coordinates)
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.machinePosition, isNull);
        expect(report.workPosition, isNull);
      });
    });

    group('configuration message parsing', () {
      test('recognizes configuration messages', () {
        // Arrange
        const message = r'$0=10';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.configurationSettingReceived),
        );
        final settingResult = result.value as ConfigurationSettingResult;
        expect(settingResult.settingNumber, equals(0));
        expect(settingResult.value, equals('10'));
      });

      test('recognizes travel limit configuration messages', () {
        // Arrange
        const message = r'$130=200.000';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.configurationSettingReceived),
        );
        final settingResult = result.value as ConfigurationSettingResult;
        expect(settingResult.settingNumber, equals(130));
        expect(settingResult.value, equals('200.000'));
      });
    });

    group('welcome message parsing', () {
      test('detects Grbl welcome message', () {
        // Arrange
        const message = 'Grbl 1.1f [\'\$\' for help]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.firmwareWelcomeReceived),
        );
        final welcomeResult = result.value as FirmwareWelcomeWithVersion;
        expect(welcomeResult.firmwareVersion, equals('Grbl 1.1f'));
      });

      test('detects grblHAL with version information', () {
        // Arrange
        const message = 'grblHAL 1.1f.20210716 [\'\$\' for help]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.grblHalDetected),
        );
        final grblResult = result.value as GrblHalDetectedResult;
        expect(grblResult.version, equals('GrblHAL 1.1f'));
      });
    });

    group('error message parsing', () {
      test('recognizes error messages', () {
        // Arrange
        const message = 'error:9';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.errorAdded));
        final errorResult = result.value as ErrorAddedResult;
        expect(errorResult.errorCode, equals(9));
      });

      test('recognizes alarm messages', () {
        // Arrange
        const message = 'ALARM:1';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.alarmAdded));
        final alarmResult = result.value as AlarmAddedResult;
        expect(alarmResult.alarmCode, equals(1));
      });

      test('recognizes grblHAL ALARMCODE messages', () {
        // Arrange
        const message =
            '[ALARMCODE:1||Hard limit has been triggered. Machine position is likely lost due to sudden halt. Re-homing is highly recommended.]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.alarmAdded));
        final alarmResult = result.value as AlarmAddedResult;
        expect(alarmResult.alarmCode, equals(1));
        expect(
          alarmResult.description,
          equals(
            'Hard limit has been triggered. Machine position is likely lost due to sudden halt. Re-homing is highly recommended.',
          ),
        );
      });

      test('recognizes grblHAL ERRORCODE messages', () {
        // Arrange
        const message =
            '[ERRORCODE:8||\' command cannot be used unless controller state is IDLE. Ensures smooth operation during a job.]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.errorAdded));
        final errorResult = result.value as ErrorAddedResult;
        expect(errorResult.errorCode, equals(8));
        expect(
          errorResult.description,
          equals(
            '\' command cannot be used unless controller state is IDLE. Ensures smooth operation during a job.',
          ),
        );
      });

      test('recognizes multiple ALARMCODE messages', () {
        // Test several of the failing messages from the log
        final alarmMessages = [
          '[ALARMCODE:2||Soft limit alarm. G-code motion target exceeds machine travel. Machine position retained. Alarm may be safely unlocked.]',
          '[ALARMCODE:3||Reset while in motion. Machine position is likely lost due to sudden halt. Re-homing is highly recommended.]',
          '[ALARMCODE:4||Probe fail. Probe is not in the expected initial state before starting probe cycle when G38.2 and G38.3 is not triggered and G38.4 and G38.5 is triggered.]',
          '[ALARMCODE:5||Probe fail. Probe did not contact the workpiece within the programmed travel for G38.2 and G38.4.]',
          '[ALARMCODE:8||Homing fail. Pull off travel failed to clear limit switch. Try increasing pull-off setting or check wiring.]',
          '[ALARMCODE:9||Homing fail. Could not find limit switch within search distances. Try increasing max travel, decreasing pull-off distance, or check wiring.]',
          '[ALARMCODE:15||Homing fail. Could not find second limit switch for auto squared axis within search distances. Try increasing max travel, decreasing pull-off distance, or check wiring.]',
        ];

        for (final message in alarmMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.alarmAdded),
            reason: 'Wrong type for: $message',
          );
          final alarmResult = result.value as AlarmAddedResult;
          expect(
            alarmResult.alarmCode,
            isNotNull,
            reason: 'Alarm code should be parsed for: $message',
          );
          expect(
            alarmResult.description,
            isNotNull,
            reason: 'Description should be parsed for: $message',
          );
        }
      });

      test('recognizes multiple ERRORCODE messages', () {
        // Test several ERRORCODE messages
        final errorMessages = [
          '[ERRORCODE:26||No axis words found in block for g-code command or current modal state which requires them.]',
        ];

        for (final message in errorMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.errorAdded),
            reason: 'Wrong type for: $message',
          );
          final errorResult = result.value as ErrorAddedResult;
          expect(
            errorResult.errorCode,
            isNotNull,
            reason: 'Error code should be parsed for: $message',
          );
          expect(
            errorResult.description,
            isNotNull,
            reason: 'Description should be parsed for: $message',
          );
        }
      });
    });

    group('build info message parsing', () {
      test('recognizes build info messages', () {
        // Arrange
        const message = '[VER:1.1f.20210716:Nucleo-F401RE]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.infoUpdate));
        final systemInfoResult = result.value as SystemInfoUpdatedResult;
        expect(systemInfoResult.systemInfo.isNotEmpty, isTrue);
      });

      test('recognizes build options messages', () {
        // Arrange
        const message = '[OPT:VL,15,128]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.bufferConfigurationUpdate),
        );

        // OPT messages produce OptionsParseResult with both buffer config and capabilities
        final optResult = result.value as OptionsParseResult;
        expect(optResult.bufferConfiguration.plannerBlocks, equals(15));
        expect(optResult.bufferConfiguration.rxBufferSize, equals(128));
        expect(optResult.bufferConfiguration.optionsFlags, equals('VL'));
        expect(optResult.capabilities, isNotNull);
      });

      test('recognizes system info messages', () {
        // Test system info messages that should be parsed as infoUpdate
        final systemInfoMessages = [
          '[BOARD:SuperLongBoard_B5.0.5b]',
          '[AUX IO:3,4,0,0]',
          '[WIZCHIP:W5500]',
          '[IP:192.168.1.100]',
          '[NETCON:Websocket]',
          '[PLUGIN:Trinamic v0.12]',
          '[PLUGIN:MODBUS v0.14]',
          '[PLUGIN:HUANYANG VFD v0.11]',
          '[PLUGIN:HUANYANG P2A VFD v0.10]',
          '[SPINDLE:SLB_SPINDLE]',
        ];

        for (final message in systemInfoMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.infoUpdate),
            reason: 'Wrong type for: $message',
          );

          final systemInfoResult = result.value as SystemInfoUpdatedResult;
          expect(
            systemInfoResult.systemInfo.isNotEmpty,
            isTrue,
            reason: 'No system info extracted from: $message',
          );
        }
      });

      test('recognizes build info messages as system info', () {
        // Test build info messages that should now be parsed as infoUpdate
        final buildInfoMessages = [
          '[NVS STORAGE:*EEPROM]',
          '[FREE MEMORY:133K]',
          '[AXS:4:XYZA]',
        ];

        for (final message in buildInfoMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.infoUpdate),
            reason: 'Wrong type for: $message',
          );

          final systemInfoResult = result.value as SystemInfoUpdatedResult;
          expect(
            systemInfoResult.systemInfo.isNotEmpty,
            isTrue,
            reason: 'No system info extracted from: $message',
          );
        }
      });

      test('recognizes SETTING messages as setting metadata', () {
        final settingMessages = [
          '[SETTING:666|1|Using add-ons||1|Probe, TLS, LED, SD, Spindle, Laser, Rotary, Flood, Mist, AuxOut|||0|0]',
          '[SETTING:730|6|Maximum laser power||6|#####0.000|||0|0]',
        ];

        for (final message in settingMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.settingMetadata),
            reason: 'Wrong type for: $message',
          );
          final metadataResult = result.value as SettingMetadataResult;
          expect(
            metadataResult.rawMessage,
            equals(message),
            reason: 'Raw message mismatch for: $message',
          );
        }
      });

      test('recognizes SETTINGGROUP messages as setting group metadata', () {
        final settingGroupMessages = [
          '[SETTINGGROUP:1|0|General]',
          '[SETTINGGROUP:6|0|Spindle]',
        ];

        for (final message in settingGroupMessages) {
          // Act
          final result = parser.parseMessage(content: message);

          // Assert
          expect(result.isSuccess, isTrue, reason: 'Failed to parse: $message');
          expect(
            result.value.type,
            equals(GrblMessageResultType.settingGroupMetadata),
            reason: 'Wrong type for: $message',
          );
          final groupResult = result.value as SettingGroupMetadataResult;
          expect(
            groupResult.rawMessage,
            equals(message),
            reason: 'Raw message mismatch for: $message',
          );
        }
      });
    });

    group('acknowledgment parsing', () {
      test('recognizes OK acknowledgments', () {
        // Arrange
        const message = 'ok';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.acknowledgment));
      });

      test('recognizes OK acknowledgments with whitespace', () {
        // Arrange
        const message = '  ok  ';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.acknowledgment));
      });
    });

    group('feedback message parsing', () {
      test('parses [MSG:Reset to continue] as feedback message', () {
        const message = '[MSG:Reset to continue]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.feedbackMessage),
        );
        final feedback = result.value as FeedbackMessageResult;
        expect(feedback.message, equals('Reset to continue'));
      });

      test('parses [MSG:] with empty body', () {
        const message = '[MSG:]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.feedbackMessage),
        );
        final feedback = result.value as FeedbackMessageResult;
        expect(feedback.message, isEmpty);
      });

      test('parses [MSG:Caution: Unlocked] preserving colons in body', () {
        const message = '[MSG:Caution: Unlocked]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        final feedback = result.value as FeedbackMessageResult;
        expect(feedback.message, equals('Caution: Unlocked'));
      });
    });

    group('G-code state parsing', () {
      test('parses [GC:...] as G-code state', () {
        const message = '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.gCodeState));
        final state = result.value as GCodeStateResult;
        expect(
          state.activeGCodes,
          equals('G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0'),
        );
      });
    });

    group('probe result parsing', () {
      test('parses successful probe result', () {
        const message = '[PRB:1.000,2.000,-3.000:1]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.probeResult));
        final probe = result.value as ProbeResultMessage;
        expect(probe.position.x, equals(1.0));
        expect(probe.position.y, equals(2.0));
        expect(probe.position.z, equals(-3.0));
        expect(probe.success, isTrue);
      });

      test('parses failed probe result', () {
        const message = '[PRB:0.000,0.000,0.000:0]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        final probe = result.value as ProbeResultMessage;
        expect(probe.success, isFalse);
      });
    });

    group('firmware and driver version parsing', () {
      test('[FIRMWARE:grblHAL] parses as system info', () {
        const message = '[FIRMWARE:grblHAL]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.infoUpdate));
        final info = (result.value as SystemInfoUpdatedResult).systemInfo;
        expect(info.values.first, equals('grblHAL'));
      });

      test('[DRIVER VERSION:230828] parses as system info', () {
        const message = '[DRIVER VERSION:230828]';
        final result = parser.parseMessage(content: message);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.infoUpdate));
        final info = (result.value as SystemInfoUpdatedResult).systemInfo;
        expect(info.values.first, equals('230828'));
      });
    });

    group('unknown message handling', () {
      test('handles completely unknown messages gracefully', () {
        // Arrange
        const message = 'This is not a grbl message';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.unknown));
        final unknownResult = result.value as UnknownMessageResult;
        expect(unknownResult.content, equals(message));
      });

      test('handles empty messages gracefully', () {
        // Arrange
        const message = '';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.unknown));
      });
    });

    group('error handling', () {
      test('handles parsing exceptions gracefully', () {
        // This test ensures the parser doesn't crash on malformed input
        // Arrange
        const message = '<malformed status without proper ending';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.unknown));
      });
    });

    group('case insensitivity', () {
      test('handles mixed case status messages', () {
        // Arrange
        const message = '<IDLE|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000>';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.statusUpdate));
        final statusResult = result.value as StatusUpdateResult;
        expect(statusResult.status, equals(MachineStatus.idle));
      });

      test('handles mixed case grblHAL detection', () {
        // Arrange
        const message = 'GRBL 1.1F [\'\$\' for help]';

        // Act
        final result = parser.parseMessage(content: message);

        // Assert
        expect(result.isSuccess, isTrue);
        expect(
          result.value.type,
          equals(GrblMessageResultType.firmwareWelcomeReceived),
        );
        expect(
          result.value,
          isA<FirmwareWelcomeWithVersion>().having(
            (r) => r.firmwareVersion,
            'firmwareVersion',
            equals('Grbl 1.1F'),
          ),
        );
      });
    });
  });
}
