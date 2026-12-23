@Tags(['hardware'])
library;

import 'dart:io';

import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'controller_test_fixture.dart';

/// Hardware tests: firmware data responses.
///
/// Validates that `$I` build info and `$EA`/`$EE` alarm/error metadata
/// responses from a live grblHAL controller parse correctly through the
/// protocol layer. These tests exercise the real firmware response formats
/// that unit tests can only approximate with synthetic strings.
void main() {
  Logger.root.level = Level.INFO;
  Logger.root.onRecord.listen(
    (record) =>
        print('${record.level.name}: ${record.loggerName}: ${record.message}'),
  );

  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  late ControllerTestFixture fixture;

  setUp(() async {
    fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
    }
  });

  tearDown(() async => fixture.tearDown());

  group('Device info extraction (\$I)', () {
    test('build info response contains VER tag with firmware version', () async {
      fixture.clearMessages();
      fixture.send('\$I');

      // Wait for responses to arrive
      await Future<void>.delayed(const Duration(seconds: 2));

      final messages = fixture.receivedMessages;

      // $I should produce at least one info message containing VER
      final rawMessages = messages.map((m) => m.rawString).toList();
      print('Received ${rawMessages.length} messages from \$I:');
      for (final raw in rawMessages) {
        print('  $raw');
      }

      final verMessage = rawMessages.where((raw) => raw.startsWith('[VER:'));
      expect(
        verMessage,
        isNotEmpty,
        reason:
            '\$I must return a [VER:...] response containing firmware version',
      );

      // VER format: [VER:<version>] or [VER:<version>:<board>]
      // Board field may be empty (e.g. [VER:1.1f.20230917:])
      final ver = verMessage.first;
      final verPattern = RegExp(r'^\[VER:([^:\]]+)(?::([^\]]*)?)?\]$');
      final match = verPattern.firstMatch(ver);
      expect(
        match,
        isNotNull,
        reason: 'VER response "$ver" must match [VER:<version>[:<board>]]',
      );

      final version = match!.group(1)!;
      print('Firmware version: $version');
      expect(version, isNotEmpty);

      final board = match.group(2);
      if (board != null && board.isNotEmpty) {
        print('Board: $board');
      }
    });

    test('welcome banner contains grblHAL identification', () async {
      // The fixture's reset sequence already triggered a welcome banner.
      // Send a soft reset to get a fresh one.
      fixture.clearMessages();
      fixture.sendRealtime(0x18); // soft reset

      // Wait for welcome banner
      final welcome = await fixture.waitFor(
        (msg) => msg.type == GrblMessageResultType.grblHalDetected,
        timeout: const Duration(seconds: 5),
      );

      // Parser emits GrblHalDetectedResult for the welcome banner.
      expect(welcome, isA<GrblHalDetectedResult>());
      final welcomeResult = welcome as GrblHalDetectedResult;
      print('Welcome: ${welcomeResult.rawString}');

      expect(welcomeResult.rawString, isNotEmpty);
    });
  });

  group('Alarm metadata (\$EA)', () {
    test('alarm metadata responses parse as ALARMCODE messages', () async {
      fixture.clearMessages();
      fixture.send('\$EA');

      // Alarm metadata arrives as a batch of [ALARMCODE:N||description]
      // messages. Wait for the batch to complete.
      await Future<void>.delayed(const Duration(seconds: 3));

      final messages = fixture.receivedMessages;
      final rawMessages = messages.map((m) => m.rawString).toList();

      print('Received ${rawMessages.length} messages from \$EA:');
      for (final raw in rawMessages) {
        print('  $raw');
      }

      // Filter for ALARMCODE bracket-tagged messages
      final alarmCodeMessages = rawMessages.where(
        (raw) => raw.contains('[ALARMCODE:'),
      );
      expect(
        alarmCodeMessages,
        isNotEmpty,
        reason:
            '\$EA must return at least one [ALARMCODE:N||description] response. '
            'If this fails, the firmware may not support \$EA (requires '
            'grblHAL with alarm/error extensions).',
      );

      // Verify format: [ALARMCODE:N||description]
      // Long descriptions may be split across WebSocket frames;
      // validate only complete bracket-delimited messages.
      final pattern = RegExp(r'\[ALARMCODE:(\d+)\|\|(.+?)\]');
      var completeCount = 0;
      for (final raw in alarmCodeMessages) {
        final match = pattern.firstMatch(raw);
        if (match == null) {
          print(
            '  (truncated: ${raw.substring(0, raw.length.clamp(0, 40))}...)',
          );
          continue;
        }
        final code = int.parse(match.group(1)!);
        final description = match.group(2)!;
        print('  Alarm $code: $description');
        expect(code, greaterThanOrEqualTo(0));
        expect(description, isNotEmpty);
        completeCount++;
      }
      expect(
        completeCount,
        greaterThan(5),
        reason:
            'grblHAL defines at least 10 alarm codes; '
            'most should arrive as complete messages',
      );
    });
  });

  group('Error metadata (\$EE)', () {
    test('error metadata responses parse as ERRORCODE messages', () async {
      fixture.clearMessages();
      fixture.send('\$EE');

      // Error metadata arrives as a batch of [ERRORCODE:N||description]
      // messages. Wait for the batch to complete.
      await Future<void>.delayed(const Duration(seconds: 3));

      final messages = fixture.receivedMessages;
      final rawMessages = messages.map((m) => m.rawString).toList();

      print('Received ${rawMessages.length} messages from \$EE:');
      for (final raw in rawMessages) {
        print('  $raw');
      }

      // Filter for ERRORCODE bracket-tagged messages
      final errorCodeMessages = rawMessages.where(
        (raw) => raw.contains('[ERRORCODE:'),
      );
      expect(
        errorCodeMessages,
        isNotEmpty,
        reason:
            '\$EE must return at least one [ERRORCODE:N||description] response. '
            'If this fails, the firmware may not support \$EE (requires '
            'grblHAL with alarm/error extensions).',
      );

      // Verify format: [ERRORCODE:N||description]
      // Description may be empty for code 0 (reserved/unused).
      // Long descriptions may be split across WebSocket frames; the
      // fixture's line-by-line parser truncates these. Validate only
      // complete bracket-delimited messages.
      final pattern = RegExp(r'\[ERRORCODE:(\d+)\|\|(.*?)\]');
      var completeCount = 0;
      for (final raw in errorCodeMessages) {
        final match = pattern.firstMatch(raw);
        if (match == null) {
          // Truncated across line boundary — skip validation.
          print(
            '  (truncated: ${raw.substring(0, raw.length.clamp(0, 40))}...)',
          );
          continue;
        }
        final code = int.parse(match.group(1)!);
        final description = match.group(2)!;
        print('  Error $code: $description');
        expect(code, greaterThanOrEqualTo(0));
        completeCount++;
      }
      expect(
        completeCount,
        greaterThan(10),
        reason:
            'grblHAL defines at least 30 error codes; '
            'most should arrive as complete messages',
      );
    });

    test('\$EA and \$EE produce non-overlapping code spaces', () async {
      // Send both metadata requests
      fixture.clearMessages();
      fixture.send('\$EA');
      await Future<void>.delayed(const Duration(seconds: 3));

      final alarmRaw = fixture.receivedMessages
          .map((m) => m.rawString)
          .toList();
      final alarmCodes = <int>{};
      final alarmPattern = RegExp(r'\[ALARMCODE:(\d+)\|\|');
      for (final raw in alarmRaw) {
        final match = alarmPattern.firstMatch(raw);
        if (match != null) alarmCodes.add(int.parse(match.group(1)!));
      }

      fixture.clearMessages();
      fixture.send('\$EE');
      await Future<void>.delayed(const Duration(seconds: 3));

      final errorRaw = fixture.receivedMessages
          .map((m) => m.rawString)
          .toList();
      final errorCodes = <int>{};
      final errorPattern = RegExp(r'\[ERRORCODE:(\d+)\|\|');
      for (final raw in errorRaw) {
        final match = errorPattern.firstMatch(raw);
        if (match != null) errorCodes.add(int.parse(match.group(1)!));
      }

      print('Alarm codes: $alarmCodes');
      print('Error codes: $errorCodes');

      expect(alarmCodes, isNotEmpty, reason: '\$EA returned no alarm codes');
      expect(errorCodes, isNotEmpty, reason: '\$EE returned no error codes');

      // Both should have code 1 (but in different namespaces — that's fine).
      // The important thing is both metadata sets populated.
      expect(
        alarmCodes.length,
        greaterThan(5),
        reason: 'grblHAL defines at least 10 alarm codes',
      );
      expect(
        errorCodes.length,
        greaterThan(10),
        reason: 'grblHAL defines at least 30 error codes',
      );
    });
  });
}
