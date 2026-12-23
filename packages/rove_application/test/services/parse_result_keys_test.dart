import 'dart:async';
import 'dart:collection';

import 'package:fake_async/fake_async.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'scene_manager_harness.dart';

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

class _MockRouteManagementCubit extends Mock implements RouteManagementCubit {}

class _MockCameraDirectorService extends Mock
    implements CameraDirectorService {}

class _MockControllerFactCache extends Mock implements ControllerFactCache {}

/// The modes a parse starts in.
typedef _Modes = ({DistanceMode distance, UnitMode units});

/// The inputs a parse reads (§spec:memoized-derivations): the selected
/// program and the start modes. The modes follow the controller's, because
/// the programs set neither.
typedef _Inputs = ({GCodeFile program, _Modes modes});

/// Programs that set neither distance mode nor units, whose bounds differ
/// in every start mode.
const _programTexts = [
  'G1 X-20 F100\nG1 X-20',
  'G1 X-1 F100\nG1 Y-1',
  'G1 X-5 Y-5 F100\nG1 X-40 Y-2',
];

const List<_Modes> _modes = [
  (distance: DistanceMode.absolute, units: UnitMode.millimeters),
  (distance: DistanceMode.incremental, units: UnitMode.millimeters),
  (distance: DistanceMode.absolute, units: UnitMode.inches),
  (distance: DistanceMode.incremental, units: UnitMode.inches),
];

/// The link while no run can start, so Stage 2 does not start.
final _linkOpen = SystemLifecycleState(SystemLifecycleOperational());

