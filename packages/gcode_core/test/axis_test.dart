import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('Axis', () {
    test('should have correct predefined axes', () {
      expect(Axis.x.name, 'X');
      expect(Axis.y.name, 'Y');
      expect(Axis.z.name, 'Z');
      expect(Axis.a.name, 'A');
      expect(Axis.b.name, 'B');
      expect(Axis.c.name, 'C');
    });

    test('should identify linear axes correctly', () {
      expect(Axis.x.isLinear, true);
      expect(Axis.y.isLinear, true);
      expect(Axis.z.isLinear, true);
      expect(Axis.a.isLinear, false);
      expect(Axis.b.isLinear, false);
      expect(Axis.c.isLinear, false);
    });

    test('should identify rotational axes correctly', () {
      expect(Axis.x.isRotational, false);
      expect(Axis.y.isRotational, false);
      expect(Axis.z.isRotational, false);
      expect(Axis.a.isRotational, true);
      expect(Axis.b.isRotational, true);
      expect(Axis.c.isRotational, true);
    });

    test('should identify primary axes correctly', () {
      expect(Axis.x.isPrimary, true);
      expect(Axis.y.isPrimary, true);
      expect(Axis.z.isPrimary, true);
      expect(Axis.a.isPrimary, false);
      expect(Axis.b.isPrimary, false);
      expect(Axis.c.isPrimary, false);
    });

    test('should create axis from string correctly', () {
      expect(Axis.fromString('X'), Axis.x);
      expect(Axis.fromString('y'), Axis.y); // Case insensitive
      expect(Axis.fromString('Z'), Axis.z);
      expect(Axis.fromString('a'), Axis.a);
      expect(Axis.fromString('B'), Axis.b);
      expect(Axis.fromString('c'), Axis.c);
    });

    test('should throw error for invalid axis string', () {
      expect(
        () => Axis.fromString('W'),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('W'),
          ),
        ),
      );

      expect(
        () => Axis.fromString(''),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('Invalid axis name'),
          ),
        ),
      );

      expect(
        () => Axis.fromString('XY'),
        throwsA(
          isA<ArgumentError>().having(
            (e) => e.message,
            'message',
            contains('XY'),
          ),
        ),
      );
    });

    test('should have correct axis indices', () {
      expect(Axis.x.index, 0);
      expect(Axis.y.index, 1);
      expect(Axis.z.index, 2);
      expect(Axis.a.index, 3);
      expect(Axis.b.index, 4);
      expect(Axis.c.index, 5);
    });

    test('should have correct axis collections', () {
      expect(Axis.all.length, 6);
      expect(Axis.linear.length, 3);
      expect(Axis.rotational.length, 3);

      expect(Axis.linear, [Axis.x, Axis.y, Axis.z]);
      expect(Axis.rotational, [Axis.a, Axis.b, Axis.c]);
    });

    test('should be equal when same axis', () {
      expect(Axis.x, Axis.x);
      expect(Axis.fromString('X'), Axis.x);
    });

    test('should not be equal when different axes', () {
      expect(Axis.x, isNot(Axis.y));
    });

    test('should have proper string representation', () {
      expect(Axis.x.toString(), 'Axis(X)');
      expect(Axis.a.toString(), 'Axis(A)');
    });
  });
}
