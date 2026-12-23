import 'dart:async';
import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/scene_composer.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';

// Mock classes for SceneManager dependencies
class MockGCodeProcessingService extends Mock
    implements GCodeProcessingService {
  @override
  Stream<GCodeProcessingEvent> get events => const Stream.empty();

  @override
  bool get hasValidFile => false;
}

class MockRouteManagementCubit extends Mock implements RouteManagementCubit {
  final _controller = StreamController<RouteManagementState>.broadcast();

  @override
  Stream<RouteManagementState> get stream => _controller.stream;

  @override
  Stream<void> get routesRebuilt => const Stream.empty();

  RouteManagementState _state = const RouteManagementInitial();

  @override
  RouteManagementState get state => _state;

  @override
  Map<String, ClearanceRoute> get currentRoutes => const {};

  /// Holds [state], then notifies, as the cubit does.
  void emitState(RouteManagementState state) {
    _state = state;
    _controller.add(state);
  }

  void dispose() => _controller.close();
}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {
  @override
  Stream<MachineConfigurationState> get stream => const Stream.empty();
}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {
  @override
  Stream<MachineCoordinatesState> get stream => const Stream.empty();

  @override
  MachineCoordinatesState get state => const MachineCoordinatesInitial();
}

class MockCameraDirectorService extends Mock implements CameraDirectorService {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {
  @override
  Stream<SystemLifecycleState> get stream => const Stream.empty();

  @override
  SystemLifecycleState get state =>
      SystemLifecycleState(SystemLifecycle.disconnected());
}

/// A lifecycle that holds an operational link, where routes draw.
class _OperationalLifecycleCubit extends MockSystemLifecycleCubit {
  @override
  SystemLifecycleState get state =>
      SystemLifecycleState(SystemLifecycle.operational());
}

class MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {
  @override
  Stream<ProgramExecutionState> get stream => const Stream.empty();
}

/// Recording mock for SceneRendererBackend — tracks updateCategory calls.
class _RecordingBackend extends Mock implements CncSceneRendererBackend {
  final List<(String name, SceneCategory? category)> updateCategoryCalls = [];

  @override
  Future<void> updateCategory(String name, SceneCategory? category) async {
    updateCategoryCalls.add((name, category));
  }

