import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  /// @spec 5.2 -- GrblRealtimeReportParser extracts position, feed, spindle, buffer
  group('GrblRealtimeReportParser', () {
    late GrblRealtimeReportParser parser;

    setUp(() {
      parser = GrblRealtimeReportParser();
    });

    // grblHAL adds the loaded tool to the report after a tool change and
    // to every complete report (`report.c`, `report_realtime_status`).
    group('the tool field', () {
      test('gives the tool number', () {
        final result = parser.parseRealtimeReport(
          '<Idle|MPos:0.000,0.000,0.000|T:3>',
        );

        expect(result!.toolNumber, 3);
      });

      test('is absent when the report omits it', () {
        final result = parser.parseRealtimeReport(
          '<Idle|MPos:0.000,0.000,0.000|TLR:1>',
        );

        expect(result!.toolNumber, isNull);
        expect(result.toolLengthReference, isTrue);
      });
    });

    group('parseRealtimeReport', () {
      test('parses basic status report with buffer status', () {
        // Arrange - Example from grblHAL documentation
        const message =
            '<Idle|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|Bf:15,128>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.idle));

        // Check buffer status parsing (the key functionality requested)
        expect(result.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(15));
        expect(result.bufferStatus!.rxBytesAvailable, equals(128));
      });

      test('parses comprehensive realtime report with all fields', () {
        // Arrange - Complex report with multiple fields
        const message =
            '<Run|MPos:1.000,2.000,3.000|WPos:4.000,5.000,6.000|WCO:-3.000,-3.000,-3.000|Bf:14,120|FS:500,8000,8012|Ln:1234|Pn:XYZ|WCS:G54|Ov:100,100,100|A:SFM>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.running));

        // Buffer status (critical for jog system)
        expect(result.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(14));
        expect(result.bufferStatus!.rxBytesAvailable, equals(120));

        // Feed and spindle status
        expect(result.feedSpindleStatus, isNotNull);
        expect(result.feedSpindleStatus!.feedRate, equals(500.0));
        expect(result.feedSpindleStatus!.programmedSpindleRpm, equals(8000.0));
        expect(result.feedSpindleStatus!.actualSpindleRpm, equals(8012.0));

        // Line number
        expect(result.lineNumber, equals(1234));

        // Pin signals
        expect(result.pinSignals, isNotNull);
        expect(result.pinSignals!.xLimit, isTrue);
        expect(result.pinSignals!.yLimit, isTrue);
        expect(result.pinSignals!.zLimit, isTrue);

        // Work coordinate system
        expect(result.workCoordinateSystem, isNotNull);
        expect(result.workCoordinateSystem!.systemNumber, equals(0)); // G54 = 0
        expect(result.workCoordinateSystem!.gCodeName, equals('G54'));

        // Overrides
        expect(result.overrides, isNotNull);
        expect(result.overrides!.feedOverride, equals(100));
        expect(result.overrides!.rapidsOverride, equals(100));
        expect(result.overrides!.spindleOverride, equals(100));

        // Accessory status
        expect(result.accessoryStatus, isNotNull);
        expect(result.accessoryStatus!.spindleClockwise, isTrue);
        expect(result.accessoryStatus!.floodCoolant, isTrue);
        expect(result.accessoryStatus!.mistCoolant, isTrue);
      });

      test('parses status with substatus parameters', () {
        // Arrange - Status with parameters (Hold:0, Door:1, etc.)
        const message = '<Hold:0|MPos:0.000,0.000,0.000|Bf:10,64>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.hold));
        expect(result.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(10));
        expect(result.bufferStatus!.rxBytesAvailable, equals(64));
      });

      test('handles malformed buffer status gracefully', () {
        // Arrange - Invalid buffer status format
        const message = '<Idle|MPos:0.000,0.000,0.000|Bf:invalid>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.idle));
        expect(
          result.bufferStatus,
          isNull,
        ); // Should be null when parsing fails
      });

      test('handles empty buffer status gracefully', () {
        // Arrange - Empty buffer status
        const message = '<Idle|MPos:0.000,0.000,0.000|Bf:>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.idle));
        expect(result.bufferStatus, isNull);
      });

      test('returns null for invalid report format', () {
        // Arrange - Invalid format (missing brackets)
        const message = 'Idle|MPos:0.000,0.000,0.000|Bf:15,128';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNull);
      });

      test('returns null for empty report', () {
        // Arrange
        const message = '<>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNull);
      });

      test('handles unknown status gracefully', () {
        // Arrange - Unknown status type
        const message = '<UnknownStatus|MPos:0.000,0.000,0.000|Bf:15,128>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNull); // Should return null when status parsing fails
      });

      test('parses jog status correctly', () {
        // Arrange - Jog status (important for jog system)
        const message =
            '<Jog|MPos:1.000,2.000,3.000|WPos:1.000,2.000,3.000|Bf:12,96>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.jogging));
        expect(result.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(12));
        expect(result.bufferStatus!.rxBytesAvailable, equals(96));
      });

      test('parses alarm status with buffer information', () {
        // Arrange - Alarm status should still provide buffer info for jog system awareness
        const message =
            '<Alarm|MPos:0.000,0.000,0.000|WPos:0.000,0.000,0.000|Bf:0,0>';

        // Act
        final result = parser.parseRealtimeReport(message);

        // Assert
        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.alarm));
        expect(result.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(0));
        expect(result.bufferStatus!.rxBytesAvailable, equals(0));
      });
    });

    group('_parseBufferStatus', () {
      test('parses valid buffer status format', () {
        // Test the specific buffer parsing logic that the user needed
        const message = '<Idle|Bf:25,255>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(25));
        expect(result.bufferStatus!.rxBytesAvailable, equals(255));
        expect(
          result.bufferStatus.toString(),
          contains('BufferStatus(blocks: 25, bytes: 255)'),
        );
      });

      test('handles edge case buffer values', () {
        // Test edge cases for buffer parsing
        const message = '<Idle|Bf:0,0>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(0));
        expect(result.bufferStatus!.rxBytesAvailable, equals(0));
      });

      test('handles large buffer values', () {
        // Test with larger buffer values
        const message = '<Idle|Bf:128,512>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.bufferStatus, isNotNull);
        expect(result.bufferStatus!.plannerBlocksAvailable, equals(128));
        expect(result.bufferStatus!.rxBytesAvailable, equals(512));
      });
    });

    group('result formatting', () {
      test('toString provides meaningful representation', () {
        const message = '<Run|MPos:1.000,2.000,3.000|Bf:14,120|FS:500,8000>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result.toString(), contains('RealtimeReportResult'));
        expect(result.toString(), contains('status: ${MachineStatus.running}'));
        expect(result.toString(), contains('fields:'));

        // Verify that parsed fields are present
        expect(result!.machinePosition, isNotNull);
        expect(result.bufferStatus, isNotNull);
        expect(result.feedSpindleStatus, isNotNull);
      });
    });

    /// @spec §spec:alarm-management — Status subcode extraction from realtime reports
    group('status subcode parsing', () {
      test('Alarm:11 yields AlarmSubcode(homingRequired)', () {
        const message = '<Alarm:11|MPos:0.000,0.000,0.000|Bf:0,0>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.alarm);
        expect(result.subcode, isA<AlarmSubcode>());
        final alarm = result.subcode! as AlarmSubcode;
        expect(alarm.alarmCode, GrblAlarmCode.homingRequired);
      });

      test('Hold:0 yields HoldSubcode(complete)', () {
        const message = '<Hold:0|MPos:0.000,0.000,0.000|Bf:10,64>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.hold);
        expect(result.subcode, isA<HoldSubcode>());
        final hold = result.subcode! as HoldSubcode;
        expect(hold.phase, HoldPhase.complete);
      });

      test('Hold:1 yields HoldSubcode(inProgress)', () {
        const message = '<Hold:1|MPos:0.000,0.000,0.000|Bf:10,64>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.hold);
        expect(result.subcode, isA<HoldSubcode>());
        final hold = result.subcode! as HoldSubcode;
        expect(hold.phase, HoldPhase.inProgress);
      });

      test('Door:4 yields DoorSubcode(resuming)', () {
        const message = '<Door:4|MPos:0.000,0.000,0.000|Bf:10,64>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.door);
        expect(result.subcode, isA<DoorSubcode>());
        final door = result.subcode! as DoorSubcode;
        expect(door.phase, DoorPhase.resuming);
      });

      test('Idle yields null subcode', () {
        const message = '<Idle|MPos:0.000,0.000,0.000|Bf:15,128>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.idle);
        expect(result.subcode, isNull);
      });

      test('Alarm without digit yields null subcode', () {
        const message = '<Alarm|MPos:0.000,0.000,0.000|Bf:0,0>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, MachineStatus.alarm);
        expect(result.subcode, isNull);
      });
    });

    group('Tool status parsing', () {
      test('parses Tool status as MachineStatus.tool', () {
        const message = '<Tool|MPos:10.000,20.000,30.000|Bf:15,128>';

        final result = parser.parseRealtimeReport(message);

        expect(result, isNotNull);
        expect(result!.status, equals(MachineStatus.tool));
      });
    });

    // grblHAL writes the field through `gc_coord_system_to_str`
    // (`gcode.c`), which names the three systems after G59 as G59.1,
    // G59.2 and G59.3.
    group('the work coordinate system field', () {
      const names = [
        'G54',
        'G55',
        'G56',
        'G57',
        'G58',
        'G59',
        'G59.1',
        'G59.2',
        'G59.3',
      ];

      for (final (systemNumber, name) in names.indexed) {
        test('reads WCS:$name as system $systemNumber', () {
          final result = parser.parseRealtimeReport(
            '<Idle|MPos:0.000,0.000,0.000|WCS:$name>',
          );

          expect(result!.workCoordinateSystem!.systemNumber, systemNumber);
          expect(result.workCoordinateSystem!.gCodeName, name);
        });
      }

      for (final word in [
        'G53',
        'G60',
        'G59.4',
        'G59.0',
        'G59.',
        'G054',
        'G',
        'Gx',
      ]) {
        test('carries no system for WCS:$word', () {
          final result = parser.parseRealtimeReport(
            '<Idle|MPos:0.000,0.000,0.000|WCS:$word>',
          );

          expect(result!.workCoordinateSystem, isNull);
          expect(result.machinePosition, isNotNull);
        });
      }
    });
  });

  group('WorkCoordinateSystem.gCodeName', () {
    test('names systems 6 to 8 G59.1 to G59.3', () {
      expect(
        [6, 7, 8].map((n) => WorkCoordinateSystem(systemNumber: n).gCodeName),
        ['G59.1', 'G59.2', 'G59.3'],
      );
    });
  });
}
