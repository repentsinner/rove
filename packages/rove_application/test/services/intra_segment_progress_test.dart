import 'package:rove_application/rove_application.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:visualization-package-structure — Intra-segment cursor interpolation: mPos projection
  group('computeIntraSegmentProgress', () {
    test('projects mPos at segment midpoint to 0.5 fractional t', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(5, 0, 0),
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 2,
        totalMotionCommands: 4,
      );

      // motionIndex=2, t=0.5 → (2 + 0.5) / 4 = 0.625
      expect(progress, closeTo(0.625, 0.001));
    });

    test('projects mPos at segment start to t=0', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(0, 0, 0),
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 1,
        totalMotionCommands: 3,
      );

      // motionIndex=1, t=0 → (1 + 0) / 3 = 0.333
      expect(progress, closeTo(1 / 3, 0.001));
    });

    test('projects mPos at segment end to t=1', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(10, 0, 0),
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 1,
        totalMotionCommands: 3,
      );

      // motionIndex=1, t=1 → (1 + 1) / 3 = 0.667
      expect(progress, closeTo(2 / 3, 0.001));
    });

    test('clamps mPos beyond segment end', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(20, 0, 0), // Beyond end
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 0,
        totalMotionCommands: 2,
      );

      // t clamped to 1.0 → (0 + 1) / 2 = 0.5
      expect(progress, closeTo(0.5, 0.001));
    });

    test('clamps mPos before segment start', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(-5, 0, 0), // Before start
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 0,
        totalMotionCommands: 2,
      );

      // t clamped to 0.0 → (0 + 0) / 2 = 0.0
      expect(progress, closeTo(0.0, 0.001));
    });

    test('handles diagonal 3D segment', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(5, 5, 5),
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 10, 10),
        motionIndex: 0,
        totalMotionCommands: 1,
      );

      // Midpoint of segment → t=0.5, (0 + 0.5) / 1 = 0.5
      expect(progress, closeTo(0.5, 0.001));
    });

    test('handles zero-length segment gracefully', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(5, 5, 5),
        segmentStart: vm.Vector3(5, 5, 5),
        segmentEnd: vm.Vector3(5, 5, 5),
        motionIndex: 0,
        totalMotionCommands: 2,
      );

      // Zero-length → fallback to atomic (motionIndex + 1) / total
      expect(progress, closeTo(0.5, 0.001));
    });

    test('result is clamped to [0, 1]', () {
      final progress = computeIntraSegmentProgress(
        mPos: vm.Vector3(100, 0, 0),
        segmentStart: vm.Vector3(0, 0, 0),
        segmentEnd: vm.Vector3(10, 0, 0),
        motionIndex: 0,
        totalMotionCommands: 1,
      );

      // Even with t=1 and motionIndex+1=total, clamped to 1.0
      expect(progress, closeTo(1.0, 0.001));
    });
  });
}
