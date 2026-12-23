import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('GrblCapabilitiesConfiguration', () {
    group('fromOptFlags', () {
      test('parses OPT flags correctly', () {
        // Arrange
        const flags = 'VNMZSL';
        const sourceMessage = '[OPT:VNMZSL,15,128,3]';

        // Act
        final config = GrblCapabilitiesConfiguration.fromOptFlags(
          flags,
          sourceMessage,
        );

        // Assert
        expect(config.optFlags, equals('VNMZSL'));
        expect(config.supportsVariableSpindle, isTrue);
        expect(config.supportsCoolantMist, isTrue);
        expect(config.supportsHoming, isFalse); // H not in flags
        expect(config.supportsLimits, isTrue);
        expect(config.supportsSafetyDoor, isTrue);
        expect(config.sourceMessages, contains(sourceMessage));
      });
    });

    group('fromNewoptCapabilities', () {
      test('parses NEWOPT capabilities correctly', () {
        // Arrange - the user's problematic message
        const capabilities = [
          'ENUMS',
          'RT+',
          'HOME',
          'ES',
          'SED',
          'ETH',
          'FTP',
          'TMC=7',
          'SD',
          'YM',
        ];
        const sourceMessage =
            '[NEWOPT:ENUMS,RT+,HOME,ES,SED,ETH,FTP,TMC=7,SD,YM]';

        // Act
        final config = GrblCapabilitiesConfiguration.fromNewoptCapabilities(
          capabilities,
          sourceMessage,
        );

        // Assert
        expect(config.extendedCapabilities, contains('ENUMS'));
        expect(config.extendedCapabilities, contains('RT+'));
        expect(config.extendedCapabilities, contains('HOME'));
        expect(config.extendedCapabilities, contains('TMC'));
        expect(config.capabilityValues['TMC'], equals('7'));
        expect(config.supportsEnums, isTrue);
        expect(config.supportsHoming, isTrue); // From extended capabilities
        expect(config.supportsEnhancedRealtime, isTrue);
        expect(config.supportsTmcDrivers, isTrue);
        expect(config.tmcVersion, equals('7'));
        expect(config.sourceMessages, contains(sourceMessage));
      });
    });

    group('merge', () {
      test('merges capabilities from different sources correctly', () {
        // Arrange
        final optConfig = GrblCapabilitiesConfiguration.fromOptFlags(
          'VNMZSL',
          '[OPT:VNMZSL,15,128,3]',
        );

        final newoptConfig =
            GrblCapabilitiesConfiguration.fromNewoptCapabilities([
              'ENUMS',
              'RT+',
              'HOME',
              'TMC=7',
            ], '[NEWOPT:ENUMS,RT+,HOME,TMC=7]');

        // Act
        final merged = optConfig.merge(newoptConfig);

        // Assert - should have capabilities from both sources
        expect(merged.optFlags, equals('VNMZSL'));
        expect(merged.extendedCapabilities, contains('ENUMS'));
        expect(merged.extendedCapabilities, contains('RT+'));
        expect(merged.extendedCapabilities, contains('HOME'));
        expect(merged.capabilityValues['TMC'], equals('7'));
        expect(merged.supportsVariableSpindle, isTrue); // From OPT
        expect(merged.supportsHoming, isTrue); // From NEWOPT
        expect(merged.supportsTmcDrivers, isTrue); // From NEWOPT
        expect(merged.sourceMessages.length, equals(2));
      });

      test('handles order-independent merging', () {
        // Arrange - reverse order
        final newoptConfig =
            GrblCapabilitiesConfiguration.fromNewoptCapabilities([
              'ENUMS',
              'RT+',
            ], '[NEWOPT:ENUMS,RT+]');

        final optConfig = GrblCapabilitiesConfiguration.fromOptFlags(
          'VL',
          '[OPT:VL,15,128]',
        );

        // Act - merge NEWOPT first, then OPT
        final merged = newoptConfig.merge(optConfig);

        // Assert - should work regardless of merge order
        expect(merged.optFlags, equals('VL'));
        expect(merged.extendedCapabilities, contains('ENUMS'));
        expect(merged.supportsVariableSpindle, isTrue);
        expect(merged.supportsEnums, isTrue);
      });
    });
  });
}
