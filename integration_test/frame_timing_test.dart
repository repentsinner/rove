import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart' show GestureDetector;
import 'package:rove/app.dart';
import 'package:rove/di/injection.dart';
import 'package:rove/main.dart' show windowOptions;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_rendering/rove_rendering.dart' show ThermionBackend;
import 'package:rove_ui/rove_ui.dart' show Visualizer;
import 'package:vector_math/vector_math_64.dart' as vm;
import 'package:window_manager/window_manager.dart';

import '../tools/frame_timing_summary.dart';
import '../tools/generate_reference_program.dart' as reference;

/// Frames run before measuring, so the program's geometry is on the GPU,
/// shaders are compiled, and the camera has left its start-up animation.
const _warmUp = Duration(seconds: 5);

/// How long frames are measured for.
const _measured = Duration(seconds: 20);

/// How long the renderer has to start before the run gives up.
const _rendererStartTimeout = Duration(seconds: 60);

/// The status report period of a grblHAL controller polled at 125 Hz.
const _statusReportInterval = Duration(milliseconds: 8);

/// Motion commands executed per second: the reference raster's 1 mm
/// segments at its 1800 mm/min feed.
const _motionsPerSecond = 30.0;

/// The work offset the program runs at, in machine coordinates.
final _workOffset = vm.Vector3(-150, -100, -40);

/// A pointer move every frame of a 120 Hz display.
const _orbitMoveInterval = Duration(milliseconds: 8);

/// Horizontal drag per pointer move, which orbits the camera's azimuth.
const _orbitStep = Offset(4, 0);

/// Pointer moves before the drag reverses, so the pointer stays near the
/// view.
const _orbitMovesPerSweep = 100;

/// How often the renderer's frame history is read. A read returns at most
/// 15 frames, 125 ms at 120 Hz, so a read every 100 ms loses none.
const _gpuSampleInterval = Duration(milliseconds: 100);

/// Profile-mode frame timing for the timing tier of the frame budget
/// ratchet (§spec:frame-budget-ratchet).
///
/// The full app starts with the reference program loaded and a scripted
/// run of it driving the 3D scene: the tool moves along the toolpath at the
/// program's feed, reported at 125 Hz, and the execution cursor advances
/// with it. A drag on the 3D view orbits the camera through the same
/// gesture path the operator uses. Frames run at the display's rate,
/// throughout, with nothing paced or skipped (§spec:frame-budget).
///
/// After warm-up, the test records Flutter's frame build and raster times
/// and the renderer's GPU frame time into the report data, which
/// `flutter drive` writes to `build/integration_response_data.json`.
/// `tools/frame-timing.sh` runs it several times and reports the median.
///
/// It needs a GPU and a display, so hosted CI does not run it.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  /// @spec §spec:frame-budget-ratchet — timing tier: orbit during a run of the reference program, record frame and GPU times
  testWidgets('frame timing while orbiting during a run of the reference '
      'program', (tester) async {
    await configureOpenDependencies();
    await getIt<AppPreferencesCubit>().loaded;
    // A fixed window, so every run renders the same number of pixels.
    await windowManager.ensureInitialized();
    await windowManager.setSize(windowOptions.size!);

    final run = _ScriptedRun();
    _driveSceneFrom(run);

    await tester.pumpWidget(App(startupStopwatch: Stopwatch()..start()));
    final backend = getIt<ThermionBackend>();
    await _until(() => backend.isInitialized, _rendererStartTimeout);

    final processing = getIt<GCodeProcessingService>();
    await processing.processFile(
      GCodeFile(
        filename: 'reference_program.nc',
        content: reference.referenceProgram(),
      ),
    );
    run.start(processing.currentParsedData!);

    final orbit = await _Orbit.start(tester);
    await Future<void>.delayed(_warmUp);

    final gpu = _GpuFrameSampler(backend);
    await binding.watchPerformance(() async {
      gpu.start();
      await Future<void>.delayed(_measured);
      gpu.stop();
    }, reportKey: flutterFrameTimingKey);

    await orbit.stop();
    run.dispose();

    final gpuSummary = gpuFrameTimingSummary(
      gpu.times,
      unsampledFrames: gpu.unsampledFrames,
    );
    binding.reportData![gpuFrameTimingKey] = gpuSummary;
    expect(
      binding.reportData![flutterFrameTimingKey],
      isA<Map<String, dynamic>>(),
    );
  });
}

