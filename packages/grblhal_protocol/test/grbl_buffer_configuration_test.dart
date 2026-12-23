import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('GrblBufferConfiguration', () {
    group('fromOptionsMessage', () {
      test('parses standard grblHAL OPTIONS message', () {
        // Arrange
        const message = '[OPT:VNMZSL,15,128,3]';

        // Act
        final config = GrblBufferConfiguration.fromOptionsMessage(message);

        // Assert
        expect(config, isNotNull);
        expect(config!.plannerBlocks, equals(15));
        expect(config.rxBufferSize, equals(128));
        expect(config.txBufferSize, equals(3));
        expect(config.optionsFlags, equals('VNMZSL'));
        expect(config.sourceMessage, equals(message));
      });

      test('parses OPTIONS message without TX buffer size', () {
        // Arrange
        const message = '[OPT:VL,128,256]';

        // Act
        final config = GrblBufferConfiguration.fromOptionsMessage(message);

        // Assert
        expect(config, isNotNull);
        expect(config!.plannerBlocks, equals(128));
        expect(config.rxBufferSize, equals(256));
        expect(config.txBufferSize, isNull);
        expect(config.optionsFlags, equals('VL'));
      });

      test('parses minimal OPTIONS message', () {
        // Arrange - minimum required: flags, planner blocks, rx buffer
        const message = '[OPT:V,32,512]';

        // Act
        final config = GrblBufferConfiguration.fromOptionsMessage(message);

        // Assert
        expect(config, isNotNull);
        expect(config!.plannerBlocks, equals(32));
        expect(config.rxBufferSize, equals(512));
        expect(config.txBufferSize, isNull);
        expect(config.optionsFlags, equals('V'));
      });

      test('returns null for invalid message format', () {
        // Arrange
        const invalidMessages = [
          '[VER:grblHAL]', // Wrong message type
          '[OPT:V]', // Too few parts
          '[OPT:V,invalid,128]', // Invalid number
          'OPT:V,15,128', // Missing brackets
          '[MSG:Invalid]', // Wrong prefix
        ];

        for (final message in invalidMessages) {
          // Act & Assert
          final config = GrblBufferConfiguration.fromOptionsMessage(message);
          expect(config, isNull, reason: 'Should return null for: $message');
        }
      });

      test('returns null for NEWOPT message', () {
        // Arrange - NEWOPT messages should not parse as buffer config
        const message = '[NEWOPT:ENUMS,RT+,HOME,ES,SED,ETH,FTP,TMC=7,SD,YM]';

        // Act
        final config = GrblBufferConfiguration.fromOptionsMessage(message);

        // Assert
        expect(config, isNull);
      });
    });

    group('feature detection', () {
      test('correctly detects variable spindle support', () {
        // Arrange
        const messageWithV = '[OPT:VNMZSL,15,128]';
        const messageWithoutV = '[OPT:NMZSL,15,128]';

        // Act
        final configWithV = GrblBufferConfiguration.fromOptionsMessage(
          messageWithV,
        );
        final configWithoutV = GrblBufferConfiguration.fromOptionsMessage(
          messageWithoutV,
        );

        // Assert
        expect(configWithV!.supportsVariableSpindle, isTrue);
        expect(configWithoutV!.supportsVariableSpindle, isFalse);
      });

      test('correctly detects other feature flags', () {
        // Arrange
        const message = '[OPT:VNMHLPSD,15,128]';

        // Act
        final config = GrblBufferConfiguration.fromOptionsMessage(message)!;

        // Assert
        expect(config.supportsVariableSpindle, isTrue); // V
        expect(config.supportsCoolantMist, isTrue); // M
        expect(config.supportsHoming, isTrue); // H
        expect(config.supportsLimits, isTrue); // L
        expect(config.supportsProbe, isTrue); // P
        expect(config.supportsSafetyDoor, isTrue); // S
        expect(config.supportsSpindleDirection, isTrue); // D
      });
    });

    group('copyWith', () {
      test('creates copy with updated values', () {
        // Arrange
        const original = GrblBufferConfiguration(
          plannerBlocks: 15,
          rxBufferSize: 128,
          txBufferSize: 3,
          optionsFlags: 'VL',
          sourceMessage: '[OPT:VL,15,128,3]',
        );

        // Act
        final copy = original.copyWith(plannerBlocks: 128, rxBufferSize: 256);

        // Assert
        expect(copy.plannerBlocks, equals(128));
        expect(copy.rxBufferSize, equals(256));
        expect(copy.txBufferSize, equals(3)); // Unchanged
        expect(copy.optionsFlags, equals('VL')); // Unchanged
      });
    });

    group('equality and toString', () {
      test('equality works correctly', () {
        // Arrange
        const config1 = GrblBufferConfiguration(
          plannerBlocks: 15,
          rxBufferSize: 128,
          optionsFlags: 'VL',
          sourceMessage: '[OPT:VL,15,128]',
        );

        const config2 = GrblBufferConfiguration(
          plannerBlocks: 15,
          rxBufferSize: 128,
          optionsFlags: 'VL',
          sourceMessage: '[OPT:VL,15,128]',
        );

        final config3 = config1.copyWith(plannerBlocks: 128);

        // Assert
        expect(config1, equals(config2));
        expect(config1, isNot(equals(config3)));
      });

      test('toString provides useful debugging info', () {
        // Arrange
        const config = GrblBufferConfiguration(
          plannerBlocks: 15,
          rxBufferSize: 128,
          optionsFlags: 'VL',
          sourceMessage: '[OPT:VL,15,128]',
        );

        // Act
        final str = config.toString();

        // Assert
        expect(str, contains('15'));
        expect(str, contains('128'));
        expect(str, contains('VL'));
        expect(str, contains('GrblBufferConfiguration'));
      });
    });
  });
}
