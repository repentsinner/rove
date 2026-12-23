import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:alarm-management — MachineAlarm entity represents grblHAL alarm codes
  group('MachineAlarm Entity', () {
    late DateTime testTime;

    setUp(() {
      testTime = DateTime(2025, 1, 1, 12);
    });

    group('Construction', () {
      test('should create alarm with required fields', () {
        final alarm = MachineAlarm.create(code: 1, detectedAt: testTime);

        expect(alarm.code, equals(1));
        expect(alarm.detectedAt, equals(testTime));
        expect(alarm.name, isNull);
        expect(alarm.description, isNull);
        expect(alarm.groupId, isNull);
        expect(alarm.isActive, isTrue);
        expect(alarm.clearedAt, isNull);
      });

      test('should create alarm with all fields', () {
        final alarm = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          description: 'Hard limit has been triggered',
          groupId: 10,
          detectedAt: testTime,
          isActive: false,
          clearedAt: testTime.add(const Duration(seconds: 30)),
        );

        expect(alarm.code, equals(1));
        expect(alarm.name, equals('Hard limit'));
        expect(alarm.description, equals('Hard limit has been triggered'));
        expect(alarm.groupId, equals(10));
        expect(alarm.isActive, isFalse);
        expect(
          alarm.clearedAt,
          equals(testTime.add(const Duration(seconds: 30))),
        );
      });
    });

    group('Equality', () {
      test('should be equal when all properties match', () {
        final alarm1 = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
        );

        final alarm2 = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
        );

        expect(alarm1, equals(alarm2));
        expect(alarm1.hashCode, equals(alarm2.hashCode));
      });

      test('should not be equal when properties differ', () {
        final alarm1 = MachineAlarm.create(code: 1, detectedAt: testTime);

        final alarm2 = MachineAlarm.create(code: 2, detectedAt: testTime);

        expect(alarm1, isNot(equals(alarm2)));
      });
    });

    group('copyWith', () {
      test('should create copy with updated properties', () {
        final original = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
        );

        final clearTime = testTime.add(const Duration(seconds: 30));
        final updated = original.copyWith(
          isActive: false,
          clearedAt: clearTime,
        );

        expect(updated.code, equals(original.code));
        expect(updated.name, equals(original.name));
        expect(updated.detectedAt, equals(original.detectedAt));
        expect(updated.isActive, isFalse);
        expect(updated.clearedAt, equals(clearTime));
      });

      test('should preserve original properties when not specified', () {
        final original = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          description: 'Hard limit triggered',
          detectedAt: testTime,
        );

        final updated = original.copyWith(isActive: false);

        expect(updated.code, equals(original.code));
        expect(updated.name, equals(original.name));
        expect(updated.description, equals(original.description));
        expect(updated.detectedAt, equals(original.detectedAt));
        expect(updated.isActive, isFalse);
      });
    });

    group('Business Logic', () {
      test('should determine severity based on alarm code', () {
        final hardLimitAlarm = MachineAlarm.create(
          code: 1,
          detectedAt: testTime,
        );
        final softLimitAlarm = MachineAlarm.create(
          code: 2,
          detectedAt: testTime,
        );
        final eStopAlarm = MachineAlarm.create(code: 10, detectedAt: testTime);
        final homingAlarm = MachineAlarm.create(code: 11, detectedAt: testTime);
        final unknownAlarm = MachineAlarm.create(
          code: 99,
          detectedAt: testTime,
        );

        expect(hardLimitAlarm.severity, equals(AlarmSeverity.critical));
        expect(softLimitAlarm.severity, equals(AlarmSeverity.critical));
        expect(eStopAlarm.severity, equals(AlarmSeverity.critical));
        expect(homingAlarm.severity, equals(AlarmSeverity.warning));
        expect(unknownAlarm.severity, equals(AlarmSeverity.error));
      });

      test('should determine recovery action based on alarm code', () {
        final hardLimitAlarm = MachineAlarm.create(
          code: 1,
          detectedAt: testTime,
        );
        final softLimitAlarm = MachineAlarm.create(
          code: 2,
          detectedAt: testTime,
        );
        final eStopAlarm = MachineAlarm.create(code: 10, detectedAt: testTime);
        final homingAlarm = MachineAlarm.create(code: 11, detectedAt: testTime);
        final unknownAlarm = MachineAlarm.create(
          code: 99,
          detectedAt: testTime,
        );

        expect(hardLimitAlarm.recommendedAction, equals(RecoveryAction.home));
        expect(softLimitAlarm.recommendedAction, equals(RecoveryAction.unlock));
        expect(eStopAlarm.recommendedAction, equals(RecoveryAction.unlock));
        expect(homingAlarm.recommendedAction, equals(RecoveryAction.home));
        expect(unknownAlarm.recommendedAction, equals(RecoveryAction.reset));
      });

      test('should calculate duration for cleared alarms', () {
        final detectedTime = testTime;
        final clearedTime = testTime.add(
          const Duration(minutes: 2, seconds: 30),
        );

        final alarm = MachineAlarm.create(
          code: 1,
          detectedAt: detectedTime,
          isActive: false,
          clearedAt: clearedTime,
        );

        expect(alarm.duration, equals(const Duration(minutes: 2, seconds: 30)));
      });

      test('should return null duration for active alarms', () {
        final alarm = MachineAlarm.create(code: 1, detectedAt: testTime);

        expect(alarm.duration, isNull);
      });

      test('should provide display name with fallback', () {
        final namedAlarm = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
        );

        final unnamedAlarm = MachineAlarm.create(code: 2, detectedAt: testTime);

        expect(namedAlarm.displayName, equals('Hard limit'));
        expect(unnamedAlarm.displayName, equals('Alarm 2'));
      });

      test('should provide display description with fallback', () {
        final describedAlarm = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          description: 'Hard limit has been triggered',
          detectedAt: testTime,
        );

        final undescribedAlarm = MachineAlarm.create(
          code: 2,
          detectedAt: testTime,
        );

        expect(
          describedAlarm.displayDescription,
          equals('Hard limit has been triggered'),
        );
        expect(
          undescribedAlarm.displayDescription,
          equals('Alarm code 2 occurred'),
        );
      });
    });

    group('Validation', () {
      test('should validate alarm code is non-negative', () {
        expect(
          () => MachineAlarm.create(code: -1, detectedAt: testTime),
          throwsArgumentError,
        );
      });

      test('should accept zero and positive alarm codes', () {
        expect(
          () => MachineAlarm.create(code: 0, detectedAt: testTime),
          returnsNormally,
        );

        expect(
          () => MachineAlarm.create(code: 99, detectedAt: testTime),
          returnsNormally,
        );
      });

      test('should validate cleared time is after detected time', () {
        expect(
          () => MachineAlarm.create(
            code: 1,
            detectedAt: testTime,
            clearedAt: testTime.subtract(const Duration(seconds: 1)),
          ),
          throwsArgumentError,
        );
      });

      test('should accept valid cleared time', () {
        expect(
          () => MachineAlarm.create(
            code: 1,
            detectedAt: testTime,
            clearedAt: testTime.add(const Duration(seconds: 1)),
          ),
          returnsNormally,
        );
      });

      test('should validate inactive alarms have cleared time', () {
        expect(
          () => MachineAlarm.create(
            code: 1,
            detectedAt: testTime,
            isActive: false,
          ),
          throwsArgumentError,
        );
      });
    });

    group('Clearing', () {
      test('should clear active alarm', () {
        final activeAlarm = MachineAlarm.create(code: 1, detectedAt: testTime);

        final clearTime = testTime.add(const Duration(seconds: 30));
        final clearedAlarm = activeAlarm.clear(clearTime);

        expect(clearedAlarm.isActive, isFalse);
        expect(clearedAlarm.clearedAt, equals(clearTime));
        expect(clearedAlarm.code, equals(activeAlarm.code));
        expect(clearedAlarm.detectedAt, equals(activeAlarm.detectedAt));
      });

      test('should throw when clearing already cleared alarm', () {
        final clearedAlarm = MachineAlarm.create(
          code: 1,
          detectedAt: testTime,
          isActive: false,
          clearedAt: testTime.add(const Duration(seconds: 10)),
        );

        expect(
          () => clearedAlarm.clear(testTime.add(const Duration(seconds: 20))),
          throwsStateError,
        );
      });
    });

    group('toString', () {
      test('should provide meaningful string representation', () {
        final alarm = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
        );

        final result = alarm.toString();
        expect(result, contains('Alarm 1'));
        expect(result, contains('Hard limit'));
        expect(result, contains('active'));
      });

      test('should indicate cleared status', () {
        final alarm = MachineAlarm.create(
          code: 1,
          name: 'Hard limit',
          detectedAt: testTime,
          isActive: false,
          clearedAt: testTime.add(const Duration(seconds: 30)),
        );

        final result = alarm.toString();
        expect(result, contains('cleared'));
      });
    });
  });

  group('AlarmSeverity', () {
    test('should have correct display names', () {
      expect(AlarmSeverity.info.displayName, equals('Info'));
      expect(AlarmSeverity.warning.displayName, equals('Warning'));
      expect(AlarmSeverity.error.displayName, equals('Error'));
      expect(AlarmSeverity.critical.displayName, equals('Critical'));
      expect(AlarmSeverity.fatal.displayName, equals('Fatal'));
    });

    test('should have correct icons', () {
      expect(AlarmSeverity.info.icon, equals('ℹ️'));
      expect(AlarmSeverity.warning.icon, equals('⚠️'));
      expect(AlarmSeverity.error.icon, equals('❌'));
      expect(AlarmSeverity.critical.icon, equals('🚨'));
      expect(AlarmSeverity.fatal.icon, equals('💀'));
    });
  });

  group('RecoveryAction', () {
    test('should have correct display names', () {
      expect(RecoveryAction.none.displayName, equals('No Action Required'));
      expect(RecoveryAction.unlock.displayName, equals('Unlock Machine'));
      expect(RecoveryAction.home.displayName, equals('Home Machine'));
      expect(RecoveryAction.reset.displayName, equals('Soft Reset'));
      expect(RecoveryAction.manual.displayName, equals('Manual Intervention'));
    });

    test('should return correct recovery commands', () {
      expect(RecoveryAction.unlock.recoveryCommand, isA<UnlockCommand>());
      expect(RecoveryAction.home.recoveryCommand, isA<HomingCommand>());
      expect(RecoveryAction.reset.recoveryCommand, isA<SoftResetCommand>());
      expect(RecoveryAction.none.recoveryCommand, isNull);
      expect(RecoveryAction.manual.recoveryCommand, isNull);
    });
  });
}