/// Replace the app's scene manager with one whose machine inputs come from
/// [run]. The program still arrives through the G-code processing service.
void _driveSceneFrom(_ScriptedRun run) {
  getIt
    ..unregister<SceneManager>()
    ..registerLazySingleton<SceneManager>(
      () => SceneManager(
        [run],
        CubitSceneSnapshots(
          coordinates: getIt<MachineCoordinatesCubit>(),
          routes: getIt<RouteManagementCubit>(),
          lifecycle: getIt<SystemLifecycleCubit>(),
          execution: getIt<ProgramExecutionBloc>(),
          performance: getIt<MachinePerformanceCubit>(),
        ),
        getIt<CameraDirectorService>(),
        getIt<GCodeProcessingService>(),
        getIt<LabelTextResolver>(),
      ),
    );
}

Future<void> _until(bool Function() condition, Duration timeout) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > timeout) {
      fail('Timed out after $timeout waiting for the renderer to start.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// The machine side of a program run: an operational machine whose
/// position follows the toolpath at the program's feed, and an execution
/// cursor that follows the position. The run loops at the program's end.
class _ScriptedRun implements SceneInputContributor {
  void Function(ScenePatch patch)? _onPatch;
  Timer? _reports;

  @override
  void attach(void Function(ScenePatch patch) onPatch) => _onPatch = onPatch;

  @override
  void dispose() {
    _reports?.cancel();
    _onPatch = null;
  }

  void start(GCodePath program) {
    final motions = program.motionCommands;
    final commandToMotionIndex = {
      for (var i = 0; i < motions.length; i++) i: i,
    };
    _onPatch?.call(
      const LifecyclePatch(
        isOperational: true,
        canJog: false,
        machineName: 'Reference',
        configuration: MachineConfigurationPatch(
          isOperational: true,
          configuration: null,
        ),
      ),
    );

    final clock = Stopwatch()..start();
    int? lastIndex;
    _reports = Timer.periodic(_statusReportInterval, (_) {
      final progress =
          clock.elapsedMicroseconds /
          Duration.microsecondsPerSecond *
          _motionsPerSecond;
      final index = progress.floor() % motions.length;
      final to = motions[index].position;
      final from = index == 0 ? to : motions[index - 1].position;
      final work = from + (to - from) * (progress - progress.floor());
      final machine = work + _workOffset;

      _onPatch?.call(
        MachineCoordinatesPatch(
          machinePosition: Point.xyz(machine.x, machine.y, machine.z),
          workCoordinateOffset: _workOffset,
        ),
      );
      if (index != lastIndex) {
        lastIndex = index;
        _onPatch?.call(
          ExecutionPatch(
            cursor: ExecutionCursor(
              programLines: const [],
              activeLineIndex: index,
              commandToMotionIndex: commandToMotionIndex,
              totalMotionCommands: motions.length,
            ),
            clearsProgress: false,
            runPhase: RunPhase.running,
          ),
        );
      }
    });
  }
}

/// A drag across the 3D view that sweeps back and forth until stopped.
class _Orbit {
  _Orbit._(this._gesture) {
    _done = _sweep();
  }

  static Future<_Orbit> start(WidgetTester tester) async {
    final view = find.descendant(
      of: find.byType(Visualizer),
      matching: find.byWidgetPredicate(
        (widget) => widget is GestureDetector && widget.onScaleUpdate != null,
      ),
    );

    return _Orbit._(await tester.startGesture(tester.getCenter(view)));
  }

  final TestGesture _gesture;
  late final Future<void> _done;
  bool _orbiting = true;

  Future<void> _sweep() async {
    var moves = 0;
    var step = _orbitStep;
    while (_orbiting) {
      await _gesture.moveBy(step);
      if (++moves % _orbitMovesPerSweep == 0) step = -step;
      await Future<void>.delayed(_orbitMoveInterval);
    }
  }

  Future<void> stop() async {
    _orbiting = false;
    await _done;
    await _gesture.up();
  }
}

/// Collects the renderer's GPU frame times by reading its frame history
/// often enough that no frame ages out between reads.
class _GpuFrameSampler {
  _GpuFrameSampler(this._backend);

  final ThermionBackend _backend;
  final times = <Duration>[];

  /// Frame ids skipped between consecutive samples.
  int unsampledFrames = 0;
  Timer? _timer;
  int _lastFrameId = -1;
  bool _reading = false;

  void start() {
    _timer = Timer.periodic(_gpuSampleInterval, (_) => _read());
  }

  void stop() => _timer?.cancel();

  Future<void> _read() async {
    if (_reading) return;
    _reading = true;
    try {
      final recent = await _backend.recentGpuFrameTimes();
      for (final frame in recent.reversed) {
        if (frame.frameId <= _lastFrameId) continue;
        if (_lastFrameId >= 0) {
          unsampledFrames += frame.frameId - _lastFrameId - 1;
        }
        _lastFrameId = frame.frameId;
        times.add(frame.duration);
      }
    } finally {
      _reading = false;
    }
  }
}
