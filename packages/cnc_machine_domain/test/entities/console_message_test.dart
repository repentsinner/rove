import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('ConsoleMessage coalescing key', () {
    group('status reports include field signature', () {
      test('basic report with MPos and FS', () {
        final a = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final b = ConsoleMessage.fromMachine('<Idle|MPos:1,1,1|FS:100,0>');
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('report with WCO does not coalesce with basic report', () {
        final basic = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final withWco = ConsoleMessage.fromMachine(
          '<Idle|MPos:0,0,0|FS:0,0|WCO:0,0,0>',
        );
        expect(basic.canCoalesceWith(withWco), isFalse);
      });

      test('report with Ov does not coalesce with basic report', () {
        final basic = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final withOv = ConsoleMessage.fromMachine(
          '<Idle|MPos:0,0,0|FS:0,0|Ov:100,100,100>',
        );
        expect(basic.canCoalesceWith(withOv), isFalse);
      });

      test('same field set coalesces regardless of values', () {
        final a = ConsoleMessage.fromMachine(
          '<Run|MPos:0,0,0|FS:500,12000|WCO:10,20,30>',
        );
        final b = ConsoleMessage.fromMachine(
          '<Run|MPos:50,50,-5|FS:600,12000|WCO:10,20,30>',
        );
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('different machine state does not coalesce', () {
        final idle = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final run = ConsoleMessage.fromMachine('<Run|MPos:0,0,0|FS:0,0>');
        expect(idle.canCoalesceWith(run), isFalse);
      });

      test('field order does not matter', () {
        final a = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final b = ConsoleMessage.fromMachine('<Idle|FS:0,0|MPos:0,0,0>');
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('report with Pn does not coalesce with basic', () {
        final basic = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
        final withPn = ConsoleMessage.fromMachine(
          '<Idle|MPos:0,0,0|FS:0,0|Pn:XZ>',
        );
        expect(basic.canCoalesceWith(withPn), isFalse);
      });

      test('WCO+Ov does not coalesce with WCO only', () {
        final wcoOnly = ConsoleMessage.fromMachine(
          '<Idle|MPos:0,0,0|FS:0,0|WCO:0,0,0>',
        );
        final wcoAndOv = ConsoleMessage.fromMachine(
          '<Idle|MPos:0,0,0|FS:0,0|WCO:0,0,0|Ov:100,100,100>',
        );
        expect(wcoOnly.canCoalesceWith(wcoAndOv), isFalse);
      });
    });

    group('non-status messages unchanged', () {
      test('ok coalesces with ok', () {
        final a = ConsoleMessage.fromMachine('ok');
        final b = ConsoleMessage.fromMachine('ok');
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('error codes coalesce with same code', () {
        final a = ConsoleMessage.fromMachine('error:20');
        final b = ConsoleMessage.fromMachine('error:20');
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('different error codes do not coalesce', () {
        final a = ConsoleMessage.fromMachine('error:20');
        final b = ConsoleMessage.fromMachine('error:9');
        expect(a.canCoalesceWith(b), isFalse);
      });

      test('user commands coalesce with same command', () {
        final a = ConsoleMessage.fromUser(r'$$');
        final b = ConsoleMessage.fromUser(r'$$');
        expect(a.canCoalesceWith(b), isTrue);
      });

      test('user commands do not coalesce with machine messages', () {
        final user = ConsoleMessage.fromUser('ok');
        final machine = ConsoleMessage.fromMachine('ok');
        expect(user.canCoalesceWith(machine), isFalse);
      });
    });
  });

  group('ConsoleMessage identity', () {
    test('factories assign distinct monotonic ids', () {
      final a = ConsoleMessage.fromMachine('ok');
      final b = ConsoleMessage.fromMachine('ok');
      final c = ConsoleMessage.fromUser(r'$$');
      final d = ConsoleMessage.error('error:20');

      expect(a.id, lessThan(b.id));
      expect(b.id, lessThan(c.id));
      expect(c.id, lessThan(d.id));
    });

    test('coalesceWith preserves the original id', () {
      final original = ConsoleMessage.fromMachine('<Idle|MPos:0,0,0|FS:0,0>');
      final coalesced = original.coalesceWith('<Idle|MPos:1,1,1|FS:0,0>');

      expect(coalesced.id, original.id);
      expect(coalesced.count, 2);
    });

    test('coalesceWith preserves id across multiple coalesces', () {
      final original = ConsoleMessage.fromMachine('ok');
      final once = original.coalesceWith('ok');
      final twice = once.coalesceWith('ok');

      expect(once.id, original.id);
      expect(twice.id, original.id);
    });

    test('copyWithCount preserves id', () {
      final original = ConsoleMessage.fromMachine('ok');
      final copied = original.copyWithCount(5);

      expect(copied.id, original.id);
    });

    test('copyWithValue preserves id', () {
      final original = ConsoleMessage.fromMachine('ok');
      final copied = original.copyWithValue('different');

      expect(copied.id, original.id);
    });
  });
}
