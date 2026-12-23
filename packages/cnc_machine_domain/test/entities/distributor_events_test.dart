import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('WorkCoordinateSystem', () {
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

    test('names each of the nine systems by its G-code word', () {
      expect([
        for (var n = 0; n < WorkCoordinateSystem.systemCount; n++)
          WorkCoordinateSystem(systemNumber: n).gCodeName,
      ], names);
    });

    test('fromGCodeName reads back each word it names', () {
      for (final (index, name) in names.indexed) {
        expect(
          WorkCoordinateSystem.fromGCodeName(name),
          WorkCoordinateSystem(systemNumber: index),
          reason: name,
        );
      }
    });

    test('fromGCodeName returns null for a word that names no system', () {
      for (final word in [
        'g54',
        'G53',
        'G60',
        'G59.4',
        'G59.0',
        'G54 ',
        '54',
        '',
      ]) {
        expect(
          WorkCoordinateSystem.fromGCodeName(word),
          isNull,
          reason: "'$word'",
        );
      }
    });
  });

  group('CoordinateUpdate', () {
    test('stores all coordinate fields', () {
      final update = CoordinateUpdate(
        workPosition: Point.xyz(1, 2, 3),
        machinePosition: Point.xyz(10, 20, 30),
        workCoordinateOffsets: Point.xyz(9, 18, 27),
        workCoordinateSystem: WorkCoordinateSystem.g54,
      );

      expect(update.workPosition, Point.xyz(1, 2, 3));
      expect(update.machinePosition, Point.xyz(10, 20, 30));
      expect(update.workCoordinateOffsets, Point.xyz(9, 18, 27));
      expect(update.workCoordinateSystem, WorkCoordinateSystem.g54);
    });

    test('nullable fields default to null', () {
      const update = CoordinateUpdate();

      expect(update.workPosition, isNull);
      expect(update.machinePosition, isNull);
      expect(update.workCoordinateOffsets, isNull);
      expect(update.workCoordinateSystem, isNull);
    });

    test('supports value equality', () {
      final a = CoordinateUpdate(workPosition: Point.xyz(1, 2, 3));
      final b = CoordinateUpdate(workPosition: Point.xyz(1, 2, 3));

      expect(a, equals(b));
    });
  });

  group('StatusUpdate', () {
    test('stores status and subcode fields', () {
      const update = StatusUpdate(
        status: MachineStatus.idle,
        safetyState: SafetyOk(),
        activityState: ActivityIdle(),
        capabilities: {MachineCapability.canJog},
      );

      expect(update.status, MachineStatus.idle);
      expect(update.safetyState, const SafetyOk());
      expect(update.activityState, const ActivityIdle());
      expect(update.capabilities, contains(MachineCapability.canJog));
    });

    test('supports value equality', () {
      const a = StatusUpdate(
        status: MachineStatus.running,
        safetyState: SafetyOk(),
        activityState: ActivityExecuting(context: ExecutionContext.program),
      );
      const b = StatusUpdate(
        status: MachineStatus.running,
        safetyState: SafetyOk(),
        activityState: ActivityExecuting(context: ExecutionContext.program),
      );

      expect(a, equals(b));
    });
  });

  group('FeedUpdate', () {
    test('stores feed state', () {
      const update = FeedUpdate(
        feedState: FeedState(rate: 1000, targetRate: 1000),
      );

      expect(update.feedState.rate, 1000);
    });

    test('supports value equality', () {
      const a = FeedUpdate(feedState: FeedState(rate: 500, targetRate: 500));
      const b = FeedUpdate(feedState: FeedState(rate: 500, targetRate: 500));

      expect(a, equals(b));
    });
  });

  group('SpindleUpdate', () {
    test('stores spindle state', () {
      const update = SpindleUpdate(
        spindleState: SpindleState(
          isRunning: true,
          speed: 12000,
          targetSpeed: 12000,
        ),
      );

      expect(update.spindleState.isRunning, true);
      expect(update.spindleState.speed, 12000);
    });
  });

  group('BufferStatusUpdate', () {
    test('stores planner and rx buffer counts', () {
      const update = BufferStatusUpdate(
        plannerBlocksAvailable: 15,
        rxBytesAvailable: 128,
      );

      expect(update.plannerBlocksAvailable, 15);
      expect(update.rxBytesAvailable, 128);
    });

    test('supports value equality', () {
      const a = BufferStatusUpdate(
        plannerBlocksAvailable: 15,
        rxBytesAvailable: 128,
      );
      const b = BufferStatusUpdate(
        plannerBlocksAvailable: 15,
        rxBytesAvailable: 128,
      );

      expect(a, equals(b));
    });
  });

  group('OverrideUpdate', () {
    test('stores override percentages', () {
      const update = OverrideUpdate(
        feedOverride: 100,
        rapidsOverride: 100,
        spindleOverride: 100,
      );

      expect(update.feedOverride, 100);
      expect(update.rapidsOverride, 100);
      expect(update.spindleOverride, 100);
    });
  });

  group('AlarmUpdate', () {
    test('stores alarm code and descriptions', () {
      const update = AlarmUpdate(
        alarmCode: 1,
        name: 'Hard limit triggered',
        description: 'Hard limit has been triggered.',
      );

      expect(update.alarmCode, 1);
      expect(update.name, 'Hard limit triggered');
      expect(update.description, 'Hard limit has been triggered.');
    });
  });

  group('ErrorUpdate', () {
    test('stores error code and descriptions', () {
      const update = ErrorUpdate(
        errorCode: 20,
        name: 'Unsupported command',
        description: 'Unsupported or invalid G-code command.',
      );

      expect(update.errorCode, 20);
      expect(update.name, 'Unsupported command');
    });
  });

  group('ConfigurationUpdate', () {
    test('stores domain configuration', () {
      final config = MachineConfiguration(
        settings: {0: const ConfigurationEntry(index: 0, value: '10')},
      );
      final update = ConfigurationUpdate(configuration: config);

      expect(update.configuration.settings[0]?.value, '10');
    });
  });

  group('ConfigurationSettingUpdate', () {
    test('stores setting number and value', () {
      const update = ConfigurationSettingUpdate(
        settingNumber: 110,
        value: '1000.000',
        description: 'Max rate X',
      );

      expect(update.settingNumber, 110);
      expect(update.value, '1000.000');
      expect(update.description, 'Max rate X');
    });
  });

  group('SystemInfoUpdate', () {
    test('stores system info map', () {
      const update = SystemInfoUpdate(
        systemInfo: {'Driver': 'STM32F4xx', 'Board': 'CNC Shield'},
      );

      expect(update.systemInfo['Driver'], 'STM32F4xx');
    });
  });

  group('FirmwareWelcomeUpdate', () {
    test('stores welcome message and optional version', () {
      const update = FirmwareWelcomeUpdate(
        welcomeMessage: 'Grbl 1.1h',
        firmwareVersion: '1.1h',
      );

      expect(update.welcomeMessage, 'Grbl 1.1h');
      expect(update.firmwareVersion, '1.1h');
    });

    test('version is nullable', () {
      const update = FirmwareWelcomeUpdate(welcomeMessage: 'Some firmware');

      expect(update.firmwareVersion, isNull);
    });
  });

  group('PluginsDetectedUpdate', () {
    test('stores plugin list', () {
      const update = PluginsDetectedUpdate(
        plugins: ['Bootloader Entry v0.01', 'SD card v1.00'],
      );

      expect(update.plugins, hasLength(2));
    });
  });

  group('FixtureOffsetUpdate', () {
    test('stores G-code number and offset', () {
      final update = FixtureOffsetUpdate(
        gCodeNumber: 54,
        offset: Point.xyz(10, 20, 30),
      );

      expect(update.gCodeNumber, 54);
      expect(update.offset, Point.xyz(10, 20, 30));
    });

    test('computes systemNumber for WCS', () {
      final update = FixtureOffsetUpdate(
        gCodeNumber: 55,
        offset: Point.xyz(0, 0, 0),
      );

      expect(update.systemNumber, 1); // G55 = system 1
    });

    test('returns -1 for non-WCS', () {
      final update = FixtureOffsetUpdate(
        gCodeNumber: 28,
        offset: Point.xyz(0, 0, 0),
      );

      expect(update.systemNumber, -1);
    });

    test('isWorkCoordinateSystem for G54-G59', () {
      final g54 = FixtureOffsetUpdate(
        gCodeNumber: 54,
        offset: Point.xyz(0, 0, 0),
      );
      final g28 = FixtureOffsetUpdate(
        gCodeNumber: 28,
        offset: Point.xyz(0, 0, 0),
      );

      expect(g54.isWorkCoordinateSystem, isTrue);
      expect(g28.isWorkCoordinateSystem, isFalse);
    });
  });

  group('CodesUpdate', () {
    test('stores active codes', () {
      final update = CodesUpdate(
        activeCodes: ActiveCodes(gCodes: ['G0', 'G54'], mCodes: ['M5']),
      );

      expect(update.activeCodes.hasCode('G0'), isTrue);
      expect(update.activeCodes.hasCode('M5'), isTrue);
    });
  });
}
