import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

BoundingBox _box(
  double x0,
  double y0,
  double z0,
  double x1,
  double y1,
  double z1,
) => BoundingBox(
  minBounds: vm.Vector3(x0, y0, z0),
  maxBounds: vm.Vector3(x1, y1, z1),
);

final _workEnvelope = _box(-300, -200, -40, 0, 0, 0);
final _jobEnvelope = _box(-150, -120, -12, -50, -40, 5);
final _idleModel = _box(-35, -59, -2, 53, 190, 264);
final _tool = vm.Vector3(-80, -60, -10);
final _origin = _box(0, 0, 0, 0, 0, 0);

/// The program's path ahead of the tool, timed from now.
final _lookahead = [
  FramingWaypoint(
    position: vm.Vector3(-60, -60, -10),
    after: const Duration(seconds: 1),
  ),
  FramingWaypoint(
    position: vm.Vector3(-60, -40, -10),
    after: const Duration(seconds: 2),
  ),
];

/// The phases in which a program's run has started and not yet ended.
const _underWay = {
  RunPhase.starting,
  RunPhase.running,
  RunPhase.paused,
  RunPhase.toolChange,
  RunPhase.aborting,
  RunPhase.stopping,
  RunPhase.stopUnconfirmed,
};

/// @spec §spec:framing-target — the target is a pure function of the scene facts
/// @spec §spec:camera-control — the auto-framing table
void main() {
  group('framingTargetOf with no machine operational', () {
    test('frames the idle model', () {
      expect(
        framingTargetOf(operational: false, idleModelBounds: _idleModel),
        FramingTarget(region: _idleModel),
      );
    });

    test('frames the world origin while the idle model\'s bounds are '
        'unknown', () {
      expect(
        framingTargetOf(operational: false),
        FramingTarget(region: _origin),
      );
    });

    test('frames a loaded program\'s job envelope, which the scene draws '
        'in place of the idle model', () {
      expect(
        framingTargetOf(
          operational: false,
          jobEnvelope: _jobEnvelope,
          idleModelBounds: _idleModel,
        ),
        FramingTarget(region: _jobEnvelope),
      );
    });

    for (final phase in RunPhase.values) {
      test('follows no tool and ignores the work envelope with the run '
          '${phase.name}', () {
        final target = framingTargetOf(
          operational: false,
          machinePosition: _tool,
          workEnvelope: _workEnvelope,
          runPhase: phase,
          idleModelBounds: _idleModel,
        );

        expect(target, FramingTarget(region: _idleModel));
      });
    }
  });

  group('framingTargetOf with a machine operational', () {
    test('frames the work envelope and the tool with no program loaded', () {
      expect(
        framingTargetOf(
          operational: true,
          machinePosition: _tool,
          workEnvelope: _workEnvelope,
          idleModelBounds: _idleModel,
        ),
        FramingTarget(region: _workEnvelope, subject: _tool),
      );
    });

    test('frames the work envelope before the first position report', () {
      expect(
        framingTargetOf(operational: true, workEnvelope: _workEnvelope),
        FramingTarget(region: _workEnvelope),
      );
    });

    test('follows the tool before the work envelope is known', () {
      expect(
        framingTargetOf(operational: true, machinePosition: _tool),
        FramingTarget(subject: _tool),
      );
    });

    test('frames the world origin before any fact arrives', () {
      expect(
        framingTargetOf(operational: true, idleModelBounds: _idleModel),
        FramingTarget(region: _origin),
      );
    });

    for (final phase in RunPhase.values) {
      final underWay = _underWay.contains(phase);
      test(
        underWay
            ? 'follows the tool alone, with its lookahead, while the run is '
                  '${phase.name}'
            : 'frames the job envelope and the tool with no lookahead while '
                  'the run is ${phase.name}',
        () {
          final target = framingTargetOf(
            operational: true,
            machinePosition: _tool,
            workEnvelope: _workEnvelope,
            jobEnvelope: _jobEnvelope,
            runPhase: phase,
            subjectLookahead: _lookahead,
          );

          expect(
            target,
            underWay
                ? FramingTarget(subject: _tool, lookahead: _lookahead)
                : FramingTarget(region: _jobEnvelope, subject: _tool),
          );
        },
      );

      test('frames the job envelope with the run ${phase.name} before the '
          'first position report', () {
        expect(
          framingTargetOf(
            operational: true,
            workEnvelope: _workEnvelope,
            jobEnvelope: _jobEnvelope,
            runPhase: phase,
          ),
          FramingTarget(region: _jobEnvelope),
        );
      });

      test('frames the work envelope and the tool with the run '
          '${phase.name} and no program loaded', () {
        expect(
          framingTargetOf(
            operational: true,
            machinePosition: _tool,
            workEnvelope: _workEnvelope,
            runPhase: phase,
          ),
          FramingTarget(region: _workEnvelope, subject: _tool),
        );
      });
    }
  });

  group('FramingTarget', () {
    test('equals a target with an equal region and subject', () {
      expect(
        FramingTarget(
          region: _box(1, 2, 3, 4, 5, 6),
          subject: vm.Vector3(7, 8, 9),
        ),
        FramingTarget(
          region: _box(1, 2, 3, 4, 5, 6),
          subject: vm.Vector3(7, 8, 9),
        ),
      );
      expect(
        FramingTarget(region: _jobEnvelope),
        isNot(FramingTarget(region: _jobEnvelope, subject: _tool)),
      );
      expect(
        FramingTarget(subject: _tool),
        isNot(FramingTarget(region: _jobEnvelope, subject: _tool)),
      );
    });

    test('equals a target with an equal lookahead', () {
      expect(
        FramingTarget(subject: _tool, lookahead: _lookahead),
        FramingTarget(subject: _tool, lookahead: [..._lookahead]),
      );
      expect(
        FramingTarget(subject: _tool, lookahead: _lookahead),
        isNot(FramingTarget(subject: _tool, lookahead: [_lookahead.first])),
      );
      expect(
        FramingTarget(subject: _tool, lookahead: [_lookahead.first]),
        isNot(FramingTarget(subject: _tool, lookahead: [_lookahead.last])),
      );
    });
  });

  group('FramingWaypoint', () {
    final waypoint = FramingWaypoint(
      position: vm.Vector3(1, 2, 3),
      after: const Duration(seconds: 1),
    );

    test('equals a waypoint with an equal position and time', () {
      expect(
        waypoint,
        FramingWaypoint(
          position: vm.Vector3(1, 2, 3),
          after: const Duration(seconds: 1),
        ),
      );
      expect(
        waypoint,
        isNot(
          FramingWaypoint(
            position: vm.Vector3(1, 2, 4),
            after: const Duration(seconds: 1),
          ),
        ),
      );
      expect(
        waypoint,
        isNot(
          FramingWaypoint(
            position: vm.Vector3(1, 2, 3),
            after: const Duration(seconds: 2),
          ),
        ),
      );
    });
  });
}
