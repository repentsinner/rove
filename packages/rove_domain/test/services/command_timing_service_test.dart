import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('CommandTimingService.shouldSendCommand', () {
    final service = CommandTimingService();
    final last = DateTime(2026, 1, 1, 12);

    test('sends when no command has been sent yet', () {
      expect(service.shouldSendCommand(null, 100, now: last), isTrue);
    });

    test('waits until the interval has passed', () {
      expect(
        service.shouldSendCommand(
          last,
          100,
          now: last.add(const Duration(milliseconds: 99)),
        ),
        isFalse,
      );
    });

    test('sends once the interval has passed', () {
      expect(
        service.shouldSendCommand(
          last,
          100,
          now: last.add(const Duration(milliseconds: 100)),
        ),
        isTrue,
      );
    });
  });
}
