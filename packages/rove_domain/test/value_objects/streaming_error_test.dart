import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('StreamingError', () {
    test('supports optional description field', () {
      const error = StreamingError(
        lineIndex: 5,
        errorCode: 20,
        commandText: 'G28.1',
        description: 'Unsupported or invalid G-code command',
      );

      expect(error.description, 'Unsupported or invalid G-code command');
      expect(error.errorCode, 20);
      expect(error.lineIndex, 5);
      expect(error.commandText, 'G28.1');
    });

    test('description defaults to null for backward compatibility', () {
      const error = StreamingError(
        lineIndex: 0,
        errorCode: 1,
        commandText: 'X',
      );

      expect(error.description, isNull);
    });

    test('description is included in equality', () {
      const errorWithDesc = StreamingError(
        lineIndex: 5,
        errorCode: 20,
        commandText: 'G28.1',
        description: 'Unsupported command',
      );

      const errorWithoutDesc = StreamingError(
        lineIndex: 5,
        errorCode: 20,
        commandText: 'G28.1',
      );

      expect(errorWithDesc, isNot(equals(errorWithoutDesc)));
    });

    test('toString includes description when present', () {
      const error = StreamingError(
        lineIndex: 5,
        errorCode: 20,
        commandText: 'G28.1',
        description: 'Unsupported command',
      );

      expect(error.toString(), contains('Unsupported command'));
    });
  });
}
