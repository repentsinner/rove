import 'package:gcode_core/gcode_core.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The travel of every axis in these envelopes, in millimetres.
const _travel = 100.0;

/// A requested move, in millimetres.
const _request = 10.0;

/// Positions relative to an envelope end, in millimetres, with the
/// validator's 1 mm margin.
const _margin = SafetyValidator.defaultSafetyBuffer;

/// @spec §spec:jogging — a jog filter never reverses the requested
/// direction. Each axis's filtered move is in the requested direction
/// with a magnitude from zero to the requested one.
void main() {
  final validator = SafetyValidator();

  // The ranges item 3 derives: -travel to 0 for an axis homing positive,
  // 0 to +travel for a force-origin axis homing negative.
  final envelopes = {
    'homes positive': WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3.all(-_travel),
        maxBounds: vm.Vector3.zero(),
      ),
    ),
    'homes negative with force-origin': WorkEnvelope(
      bounds: BoundingBox(
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3.all(_travel),
      ),
    ),
  };

  double component(vm.Vector3 v, int axis) => v[axis];

  for (final MapEntry(key: name, value: envelope) in envelopes.entries) {
    final lower = envelope.bounds.minBounds.x;
    final upper = envelope.bounds.maxBounds.x;
    // Positions near each end: outside it, at it, inside the margin, at
    // the margin, and well inside.
    final positions = <String, double>{
      'beyond the lower end': lower - 2,
      'at the lower end': lower,
      'inside the lower margin': lower + _margin / 2,
      'at the lower margin': lower + _margin,
      'mid-travel': (lower + upper) / 2,
      'at the upper margin': upper - _margin,
      'inside the upper margin': upper - _margin / 2,
      'at the upper end': upper,
      'beyond the upper end': upper + 2,
    };

    group('an envelope whose axes $name', () {
      for (final axis in const [0, 1, 2]) {
        for (final sign in const [1.0, -1.0]) {
          for (final MapEntry(key: where, value: at) in positions.entries) {
            test(
              'axis $axis, ${sign > 0 ? '+' : '-'}$_request from $where',
              () {
                final requested = vm.Vector3.zero()..[axis] = sign * _request;
                final position = vm.Vector3.all((lower + upper) / 2)
                  ..[axis] = at;

                final filtered = component(
                  validator.filterMovement3D(
                    requestedMovement: requested,
                    currentPosition: position,
                    workEnvelope: envelope,
                  ),
                  axis,
                );

                expect(
                  filtered * sign,
                  inInclusiveRange(0.0, _request),
                  reason: 'filtered $filtered',
                );
              },
            );
          }
        }
      }
    });
  }

  test('a move toward the inside from beyond an end is not cut', () {
    final envelope = envelopes['homes positive']!;
    final filtered = validator.filterMovement3D(
      requestedMovement: vm.Vector3(-_request, 0, 0),
      currentPosition: vm.Vector3(2, -50, -50),
      workEnvelope: envelope,
    );

    expect(filtered.x, -_request);
  });

  test('a move that would cross the margin stops at the margin', () {
    final envelope = envelopes['homes positive']!;
    final filtered = validator.filterMovement3D(
      requestedMovement: vm.Vector3(_request, 0, 0),
      currentPosition: vm.Vector3(-5, -50, -50),
      workEnvelope: envelope,
    );

    expect(filtered.x, closeTo(5 - _margin, 1e-9));
  });

  test('joystick input at the upper margin is not reversed', () {
    final envelope = envelopes['homes positive']!;
    final filtered = validator.filterJoystickInput3D(
      rawX: 1,
      rawY: -1,
      rawZ: 1,
      currentPosition: vm.Vector3.zero(),
      workEnvelope: envelope,
      baseDistance: _request,
    );

    expect(filtered.x, 0.0);
    expect(filtered.y, 0.0);
    expect(filtered.z, 0.0);
  });

  // The clamp of one axis, callable with no validator: the part of a move
  // that stays a margin inside the range.
  group('SafetyValidator.axisRoom', () {
    double room(double requested, double current) => SafetyValidator.axisRoom(
      requested: requested,
      current: current,
      min: -_travel,
      max: 0,
    );

    test('keeps a move that stays inside the margin whole', () {
      expect(room(_request, -50), _request);
      expect(room(-_request, -50), -_request);
    });

    test('cuts a move at the margin inside the end it heads for', () {
      expect(room(_request, -5), 5 - _margin);
      expect(room(-_request, -_travel + 5), -(5 - _margin));
    });

    test('leaves no room on or past the margin, and never reverses', () {
      expect(room(_request, -_margin), 0.0);
      expect(room(_request, 0), 0.0);
      expect(room(_request, 3), 0.0);
      expect(room(-_request, -_travel), 0.0);
      expect(room(-_request, -_travel - 3), 0.0);
    });

    test('keeps a move toward the inside from past the other end', () {
      expect(room(-_request, 3), -_request);
      expect(room(_request, -_travel - 3), _request);
    });

    test('rounds room below the movement threshold to nothing', () {
      const under = SafetyValidator.minMovementThreshold / 2;
      expect(room(_request, -_margin - under), 0.0);
      expect(room(-_request, -_travel + _margin + under), 0.0);
      expect(room(0, -50), 0.0);
    });

    test('takes its own margin', () {
      expect(
        SafetyValidator.axisRoom(
          requested: _request,
          current: -5,
          min: -_travel,
          max: 0,
          safetyBuffer: 0,
        ),
        5,
      );
    });

    test('is what filterMovement3D gives on each axis', () {
      final envelope = envelopes['homes positive']!;
      for (final requested in [_request, -_request]) {
        for (final at in [
          -_travel - 3,
          -_travel,
          -97.0,
          -50.0,
          -5.0,
          0.0,
          3.0,
        ]) {
          final filtered = validator.filterMovement3D(
            requestedMovement: vm.Vector3.all(requested),
            currentPosition: vm.Vector3.all(at),
            workEnvelope: envelope,
          );
          for (var axis = 0; axis < 3; axis++) {
            expect(
              component(filtered, axis),
              room(requested, at),
              reason: 'axis $axis, $requested mm from $at',
            );
          }
        }
      }
    });
  });
}
