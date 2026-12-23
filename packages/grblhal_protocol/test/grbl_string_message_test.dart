import 'package:grblhal_protocol/grblhal_protocol.dart';
import 'package:test/test.dart';

void main() {
  group('GrblStringMessage.classify', () {
    test('status message', () {
      expect(
        GrblStringMessage.classify('<Idle|MPos:0,0,0>'),
        GrblStringMessageType.status,
      );
    });

    test('configuration message', () {
      expect(
        GrblStringMessage.classify(r'$130=200.000'),
        GrblStringMessageType.configuration,
      );
    });

    test('welcome message — Grbl banner', () {
      expect(
        GrblStringMessage.classify("Grbl 1.1f ['\$' for help]"),
        GrblStringMessageType.welcome,
      );
    });

    test('welcome message — GrblHAL banner', () {
      expect(
        GrblStringMessage.classify('GrblHAL 1.1f [FlexiHAL]'),
        GrblStringMessageType.welcome,
      );
    });

    test('welcome message — GrblHAL alone (no version)', () {
      expect(
        GrblStringMessage.classify('GrblHAL'),
        GrblStringMessageType.welcome,
      );
    });

    test('welcome message — any letter case', () {
      expect(
        GrblStringMessage.classify("grblHAL 1.1f ['\$' for help]"),
        GrblStringMessageType.welcome,
      );
      expect(
        GrblStringMessage.classify("GRBL 1.1F ['\$' for help]"),
        GrblStringMessageType.welcome,
      );
    });

    test('a line that only mentions the firmware is no banner', () {
      expect(GrblStringMessage.isStartupBanner('[MSG:Grbl ready]'), isFalse);
      expect(GrblStringMessage.isStartupBanner('Welcome to Grbl'), isFalse);
      expect(GrblStringMessage.isStartupBanner('Grb'), isFalse);
    });

    test('the parser and the classifier agree on what a banner is', () {
      final parser = GrblMessageParser(GrblRealtimeReportParser());
      for (final line in [
        "GrblHAL 1.1f ['\$' or '\$HELP' for help]",
        "grblHAL 1.1f ['\$' for help]",
        "Grbl 1.1h ['\$' for help]",
        'GrblHAL',
        '[MSG:Grbl ready]',
        'Welcome to Grbl 1.1f',
        'grbl is ready',
        'ok',
      ]) {
        final parsed = parser.parseMessage(content: line).value;
        expect(
          parsed is FirmwareWelcomeResult || parsed is GrblHalDetectedResult,
          GrblStringMessage.isStartupBanner(line),
          reason: line,
        );
      }
    });

    test('acknowledgment', () {
      expect(
        GrblStringMessage.classify('ok'),
        GrblStringMessageType.acknowledgment,
      );
    });

    test('error message', () {
      expect(
        GrblStringMessage.classify('error:1'),
        GrblStringMessageType.error,
      );
    });

    test('other — plugin message', () {
      expect(
        GrblStringMessage.classify('[PLUGIN:Spindle sync v1.02]'),
        GrblStringMessageType.other,
      );
    });

    test('edge case — [MSG:shall proceed] must NOT classify as welcome', () {
      expect(
        GrblStringMessage.classify('[MSG:shall proceed]'),
        GrblStringMessageType.other,
      );
    });

    test('edge case — [MSG:Reset to continue]', () {
      expect(
        GrblStringMessage.classify('[MSG:Reset to continue]'),
        GrblStringMessageType.other,
      );
    });
  });

  group('plane-routing classification (§spec:grblhal-message-routing)', () {
    GrblStringMessage of(String content) => GrblStringMessage(
      content: content,
      type: GrblStringMessage.classify(content),
    );

    test('status report is a status report, not an ack', () {
      final m = of('<Idle|MPos:0,0,0>');
      expect(m.isStatusReport, isTrue);
      expect(m.isAcknowledgement, isFalse);
    });

    test('ok acknowledges a queued line-command', () {
      final m = of('ok');
      expect(m.isAcknowledgement, isTrue);
      expect(m.isStatusReport, isFalse);
    });

    test('error:N acknowledges a queued line-command', () {
      expect(of('error:20').isAcknowledgement, isTrue);
    });

    test('bracketed push reports are neither ack nor status', () {
      expect(of('[PINSTATE:...]').isAcknowledgement, isFalse);
      expect(of('[PINSTATE:...]').isStatusReport, isFalse);
      expect(of('[GC:G0 G54]').isAcknowledgement, isFalse);
    });

    test('welcome and config lines are neither ack nor status', () {
      expect(of('Grbl 1.1f').isAcknowledgement, isFalse);
      expect(of('Grbl 1.1f').isStatusReport, isFalse);
      expect(of(r'$130=200.000').isAcknowledgement, isFalse);
    });
  });
}