final _configuration = MachineConfiguration(
  settings: {
    130: const ConfigurationEntry(index: 130, value: '300.0'),
    131: const ConfigurationEntry(index: 131, value: '300.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
  },
);

ActiveCodes _codesFor(_Modes modes) => ActiveCodes(
  gCodes: [
    if (modes.distance == DistanceMode.incremental) 'G91' else 'G90',
    if (modes.units == UnitMode.inches) 'G20' else 'G21',
  ],
);

/// Names a program value: the check draws a fresh value with a fresh name
/// each time, so the name identifies the value.
var _programCount = 0;

GCodeFile _program(String content) =>
    GCodeFile(filename: 'job${_programCount++}.ngc', content: content);

String _coordinate(double v) => (v + 0.0).toStringAsFixed(3);

String _point(vm.Vector3 v) =>
    '(${_coordinate(v.x)}, ${_coordinate(v.y)}, ${_coordinate(v.z)})';

/// What a consumer shows of a parse: the program's name and the toolpath's
/// bounds, which differ between programs and between start modes.
String _summary(String name, BoundingBox bounds) =>
    '$name ${_point(bounds.minBounds)} ${_point(bounds.maxBounds)}';

/// Parses [inputs] from scratch.
String _fresh(_Inputs inputs) => _summary(
  inputs.program.filename,
  GCodeParser(
    startDistanceMode: inputs.modes.distance,
    startUnits: inputs.modes.units,
  ).parseString(inputs.program.content).bounds,
);

/// A real [GCodeProcessor] whose parse results reach their consumers when
/// the test releases them.
///
/// The processor parses at once, so every parse is synchronous end to end.
/// What the test drives is the delivery of each completed parse: it holds
/// the processor's own event and forwards it when [derive]'s future for
/// that parse completes. The other events pass straight through.
final class _HeldParses implements GCodeProcessingService {
  _HeldParses(this._derive) {
    _subscription = _processor.events.listen(_forward);
  }

  final _processor = GCodeProcessor();
  final Future<String> Function(_Inputs started) _derive;
  final _events = StreamController<GCodeProcessingEvent>.broadcast(sync: true);
  late final StreamSubscription<GCodeProcessingEvent> _subscription;

  /// The parses started and not yet reported, in start order per key.
  final _held = <GCodeParseKey, Queue<Future<String>>>{};

  /// Holds the parse that a call made, if it made one. Each parse makes a
  /// new toolpath, so a toolpath other than [before] is a parse started.
  void _started(GCodePath? before) {
    final key = _processor.currentParseKey;
    final parsed = _processor.currentParsedData;
    if (key == null || parsed == null || identical(parsed, before)) return;
    _held
        .putIfAbsent(key, Queue.new)
        .add(
          _derive((
            program: key.program,
            modes: (distance: key.startDistanceMode, units: key.startUnits),
          )),
        );
  }

  void _forward(GCodeProcessingEvent event) {
    if (event case GCodeProcessingCompleted(:final key)) {
      unawaited(_held[key]!.removeFirst().then((_) => _events.add(event)));
      return;
    }
    _events.add(event);
  }

  @override
  Stream<GCodeProcessingEvent> get events => _events.stream;

  @override
  GCodeFile? get currentFile => _processor.currentFile;

  @override
  GCodePath? get currentParsedData => _processor.currentParsedData;

  @override
  GCodeParseKey? get currentParseKey => _processor.currentParseKey;

  @override
  bool get isProcessing => _processor.isProcessing;

  @override
  bool get hasValidFile => _processor.hasValidFile;

  @override
  Future<void> processFile(GCodeFile file) {
    final before = _processor.currentParsedData;
    final done = _processor.processFile(file);
    _started(before);
    return done;
  }

  @override
  void reparse({
    required DistanceMode startDistanceMode,
    required UnitMode startUnits,
  }) {
    final before = _processor.currentParsedData;
    _processor.reparse(
      startDistanceMode: startDistanceMode,
      startUnits: startUnits,
    );
    _started(before);
  }

  @override
  void clearCurrentFile() => _processor.clearCurrentFile();

  void dispose() {
    unawaited(_subscription.cancel());
    unawaited(_events.close());
    _processor.dispose();
  }
}

/// A real [PreRunValidationCubit] and a real [SceneManager] reading parses
/// from one [_HeldParses]. The owners of the other inputs are stubs.
final class _Consumers {
  _Consumers(this._async, Future<String> Function(_Inputs) derive)
    : parses = _HeldParses(derive) {
    when(() => _lifecycle.stream).thenAnswer((_) => const Stream.empty());
    when(() => _lifecycle.state).thenReturn(_linkOpen);
    final configured = MachineConfigurationUpdated(
      configuration: _configuration,
    );
    when(() => _config.stream).thenAnswer((_) => const Stream.empty());
    when(() => _config.state).thenReturn(configured);
    when(() => _config.currentConfiguration).thenReturn(_configuration);
    when(() => _coordinates.stream).thenAnswer((_) => const Stream.empty());
    when(
      () => _coordinates.state,
    ).thenReturn(const MachineCoordinatesInitial());
    when(() => _execution.stream).thenAnswer((_) => const Stream.empty());
    when(() => _execution.state).thenReturn(const ProgramExecutionInitial());
    when(() => _routes.stream).thenAnswer((_) => const Stream.empty());
    when(() => _routes.state).thenReturn(const RouteManagementInitial());
    when(() => _routes.currentRoutes).thenReturn(const {});
    when(() => _routes.routesRebuilt).thenAnswer((_) => const Stream.empty());
    when(() => _factCache.changes).thenAnswer((_) => _factChanges.stream);
    when(() => _factCache.modalState).thenAnswer((_) => _modalState);

    validation = PreRunValidationCubit(
      gCodeProcessingService: parses,
      systemLifecycleCubit: _lifecycle,
      machineConfigCubit: _config,
      machineCoordinatesCubit: _coordinates,
      programExecutionBloc: _execution,
      envelopeChecker: EnvelopeViolationChecker(),
      factCache: _factCache,
    );
    scene = buildSceneManager(
      routes: _routes,
      configuration: _config,
      coordinates: _coordinates,
      lifecycle: _lifecycle,
      camera: _MockCameraDirectorService(),
      gcode: parses,
      execution: _execution,
    );
    _async.flushMicrotasks();
  }

  final FakeAsync _async;
  final _HeldParses parses;
  late final PreRunValidationCubit validation;
  late final SceneManager scene;

  final _lifecycle = _MockSystemLifecycleCubit();
  final _config = _MockMachineConfigurationCubit();
  final _coordinates = _MockMachineCoordinatesCubit();
  final _execution = _MockProgramExecutionBloc();
  final _routes = _MockRouteManagementCubit();
  final _factCache = _MockControllerFactCache();
  final _factChanges = StreamController<void>.broadcast(sync: true);
  ActiveCodes? _modalState;
  _Inputs? _applied;

  /// Selects the program and reports the controller's modes in [inputs].
  ///
  /// Validation asks for a parse in the modes once it has read the program.
  /// For a program it has not read yet, the parse is asked for here, so the
  /// processor's current key is always the key of [inputs].
  void apply(_Inputs inputs) {
    final applied = _applied;
    _applied = inputs;
    if (applied == null || !identical(applied.program, inputs.program)) {
      unawaited(parses.processFile(inputs.program));
    }
    if (applied == null || applied.modes != inputs.modes) {
      _modalState = _codesFor(inputs.modes);
      _factChanges.add(null);
    }
    parses.reparse(
      startDistanceMode: inputs.modes.distance,
      startUnits: inputs.modes.units,
    );
    _async.flushMicrotasks();
  }

  /// The parse validation checked, or null while it holds none.
  String? get validated => switch (validation.state) {
    PreRunValidationCompleted(
      :final program,
      envelopeClassification: final classification?,
    ) =>
      _summary(program.filename, classification.toolpathBounds),
    _ => null,
  };

  /// The parse the scene draws, or null while it draws none.
  String? get drawn => switch (scene.currentJobEnvelope) {
    JobEnvelope(:final jobName?, :final bounds) => _summary(jobName, bounds),
    _ => null,
  };

  void dispose() {
    unawaited(validation.close());
    scene.dispose();
    parses.dispose();
    unawaited(_factChanges.close());
    _async.flushMicrotasks();
  }
}

/// Reads one consumer's use of the parse for [checkLongRunningDerivation].
final class _Subject implements LongRunningDerivation<_Inputs, String> {
  _Subject(this._consumers, this._read);

  final _Consumers _consumers;
  final String? Function(_Consumers) _read;

  @override
  void apply(_Inputs inputs) => _consumers.apply(inputs);

  @override
  String? get result => _read(_consumers);
}

/// Runs [checkLongRunningDerivation] over [seed]'s sequence, reading the
/// parse a consumer uses with [read].
void _check(int seed, String? Function(_Consumers) read) => fakeAsync((async) {
  _Consumers? consumers;
  Object? failure;
  var finished = false;
  unawaited(
    checkLongRunningDerivation<_Inputs, String>(
      seed: seed,
      initial: (program: _program(_programTexts.first), modes: _modes.first),
      inputs: [
        MemoInput<_Inputs, GCodeFile>(
          'program',
          draw: (r) => _program(_programTexts[r.nextInt(_programTexts.length)]),
          write: (s, v) => (program: v, modes: s.modes),
        ),
        MemoInput<_Inputs, _Modes>(
          'start modes',
          draw: (r) => _modes[r.nextInt(_modes.length)],
          write: (s, v) => (program: s.program, modes: v),
        ),
      ],
      subject: (derive) =>
          _Subject(consumers = _Consumers(async, derive), read),
      fresh: _fresh,
      steps: 60,
    ).then((_) => finished = true, onError: (Object e) => failure = e),
  );
  async.flushTimers();
  consumers?.dispose();
  if (failure case final MemoDivergence divergence) throw divergence;
  if (failure case final Error error) throw error;
  expect(finished, isTrue);
});

/// Holds each parse until [release] lets its result through.
final class _Releases {
  final _pending = <(_Inputs, Completer<String>)>[];

  Future<String> derive(_Inputs started) {
    final done = Completer<String>();
    _pending.add((started, done));
    return done.future;
  }

  /// Lets the result of the parse of [program] in [modes] through.
  void release(FakeAsync async, GCodeFile program, _Modes modes) {
    final index = _pending.indexWhere(
      (p) => identical(p.$1.program, program) && p.$1.modes == modes,
    );
    final (started, done) = _pending.removeAt(index);
    done.complete(_fresh(started));
    async.flushMicrotasks();
  }
}

void main() {
  final powerOn = _modes.first;
  final incremental = _modes[1];
  final inches = _modes[2];

  group('a parse result superseded before it arrives', () {
    test('of a program selected before another is not used', () {
      fakeAsync((async) {
        final releases = _Releases();
        final consumers = _Consumers(async, releases.derive);
        final a = _program(_programTexts[0]);
        final b = _program(_programTexts[1]);

        consumers.apply((program: a, modes: powerOn));
        consumers.apply((program: b, modes: powerOn));
        releases.release(async, b, powerOn);
        releases.release(async, a, powerOn);

        final current = _fresh((program: b, modes: powerOn));
        expect(consumers.validated, current);
        expect(consumers.drawn, current);
        consumers.dispose();
      });
    });

    test('in start modes the controller has left is not used, and starts '
        'no validation', () {
      fakeAsync((async) {
        final releases = _Releases();
        final consumers = _Consumers(async, releases.derive);
        final program = _program(_programTexts[0]);

        consumers.apply((program: program, modes: powerOn));
        releases.release(async, program, powerOn);
        consumers.apply((program: program, modes: incremental));
        consumers.apply((program: program, modes: inches));
        releases.release(async, program, inches);
        final validations = <PreRunValidationState>[];
        final sub = consumers.validation.stream.listen(validations.add);

        releases.release(async, program, incremental);

        final current = _fresh((program: program, modes: inches));
        expect(consumers.validated, current);
        expect(consumers.drawn, current);
        expect(validations, isEmpty);
        unawaited(sub.cancel());
        consumers.dispose();
      });
    });
  });

  group('delivered out of order, only a result matching the current key is '
      'used', () {
    for (var seed = 0; seed < 6; seed++) {
      test(
        'by validation (seed $seed)',
        () => _check(seed, (c) => c.validated),
      );
      test('by the scene (seed $seed)', () => _check(seed, (c) => c.drawn));
    }
  });
}
