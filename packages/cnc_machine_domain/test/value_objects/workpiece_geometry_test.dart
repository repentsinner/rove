import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:toolchain — WorkpieceGeometry value object for pre-run validation
void main() {
  group('WorkpieceGeometry', () {
    test('constructs with valid positive thickness', () {
      final geometry = WorkpieceGeometry(
        materialTopZ: 0.0,
        materialThickness: 12.5,
      );
      expect(geometry.materialTopZ, equals(0.0));
      expect(geometry.materialThickness, equals(12.5));
    });

    test('spoilboardSurfaceZ equals materialTopZ minus materialThickness', () {
      final geometry = WorkpieceGeometry(
        materialTopZ: 0.0,
        materialThickness: 19.0,
      );
      expect(geometry.spoilboardSurfaceZ, equals(-19.0));
    });

    test('spoilboardSurfaceZ with negative materialTopZ', () {
      final geometry = WorkpieceGeometry(
        materialTopZ: -5.0,
        materialThickness: 10.0,
      );
      expect(geometry.spoilboardSurfaceZ, equals(-15.0));
    });

    test('throws ArgumentError for zero thickness', () {
      expect(
        () => WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 0.0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError for negative thickness', () {
      expect(
        () => WorkpieceGeometry(materialTopZ: 0.0, materialThickness: -5.0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError for NaN materialTopZ', () {
      expect(
        () => WorkpieceGeometry(
          materialTopZ: double.nan,
          materialThickness: 10.0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError for NaN materialThickness', () {
      expect(
        () =>
            WorkpieceGeometry(materialTopZ: 0.0, materialThickness: double.nan),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError for infinite materialTopZ', () {
      expect(
        () => WorkpieceGeometry(
          materialTopZ: double.infinity,
          materialThickness: 10.0,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('throws ArgumentError for negative infinite materialThickness', () {
      expect(
        () => WorkpieceGeometry(
          materialTopZ: 0.0,
          materialThickness: double.negativeInfinity,
        ),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('equal when values match', () {
      final a = WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 12.5);
      final b = WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 12.5);
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('not equal when materialTopZ differs', () {
      final a = WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 12.5);
      final b = WorkpieceGeometry(materialTopZ: -1.0, materialThickness: 12.5);
      expect(a, isNot(equals(b)));
    });

    test('not equal when materialThickness differs', () {
      final a = WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 12.5);
      final b = WorkpieceGeometry(materialTopZ: 0.0, materialThickness: 19.0);
      expect(a, isNot(equals(b)));
    });

    test('copyWith returns new instance with updated fields', () {
      final original = WorkpieceGeometry(
        materialTopZ: 0.0,
        materialThickness: 12.5,
      );

      final updated = original.copyWith(materialThickness: 19.0);
      expect(updated.materialTopZ, equals(0.0));
      expect(updated.materialThickness, equals(19.0));
      expect(updated, isNot(same(original)));
    });

    test('copyWith with no arguments returns equal instance', () {
      final original = WorkpieceGeometry(
        materialTopZ: -2.0,
        materialThickness: 6.35,
      );
      final copy = original.copyWith();
      expect(copy, equals(original));
    });

    test('copyWith validates new values', () {
      final original = WorkpieceGeometry(
        materialTopZ: 0.0,
        materialThickness: 12.5,
      );
      expect(
        () => original.copyWith(materialThickness: -1.0),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('toString includes field values', () {
      final geometry = WorkpieceGeometry(
        materialTopZ: 0.0,
        materialThickness: 12.5,
      );
      final s = geometry.toString();
      expect(s, contains('0.0'));
      expect(s, contains('12.5'));
    });
  });
}
