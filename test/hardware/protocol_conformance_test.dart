@Tags(['hardware'])
library;

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

/// Hardware conformance suite for GrblMessageParser.
///
/// Exercises the parser against every message type a live grblHAL controller
/// produces. These are synthetic string tests — no live controller required.
/// Every valid firmware output must parse to a specific (non-unknown) result
/// type.
void main() {
  late GrblMessageParser parser;
  late GrblRealtimeReportParser realtimeParser;

  setUp(() {
    realtimeParser = GrblRealtimeReportParser();
    parser = GrblMessageParser(realtimeParser);
  });

  /// Helper: parse and assert success with expected type.
  void expectParsesAs(
    String message,
    GrblMessageResultType expectedType, {
    String? reason,
  }) {
    final result = parser.parseMessage(content: message);
    expect(result.isSuccess, isTrue, reason: reason ?? 'Failed: $message');
    expect(
      result.value.type,
      equals(expectedType),
      reason: reason ?? 'Wrong type for: $message',
    );
  }

  group('status reports', () {
    group('machine states', () {
      final stateMessages = <String, MachineStatus>{
        '<Idle|MPos:0.000,0.000,0.000|FS:0,0>': .idle,
        '<Run|MPos:10.500,5.250,2.100|FS:800,12000>': .running,
        '<Hold:0|MPos:5.000,3.000,1.000|FS:0,0>': .hold,
        '<Hold:1|MPos:5.000,3.000,1.000|FS:0,0>': .hold,
        '<Alarm|MPos:0.000,0.000,0.000|FS:0,0>': .alarm,
        '<Door:0|MPos:0.000,0.000,0.000|FS:0,0>': .door,
        '<Door:1|MPos:0.000,0.000,0.000|FS:0,0>': .door,
        '<Door:2|MPos:0.000,0.000,0.000|FS:0,0>': .door,
        '<Door:3|MPos:0.000,0.000,0.000|FS:0,0>': .door,
        '<Check|MPos:0.000,0.000,0.000|FS:0,0>': .check,
        '<Home|MPos:0.000,0.000,0.000|FS:0,0>': .homing,
        '<Sleep|MPos:0.000,0.000,0.000>': .sleep,
        '<Tool|MPos:0.000,0.000,0.000|FS:0,0>': .tool,
        '<Jog|MPos:1.000,2.000,0.000|FS:300,0>': .jogging,
      };

      stateMessages.forEach((message, expectedStatus) {
        test('parses ${expectedStatus.name} state', () {
          final result = parser.parseMessage(content: message);
          expect(result.isSuccess, isTrue);
          final status = (result.value as StatusUpdateResult).status;
          expect(status, equals(expectedStatus));
        });
      });
    });

    group('optional fields', () {
      test('WCO (work coordinate offset)', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|WCO:-100.000,-50.000,0.000>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.statusUpdate));
        final report = parser.consumePendingRealtimeReport();
        expect(report, isNotNull);
        expect(report!.workCoordinateOffsets, isNotNull);
        expect(report.workCoordinateOffsets!.x, equals(-100.0));
        expect(report.workCoordinateOffsets!.y, equals(-50.0));
        expect(report.workCoordinateOffsets!.z, equals(0.0));
      });

      test('Ln (line number)', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:800,12000|Ln:42>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.lineNumber, equals(42));
      });

      test('Pn (pin signals)', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|Pn:XYZ>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.pinSignals, isNotNull);
        expect(report.pinSignals!.xLimit, isTrue);
        expect(report.pinSignals!.yLimit, isTrue);
        expect(report.pinSignals!.zLimit, isTrue);
      });

      test('Pn with probe and door signals', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|Pn:PD>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.pinSignals!.probe, isTrue);
        expect(report.pinSignals!.door, isTrue);
      });

      test('Ov (override percentages)', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|Ov:100,100,100>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.overrides, isNotNull);
        expect(report.overrides!.feedOverride, equals(100));
        expect(report.overrides!.rapidsOverride, equals(100));
        expect(report.overrides!.spindleOverride, equals(100));
      });

      test('Ov with non-default values', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:400,6000|Ov:80,50,120>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.overrides!.feedOverride, equals(80));
        expect(report.overrides!.rapidsOverride, equals(50));
        expect(report.overrides!.spindleOverride, equals(120));
      });

      test('A (accessory state) — spindle CW + flood', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:800,12000|A:SF>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.accessoryStatus, isNotNull);
        expect(report.accessoryStatus!.spindleClockwise, isTrue);
        expect(report.accessoryStatus!.floodCoolant, isTrue);
        expect(report.accessoryStatus!.mistCoolant, isFalse);
      });

      test('A (accessory state) — spindle CCW + mist', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:800,12000|A:CM>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.accessoryStatus!.spindleCounterclockwise, isTrue);
        expect(report.accessoryStatus!.mistCoolant, isTrue);
      });

      test('FS (feed and spindle speed)', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:1500,24000>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.feedSpindleStatus, isNotNull);
        expect(report.feedSpindleStatus!.feedRate, equals(1500.0));
        expect(report.feedSpindleStatus!.programmedSpindleRpm, equals(24000.0));
      });

      test('FS with actual RPM (3-value)', () {
        const msg = '<Run|MPos:10.000,5.000,2.500|FS:1500,24000,23800>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.feedSpindleStatus!.actualSpindleRpm, equals(23800.0));
      });

      test('Bf (buffer status)', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|Bf:15,128>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.bufferStatus, isNotNull);
        expect(report.bufferStatus!.plannerBlocksAvailable, equals(15));
        expect(report.bufferStatus!.rxBytesAvailable, equals(128));
      });

      test('WCS (work coordinate system)', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|WCS:G54>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.workCoordinateSystem, isNotNull);
        expect(report.workCoordinateSystem!.systemNumber, equals(0));
        expect(report.workCoordinateSystem!.gCodeName, equals('G54'));
      });

      test('WCS G55', () {
        const msg = '<Idle|MPos:0.000,0.000,0.000|FS:0,0|WCS:G55>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        final report = parser.consumePendingRealtimeReport();
        expect(report!.workCoordinateSystem!.systemNumber, equals(1));
      });

      test('combined optional fields — realistic full report', () {
        const msg =
            '<Run|MPos:125.300,-45.700,12.100|WPos:25.300,4.300,12.100'
            '|Bf:14,126|FS:1200,18000|Ln:1547|Ov:100,100,100|A:SF|WCS:G54>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.statusUpdate));
        final report = parser.consumePendingRealtimeReport()!;
        expect(report.status, equals(MachineStatus.running));
        expect(report.machinePosition!.x, equals(125.3));
        expect(report.workPosition!.y, equals(4.3));
        expect(report.bufferStatus!.plannerBlocksAvailable, equals(14));
        expect(report.feedSpindleStatus!.feedRate, equals(1200.0));
        expect(report.lineNumber, equals(1547));
        expect(report.overrides!.feedOverride, equals(100));
        expect(report.accessoryStatus!.spindleClockwise, isTrue);
        expect(report.workCoordinateSystem!.gCodeName, equals('G54'));
      });

      test('4-axis MPos', () {
        const msg =
            '<Idle|MPos:0.000,0.000,0.000,0.000|WPos:0.000,0.000,0.000,0.000|FS:0,0>';
        final result = parser.parseMessage(content: msg);
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.statusUpdate));
      });
    });
  });

  group('welcome banner', () {
    test('grblHAL banner after soft reset', () {
      const msg = r"grblHAL 1.1f ['$' for help]";
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(result.value.type, equals(GrblMessageResultType.grblHalDetected));
      final detected = result.value as GrblHalDetectedResult;
      expect(detected.version, equals('GrblHAL 1.1f'));
    });

    test('grblHAL banner with build date', () {
      const msg = r"grblHAL 1.1f.20230901 ['$' for help]";
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(result.value.type, equals(GrblMessageResultType.grblHalDetected));
    });

    test('classic Grbl banner', () {
      const msg = r"Grbl 1.1f ['$' for help]";
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.firmwareWelcomeReceived),
      );
      final welcome = result.value as FirmwareWelcomeWithVersion;
      expect(welcome.firmwareVersion, equals('Grbl 1.1f'));
    });

    test('Grbl banner with patch version', () {
      const msg = r"Grbl 1.1h ['$' for help]";
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.firmwareWelcomeReceived),
      );
    });
  });

  group('ok / error:N', () {
    test('ok response', () {
      expectParsesAs('ok', GrblMessageResultType.acknowledgment);
    });

    test('ok with surrounding whitespace', () {
      expectParsesAs('  ok  ', GrblMessageResultType.acknowledgment);
    });

    for (final code in [1, 2, 3, 8, 9, 14, 20, 23, 24, 26, 33, 70]) {
      test('error:$code', () {
        final result = parser.parseMessage(content: 'error:$code');
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.errorAdded));
        final error = result.value as ErrorAddedResult;
        expect(error.errorCode, equals(code));
      });
    }
  });

  group('ALARM:N', () {
    for (final code in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 14, 15]) {
      test('ALARM:$code', () {
        final result = parser.parseMessage(content: 'ALARM:$code');
        expect(result.isSuccess, isTrue);
        expect(result.value.type, equals(GrblMessageResultType.alarmAdded));
        final alarm = result.value as AlarmAddedResult;
        expect(alarm.alarmCode, equals(code));
      });
    }
  });

  group(r'$I build info', () {
    test('VER with board identifier', () {
      const msg = '[VER:1.1f.20230901:SuperLongBoard]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
      final info =
          (parser.parseMessage(content: msg).value as SystemInfoUpdatedResult)
              .systemInfo;
      expect(info.values.first, contains('1.1f'));
    });

    test('VER minimal', () {
      const msg = '[VER:1.1f.20210716:Nucleo-F401RE]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('BUILD date string', () {
      const msg = '[BUILD:20230901]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });
  });

  group(r'$# coordinate offsets', () {
    test('G54 offset', () {
      const msg = '[G54:0.000,0.000,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.fixtureOffsetReceived),
      );
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeNumber, equals(54));
      expect(fixture.isWorkCoordinateSystem, isTrue);
      expect(fixture.systemNumber, equals(0));
    });

    test('G55 with non-zero offset', () {
      const msg = '[G55:-100.500,25.300,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeNumber, equals(55));
      expect(fixture.offset.x, equals(-100.5));
      expect(fixture.offset.y, equals(25.3));
      expect(fixture.offset.z, equals(0.0));
    });

    for (final gCode in [54, 55, 56, 57, 58, 59]) {
      test('G$gCode parses as fixture offset', () {
        final msg = '[G$gCode:1.000,2.000,3.000]';
        expectParsesAs(msg, GrblMessageResultType.fixtureOffsetReceived);
        final fixture =
            parser.parseMessage(content: msg).value as FixtureOffsetResult;
        expect(fixture.gCodeNumber, equals(gCode));
        expect(fixture.isWorkCoordinateSystem, isTrue);
      });
    }

    test('G28 predefined position', () {
      const msg = '[G28:0.000,0.000,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeNumber, equals(28));
      expect(fixture.isWorkCoordinateSystem, isFalse);
    });

    test('G30 predefined position', () {
      const msg = '[G30:0.000,0.000,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeNumber, equals(30));
    });

    test('G92 coordinate offset', () {
      const msg = '[G92:0.000,0.000,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final fixture = result.value as FixtureOffsetResult;
      expect(fixture.gCodeNumber, equals(92));
    });

    test('4-axis fixture offset', () {
      const msg = '[G54:1.000,2.000,3.000,4.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.fixtureOffsetReceived),
      );
    });

    test('G59.1 sub-index offset', () {
      const msg = '[G59.1:0.000,0.000,0.000]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.fixtureOffsetReceived),
      );
    });
  });

  group(r'$$ settings', () {
    test(r'$0 step pulse', () {
      const msg = r'$0=10';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.configurationSettingReceived),
      );
      final setting = result.value as ConfigurationSettingResult;
      expect(setting.settingNumber, equals(0));
      expect(setting.value, equals('10'));
    });

    test(r'$130 max travel with decimal', () {
      const msg = r'$130=200.000';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final setting = result.value as ConfigurationSettingResult;
      expect(setting.settingNumber, equals(130));
      expect(setting.value, equals('200.000'));
    });

    test('setting with description in parentheses', () {
      const msg = r'$100=250.000(x:steps/mm)';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final setting = result.value as ConfigurationSettingResult;
      expect(setting.settingNumber, equals(100));
      expect(setting.value, equals('250.000'));
      expect(setting.description, equals('x:steps/mm'));
    });

    for (final settingId in [
      0,
      1,
      2,
      3,
      4,
      5,
      6,
      10,
      11,
      12,
      13,
      20,
      21,
      22,
      23,
      24,
      25,
      26,
      27,
      30,
      31,
      32,
      100,
      101,
      102,
      110,
      111,
      112,
      120,
      121,
      122,
      130,
      131,
      132,
    ]) {
      test('\$$settingId parses as configuration setting', () {
        final msg = '\$$settingId=42.5';
        expectParsesAs(msg, GrblMessageResultType.configurationSettingReceived);
      });
    }
  });

  group(r'$EA / $EE metadata', () {
    group('ALARMCODE descriptions', () {
      final alarmDescriptions = [
        '[ALARMCODE:1||Hard limit has been triggered. Machine position is likely lost due to sudden halt. Re-homing is highly recommended.]',
        '[ALARMCODE:2||Soft limit alarm. G-code motion target exceeds machine travel. Machine position retained. Alarm may be safely unlocked.]',
        '[ALARMCODE:3||Reset while in motion. Machine position is likely lost due to sudden halt. Re-homing is highly recommended.]',
        '[ALARMCODE:4||Probe fail. Probe is not in the expected initial state before starting probe cycle when G38.2 and G38.3 is not triggered and G38.4 and G38.5 is triggered.]',
        '[ALARMCODE:5||Probe fail. Probe did not contact the workpiece within the programmed travel for G38.2 and G38.4.]',
        '[ALARMCODE:6||Homing fail. The active homing cycle was reset.]',
        '[ALARMCODE:7||Homing fail. Safety door was opened during homing cycle.]',
        '[ALARMCODE:8||Homing fail. Pull off travel failed to clear limit switch. Try increasing pull-off setting or check wiring.]',
        '[ALARMCODE:9||Homing fail. Could not find limit switch within search distances. Try increasing max travel, decreasing pull-off distance, or check wiring.]',
        '[ALARMCODE:10||EStop asserted. Clear and reset.]',
        '[ALARMCODE:15||Homing fail. Could not find second limit switch for auto squared axis within search distances. Try increasing max travel, decreasing pull-off distance, or check wiring.]',
      ];

      for (final msg in alarmDescriptions) {
        final code = RegExp(r'ALARMCODE:(\d+)').firstMatch(msg)!.group(1)!;
        test('ALARMCODE:$code', () {
          final result = parser.parseMessage(content: msg);
          expect(result.isSuccess, isTrue);
          expect(result.value.type, equals(GrblMessageResultType.alarmAdded));
          final alarm = result.value as AlarmAddedResult;
          expect(alarm.alarmCode, equals(int.parse(code)));
          expect(alarm.description, isNotEmpty);
        });
      }
    });

    group('ERRORCODE descriptions', () {
      final errorDescriptions = [
        '[ERRORCODE:1||Expected command letter. G-code words consist of a letter and a value. Letter was not found.]',
        '[ERRORCODE:2||Bad number format. Missing the expected G-code word value or numeric value format is not valid.]',
        "[ERRORCODE:8||' command cannot be used unless controller state is IDLE. Ensures smooth operation during a job.]",
        '[ERRORCODE:9||G-code commands are locked out during alarm or jog state.]',
        '[ERRORCODE:20||Unsupported or invalid G-code command found in block.]',
        '[ERRORCODE:23||G-code motion command found in block with no axis words.]',
        '[ERRORCODE:24||G-code command requires axis words.]',
        '[ERRORCODE:26||No axis words found in block for g-code command or current modal state which requires them.]',
        '[ERRORCODE:33||Motion command target is invalid.]',
        '[ERRORCODE:70||Bluetooth (BT) is not available.]',
      ];

      for (final msg in errorDescriptions) {
        final code = RegExp(r'ERRORCODE:(\d+)').firstMatch(msg)!.group(1)!;
        test('ERRORCODE:$code', () {
          final result = parser.parseMessage(content: msg);
          expect(result.isSuccess, isTrue);
          expect(result.value.type, equals(GrblMessageResultType.errorAdded));
          final error = result.value as ErrorAddedResult;
          expect(error.errorCode, equals(int.parse(code)));
          expect(error.description, isNotEmpty);
        });
      }
    });
  });

  group('[MSG:...] feedback', () {
    final msgFeedback = [
      '[MSG:Reset to continue]',
      '[MSG:Caution: Unlocked]',
      '[MSG:Enabled]',
      '[MSG:Disabled]',
      '[MSG:Check limits]',
      '[MSG:Pgm End]',
      '[MSG:Restoring defaults]',
      '[MSG:Sleeping]',
    ];

    for (final msg in msgFeedback) {
      test('parses as feedbackMessage: $msg', () {
        expectParsesAs(msg, GrblMessageResultType.feedbackMessage);
      });
    }

    test('[MSG:] empty body', () {
      expectParsesAs('[MSG:]', GrblMessageResultType.feedbackMessage);
    });
  });

  group('[GC:...] modal state', () {
    test(r'parses $G response', () {
      const msg = '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]';
      expectParsesAs(msg, GrblMessageResultType.gCodeState);
      final state = parser.parseMessage(content: msg).value as GCodeStateResult;
      expect(state.activeGCodes, contains('G0'));
      expect(state.activeGCodes, contains('G54'));
    });
  });

  group('[PRB:...] probe result', () {
    test('successful probe', () {
      const msg = '[PRB:1.000,2.000,-3.000:1]';
      expectParsesAs(msg, GrblMessageResultType.probeResult);
      final probe =
          parser.parseMessage(content: msg).value as ProbeResultMessage;
      expect(probe.position.x, equals(1.0));
      expect(probe.position.y, equals(2.0));
      expect(probe.position.z, equals(-3.0));
      expect(probe.success, isTrue);
    });

    test('failed probe', () {
      const msg = '[PRB:0.000,0.000,0.000:0]';
      expectParsesAs(msg, GrblMessageResultType.probeResult);
      final probe =
          parser.parseMessage(content: msg).value as ProbeResultMessage;
      expect(probe.success, isFalse);
    });
  });

  group('[FIRMWARE:...] and [DRIVER VERSION:...]', () {
    test('[FIRMWARE:grblHAL] parses as system info', () {
      expectParsesAs('[FIRMWARE:grblHAL]', GrblMessageResultType.infoUpdate);
    });

    test('[DRIVER VERSION:230828] parses as system info', () {
      expectParsesAs(
        '[DRIVER VERSION:230828]',
        GrblMessageResultType.infoUpdate,
      );
    });
  });

  group('system info brackets', () {
    test('[VER:...]', () {
      const msg = '[VER:1.1f.20230901:SuperLongBoard]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[BOARD:...]', () {
      const msg = '[BOARD:SuperLongBoard_B5.0.5b]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[PLUGIN:...]', () {
      const msg = '[PLUGIN:Trinamic v0.12]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[PLUGIN:...] — multiple plugins parse independently', () {
      final plugins = [
        '[PLUGIN:Trinamic v0.12]',
        '[PLUGIN:MODBUS v0.14]',
        '[PLUGIN:HUANYANG VFD v0.11]',
        '[PLUGIN:HUANYANG P2A VFD v0.10]',
        '[PLUGIN:Bluetooth v0.07]',
      ];
      for (final msg in plugins) {
        expectParsesAs(msg, GrblMessageResultType.infoUpdate, reason: msg);
      }
    });

    test('[OPT:...] with flags and buffer sizes', () {
      const msg = '[OPT:VNMZSL,15,128]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.bufferConfigurationUpdate),
      );
      final opt = result.value as OptionsParseResult;
      expect(opt.bufferConfiguration.plannerBlocks, equals(15));
      expect(opt.bufferConfiguration.rxBufferSize, equals(128));
      expect(opt.capabilities, isNotNull);
    });

    test('[OPT:...] with different flag set', () {
      const msg = '[OPT:VL,35,254]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      final opt = result.value as OptionsParseResult;
      expect(opt.bufferConfiguration.plannerBlocks, equals(35));
      expect(opt.bufferConfiguration.rxBufferSize, equals(254));
    });

    test('[NEWOPT:...] capability list', () {
      const msg = '[NEWOPT:SD,BT,ETH,TC]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.capabilitiesUpdate),
      );
    });

    test('[NEWOPT:...] single capability', () {
      const msg = '[NEWOPT:SD]';
      final result = parser.parseMessage(content: msg);
      expect(result.isSuccess, isTrue);
      expect(
        result.value.type,
        equals(GrblMessageResultType.capabilitiesUpdate),
      );
    });

    test('[DRIVER:...]', () {
      const msg = '[DRIVER:STM32F4xx]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[NVS STORAGE:...]', () {
      const msg = '[NVS STORAGE:*EEPROM]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[FREE MEMORY:...]', () {
      const msg = '[FREE MEMORY:133K]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[AXS:...]', () {
      const msg = '[AXS:4:XYZA]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
      final info =
          (parser.parseMessage(content: msg).value as SystemInfoUpdatedResult)
              .systemInfo;
      expect(info.values.first, contains('4 axes'));
    });

    test('[SPINDLE:...]', () {
      const msg = '[SPINDLE:SLB_SPINDLE]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[AUX IO:...]', () {
      const msg = '[AUX IO:3,4,0,0]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[WIZCHIP:...]', () {
      const msg = '[WIZCHIP:W5500]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[IP:...]', () {
      const msg = '[IP:192.168.1.100]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });

    test('[NETCON:...]', () {
      const msg = '[NETCON:Websocket]';
      expectParsesAs(msg, GrblMessageResultType.infoUpdate);
    });
  });

  group('setting metadata', () {
    test('SETTING with bitmask type', () {
      const msg =
          '[SETTING:17|2|Pullup disable control pins||1|Reset,Feed hold,Cycle start,Safety door,N/A,N/A,EStop|||0|0]';
      expectParsesAs(msg, GrblMessageResultType.settingMetadata);
    });

    test('SETTING with decimal format', () {
      const msg = '[SETTING:730|6|Maximum laser power||6|#####0.000|||0|0]';
      expectParsesAs(msg, GrblMessageResultType.settingMetadata);
    });

    test('SETTINGGROUP', () {
      const msg = '[SETTINGGROUP:1|0|General]';
      expectParsesAs(msg, GrblMessageResultType.settingGroupMetadata);
    });

    test('SETTINGGROUP — spindle', () {
      const msg = '[SETTINGGROUP:6|0|Spindle]';
      expectParsesAs(msg, GrblMessageResultType.settingGroupMetadata);
    });
  });
}
