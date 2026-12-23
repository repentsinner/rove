import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockSafety extends Mock implements MachineSafetyCubit {}

class _MockPerformance extends Mock implements MachinePerformanceCubit {}

void main() {
  /// @spec §spec:tool-activity-glyphs — the arcs follow the reported spindle state
  group('SpindleActivitySceneContributor', () {
    late StreamController<MachineSafetyState> safety;
    late StreamController<MachinePerformanceState> performance;
    late _MockSafety safetyCubit;
    late _MockPerformance performanceCubit;
    late List<SpindleActivity> patches;
    late SpindleActivitySceneContributor contributor;

    setUp(() {
      safety = StreamController.broadcast();
      performance = StreamController.broadcast();
      safetyCubit = _MockSafety();
      performanceCubit = _MockPerformance();
      when(() => safetyCubit.stream).thenAnswer((_) => safety.stream);
      when(() => safetyCubit.state).thenReturn(const MachineSafetyInitial());
      when(() => performanceCubit.stream).thenAnswer((_) => performance.stream);
      when(
        () => performanceCubit.state,
      ).thenReturn(const MachinePerformanceInitial());
      patches = [];
      contributor =
          SpindleActivitySceneContributor(safetyCubit, performanceCubit)
            ..attach(
              (patch) => patches.add((patch as SpindleActivityPatch).activity),
            );
    });

    tearDown(() {
      contributor.dispose();
      safety.close();
      performance.close();
    });

    void report(SafetyProjectionUpdate projection) {
      final state = MachineSafetyUpdated(projection);
      when(() => safetyCubit.state).thenReturn(state);
      safety.add(state);
    }

    void reportSpeed(double programmed, double? actual) {
      final state = MachinePerformanceUpdated(
        feedSpindleStatus: FeedSpindleStatus(
          feedRate: 0,
          programmedSpindleRpm: programmed,
          actualSpindleRpm: actual,
        ),
      );
      when(() => performanceCubit.state).thenReturn(state);
      performance.add(state);
    }

    test('a running spindle reports its direction', () async {
      report(
        const SafetyProjectionUpdate(
          spindleRunning: true,
          spindleClockwise: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(
        patches.last,
        const SpindleActivity(running: true, clockwise: false),
      );
    });

    test('an unreported spindle reads as not running', () async {
      report(const SafetyProjectionUpdate(limitTriggered: false));
      await Future<void>.delayed(Duration.zero);

      expect(patches.last.running, isFalse);
    });

    test('the speed ratio is actual over commanded speed', () async {
      report(
        const SafetyProjectionUpdate(
          spindleRunning: true,
          spindleClockwise: true,
        ),
      );
      reportSpeed(18000, 9000);
      await Future<void>.delayed(Duration.zero);

      expect(patches.last.speedRatio, 0.5);
    });

    test('a spindle without speed feedback runs at full ratio', () async {
      report(
        const SafetyProjectionUpdate(
          spindleRunning: true,
          spindleClockwise: true,
        ),
      );
      reportSpeed(18000, null);
      await Future<void>.delayed(Duration.zero);

      expect(patches.last.speedRatio, 1);
    });

    test('a report that changes nothing sends no patch', () async {
      reportSpeed(18000, 9000);
      reportSpeed(18000, 9000);
      await Future<void>.delayed(Duration.zero);

      expect(patches, hasLength(1));
    });
  });
}
