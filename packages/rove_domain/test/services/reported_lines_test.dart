import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:backend-seam — a run's plan says how to read the line its
/// controller reports, so nothing above the seam infers who paces it
void main() {
  group('ReportedLines.ofFile', () {
    test('reads the 1-based file line the controller reports', () {
      const lines = ReportedLines.ofFile();

      expect(lines.fileLineIndex(1), 0);
      expect(lines.fileLineIndex(10), 9);
      expect(lines.fileLineIndex(0), isNull);
    });
  });

  group('ReportedLines.numbered', () {
    test('reads the number a line was sent with', () {
      final lines = ReportedLines.numbered(const {10: 0, 20: 1});

      expect(lines.fileLineIndex(20), 1);
      expect(lines.fileLineIndex(2), isNull);
    });

    test('names no line when no line was sent with a number', () {
      expect(ReportedLines.numbered(const {}).fileLineIndex(2), isNull);
    });

    test('keeps the numbers it was given', () {
      final numbers = {10: 0};
      final lines = ReportedLines.numbered(numbers);
      numbers[20] = 1;

      expect(lines.fileLineIndex(20), isNull);
    });
  });
}
