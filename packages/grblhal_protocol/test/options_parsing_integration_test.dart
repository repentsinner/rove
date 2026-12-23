import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

/// Integration test for complete OPTIONS message parsing flow
///
/// This tests the end-to-end flow:
/// 1. OPTIONS message -> GrblMessageParser
/// 2. GrblMessageParser -> OptionsParseResult (OPT) or CapabilitiesUpdateResult (NEWOPT)
/// 3. Result -> GrblBufferConfiguration entity
/// 4. GrblBufferConfiguration -> usable buffer management data
void main() {
  group('OPTIONS Parsing Integration', () {
    late GrblMessageParser parser;

    setUp(() {
      final realtimeParser = GrblRealtimeReportParser();
      parser = GrblMessageParser(realtimeParser);
    });

    group('complete parsing flow', () {
      test('parses grblHAL OPTIONS message end-to-end', () async {
        // Arrange: Real OPTIONS message from grblHAL controller
        const optionsMessage = '[OPT:VNMZSL,15,128,3]';

        // Act: Parse message through real parser
        final result = parser.parseMessage(content: optionsMessage);

        // Assert: Should successfully parse as OptionsParseResult
        expect(result.isSuccess, isTrue);
        expect(result.value, isA<OptionsParseResult>());

        final optionsResult = result.value as OptionsParseResult;
        final config = optionsResult.bufferConfiguration;

        // Verify parsed configuration data
        expect(config.plannerBlocks, equals(15));
        expect(config.rxBufferSize, equals(128));
        expect(config.txBufferSize, equals(3));
        expect(config.optionsFlags, equals('VNMZSL'));
        expect(config.sourceMessage, equals(optionsMessage));

        // Verify feature detection works
        expect(config.supportsVariableSpindle, isTrue); // V flag
        expect(config.supportsCoolantMist, isTrue); // M flag
        expect(config.supportsHoming, isFalse); // No H flag
        expect(config.supportsLimits, isTrue); // L flag
        expect(config.supportsSafetyDoor, isTrue); // S flag
      });

      test('parses different controller sizes correctly', () async {
        final testCases = [
          // Standard 15-block grbl controller
          (
            message: '[OPT:VL,15,128]',
            expectedPlanner: 15,
            expectedRx: 128,
            expectedTx: null,
          ),
          // Large grblHAL controller
          (
            message: '[OPT:VNMZSL,128,256,8]',
            expectedPlanner: 128,
            expectedRx: 256,
            expectedTx: 8,
          ),
          // Custom controller configuration
          (
            message: '[OPT:VM,64,512]',
            expectedPlanner: 64,
            expectedRx: 512,
            expectedTx: null,
          ),
        ];

        for (final testCase in testCases) {
          // Act: Parse each message
          final result = parser.parseMessage(content: testCase.message);

          // Assert: All should parse correctly
          expect(
            result.isSuccess,
            isTrue,
            reason: 'Failed to parse: ${testCase.message}',
          );

          final optionsResult = result.value as OptionsParseResult;
          final config = optionsResult.bufferConfiguration;

          expect(
            config.plannerBlocks,
            equals(testCase.expectedPlanner),
            reason: 'Wrong planner blocks for: ${testCase.message}',
          );
          expect(
            config.rxBufferSize,
            equals(testCase.expectedRx),
            reason: 'Wrong RX buffer size for: ${testCase.message}',
          );
          expect(
            config.txBufferSize,
            equals(testCase.expectedTx),
            reason: 'Wrong TX buffer size for: ${testCase.message}',
          );
        }
      });

      test('handles NEWOPT messages correctly', () async {
        // Arrange: NEWOPT format message
        const newoptMessage = '[NEWOPT:VNMZSL,32,256,4]';

        // Act: Parse message
        final result = parser.parseMessage(content: newoptMessage);

        // Assert: Should parse as capabilities update
        expect(result.isSuccess, isTrue);
        expect(result.value, isA<CapabilitiesUpdateResult>());

        final capabilitiesResult = result.value as CapabilitiesUpdateResult;
        final capabilities = capabilitiesResult.capabilities;

        // NEWOPT returns capabilities, verify the raw message is preserved
        expect(capabilities, isNotNull);
      });

      test('provides buffer configuration data for downstream use', () async {
        // Test that we can extract buffer configuration data successfully

        // Small controller
        final smallResult = parser.parseMessage(content: '[OPT:V,4,64]');
        expect(smallResult.isSuccess, isTrue);
        final smallConfig =
            (smallResult.value as OptionsParseResult).bufferConfiguration;
        expect(smallConfig.plannerBlocks, equals(4));
        expect(smallConfig.rxBufferSize, equals(64));

        // Large controller
        final largeResult = parser.parseMessage(content: '[OPT:VL,15,128]');
        expect(largeResult.isSuccess, isTrue);
        final largeConfig =
            (largeResult.value as OptionsParseResult).bufferConfiguration;
        expect(largeConfig.plannerBlocks, equals(15));
        expect(largeConfig.rxBufferSize, equals(128));
      });

      test('handles malformed OPTIONS messages gracefully', () async {
        final malformedMessages = [
          '[OPT:VL]', // Missing buffer sizes
          '[OPT:VL,invalid,128]', // Invalid number format
          '[OPT:,15,128]', // Empty flags
          'OPT:VL,15,128', // Missing brackets
          '[INVALID:VL,15,128]', // Wrong prefix
        ];

        for (final message in malformedMessages) {
          final result = parser.parseMessage(content: message);

          // Should either parse as unknown or system info, not buffer config
          expect(result.isSuccess, isTrue);
          expect(
            result.value,
            isNot(isA<OptionsParseResult>()),
            reason: 'Should not parse as buffer config: $message',
          );
        }
      });
    });

    group('data extraction for consumers', () {
      test(
        'provides structured data that JoggingBloc can use for buffer decisions',
        () async {
          // Arrange: Parse OPTIONS message like JoggingBloc would receive
          const message = '[OPT:VNMZSL,128,256,8]';

          // Act: Parse and extract buffer info
          final result = parser.parseMessage(content: message);

          // Assert: Has all data needed for buffer management
          expect(result.isSuccess, isTrue);
          final config =
              (result.value as OptionsParseResult).bufferConfiguration;

          // Critical data for continuous jogging buffer management
          expect(config.plannerBlocks, isNotNull);
          expect(config.plannerBlocks, greaterThan(0));
          expect(config.rxBufferSize, isNotNull);
          expect(config.rxBufferSize, greaterThan(0));

          // Should provide authoritative buffer size instead of hardcoded 15
          expect(config.plannerBlocks, equals(128)); // Not hardcoded 15!

          // Debug info for troubleshooting buffer issues
          expect(config.debugSummary, isNotEmpty);
          expect(config.debugSummary, contains('128'));
          expect(config.debugSummary, contains('256'));
        },
      );

      test('supports fallback strategy validation', () async {
        // This test validates that we can detect when OPTIONS parsing
        // should fall back to idle state detection

        // Case 1: Valid OPTIONS - should NOT need fallback
        final validResult = parser.parseMessage(content: '[OPT:VL,15,128]');
        expect(validResult.isSuccess, isTrue);
        expect(validResult.value, isA<OptionsParseResult>());

        // Case 2: Invalid OPTIONS - should fall back to idle state detection
        final invalidResult = parser.parseMessage(content: '[OPT:INVALID]');
        expect(invalidResult.isSuccess, isTrue);
        expect(invalidResult.value, isNot(isA<OptionsParseResult>()));
        // This would trigger fallback to idle state detection in JoggingBloc
      });
    });
  });
}