  @override
  void setCategoryOpacity(String name, double opacity) {}
}

const text = FakeLabelTextResolver();

/// The full point-of-interest scene: the program-frame markers and the
/// machine-frame home-return travel.
List<ElementView> _pointsOfInterest(
  SceneConfiguration config, [
  List<Destination> destinations = const [],
]) => [
  ...SceneComposer.createPointsOfInterest(config, text),
  ...SceneComposer.createHomeReturnTravel(
    config,
    text,
    destinations: destinations,
  ),
].views;

void main() {
  /// @spec §spec:scene-composition — SceneComposer creates categorized SceneObject groups
  group('SceneComposer', () {
    group('createWorldAxes', () {
      test('always includes world axes regardless of configuration', () {
        const emptyConfig = SceneConfiguration.empty();
        final fullConfig = SceneConfiguration(
          gcodePath: GCodePath.fromBounds(
            motionCommands: [],
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(100, 100, 50),
            totalOperations: 100,
          ),
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(100, 100, 50),
            ),
          ),
          jobEnvelope: JobEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(10, 10, 0),
              maxBounds: vm.Vector3(90, 90, 25),
            ),
            jobName: 'test.gcode',
            totalOperations: 100,
          ),
          machinePosition: vm.Vector3(50, 50, 10),
          isInitialized: true,
        );

        final emptyAxes = SceneComposer.createWorldAxes(
          emptyConfig,
          text,
        ).views;
        final fullAxes = SceneComposer.createWorldAxes(fullConfig, text).views;

        expect(emptyAxes.isNotEmpty, true);
        expect(fullAxes.isNotEmpty, true);
        expect(emptyAxes.length, fullAxes.length);

        // World axes should contain line objects for X, Y, Z axes
        final lineObjects = emptyAxes.where(
          (obj) => obj.kind == ElementKind.line,
        );
        expect(lineObjects.isNotEmpty, true);
      });
    });

    group('toolpathSource', () {
      test('is null when no G-code is available', () {
        const config = SceneConfiguration.empty();

        expect(
          SceneComposer.toolpathSource(config, style: const ToolpathStyle()),
          isNull,
        );
      });

      test('builds toolpath objects when G-code is available', () {
        const program = ToolpathProgram(
          text: 'G0 X0 Y0 Z0\nG1 X10 F500\n',
          startDistanceMode: .absolute,
          startUnits: .millimeters,
        );
        final config = SceneConfiguration(
          gcodePath: program.parse(),
          toolpathProgram: program,
          isInitialized: true,
        );

        final source = SceneComposer.toolpathSource(
          config,
          style: const ToolpathStyle(),
        )!;
        final toolpath = source.buildSegments(source.program.parse());

        expect(source.program, program);
        expect(toolpath.isNotEmpty, true);
      });
    });

    group('createJobEnvelope', () {
      test('returns empty list when no G-code is available', () {
        const config = SceneConfiguration.empty();

        final jobEnvelope = SceneComposer.createJobEnvelope(config).views;

        expect(jobEnvelope.isEmpty, true);
      });

      test('creates job envelope bounding box when G-code is available', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          isInitialized: true,
        );

        final jobEnvelope = SceneComposer.createJobEnvelope(config).views;

        // A wireframe box: its twelve edges as lines, and no faces, because
        // the job envelope has no fill.
        expect(jobEnvelope, hasLength(12));
        expect(
          jobEnvelope.every((obj) => obj.kind == ElementKind.line),
          isTrue,
        );
      });

      test('uses jobEnvelope category when WPos is not set', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          isInitialized: true,
        );

        final jobEnvelope = SceneComposer.createJobEnvelope(config).views;
        final categories = jobEnvelope.map((obj) => obj.lineCategory).toSet();

        expect(categories, contains(LineCategory.jobEnvelope));
      });

      test('uses jobEnvelopeActive category when WPos is set', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          workCoordinateOffset: vm.Vector3(-100, -200, 0),
          isInitialized: true,
        );

        final jobEnvelope = SceneComposer.createJobEnvelope(config).views;
        final categories = jobEnvelope.map((obj) => obj.lineCategory).toSet();

        expect(categories, contains(LineCategory.jobEnvelopeActive));
      });

      test('positions gcode at origin when WPos is not set', () {
        final config = SceneConfiguration(
          gcodePath: GCodePath.fromBounds(
            motionCommands: [],
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(50, 50, 10),
            totalOperations: 1,
          ),
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(-300, -400, -50),
              maxBounds: vm.Vector3(0, 0, 0),
            ),
          ),
          isInitialized: true,
        );

        // Without WPos, offset should be zero even when work envelope exists
        expect(config.defaultWorkOffset, vm.Vector3.zero());
      });

      test('positions gcode relative to WCO when WPos is set', () {
        final wco = vm.Vector3(-100, -200, 0);
        final config = SceneConfiguration(
          gcodePath: GCodePath.fromBounds(
            motionCommands: [],
            minBounds: vm.Vector3(0, 0, 0),
            maxBounds: vm.Vector3(50, 50, 10),
            totalOperations: 1,
          ),
          workCoordinateOffset: wco,
          isInitialized: true,
        );

        expect(config.defaultWorkOffset, wco);
      });
    });

    group('createMachineGround', () {
      test('draws no ground without a work envelope', () {
        const config = SceneConfiguration.empty();

        expect(SceneComposer.createMachineGround(config), isEmpty);
      });

      test('centers the ground on the bottom face of the work envelope, '
          'reaching past its corners', () {
        final config = SceneConfiguration(
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(-50, -50, -10),
              maxBounds: vm.Vector3(150, 50, 25),
            ),
          ),
          isInitialized: true,
        );

        final [ground] = SceneComposer.createMachineGround(config);

        ground as GroundPlaneElement;
        expect(ground.origin, vm.Vector3(50, 0, -10));
        final patch = ground.patch as CircularGroundPatch;
        // The envelope's corners lie 100 x 50 from its footprint's center.
        final cornerDistance = math.sqrt(100 * 100 + 50 * 50);
        expect(
          patch.radius,
          closeTo(modelGroundPatchScale * cornerDistance, 1e-9),
        );
      });
    });

    group('createWorkEnvelope', () {
      test('returns empty list when no work envelope is configured', () {
        const config = SceneConfiguration.empty();

        final workEnvelope = SceneComposer.createWorkEnvelope(config).views;

        expect(workEnvelope.isEmpty, true);
      });

      test('creates work envelope bounding box when configured', () {
        final workEnvelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(-50, -50, 0),
            maxBounds: vm.Vector3(50, 50, 25),
          ),
        );

        final config = SceneConfiguration(
          workEnvelope: workEnvelope,
          isInitialized: true,
        );

        final workEnvelopeObjects = SceneComposer.createWorkEnvelope(
          config,
        ).views;

        expect(workEnvelopeObjects.isNotEmpty, true);
        // Should create multiple objects for cube edges
        expect(workEnvelopeObjects.length, greaterThan(1));

        // Should create objects with proper rectangle properties
        final rectangleObjects = workEnvelopeObjects.where(
          (obj) => obj.kind == ElementKind.quad,
        );
        expect(rectangleObjects.isNotEmpty, true);
      });

      test('returns single red cube when clearanceHeightOffset is 0', () {
        // CNC envelope: Z from 0 (home) down to -100
        final envelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, -100),
            maxBounds: vm.Vector3(300, 300, 0),
          ),
        );

        final config = SceneConfiguration(
          workEnvelope: envelope,
          isInitialized: true,
        );

        final objects = SceneComposer.createWorkEnvelope(config).views;

        expect(objects.isNotEmpty, true);
        // All IDs should use work_envelope prefix (no split)
        for (final obj in objects) {
          expect(obj.id, startsWith('work_envelope'));
        }
      });

      test('splits into work and clearance volumes when offset > 0', () {
        // CNC envelope: Z from 0 (home) down to -100
        final envelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, -100),
            maxBounds: vm.Vector3(300, 300, 0),
          ),
        );

        final config = SceneConfiguration(
          workEnvelope: envelope,
          clearanceHeightOffset: 25.0,
          isInitialized: true,
        );

        final objects = SceneComposer.createWorkEnvelope(config).views;

        expect(objects.isNotEmpty, true);

        // Should have objects from both volumes
        final workVolumeObjects = objects.where(
          (obj) => obj.id.startsWith('work_volume'),
        );
        final clearanceVolumeObjects = objects.where(
          (obj) => obj.id.startsWith('clearance_volume'),
        );

        expect(workVolumeObjects.isNotEmpty, true);
        expect(clearanceVolumeObjects.isNotEmpty, true);
      });

      test('entire envelope is clearance when offset >= zMaxTravel', () {
        // CNC envelope: Z from 0 (home) down to -100
        final envelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, -100),
            maxBounds: vm.Vector3(300, 300, 0),
          ),
        );

        final config = SceneConfiguration(
          workEnvelope: envelope,
          clearanceHeightOffset: 150.0, // Exceeds max travel of 100
          isInitialized: true,
        );

        final objects = SceneComposer.createWorkEnvelope(config).views;

        expect(objects.isNotEmpty, true);
        // All IDs should use clearance_volume prefix (entire envelope is clearance)
        for (final obj in objects) {
          expect(obj.id, startsWith('clearance_volume'));
        }
      });

      // A controller's soft limits can put the top of Z above 0, as on a
      // LinuxCNC machine; the clearance zone hangs from the top, as the
      // route's clearance floor does (§spec:work-envelope-protection).
      test('measures the clearance offset down from the envelope top', () {
        final envelope = WorkEnvelope(
          bounds: BoundingBox(
            minBounds: vm.Vector3(0, 0, -50),
            maxBounds: vm.Vector3(300, 300, 50),
          ),
        );

        final objects = SceneComposer.createWorkEnvelope(
          SceneConfiguration(
            workEnvelope: envelope,
            clearanceHeightOffset: 75.0,
            isInitialized: true,
          ),
        ).views;

        expect(
          objects.where((o) => o.id.startsWith('work_volume')),
          isNotEmpty,
        );
        expect(
          objects.where((o) => o.id.startsWith('clearance_volume')),
          isNotEmpty,
        );
      });
    });

    group('createMachinePositionIndicator', () {
      test(
        'creates machine position indicator only when machine position is available',
        () {
          const emptyConfig = SceneConfiguration.empty();
          final fullConfig = SceneConfiguration(
            gcodePath: GCodePath.fromBounds(
              motionCommands: [],
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(50, 50, 10),
              totalOperations: 1,
            ),
            machinePosition: vm.Vector3(25, 25, 5),
            isInitialized: true,
          );

          final emptyIndicatorList =
              SceneComposer.createMachinePositionIndicator(emptyConfig).views;
          final fullIndicatorList =
              SceneComposer.createMachinePositionIndicator(fullConfig).views;

          // Empty config (no machine position) should return empty list
          expect(emptyIndicatorList, isEmpty);

          // Full config (with machine position): tool, holder, spindle
          // nose, and the collet the default nut takes.
          expect(fullIndicatorList, hasLength(4));

          // First object: tool mesh
          final toolIndicator = fullIndicatorList.first;
          expect(toolIndicator.kind, ElementKind.mesh);
          expect(toolIndicator.lineCategory, LineCategory.machinePosition);
          expect(toolIndicator.mesh, isNotNull);
          expect(toolIndicator.mesh!.vertexCount, greaterThan(0));
          expect(toolIndicator.mesh!.triangleCount, greaterThan(0));
          // Built about the tool tip at the origin; the renderer moves it.
          expect(_minZ(toolIndicator.mesh!), closeTo(0, 1e-6));

          // Second object: the holder, its base at the tool's stickout.
          // The default tool has no LB, so stickout clears the flutes,
          // their runout, and a gap of half a diameter: LCF + DC.
          final tool = DefaultTools.definitions.first;
          final stickout = tool.fluteLength + tool.diameter;
          // The default nut is drawn whole: its body wraps the spindle
          // nose above the gauge line.
          final nut = DefaultHolders.defaultEntry.holder;
          final nutLength = nut.segments.fold(0.0, (sum, s) => sum + s.height);
          final holderIndicator = fullIndicatorList[1];
          expect(holderIndicator.kind, ElementKind.mesh);
          expect(holderIndicator.lineCategory, LineCategory.toolHolder);
          // Translucent, so the tool and toolpath show through it.
          expect(holderIndicator.opacity, closeTo(0.5, 1e-9));
          expect(toolIndicator.opacity, 1.0);
          expect(_minZ(holderIndicator.mesh!), closeTo(stickout, 1e-3));
          expect(
            _maxZ(holderIndicator.mesh!),
            closeTo(stickout + nutLength, 1e-3),
          );

          // Third object: the spindle nose, on the holder's gauge line.
          final noseIndicator = fullIndicatorList[2];
          expect(noseIndicator.kind, ElementKind.mesh);
          expect(noseIndicator.lineCategory, LineCategory.spindleNose);
          expect(noseIndicator.opacity, closeTo(0.5, 1e-9));
          expect(noseIndicator.mesh, isNotNull);
          expect(noseIndicator.mesh!.vertexCount, greaterThan(0));
          expect(noseIndicator.mesh!.triangleCount, greaterThan(0));
          expect(
            _minZ(noseIndicator.mesh!),
            closeTo(stickout + nut.gaugeLength, 1e-3),
          );
          // The nose is the thread the nut screws onto, inside the nut.
          expect(
            _maxRadius(noseIndicator.mesh!),
            closeTo(nut.noseDiameter! / 2, 1e-3),
          );

          // Fourth object: the collet, its face recessed into the nut.
          final collet = ErCollet.forSize(nut.colletSize!);
          final colletLength = collet.shape.segments.fold(
            0.0,
            (sum, s) => sum + s.height,
          );
          final colletIndicator = fullIndicatorList[3];
          expect(colletIndicator.lineCategory, LineCategory.toolHolder);
          expect(colletIndicator.opacity, closeTo(0.5, 1e-9));
          expect(
            _minZ(colletIndicator.mesh!),
            closeTo(stickout + collet.recess, 1e-3),
          );
          expect(
            _maxZ(colletIndicator.mesh!),
            closeTo(stickout + collet.recess + colletLength, 1e-3),
          );
        },
      );
    });

    group('createMachinePositionIndicator spinning', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(25, 25, 5),
        isInitialized: true,
      );

      test('casts the fluted length and draws the body above it, with the '
          'rest of the assembly unchanged', () {
        final still = SceneComposer.createMachinePositionIndicator(
          config,
        ).views;
        final spun = SceneComposer.createMachinePositionIndicator(
          config,
          spinning: true,
        ).views;

        final cast = spun.singleWhere((v) => v.kind == ElementKind.shadedMesh);
        final shading =
            (cast.element as ShadedMeshElement).shading as SpinningToolShading;
        final tool = DefaultTools.definitions.first;
        expect(shading.fluteCount, tool.fluteCount);
        expect(_minZ(cast.mesh!), closeTo(0, 1e-6));
        expect(_maxZ(cast.mesh!), closeTo(shading.castHeight, 1e-3));
        expect(_maxRadius(cast.mesh!), closeTo(shading.boundRadius, 1e-3));

        final body = spun.singleWhere(
          (v) => v.id == 'machine_position_indicator_model',
        );
        expect(body.opacity, 1.0);
        expect(_minZ(body.mesh!), closeTo(shading.castHeight, 1e-3));
        expect(_maxZ(body.mesh!), closeTo(tool.overallLength, 1e-3));

        // The core draws opaque, so it holds depth, and stays inside the
        // cast span.
        final core = spun.singleWhere(
          (v) => v.id == 'spinning_tool_core_model',
        );
        expect(core.kind, ElementKind.mesh);
        expect(core.opacity, 1.0);
        expect(_maxZ(core.mesh!), closeTo(shading.castHeight, 1e-3));
        expect(_maxRadius(core.mesh!), lessThan(shading.boundRadius));

        // The holder, nose and collet draw as they do for a still tool.
        expect(spun.skip(3).map((v) => v.id), still.skip(1).map((v) => v.id));
      });
    });

    group('createDefaultBackgroundModel', () {
      test('shows model when no G-code is loaded', () {
        const config = SceneConfiguration.empty();

        final objects = SceneComposer.createDefaultBackgroundModel(
          config,
        ).views;

        expect(objects, hasLength(1));

        final model = objects.first;
        expect(model.modelAssetPath, contains('bonsai.glb'));
        expect(model.kind, ElementKind.model);
        expect(model.position, vm.Vector3.zero());
      });

      test('hides model when G-code is loaded', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(10, 10, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          isInitialized: true,
        );

        final objects = SceneComposer.createDefaultBackgroundModel(
          config,
        ).views;

        expect(objects.isEmpty, true);
      });

      test('hides the bonsai while the machine is operational', () {
        final config = SceneConfiguration(
          machinePosition: vm.Vector3(5, 5, 5),
          isInitialized: true,
          isOperational: true,
        );

        final objects = SceneComposer.createDefaultBackgroundModel(
          config,
        ).views;

        expect(objects, isEmpty);
      });

      test('shows the bonsai once the machine is no longer operational', () {
        // The last machine position outlives the connection.
        final config = SceneConfiguration(
          machinePosition: vm.Vector3(5, 5, 5),
          isInitialized: true,
        );

        final objects = SceneComposer.createDefaultBackgroundModel(
          config,
        ).views;

        final models = objects.where((obj) => obj.kind == ElementKind.model);
        expect(models, hasLength(1));
        expect(models.first.modelAssetPath, contains('bonsai.glb'));
      });

      test(
        'hides model when both G-code and machine position are available',
        () {
          final gcodePath = GCodePath.fromBounds(
            motionCommands: [],
            minBounds: vm.Vector3.zero(),
            maxBounds: vm.Vector3(10, 10, 10),
            totalOperations: 1,
          );

          final config = SceneConfiguration(
            gcodePath: gcodePath,
            machinePosition: vm.Vector3(5, 5, 5),
            isInitialized: true,
          );

          final objects = SceneComposer.createDefaultBackgroundModel(
            config,
          ).views;

          expect(objects.isEmpty, true);
        },
      );
    });

    group('createRoutePaths machine position guard', () {
      test(
        'returns empty when hasMachinePosition is false even with destinations',
        () {
          final destinations = [
            NamedDestination(
              id: 'dest-1',
              label: 'Test Dest',
              coordinates: Point.xyz(100.0, 200.0, 0.0),
            ),
          ];

          // Has destinations but no machine position
          const config = SceneConfiguration(isInitialized: true);

          final objects = SceneComposer.createRoutePaths(
            config,
            text,
            destinations: destinations,
          ).views;
          expect(
            objects,
            isEmpty,
            reason: 'Routes require hasMachinePosition for routing capability',
          );
        },
      );

      test('returns destinations when hasMachinePosition is true', () {
        final destinations = [
          NamedDestination(
            id: 'dest-1',
            label: 'Test Dest',
            coordinates: Point.xyz(100.0, 200.0, 0.0),
          ),
        ];

        final config = SceneConfiguration(
          machinePosition: vm.Vector3(0, 0, 0),
          isInitialized: true,
        );

        final objects = SceneComposer.createRoutePaths(
          config,
          text,
          destinations: destinations,
        ).views;
        expect(
          objects,
          isNotEmpty,
          reason:
              'Routes should be returned when machine position is available',
        );
      });
    });

    group('createAllElements', () {
      test('includes correct objects based on configuration state', () {
        // Test empty configuration
        const emptyConfig = SceneConfiguration.empty();
        final emptyObjects = SceneComposer.createAllElements(
          emptyConfig,
          text,
          style: const ToolpathStyle(),
        ).views;

        // Should have world axes and default background model
        expect(emptyObjects.length, greaterThan(0)); // At least axes
        final backgroundModels = emptyObjects
            .where((obj) => obj.kind == ElementKind.model)
            .toList();
        expect(
          backgroundModels.length,
          1,
        ); // Should have default background model

        // Test full configuration
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [
            GCodeParserCommand(
              type: .rapidMove,
              position: vm.Vector3(0, 0, 0),
              lineNumber: 1,
            ),
            GCodeParserCommand(
              type: .linearMove,
              position: vm.Vector3(50, 50, 10),
              feedRate: 500,
              lineNumber: 2,
            ),
          ],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 2,
        );

        final fullConfig = SceneConfiguration(
          gcodePath: gcodePath,
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(-25, -25, 0),
              maxBounds: vm.Vector3(75, 75, 30),
            ),
          ),
          machinePosition: vm.Vector3(25, 25, 5),
          isInitialized: true,
        );

        final fullObjects = SceneComposer.createAllElements(
          fullConfig,
          text,
          style: const ToolpathStyle(),
        ).views;

        // Should have more objects than empty config (toolpath + job envelope + work envelope)
        expect(fullObjects.length, greaterThan(emptyObjects.length));
        expect(
          fullObjects.any(
            (obj) => obj.id == 'machine_position_indicator_model',
          ),
          true,
        );

        // Should NOT contain default background model when G-code is loaded
        final fullBackgroundModels = fullObjects
            .where(
              (obj) =>
                  obj.kind == ElementKind.model &&
                  obj.modelAssetPath?.contains('bonsai.glb') == true,
            )
            .toList();
        expect(fullBackgroundModels.isEmpty, true);
      });
    });

    group('createWorkEnvelopeLabel', () {
      test('returns empty when no work envelope', () {
        const config = SceneConfiguration(
          machineName: 'My CNC',
          isInitialized: true,
        );

        final labels = SceneComposer.createWorkEnvelopeLabel(
          config,
          text,
        ).views;
        expect(labels, isEmpty);
      });

      test('returns empty when no machine name', () {
        final config = SceneConfiguration(
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(100, 100, 50),
            ),
          ),
          isInitialized: true,
        );

        final labels = SceneComposer.createWorkEnvelopeLabel(
          config,
          text,
        ).views;
        expect(labels, isEmpty);
      });

      test('returns coplanar billboard label with machine name', () {
        final config = SceneConfiguration(
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(-300, -400, -50),
              maxBounds: vm.Vector3(0, 0, 0),
            ),
          ),
          machineName: 'Shapeoko Pro',
          isInitialized: true,
        );

        final labels = SceneComposer.createWorkEnvelopeLabel(
          config,
          text,
        ).views;
        expect(labels, hasLength(1));
        expect(labels.first.kind, ElementKind.billboard);
        expect(labels.first.orientation, isA<CoplanarOrientation>());
        expect(labels.first.text, 'Shapeoko Pro');
        expect(labels.first.lineCategory, LineCategory.workEnvelope);
      });

      test('positions at front-left edge of bottom face', () {
        final config = SceneConfiguration(
          workEnvelope: WorkEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(100, 200, 50),
            ),
          ),
          machineName: 'Test CNC',
          isInitialized: true,
        );

        final labels = SceneComposer.createWorkEnvelopeLabel(
          config,
          text,
        ).views;
        final label = labels.first;

        // Front-left of bottom face:
        // x = minX = 0, y = minY = 0, z = minZ = 0
        expect(label.center!.x, 0.0);
        expect(label.center!.y, 0.0);
        expect(label.center!.z, 0.0);
      });
    });

    group('createJobEnvelopeLabel', () {
      test('returns empty when no gcode', () {
        const config = SceneConfiguration.empty();

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        expect(labels, isEmpty);
      });

      test('returns world-aligned label with job name when gcode loaded', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          jobEnvelope: JobEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(50, 50, 10),
            ),
            jobName: 'surfacing.nc',
            totalOperations: 1,
          ),
          jobFileName: 'surfacing.nc',
          isInitialized: true,
        );

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        expect(labels, hasLength(1));
        expect(labels.first.kind, ElementKind.billboard);
        expect(labels.first.orientation, isA<CoplanarOrientation>());
        expect(labels.first.text, 'surfacing.nc');
      });

      test('uses jobEnvelope category when WPos not set', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          isInitialized: true,
        );

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        expect(labels, hasLength(1));
        expect(labels.first.lineCategory, LineCategory.jobEnvelope);
      });

      test('uses jobEnvelopeActive category when WPos is set', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          workCoordinateOffset: vm.Vector3(-100, -200, 0),
          isInitialized: true,
        );

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        expect(labels, hasLength(1));
        expect(labels.first.lineCategory, LineCategory.jobEnvelopeActive);
      });

      /// @spec §spec:reference-frame-transforms — the job envelope label is built in program coordinates
      test('positions at front-left edge of the top face in program '
          'coordinates', () {
        final wco = vm.Vector3(-100, -200, 0);
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          workCoordinateOffset: wco,
          isInitialized: true,
        );

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        // Front-left of the program's top face; the work offset is applied
        // by the renderer as a transform, not here.
        expect(labels.first.center!.x, 0.0);
        expect(labels.first.center!.y, 0.0);
        expect(labels.first.center!.z, 10.0);
      });

      test('falls back to jobName from envelope when no jobFileName', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          jobEnvelope: JobEnvelope(
            bounds: BoundingBox(
              minBounds: vm.Vector3(0, 0, 0),
              maxBounds: vm.Vector3(50, 50, 10),
            ),
            jobName: 'from_envelope.gcode',
            totalOperations: 1,
          ),
          isInitialized: true,
        );

        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;
        expect(labels.first.text, 'from_envelope.gcode');
      });
    });

    group('envelope label category consistency', () {
      test(
        'work envelope label uses workEnvelope category matching envelope',
        () {
          final config = SceneConfiguration(
            workEnvelope: WorkEnvelope(
              bounds: BoundingBox(
                minBounds: vm.Vector3(-300, -400, -50),
                maxBounds: vm.Vector3(0, 0, 0),
              ),
            ),
            machineName: 'Test CNC',
            isInitialized: true,
          );

          final labels = SceneComposer.createWorkEnvelopeLabel(
            config,
            text,
          ).views;
          expect(labels, hasLength(1));
          expect(labels.first.lineCategory, LineCategory.workEnvelope);
        },
      );

      test('job envelope label lineCategory matches envelope lineCategory', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          isInitialized: true,
        );

        final envelopeObjects = SceneComposer.createJobEnvelope(config).views;
        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;

        expect(labels, hasLength(1));

        final envelopeCategories = envelopeObjects
            .map((obj) => obj.lineCategory)
            .toSet();

        expect(envelopeCategories, hasLength(1));
        expect(
          labels.first.lineCategory,
          envelopeCategories.first,
          reason: 'Label lineCategory must match envelope lineCategory',
        );
      });

      test('job envelope label matches category when WPos is active', () {
        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          minBounds: vm.Vector3(0, 0, 0),
          maxBounds: vm.Vector3(50, 50, 10),
          totalOperations: 1,
        );

        final config = SceneConfiguration(
          gcodePath: gcodePath,
          workCoordinateOffset: vm.Vector3(-100, -200, 0),
          isInitialized: true,
        );

        final envelopeObjects = SceneComposer.createJobEnvelope(config).views;
        final labels = SceneComposer.createJobEnvelopeLabel(config, text).views;

        expect(labels, hasLength(1));

        final envelopeCategories = envelopeObjects
            .map((obj) => obj.lineCategory)
            .toSet();

        expect(envelopeCategories, hasLength(1));
        expect(
          labels.first.lineCategory,
          envelopeCategories.first,
          reason:
              'Label lineCategory must match envelope lineCategory when WPos active',
        );
      });
    });

    group('createAllElements includes labels', () {
      test(
        'includes world-aligned work envelope label when machine name is set',
        () {
          // Test without gcode to avoid pre-existing NaN issue in
          // GCodeVisualizationService._joinShortSegments with empty commands
          final config = SceneConfiguration(
            workEnvelope: WorkEnvelope(
              bounds: BoundingBox(
                minBounds: vm.Vector3(-25, -25, 0),
                maxBounds: vm.Vector3(75, 75, 30),
              ),
            ),
            machineName: 'Test CNC',
            isInitialized: true,
          );

          final allObjects = SceneComposer.createAllElements(
            config,
            text,
            style: const ToolpathStyle(),
          ).views;
          final envelopeLabels = allObjects
              .where((obj) => obj.id.contains('work_envelope_label'))
              .toList();

          expect(envelopeLabels, hasLength(1));
          expect(envelopeLabels.first.text, 'Test CNC');
          expect(envelopeLabels.first.kind, ElementKind.billboard);
          expect(envelopeLabels.first.orientation, isA<CoplanarOrientation>());
        },
      );

      test(
        'does not include work envelope label when machine name is absent',
        () {
          final config = SceneConfiguration(
            workEnvelope: WorkEnvelope(
              bounds: BoundingBox(
                minBounds: vm.Vector3(-25, -25, 0),
                maxBounds: vm.Vector3(75, 75, 30),
              ),
            ),
            isInitialized: true,
          );

          final allObjects = SceneComposer.createAllElements(
            config,
            text,
            style: const ToolpathStyle(),
          ).views;
          final envelopeLabels = allObjects
              .where((obj) => obj.id.contains('envelope_label'))
              .toList();

          expect(envelopeLabels, isEmpty);
        },
      );
    });

    group('Scene Manager Selective Updates', () {
      late SceneManager sceneManager;
      late _RecordingBackend mockBackend;
      late MockRouteManagementCubit routes;

      setUp(() async {
        routes = MockRouteManagementCubit();
        sceneManager = SceneManager(
          cubitSceneContributors(
            routes: routes,
            configuration: MockMachineConfigurationCubit(),
            coordinates: MockMachineCoordinatesCubit(),
            lifecycle: MockSystemLifecycleCubit(),
            execution: MockProgramExecutionBloc(),
          ),
          CubitSceneSnapshots(
            coordinates: MockMachineCoordinatesCubit(),
            routes: routes,
            lifecycle: _OperationalLifecycleCubit(),
            execution: MockProgramExecutionBloc(),
            performance: MockScenePerformanceCubit(),
          ),
          MockCameraDirectorService(),
          MockGCodeProcessingService(),
          const FakeLabelTextResolver(),
        );
        mockBackend = _RecordingBackend();

        // Wait for initial scene setup (Future.microtask in constructor)
        await Future<void>.delayed(const Duration(milliseconds: 100));
        sceneManager.registerBackend(mockBackend);
      });

      test('selective route updates only push routes category to backend', () {
        fakeAsync((async) {
          // Provide machine position so routes pass the hasMachinePosition guard
          sceneManager.updateMachinePosition(Point.xyz(0, 0, 0));
          async.flushMicrotasks();

          // Clear calls from registration replay and position update
          mockBackend.updateCategoryCalls.clear();

          // Create test destinations
          final destinations = [
            NamedDestination(
              id: 'test1',
              label: 'Test Destination 1',
              coordinates: Point.xyz(10.0, 20.0, 5.0),
            ),
            NamedDestination(
              id: 'test2',
              label: 'Test Destination 2',
              coordinates: Point.xyz(30.0, 40.0, 8.0),
            ),
          ];

          // The route owner offers them.
          routes.emitState(
            RouteManagementLoaded(
              destinations: destinations,
              settings: const RouteSettings(),
            ),
          );
          async.flushMicrotasks();

          // Only routes rebuild: no loaded program has a home return that
          // ends at a destination, and the toolpath does not depend on them.
          final categoryNames = mockBackend.updateCategoryCalls
              .map((c) => c.$1)
              .toSet();
          expect(categoryNames, equals({'routes'}));

          // The routes category should contain destination objects
          final routesCall = mockBackend.updateCategoryCalls.firstWhere(
            (c) => c.$1 == 'routes',
          );
          expect(routesCall.$2, isNotNull);
          expect(routesCall.$2!.elements.length, greaterThan(0));
        });
      });
    });

    /// @spec §spec:scene-composition — Route lines rendered via per-frame transforms, not SceneObject pipeline
    group('createRoutePaths route line exclusion', () {
      test(
        'returns destination spheres and callout billboards, no line objects',
        () {
          final destinations = [
            NamedDestination(
              id: 'dest-1',
              label: 'Favorite Dest',
              coordinates: Point.xyz(100.0, 200.0, 0.0),
            ),
            NamedDestination(
              id: 'dest-2',
              label: 'Standard Dest',
              coordinates: Point.xyz(50.0, 50.0, 0.0),
            ),
          ];

          final config = SceneConfiguration(
            machinePosition: vm.Vector3(0, 0, 0),
            isInitialized: true,
          );

          final objects = SceneComposer.createRoutePaths(
            config,
            text,
            destinations: destinations,
          ).views;

          // Should have markers
          final spheres = objects.where((o) => o.kind == ElementKind.marker);
          expect(spheres.length, equals(2));

          // Should have callout billboards (one per destination)
          final callouts = objects.where((o) => o.kind == ElementKind.callout);
          expect(
            callouts.length,
            equals(2),
            reason: 'Each destination gets a callout billboard',
          );

          // Total: 2 spheres + 2 callout billboards = 4
          expect(objects.length, equals(4));

          // Should have NO line objects (route lines now rendered via backend transforms)
          final lines = objects.where((o) => o.kind == ElementKind.line);
          expect(
            lines,
            isEmpty,
            reason:
                'Route lines are rendered via per-frame transforms, '
                'not as SceneObject line primitives',
          );
        },
      );
    });
  });

  /// @spec §spec:named-destinations — All destination subtypes use uniform theming
  group('createRoutePaths destination theming', () {
    test('all destinations use same scale and favorite category', () {
      final destinations = <Destination>[
        NamedDestination(
          id: 'user-1',
          label: 'Park',
          coordinates: Point.xyz(10.0, 20.0, 0.0),
        ),
        MachineDestination(
          kind: MachineDestinationKind.machineHome,
          label: 'Machine Home',
          coordinates: Point.xyz(0.0, 0.0, 0.0),
        ),
      ];

      final config = SceneConfiguration(
        machinePosition: vm.Vector3(5, 5, 0),
        isInitialized: true,
      );

      final objects = SceneComposer.createRoutePaths(
        config,
        text,
        destinations: destinations,
      ).views;

      final userSphere = objects.firstWhere(
        (o) => o.id == 'destination_sphere_user-1',
      );
      final machineSphere = objects.firstWhere(
        (o) => o.id == 'destination_sphere_machine_machineHome',
      );

      // All destinations use the same screen-pixel diameter
      expect(
        userSphere.diameterPixels,
        equals(StyleTokens.markerDiameterPixels),
      );
      expect(machineSphere.diameterPixels, equals(userSphere.diameterPixels));

      // All destinations use favorite category
      expect(userSphere.lineCategory, LineCategory.destinationFavorite);
      expect(machineSphere.lineCategory, LineCategory.destinationFavorite);
    });
  });

  /// @spec §spec:work-zero-setup — Work origin marker rendered at WCO position
  group('createWorkOriginMarker', () {
    test('creates marker and callout billboard at WCO position', () {
      final objects = SceneComposer.createWorkOriginMarker(
        wcoPosition: vm.Vector3(10, 20, 30),
        wcsLabel: 'G54',
        text: text,
      ).views;

      expect(objects, hasLength(2));

      final marker = objects.firstWhere((o) => o.kind == ElementKind.marker);
      expect(marker.position!.x, equals(10));
      expect(marker.position!.y, equals(20));
      expect(marker.position!.z, equals(30));
      expect(marker.lineCategory, equals(LineCategory.workOriginActive));
      expect(marker.id, equals('work_origin_active'));

      final callout = objects.firstWhere((o) => o.kind == ElementKind.callout);
      expect(callout.text, equals('G54'));
      expect(callout.lineCategory, equals(LineCategory.workOriginActive));
    });
  });

  /// @spec §spec:gcode-points-of-interest — Point-of-interest markers in 3D scene
  group('createPointsOfInterest', () {
    test('returns empty list when no gcode path', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      expect(_pointsOfInterest(config), isEmpty);
    });

    test('returns empty list when gcode path has no POIs', () {
      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: [],
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      expect(_pointsOfInterest(config), isEmpty);
    });

    test('creates marker + callout pair per POI', () {
      final pois = [
        PointOfInterest(
          type: .toolChange,
          position: Point.xyz(10, 20, 0),
          lineIndex: 42,
          rawLine: 'M6 T2',
        ),
        PointOfInterest(
          type: .pause,
          position: Point.xyz(30, 40, 5),
          lineIndex: 99,
          rawLine: 'M0',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);

      // 2 POIs × 2 objects each = 4
      expect(objects, hasLength(4));

      final markers = objects
          .where((o) => o.kind == ElementKind.marker)
          .toList();
      final callouts = objects
          .where((o) => o.kind == ElementKind.callout)
          .toList();
      expect(markers, hasLength(2));
      expect(callouts, hasLength(2));
    });

    test('toolChange maps to poiToolChange category', () {
      final pois = [
        PointOfInterest(
          type: .toolChange,
          position: Point.xyz(10, 20, 0),
          lineIndex: 5,
          rawLine: 'M6 T1',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final marker = objects.firstWhere((o) => o.kind == ElementKind.marker);

      expect(marker.lineCategory, LineCategory.poiToolChange);
      expect(marker.id, 'poi_marker_toolChange_0_L5');
    });

    test('pause and optionalPause map to poiPause category', () {
      final pois = [
        PointOfInterest(
          type: .pause,
          position: Point.xyz(10, 20, 0),
          lineIndex: 10,
          rawLine: 'M0',
        ),
        PointOfInterest(
          type: .optionalPause,
          position: Point.xyz(30, 40, 0),
          lineIndex: 20,
          rawLine: 'M1',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final markers = objects
          .where((o) => o.kind == ElementKind.marker)
          .toList();

      expect(markers[0].lineCategory, LineCategory.poiPause);
      expect(markers[1].lineCategory, LineCategory.poiPause);
    });

    test('homeReturn maps to poiHomeReturn category', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(0, 0, 0),
          lineIndex: 50,
          rawLine: 'G28',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final marker = objects.firstWhere((o) => o.kind == ElementKind.marker);

      expect(marker.lineCategory, LineCategory.poiHomeReturn);
      expect(marker.id, 'poi_marker_homeReturn_0_L50');
    });

    test('callout labels include line reference', () {
      final pois = [
        PointOfInterest(
          type: .toolChange,
          position: Point.xyz(10, 20, 0),
          lineIndex: 42,
          rawLine: 'M6 T2',
        ),
        PointOfInterest(
          type: .pause,
          position: Point.xyz(30, 40, 0),
          lineIndex: 99,
          rawLine: 'M0',
        ),
        PointOfInterest(
          type: .optionalPause,
          position: Point.xyz(50, 60, 0),
          lineIndex: 105,
          rawLine: 'M1',
        ),
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(0, 0, 0),
          lineIndex: 200,
          rawLine: 'G28',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final callouts = objects
          .where((o) => o.kind == ElementKind.callout)
          .toList();

      expect(callouts[0].text, 'Tool Change (L42)');
      expect(callouts[1].text, 'Pause (L99)');
      expect(callouts[2].text, 'Optional Stop (L105)');
      expect(callouts[3].text, 'Home Return (L200)');
    });

    test('marker uses reduced scale (0.4)', () {
      final pois = [
        PointOfInterest(
          type: .toolChange,
          position: Point.xyz(10, 20, 0),
          lineIndex: 1,
          rawLine: 'M6 T1',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final marker = objects.firstWhere((o) => o.kind == ElementKind.marker);

      expect(marker.diameterPixels, CncLayoutConstants.poiMarkerDiameterPixels);
      expect(
        marker.diameterPixels,
        lessThan(StyleTokens.markerDiameterPixels),
        reason: 'a program event reads as secondary to a destination',
      );
    });

    /// @spec §spec:reference-frame-transforms — points of interest are built in program coordinates
    test('positions are in program coordinates', () {
      final pois = [
        PointOfInterest(
          type: .toolChange,
          position: Point.xyz(10, 20, 5),
          lineIndex: 1,
          rawLine: 'M6 T1',
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final offset = vm.Vector3(100, 200, 50);
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        workCoordinateOffset: offset,
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final marker = objects.firstWhere((o) => o.kind == ElementKind.marker);

      expect(marker.position!.x, closeTo(10, 0.01));
      expect(marker.position!.y, closeTo(20, 0.01));
      expect(marker.position!.z, closeTo(5, 0.01));
    });

    /// @spec §spec:gcode-points-of-interest — G28/G30 with intermediatePoint emits intermediate marker
    test('homeReturn with intermediatePoint emits intermediate marker', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 10,
          rawLine: 'G28 Z0',
          homeReturnCommand: HomeReturnCommand.g28,
          intermediatePoint: Point.xyz(10, 20, 0),
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final markers = objects
          .where((o) => o.kind == ElementKind.marker)
          .toList();
      expect(markers, hasLength(2));

      final intermediateMarker = markers.firstWhere(
        (m) => m.id.contains('intermediate'),
      );
      expect(intermediateMarker.position!.x, closeTo(10, 0.01));
      expect(intermediateMarker.position!.y, closeTo(20, 0.01));
      expect(intermediateMarker.position!.z, closeTo(0, 0.01));
    });

    /// @spec §spec:gcode-points-of-interest — G28/G30 resolves EEPROM destination from named destinations
    test('homeReturn resolves destination from named destinations', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 10,
          rawLine: 'G28',
          homeReturnCommand: HomeReturnCommand.g28,
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final destinations = <Destination>[
        MachineDestination(
          kind: MachineDestinationKind.machineHome,
          label: 'Machine Home',
          coordinates: Point.xyz(-100, -200, -5),
        ),
      ];
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config, destinations);
      final markers = objects
          .where((o) => o.kind == ElementKind.marker)
          .toList();
      expect(markers, hasLength(2));

      final destMarker = markers.firstWhere(
        (m) => m.id.contains('destination'),
      );
      // Destination is in machine coordinates — no work offset applied
      expect(destMarker.position!.x, closeTo(-100, 0.01));
      expect(destMarker.position!.y, closeTo(-200, 0.01));
      expect(destMarker.position!.z, closeTo(-5, 0.01));
    });

    test('homeReturn destination callout includes slot name', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(0, 0, 0),
          lineIndex: 10,
          rawLine: 'G28',
          homeReturnCommand: HomeReturnCommand.g28,
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 0),
        totalOperations: 0,
      );
      final destinations = <Destination>[
        MachineDestination(
          kind: MachineDestinationKind.machineHome,
          label: 'Machine Home',
          coordinates: Point.xyz(-100, -200, -5),
        ),
      ];
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config, destinations);
      final destCallout = objects
          .where((o) => o.kind == ElementKind.callout)
          .firstWhere((c) => c.id.contains('destination'));
      expect(destCallout.text, contains('G28'));
    });

    test(
      'homeReturn without intermediate or destination emits only base pair',
      () {
        final pois = [
          PointOfInterest(
            type: .homeReturn,
            position: Point.xyz(10, 20, 5),
            lineIndex: 10,
            rawLine: 'G28',
            homeReturnCommand: HomeReturnCommand.g28,
          ),
        ];

        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: pois,
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        );
        final config = SceneConfiguration(
          gcodePath: gcodePath,
          machinePosition: vm.Vector3.zero(),
          isInitialized: true,
        );

        final objects = _pointsOfInterest(config);
        // Only 1 marker + 1 callout (no intermediate, no destination)
        expect(objects, hasLength(2));
      },
    );

    test('intermediate marker is in program coordinates', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 10,
          rawLine: 'G28 Z0',
          homeReturnCommand: HomeReturnCommand.g28,
          intermediatePoint: Point.xyz(10, 20, 0),
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final offset = vm.Vector3(100, 200, 50);
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        workCoordinateOffset: offset,
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config);
      final intermediateMarker = objects
          .where((o) => o.kind == ElementKind.marker)
          .firstWhere((m) => m.id.contains('intermediate'));

      // Intermediate is in work coordinates; the renderer applies the offset
      expect(intermediateMarker.position!.x, closeTo(10, 0.01));
      expect(intermediateMarker.position!.y, closeTo(20, 0.01));
      expect(intermediateMarker.position!.z, closeTo(0, 0.01));
    });

    test('destination marker does not apply work offset (machine coords)', () {
      final pois = [
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 10,
          rawLine: 'G28',
          homeReturnCommand: HomeReturnCommand.g28,
        ),
      ];

      final gcodePath = GCodePath.fromBounds(
        motionCommands: [],
        pointsOfInterest: pois,
        minBounds: vm.Vector3.zero(),
        maxBounds: vm.Vector3(100, 100, 10),
        totalOperations: 0,
      );
      final offset = vm.Vector3(100, 200, 50);
      final destinations = <Destination>[
        MachineDestination(
          kind: MachineDestinationKind.machineHome,
          label: 'Machine Home',
          coordinates: Point.xyz(-100, -200, -5),
        ),
      ];
      final config = SceneConfiguration(
        gcodePath: gcodePath,
        machinePosition: vm.Vector3.zero(),
        workCoordinateOffset: offset,
        isInitialized: true,
      );

      final objects = _pointsOfInterest(config, destinations);
      final destMarker = objects
          .where((o) => o.kind == ElementKind.marker)
          .firstWhere((m) => m.id.contains('destination'));

      // Destination is in machine coordinates — no work offset
      expect(destMarker.position!.x, closeTo(-100, 0.01));
      expect(destMarker.position!.y, closeTo(-200, 0.01));
      expect(destMarker.position!.z, closeTo(-5, 0.01));
    });

    /// @spec §spec:gcode-points-of-interest — G28/G30 two-phase rapid travel segments
    group('homeReturn travel segments', () {
      test('emits rapid line from current to intermediate when both exist', () {
        final pois = [
          PointOfInterest(
            type: .homeReturn,
            position: Point.xyz(10, 20, 5),
            lineIndex: 10,
            rawLine: 'G28 Z0',
            homeReturnCommand: HomeReturnCommand.g28,
            intermediatePoint: Point.xyz(10, 20, 0),
          ),
        ];

        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: pois,
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        );
        final destinations = <Destination>[
          MachineDestination(
            kind: MachineDestinationKind.machineHome,
            label: 'Machine Home',
            coordinates: Point.xyz(-100, -200, -5),
          ),
        ];
        final config = SceneConfiguration(
          gcodePath: gcodePath,
          machinePosition: vm.Vector3.zero(),
          isInitialized: true,
        );

        final objects = _pointsOfInterest(config, destinations);
        final lines = objects.where((o) => o.kind == ElementKind.line).toList();

        // Phase 1: current → intermediate
        expect(lines, hasLength(greaterThanOrEqualTo(1)));
        final phase1 = lines.firstWhere((l) => l.id.contains('travel_phase1'));
        expect(phase1.lineCategory, LineCategory.rapidMove);
        expect(phase1.startPoint!.x, closeTo(10, 0.01));
        expect(phase1.startPoint!.y, closeTo(20, 0.01));
        expect(phase1.startPoint!.z, closeTo(5, 0.01));
        expect(phase1.endPoint!.x, closeTo(10, 0.01));
        expect(phase1.endPoint!.y, closeTo(20, 0.01));
        expect(phase1.endPoint!.z, closeTo(0, 0.01));
      });

      test(
        'emits rapid line from intermediate to destination when both exist',
        () {
          final pois = [
            PointOfInterest(
              type: .homeReturn,
              position: Point.xyz(10, 20, 5),
              lineIndex: 10,
              rawLine: 'G28 Z0',
              homeReturnCommand: HomeReturnCommand.g28,
              intermediatePoint: Point.xyz(10, 20, 0),
            ),
          ];

          final gcodePath = GCodePath.fromBounds(
            motionCommands: [],
            pointsOfInterest: pois,
            minBounds: vm.Vector3.zero(),
            maxBounds: vm.Vector3(100, 100, 10),
            totalOperations: 0,
          );
          final destinations = <Destination>[
            MachineDestination(
              kind: MachineDestinationKind.machineHome,
              label: 'Machine Home',
              coordinates: Point.xyz(-100, -200, -5),
            ),
          ];
          final config = SceneConfiguration(
            gcodePath: gcodePath,
            machinePosition: vm.Vector3.zero(),
            isInitialized: true,
          );

          final objects = _pointsOfInterest(config, destinations);
          final lines = objects
              .where((o) => o.kind == ElementKind.line)
              .toList();

          // Phase 2: intermediate → destination
          final phase2 = lines.firstWhere(
            (l) => l.id.contains('travel_phase2'),
          );
          expect(phase2.lineCategory, LineCategory.rapidMove);
          // Intermediate is in work coords (no WCO here, so same)
          expect(phase2.startPoint!.x, closeTo(10, 0.01));
          expect(phase2.startPoint!.y, closeTo(20, 0.01));
          expect(phase2.startPoint!.z, closeTo(0, 0.01));
          // Destination is in machine coords
          expect(phase2.endPoint!.x, closeTo(-100, 0.01));
          expect(phase2.endPoint!.y, closeTo(-200, 0.01));
          expect(phase2.endPoint!.z, closeTo(-5, 0.01));
        },
      );

      test(
        'emits rapid line from current to destination when no intermediate',
        () {
          final pois = [
            PointOfInterest(
              type: .homeReturn,
              position: Point.xyz(10, 20, 5),
              lineIndex: 10,
              rawLine: 'G28',
              homeReturnCommand: HomeReturnCommand.g28,
            ),
          ];

          final gcodePath = GCodePath.fromBounds(
            motionCommands: [],
            pointsOfInterest: pois,
            minBounds: vm.Vector3.zero(),
            maxBounds: vm.Vector3(100, 100, 10),
            totalOperations: 0,
          );
          final destinations = <Destination>[
            MachineDestination(
              kind: MachineDestinationKind.machineHome,
              label: 'Machine Home',
              coordinates: Point.xyz(-100, -200, -5),
            ),
          ];
          final config = SceneConfiguration(
            gcodePath: gcodePath,
            machinePosition: vm.Vector3.zero(),
            isInitialized: true,
          );

          final objects = _pointsOfInterest(config, destinations);
          final lines = objects
              .where((o) => o.kind == ElementKind.line)
              .toList();

          // Single phase: current → destination (no intermediate)
          expect(lines, hasLength(1));
          final line = lines.first;
          expect(line.lineCategory, LineCategory.rapidMove);
          expect(line.id, contains('travel_phase2'));
          // Start = POI position (work coords, no offset here)
          expect(line.startPoint!.x, closeTo(10, 0.01));
          expect(line.startPoint!.y, closeTo(20, 0.01));
          expect(line.startPoint!.z, closeTo(5, 0.01));
          // End = destination (machine coords)
          expect(line.endPoint!.x, closeTo(-100, 0.01));
          expect(line.endPoint!.y, closeTo(-200, 0.01));
          expect(line.endPoint!.z, closeTo(-5, 0.01));
        },
      );

      test('no travel lines when destination is unresolved', () {
        final pois = [
          PointOfInterest(
            type: .homeReturn,
            position: Point.xyz(10, 20, 5),
            lineIndex: 10,
            rawLine: 'G28 Z0',
            homeReturnCommand: HomeReturnCommand.g28,
            intermediatePoint: Point.xyz(10, 20, 0),
          ),
        ];

        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: pois,
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        );
        // No destinations configured
        final config = SceneConfiguration(
          gcodePath: gcodePath,
          machinePosition: vm.Vector3.zero(),
          isInitialized: true,
        );

        final objects = _pointsOfInterest(config);
        final lines = objects.where((o) => o.kind == ElementKind.line).toList();

        // No travel lines — only intermediate marker (existing behavior)
        expect(lines, isEmpty);
      });

      test('both phases are in machine coordinates, leaving the program at '
          'the work offset', () {
        final pois = [
          PointOfInterest(
            type: .homeReturn,
            position: Point.xyz(10, 20, 5),
            lineIndex: 10,
            rawLine: 'G28 Z0',
            homeReturnCommand: HomeReturnCommand.g28,
            intermediatePoint: Point.xyz(10, 20, 0),
          ),
        ];

        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: pois,
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        );
        final offset = vm.Vector3(100, 200, 50);
        final destinations = <Destination>[
          MachineDestination(
            kind: MachineDestinationKind.machineHome,
            label: 'Machine Home',
            coordinates: Point.xyz(-100, -200, -5),
          ),
        ];
        final config = SceneConfiguration(
          gcodePath: gcodePath,
          machinePosition: vm.Vector3.zero(),
          workCoordinateOffset: offset,
          isInitialized: true,
        );

        // The points of interest draw no travel: it all comes with the
        // home-return travel, which a destination change rebuilds.
        expect(
          SceneComposer.createPointsOfInterest(
            config,
            text,
          ).views.where((o) => o.kind == ElementKind.line),
          isEmpty,
        );
        final lines = SceneComposer.createHomeReturnTravel(
          config,
          text,
          destinations: destinations,
        ).views.where((o) => o.kind == ElementKind.line).toList();
        expect(lines, hasLength(2));

        // Phase 1: current → intermediate, offset into machine coordinates
        final phase1 = lines.firstWhere((l) => l.id.contains('travel_phase1'));
        expect(phase1.startPoint!.x, closeTo(110, 0.01));
        expect(phase1.startPoint!.z, closeTo(55, 0.01));
        expect(phase1.endPoint!.x, closeTo(110, 0.01));
        expect(phase1.endPoint!.z, closeTo(50, 0.01));

        // Phase 2: intermediate (work+offset) → destination (machine, no offset)
        final phase2 = lines.firstWhere((l) => l.id.contains('travel_phase2'));
        expect(phase2.startPoint!.x, closeTo(110, 0.01));
        expect(phase2.startPoint!.z, closeTo(50, 0.01));
        expect(phase2.endPoint!.x, closeTo(-100, 0.01));
        expect(phase2.endPoint!.z, closeTo(-5, 0.01));
      });

      test('G30 resolves from g30 destination slot', () {
        final pois = [
          PointOfInterest(
            type: .homeReturn,
            position: Point.xyz(0, 0, 0),
            lineIndex: 10,
            rawLine: 'G30',
            homeReturnCommand: HomeReturnCommand.g30,
          ),
        ];

        final gcodePath = GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: pois,
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        );
        final destinations = <Destination>[
          MachineDestination(
            kind: MachineDestinationKind.toolChange,
            label: 'Tool Change',
            coordinates: Point.xyz(-50, -100, -3),
          ),
        ];
        final config = SceneConfiguration(
          gcodePath: gcodePath,
          machinePosition: vm.Vector3.zero(),
          isInitialized: true,
        );

        final objects = _pointsOfInterest(config, destinations);
        final lines = objects.where((o) => o.kind == ElementKind.line).toList();
        expect(lines, hasLength(1));
        expect(lines.first.endPoint!.x, closeTo(-50, 0.01));
      });
    });
  });

  group('createWorldAxes', () {
    test('returns empty list when showAxes is false', () {
      final config = const SceneConfiguration.empty().withAxes(showAxes: false);
      final result = SceneComposer.createWorldAxes(config, text).views;
      expect(result, isEmpty);
    });

    test('returns axes when showAxes is true (default)', () {
      const config = SceneConfiguration.empty();
      final result = SceneComposer.createWorldAxes(config, text).views;
      expect(result, isNotEmpty);
    });

    test('uses custom axisLength when provided', () {
      final config = const SceneConfiguration.empty().withAxes(
        axisLength: 200.0,
      );
      final result = SceneComposer.createWorldAxes(config, text).views;

      // Find the line objects (axes are lines from origin to endpoint)
      final lines = result
          .where((obj) => obj.kind == ElementKind.line)
          .toList();
      expect(lines, hasLength(3)); // X, Y, Z

      // Check that at least one axis endpoint is at distance 200
      for (final line in lines) {
        final endpoint = line.endPoint!;
        final distance = endpoint.length;
        expect(distance, closeTo(200.0, 0.01));
      }
    });
  });

  group('createEffectiveEnvelope', () {
    test('returns empty when no effective envelope', () {
      const config = SceneConfiguration(isInitialized: true);
      final result = SceneComposer.createEffectiveEnvelope(config).views;
      expect(result, isEmpty);
    });

    test('returns empty when no work envelope', () {
      final config = SceneConfiguration(
        isInitialized: true,
        effectiveEnvelope: EffectiveEnvelope.fromWcoAndMachineZ(
          wcoZ: -50.0,
          machineZMin: -200.0,
          machineZMax: 0.0,
        ),
      );
      final result = SceneComposer.createEffectiveEnvelope(config).views;
      expect(result, isEmpty);
    });

    test('creates AABB with correct Z range from effective envelope', () {
      final workEnvelope = WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(-300.0, -300.0, -200.0),
          maxBounds: vm.Vector3(0.0, 0.0, 0.0),
        ),
      );
      final ee = EffectiveEnvelope.fromWcoAndMachineZ(
        wcoZ: -50.0,
        machineZMin: -200.0,
        machineZMax: 0.0,
      );
      final config = SceneConfiguration(
        isInitialized: true,
        workEnvelope: workEnvelope,
        effectiveEnvelope: ee,
        workCoordinateOffset: vm.Vector3(0.0, 0.0, -50.0),
      );

      final result = SceneComposer.createEffectiveEnvelope(config).views;

      // A filled box: six faces plus its twelve edges as lines.
      expect(result.where((obj) => obj.kind == ElementKind.quad), hasLength(6));
      expect(
        result.where((obj) => obj.kind == ElementKind.line),
        hasLength(12),
      );
      // All should use effectiveEnvelope line category
      for (final obj in result) {
        expect(obj.lineCategory, LineCategory.effectiveEnvelope);
      }
      // IDs should use 'effective_envelope' prefix
      expect(
        result.every((obj) => obj.id.startsWith('effective_envelope')),
        isTrue,
      );
    });

    test('effective envelope is included in createAllElements', () {
      final workEnvelope = WorkEnvelope(
        bounds: BoundingBox(
          minBounds: vm.Vector3(-300.0, -300.0, -200.0),
          maxBounds: vm.Vector3(0.0, 0.0, 0.0),
        ),
      );
      final ee = EffectiveEnvelope.fromWcoAndMachineZ(
        wcoZ: -50.0,
        machineZMin: -200.0,
        machineZMax: 0.0,
      );
      final config = SceneConfiguration(
        isInitialized: true,
        workEnvelope: workEnvelope,
        effectiveEnvelope: ee,
        workCoordinateOffset: vm.Vector3(0.0, 0.0, -50.0),
      );

      final result = SceneComposer.createAllElements(
        config,
        text,
        style: const ToolpathStyle(),
      ).views;

      final eeObjects = result
          .where((obj) => obj.lineCategory == LineCategory.effectiveEnvelope)
          .toList();
      // Six faces plus twelve edges.
      expect(eeObjects, hasLength(18));
    });
  });

  /// @spec §spec:route-management — Route visual availability (dimming when canJog unavailable)
  group('createRoutePaths dimming', () {
    final destinations = [
      NamedDestination(
        id: 'dest-1',
        label: 'Test Dest',
        coordinates: Point.xyz(100.0, 200.0, 0.0),
      ),
    ];

    test('markers are opaque when routes not dimmed', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(0, 0, 0),
        isInitialized: true,
      );

      final objects = SceneComposer.createRoutePaths(
        config,
        text,
        destinations: destinations,
      ).views;
      for (final obj in objects) {
        expect(obj.opacity, 1.0, reason: '${obj.id} should not be dimmed');
      }
    });

    test('markers have reduced opacity when routesDimmed is true', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(0, 0, 0),
        isInitialized: true,
        routesDimmed: true,
      );

      final objects = SceneComposer.createRoutePaths(
        config,
        text,
        destinations: destinations,
      ).views;
      expect(objects, isNotEmpty);
      for (final obj in objects) {
        expect(
          obj.opacity,
          lessThan(1.0),
          reason: '${obj.id} opacity should be reduced',
        );
      }
    });
  });
}

/// Lowest Z of [mesh]'s vertices.
double _maxRadius(TriangleMesh mesh) => [
  for (var i = 0; i < mesh.positions.length; i += 3)
    math.sqrt(
      mesh.positions[i] * mesh.positions[i] +
          mesh.positions[i + 1] * mesh.positions[i + 1],
    ),
].reduce(math.max);

double _minZ(TriangleMesh mesh) => [
  for (var i = 2; i < mesh.positions.length; i += 3) mesh.positions[i],
].reduce((a, b) => a < b ? a : b);

/// Highest Z of [mesh]'s vertices.
double _maxZ(TriangleMesh mesh) => [
  for (var i = 2; i < mesh.positions.length; i += 3) mesh.positions[i],
].reduce((a, b) => a > b ? a : b);
