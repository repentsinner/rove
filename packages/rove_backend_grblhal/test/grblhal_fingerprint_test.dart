import 'package:grblhal_protocol/testing.dart' show grblSampleLines;
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/grblhal_fingerprint.dart';
import 'package:test/test.dart';

const _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";
const _status = '<Idle|MPos:0.000,0.000,0.000>';

/// What grblHAL's framer makes of [carried], as the session that takes
/// the link does: the lines it frames, and the fragment it is left with.
Future<List<String>> _framed(String carried) async {
  final framer = GrblProtocolService();
  final lines = <String>[];
  final sub = framer.messageStream.listen(lines.add);
  framer.processRawMessage(carried);
  await Future<void>.delayed(Duration.zero);
  await sub.cancel();
  framer.dispose();

  return lines;
}

/// @spec §spec:backend-detection — grblHAL's fingerprint identifies a
/// grblHAL controller from its welcome banner or a status report. It
/// frames what it is given by grblHAL's own protocol, lines, and carries
/// the identifying message and everything after it to the session.
void main() {
  late GrblHalFingerprint fingerprint;

  setUp(() => fingerprint = GrblHalFingerprint());

  group('identifies', () {
    test('a status report, which a running controller sends when '
        'asked', () {
      expect(fingerprint.read('$_status\r\n'), isNotNull);
    });

    test('a welcome banner, which a controller prints after a reset', () {
      expect(fingerprint.read('$_banner\r\n'), isNotNull);
      expect(
        GrblHalFingerprint().read("Grbl 1.1f ['\$' for help]\r\n"),
        isNotNull,
      );
    });

    test('a status report with no line end, which frames itself', () {
      expect(fingerprint.read(_status), isNotNull);
    });

    test('no other line grblHAL writes', () {
      for (final line in ['ok', 'error:9', '[VER:3.0.0]', '[MSG:Reset]', '']) {
        expect(GrblHalFingerprint().read('$line\r\n'), isNull, reason: line);
      }
    });

    test('no frame of another backend', () {
      for (final frame in [
        '{"type":"hello","protocol_versions":[1]}',
        '{"type":"status"}',
        '{',
      ]) {
        expect(GrblHalFingerprint().read(frame), isNull, reason: frame);
      }
    });

    test('exactly the sample lines that are a banner or a status '
        'report', () {
      for (final line in grblSampleLines) {
        final identified = GrblHalFingerprint().read('$line\r\n') != null;
        expect(identified, GrblHalFingerprint.identifies(line), reason: line);
      }
    });
  });

  group('frames by lines', () {
    test('identifies a line that arrives in two frames', () {
      expect(fingerprint.read('<Idle|MPos:0.000,'), isNull);
      expect(fingerprint.read('0.000,0.000>\r\n'), isNotNull);
    });

    test('identifies a line that follows others in one frame', () {
      expect(fingerprint.read('ok\r\n[MSG:Reset]\r\n$_banner\r\n'), isNotNull);
    });

    test('does not take a fragment for a line', () {
      expect(fingerprint.read('Grbl'), isNull);
      expect(fingerprint.read('HAL 1.1f'), isNull);
    });
  });

  group('carries to the session', () {
    test('the identifying line, framed again as that line', () async {
      final identification = fingerprint.read('$_status\r\n')!;

      expect(await _framed(identification.carried), [_status]);
    });

    test('no line that came before the identifying one', () async {
      final identification = fingerprint.read('ok\r\nerror:9\r\n$_banner\r\n')!;

      expect(await _framed(identification.carried), [_banner]);
    });

    test('every line that followed it in the same frame', () async {
      final identification = fingerprint.read(
        '$_banner\r\n$_status\r\n[MSG:Reset]\r\n',
      )!;

      expect(await _framed(identification.carried), [
        _banner,
        _status,
        '[MSG:Reset]',
      ]);
    });

    test('the unfinished line the frame ended in, which the session\'s '
        'framer finishes', () async {
      final identification = fingerprint.read('$_banner\r\n[VER:3.')!;

      final framer = GrblProtocolService();
      final lines = <String>[];
      final sub = framer.messageStream.listen(lines.add);
      framer
        ..processRawMessage(identification.carried)
        ..processRawMessage('0.0]\r\n');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      framer.dispose();

      expect(lines, [_banner, '[VER:3.0.0]']);
    });
  });
}
