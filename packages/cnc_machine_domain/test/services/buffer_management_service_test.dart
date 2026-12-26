import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  final service = BufferManagementService();

  group('calculateCommandInterval', () {
    test('sends as fast as allowed when the buffer is unknown', () {
      expect(service.calculateCommandInterval(null, 15), 8);
      expect(service.calculateCommandInterval(15, null), 8);
    });

    test('sends as fast as allowed at or below one used block', () {
      expect(service.calculateCommandInterval(15, 15), 8);
      expect(service.calculateCommandInterval(14, 15), 8);
      // More blocks free than ever observed reads as an empty buffer.
      expect(service.calculateCommandInterval(12, 10), 8);
    });

    test('slows linearly between one and eight used blocks', () {
      // Four used blocks are three sevenths of the way: 8 + 25 * 3 / 7.
      expect(service.calculateCommandInterval(11, 15), 19);
    });

    test('sends as slowly as allowed at or above eight used blocks', () {
      expect(service.calculateCommandInterval(7, 15), 33);
      expect(service.calculateCommandInterval(0, 20), 33);
    });
  });

  group('isMeaningfulMove', () {
    test('sums the axes against a hundredth of a millimetre', () {
      expect(service.isMeaningfulMove(0.006, -0.006), isTrue);
      expect(service.isMeaningfulMove(0.005, 0.0), isFalse);
      expect(service.isMeaningfulMove(0.0, 0.0), isFalse);
    });

    test('in three dimensions sums every axis', () {
      expect(service.isMeaningfulMove3D(0.004, 0.004, -0.004), isTrue);
      expect(service.isMeaningfulMove3D(0.004, 0.004, 0.0), isFalse);
      expect(service.isMeaningfulMove3D(0.0, 0.0, 0.0), isFalse);
    });
  });

  group('calculateBufferUtilization', () {
    test('is the used share of the largest buffer observed', () {
      expect(service.calculateBufferUtilization(4, 10), closeTo(0.6, 1e-9));
    });

    test('is zero when the buffer is unknown, and stays within 0 to 1', () {
      expect(service.calculateBufferUtilization(null, 10), 0.0);
      expect(service.calculateBufferUtilization(4, null), 0.0);
      expect(service.calculateBufferUtilization(12, 10), 0.0);
      expect(service.calculateBufferUtilization(-5, 10), 1.0);
    });
  });

  group('isBufferInOptimalRange', () {
    test('holds from one to eight used blocks inclusive', () {
      expect(service.isBufferInOptimalRange(9, 10), isTrue);
      expect(service.isBufferInOptimalRange(6, 10), isTrue);
      expect(service.isBufferInOptimalRange(2, 10), isTrue);
    });

    test('fails outside that range or when the buffer is unknown', () {
      expect(service.isBufferInOptimalRange(10, 10), isFalse);
      expect(service.isBufferInOptimalRange(1, 10), isFalse);
      expect(service.isBufferInOptimalRange(null, 10), isFalse);
      expect(service.isBufferInOptimalRange(4, null), isFalse);
    });
  });

  test('reports the limits it applies', () {
    final config = service.getConfig();

    expect(config.targetMinUsed, 1.0);
    expect(config.targetMaxUsed, 8.0);
    expect(config.minIntervalMs, 8.0);
    expect(config.maxIntervalMs, 33.0);
    expect(config.minMovementThreshold, 0.01);
  });
}
