import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  /// @spec §spec:work-envelope-protection — SafetyValidator enforces limits based on machine state
  group('SafetyValidator Machine State Validation', () {
    late SafetyValidator safetyValidator;

    setUp(() {
      safetyValidator = SafetyValidator();
    });

    group('jogSafeStates', () {
      test('contains idle, jogging, and check states', () {
        final states = safetyValidator.jogSafeStates;

        expect(states, contains(MachineStatus.idle));
        expect(states, contains(MachineStatus.jogging));
        expect(states, contains(MachineStatus.check));
        expect(states, hasLength(3));
      });
    });

    group('canAcceptGCode', () {
      test('returns true for idle state', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: true,
          isOnline: true,
          currentStatus: .idle,
        );

        expect(result, isTrue);
      });

      test('returns true for running state', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: true,
          isOnline: true,
          currentStatus: .running,
        );

        expect(result, isTrue);
      });

      test('returns true for paused state', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: true,
          isOnline: true,
          currentStatus: .paused,
        );

        expect(result, isTrue);
      });

      test('returns false for alarm state', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: true,
          isOnline: true,
          currentStatus: .alarm,
        );

        expect(result, isFalse);
      });

      test('returns false when controller not available', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: false,
          isOnline: true,
          currentStatus: .idle,
        );

        expect(result, isFalse);
      });

      test('returns false when offline', () {
        final result = safetyValidator.canAcceptGCode(
          hasController: true,
          isOnline: false,
          currentStatus: .idle,
        );

        expect(result, isFalse);
      });
    });

    group('canUpdatePosition', () {
      test('returns true for idle status', () {
        expect(safetyValidator.canUpdatePosition(.idle), isTrue);
      });

      test('returns true for jogging status', () {
        expect(safetyValidator.canUpdatePosition(.jogging), isTrue);
      });

      test('returns true for running status', () {
        expect(safetyValidator.canUpdatePosition(.running), isTrue);
      });

      test('returns false for alarm status', () {
        expect(safetyValidator.canUpdatePosition(.alarm), isFalse);
      });

      test('returns false for error status', () {
        expect(safetyValidator.canUpdatePosition(.error), isFalse);
      });

      test('returns false for unknown status', () {
        expect(safetyValidator.canUpdatePosition(.unknown), isFalse);
      });

      test('returns false for homing status', () {
        expect(safetyValidator.canUpdatePosition(.homing), isFalse);
      });

      test('returns false for hold status', () {
        expect(safetyValidator.canUpdatePosition(.hold), isFalse);
      });
    });

    group('canEmergencyStop', () {
      test('returns true when connected', () {
        final result = safetyValidator.canEmergencyStop(
          hasController: true,
          isOnline: true,
        );

        expect(result, isTrue);
      });

      test('returns false when controller not available', () {
        final result = safetyValidator.canEmergencyStop(
          hasController: false,
          isOnline: true,
        );

        expect(result, isFalse);
      });

      test('returns false when offline', () {
        final result = safetyValidator.canEmergencyStop(
          hasController: true,
          isOnline: false,
        );

        expect(result, isFalse);
      });

      test('returns true regardless of machine status when connected', () {
        const allStates = MachineStatus.values;

        for (final status in allStates) {
          final result = safetyValidator.canEmergencyStop(
            hasController: true,
            isOnline: true,
          );

          expect(
            result,
            isTrue,
            reason: 'Emergency stop should work in $status state',
          );
        }
      });
    });
  });
}
