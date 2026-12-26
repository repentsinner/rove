import 'dart:async';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import '../../support/sender_paced_link.dart';

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class _MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

class _MockControllerFactCache extends Mock implements ControllerFactCache {}

/// A controller that answers every program at once with one warning on
/// its first line, so a Stage 2 verdict shows in the report.
class _AnsweringValidator implements ControllerProgramValidator {
  @override
  bool get holdsMachine => false;

  @override
  ValidationStage get stage => ValidationStage.parser;

  @override
  bool canValidate(GCodeFile file) => true;

  @override
  Future<List<ValidationError>> validate(GCodeFile file) async => const [
    ValidationError(
      lineIndex: 0,
      commandText: 'line 1',
      errorCode: _controllerErrorCode,
      severity: ValidationSeverity.warning,
      stage: ValidationStage.parser,
      description: 'answered by the controller',
    ),
  ];

  @override
  Future<void> cancel() async {}
}

/// The error code of the controller's answer.
const _controllerErrorCode = 20;

/// The inputs the Stage 1 report reads (§spec:memoized-derivations): the
/// program, the modal state its start modes follow, the machine position a
/// run would start from, the work coordinate offset, and the configuration
/// the work envelope derives from. The link is the lifecycle a disconnect
/// closes, and [moving] says whether the machine moves on it. A run holds
/// the link, and [runModalState] and [runPosition] are the modal state and
/// the machine position the run started in.
final class _Inputs {
  const _Inputs({
    this.program,
    this.modalState,
    this.position,
    this.wco,
    this.configuration,
    this.linkOpen = false,
    this.moving = false,
    this.runModalState,
    this.runPosition,
    this.running = false,
  });

  final GCodeFile? program;
  final ActiveCodes? modalState;
  final Point? position;
  final Point? wco;
  final MachineConfiguration? configuration;
  final bool linkOpen;
  final bool moving;
  final ActiveCodes? runModalState;
  final Point? runPosition;
  final bool running;

  _Inputs _with({
    ({GCodeFile? value})? program,
    ({ActiveCodes? value})? modalState,
    ({Point? value})? position,
    ({Point? value})? wco,
    ({MachineConfiguration? value})? configuration,
    bool? linkOpen,
    bool? moving,
    ({ActiveCodes? value})? runModalState,
    ({Point? value})? runPosition,
    bool? running,
  }) => _Inputs(
    program: program == null ? this.program : program.value,
    modalState: modalState == null ? this.modalState : modalState.value,
    position: position == null ? this.position : position.value,
    wco: wco == null ? this.wco : wco.value,
    configuration: configuration == null
        ? this.configuration
        : configuration.value,
    linkOpen: linkOpen ?? this.linkOpen,
    moving: moving ?? this.moving,
    runModalState: runModalState == null
        ? this.runModalState
        : runModalState.value,
    runPosition: runPosition == null ? this.runPosition : runPosition.value,
    running: running ?? this.running,
  );

  /// The envelope a controller on an open link gives, or null.
  WorkEnvelope? get envelope {
    final configuration = this.configuration;
    if (!linkOpen || configuration == null) return null;
    return WorkEnvelope.fromConfiguration(configuration);
  }

  @override
  String toString() =>
      '(program: ${program?.content.split('\n').first}, '
      'modal: ${modalState?.gCodes}, position: $position, '
      'moving: $moving, wco: $wco, envelope: $envelope, '
      'running: $running from $runPosition)';
}

/// What a validation result shows: the file lines outside the envelope,
/// the start modes they were resolved in, the toolpath's classification,
/// and the lines the controller answered.
typedef _View = ({
  String lines,
  DistanceMode? distance,
  UnitMode? units,
  ToolpathEnvelopeClassification? classification,
  String controllerLines,
});

/// Programs that set neither distance mode nor units, so their start modes
/// follow the controller's.
const _programTexts = [
  'G1 X-20 F100\nG1 X-20',
  'G1 X-1 F100\nG1 X-1',
  'G1 X-5 Y-5 F100\nG1 X-40 Y-2',
];

const _modalCodes = [
  ['G90', 'G21'],
  ['G91', 'G21'],
  ['G90', 'G20'],
  ['G91', 'G20'],
];

const _wcoXs = [0.0, -15.0, -30.0];

/// Machine X positions a run may start from: at the X max edge, and inside
/// the shortest travel.
const _positionXs = [0.0, -2.0, -25.0, -45.0];

const _xTravels = ['50.0', '100.0', '300.0'];

final _ready = SystemLifecycleState(
  SystemLifecycleOperational(
    capabilities: const {MachineCapability.canRunProgram},
  ),
);

/// The link while a run holds it: open, and unable to start another run,
/// so Stage 2 does not start.
final _busy = SystemLifecycleState(SystemLifecycleOperational());

/// The link while a run moves the machine.
final _executing = SystemLifecycleState(
  SystemLifecycleOperational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
  ),
);

/// The link while the operator jogs the machine.
final _jogging = SystemLifecycleState(
  SystemLifecycleOperational(activityState: const ActivityJogging()),
);

const _linkClosed = SystemLifecycleState(SystemLifecycleDisconnected());

final _runStart = DateTime.utc(2026);

GCodeFile _drawProgram(Random r) => GCodeFile(
  filename: 'job.ngc',
  content: _programTexts[r.nextInt(_programTexts.length)],
);

ActiveCodes _drawModalState(Random r) =>
    ActiveCodes(gCodes: _modalCodes[r.nextInt(_modalCodes.length)]);

Point _drawWco(Random r) => Point.xyz(_wcoXs[r.nextInt(_wcoXs.length)], 0, 0);

Point _drawPosition(Random r) =>
    Point.xyz(_positionXs[r.nextInt(_positionXs.length)], 0, 0);

MachineConfiguration _drawConfiguration(Random r) => MachineConfiguration(
  settings: {
    130: ConfigurationEntry(
      index: 130,
      value: _xTravels[r.nextInt(_xTravels.length)],
    ),
    131: const ConfigurationEntry(index: 131, value: '300.0'),
    132: const ConfigurationEntry(index: 132, value: '100.0'),
  },
);

/// Computes the validation result from [inputs] alone.
_View? _fresh(_Inputs inputs) {
  final program = inputs.program;
  // A closed link has no controller, so no envelope, whatever
  // configuration is held.
  final envelope = inputs.envelope;
  if (program == null || envelope == null) return null;

  // A run starts in the modes the controller held then, and keeps them
  // while the controller reports the modes the program has reached.
  final codes = inputs.running ? inputs.runModalState : inputs.modalState;
  final distance = codes != null && codes.hasCode('G91')
      ? DistanceMode.incremental
      : DistanceMode.absolute;
  final units = codes != null && codes.hasCode('G20')
      ? UnitMode.inches
      : UnitMode.millimeters;
  final path = GCodeParser(
    startDistanceMode: distance,
    startUnits: units,
  ).parseString(program.content);
  // A shape that reads its start has a verdict only for a start at rest at
  // a known position. A run holds the position it started from.
  final Point? start;
  if (!path.dependsOnStartPosition) {
    start = null;
  } else if (inputs.running) {
    start = inputs.runPosition;
    if (start == null) return null;
  } else {
    start = inputs.position;
    if (start == null || inputs.moving) return null;
  }
  final wco = inputs.wco ?? Point.xyz(0, 0, 0);
  final report = EnvelopeViolationChecker().check(
    path: path,
    envelope: envelope,
    wco: wco,
    startPosition: start,
  );
  // The controller answers a program with no envelope finding, on a link
  // no run holds and with the machine at rest. Otherwise its answer is not
  // compared.
  final answered = _comparesController(inputs) && report.violations.isEmpty;
  return (
    lines: report.violations.map((v) => v.lineNumber - 1).join(','),
    distance: distance,
    units: units,
    classification: ToolpathEnvelopeClassification.placed(
      path: path,
      machineEnvelope: envelope,
      wco: wco,
      start: start,
    ),
    controllerLines: answered ? '0' : '',
  );
}

/// Whether the controller's answer is compared: Stage 2 starts only on a
/// link no run holds, with the machine at rest.
bool _comparesController(_Inputs inputs) => !inputs.running && !inputs.moving;

/// Reads the validation result a start would read for [inputs]: the one the
/// gate publishes, while it names the program.
_View? _shown(PreRunValidationGate gate, _Inputs inputs) {
  if (gate.validatedProgram == null) return null;
  return _shownState(gate.state, inputs);
}

_View? _shownState(PreRunValidationState state, _Inputs inputs) =>
    switch (state) {
      PreRunValidationCompleted(
        :final report,
        :final startDistanceMode,
        :final startUnits,
        :final envelopeClassification,
      ) =>
        (
          lines: report.errors
              .where((e) => e.stage == ValidationStage.envelope)
              .map((e) => e.lineIndex)
              .join(','),
          distance: startDistanceMode,
          units: startUnits,
          classification: envelopeClassification,
          controllerLines: !_comparesController(inputs)
              ? ''
              : report.errors
                    .where((e) => e.stage == ValidationStage.parser)
                    .map((e) => e.lineIndex)
                    .join(','),
        ),
      _ => null,
    };

void main() {
  /// Drives a real [PreRunValidationCubit] and a real [GCodeProcessor]
  /// through [seed]'s sequence. The owners of the other inputs are stubs.
  /// Each step sets every owner's state, then delivers the notifications
  /// of the owners whose input changed.
  void check(int seed) => fakeAsync((async) {
    final processor = GCodeProcessor();
    final lifecycle = _MockSystemLifecycleCubit();
    final configuration = _MockMachineConfigurationCubit();
    final coordinates = _MockMachineCoordinatesCubit();
    final execution = _MockProgramExecutionBloc();
    final factCache = _MockControllerFactCache();

    final lifecycleChanges = StreamController<SystemLifecycleState>.broadcast();
    final configurationChanges =
        StreamController<MachineConfigurationState>.broadcast();
    final coordinateChanges =
        StreamController<MachineCoordinatesState>.broadcast();
    final executionChanges =
        StreamController<ProgramExecutionState>.broadcast();
    final factChanges = StreamController<void>.broadcast();

    var lifecycleState = _linkClosed;
    MachineConfigurationState configurationState =
        const MachineConfigurationInitial();
    MachineCoordinatesState coordinateState = const MachineCoordinatesInitial();
    ProgramExecutionState executionState = const ProgramExecutionInitial();
    ActiveCodes? modalState;

    when(() => lifecycle.stream).thenAnswer((_) => lifecycleChanges.stream);
    when(() => lifecycle.state).thenAnswer((_) => lifecycleState);
    when(
      () => configuration.stream,
    ).thenAnswer((_) => configurationChanges.stream);
    when(() => configuration.state).thenAnswer((_) => configurationState);
    when(() => coordinates.stream).thenAnswer((_) => coordinateChanges.stream);
    when(() => coordinates.state).thenAnswer((_) => coordinateState);
    when(() => execution.stream).thenAnswer((_) => executionChanges.stream);
    when(() => execution.state).thenAnswer((_) => executionState);
    when(() => factCache.changes).thenAnswer((_) => factChanges.stream);
    when(() => factCache.modalState).thenAnswer((_) => modalState);

    final gate = PreRunValidationGate();
    final cubit = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: lifecycle,
      machineConfigCubit: configuration,
      machineCoordinatesCubit: coordinates,
      programExecutionBloc: execution,
      envelopeChecker: EnvelopeViolationChecker(),
      controllerValidators: {ProgramPacing.sender: _AnsweringValidator()},
      communicationRepository: SenderPacedLink(),
      factCache: factCache,
      preRunValidationGate: gate,
    );

    var applied = const _Inputs();

    _View? memo(_Inputs inputs) {
      final linkChanged =
          inputs.linkOpen != applied.linkOpen ||
          inputs.running != applied.running ||
          inputs.moving != applied.moving;
      final configurationChanged = !identical(
        inputs.configuration,
        applied.configuration,
      );
      final coordinatesChanged =
          inputs.wco != applied.wco || inputs.position != applied.position;
      final modalChanged = inputs.modalState != applied.modalState;
      final runChanged = inputs.running != applied.running;
      final programChanged = !identical(inputs.program, applied.program);

      lifecycleState = switch (inputs) {
        _Inputs(linkOpen: false) => _linkClosed,
        _Inputs(running: true, moving: true) => _executing,
        _Inputs(running: true) => _busy,
        _Inputs(moving: true) => _jogging,
        _ => _ready,
      };
      final nextConfiguration = inputs.configuration;
      if (configurationChanged) {
        configurationState = nextConfiguration == null
            ? const MachineConfigurationInitial()
            : MachineConfigurationUpdated(configuration: nextConfiguration);
      }
      coordinateState = MachineCoordinatesUpdated(
        workPosition: null,
        machinePosition: inputs.position,
        workCoordinateOffsets: inputs.wco,
      );
      modalState = inputs.modalState;
      final program = inputs.program;
      executionState = inputs.running && program != null
          ? ProgramExecutionStarting(programFile: program, startTime: _runStart)
          : const ProgramExecutionInitial();

      void deliver(bool changed, void Function() notify) {
        if (!changed) return;
        notify();
        async.flushMicrotasks();
      }

      deliver(runChanged, () => executionChanges.add(executionState));
      deliver(linkChanged, () => lifecycleChanges.add(lifecycleState));
      deliver(
        configurationChanged,
        () => configurationChanges.add(configurationState),
      );
      deliver(coordinatesChanged, () => coordinateChanges.add(coordinateState));
      deliver(modalChanged, () => factChanges.add(null));
      deliver(programChanged, () {
        if (program == null) {
          processor.clearCurrentFile();
        } else {
          unawaited(processor.processFile(program));
        }
      });
      applied = inputs;
      return _shown(gate, inputs);
    }

    checkMemoEquivalence<_Inputs, _View?>(
      seed: seed,
      initial: applied,
      inputs: [
        MemoInput<_Inputs, GCodeFile?>(
          'program',
          draw: _drawProgram,
          // The program a run started holds until the run ends.
          write: (s, v) => s.running ? s : s._with(program: (value: v)),
          absent: (value: null),
        ),
        MemoInput<_Inputs, ActiveCodes?>(
          'modal state',
          draw: _drawModalState,
          write: (s, v) => s._with(modalState: (value: v)),
          absent: (value: null),
        ),
        MemoInput<_Inputs, Point?>(
          'start position',
          draw: _drawPosition,
          write: (s, v) => s._with(position: (value: v)),
          absent: (value: null),
        ),
        MemoInput<_Inputs, bool>(
          'motion',
          draw: (r) => r.nextBool(),
          write: (s, v) => s.linkOpen ? s._with(moving: v) : s,
        ),
        MemoInput<_Inputs, Point?>(
          'work coordinate offset',
          draw: _drawWco,
          write: (s, v) => s._with(wco: (value: v)),
          absent: (value: null),
        ),
        MemoInput<_Inputs, MachineConfiguration?>(
          'work envelope',
          draw: _drawConfiguration,
          write: (s, v) => s._with(configuration: (value: v)),
          absent: (value: null),
        ),
        MemoInput<_Inputs, bool>(
          'run',
          draw: (r) => r.nextBool(),
          // A run starts on an open link with a program checked against an
          // envelope, with the machine at rest, in the modal state and from
          // the position the controller holds then.
          write: (s, v) {
            if (v == s.running) return s;
            if (!v) {
              return s._with(
                running: false,
                runModalState: (value: null),
                runPosition: (value: null),
              );
            }
            if (s.program == null || s.envelope == null || s.moving) return s;
            return s._with(
              running: true,
              runModalState: (value: s.modalState),
              runPosition: (value: s.position),
            );
          },
        ),
      ],
      link: MemoLink(
        // A closed link ends the run.
        disconnect: (s) => s._with(
          modalState: (value: null),
          position: (value: null),
          wco: (value: null),
          configuration: (value: null),
          linkOpen: false,
          moving: false,
          running: false,
          runModalState: (value: null),
          runPosition: (value: null),
        ),
        reconnect: (s, r) => s._with(
          modalState: (value: _drawModalState(r)),
          position: (value: _drawPosition(r)),
          wco: (value: _drawWco(r)),
          configuration: (value: _drawConfiguration(r)),
          linkOpen: true,
        ),
      ),
      memo: memo,
      fresh: _fresh,
    );

    unawaited(cubit.close());
    processor.dispose();
    unawaited(lifecycleChanges.close());
    unawaited(configurationChanges.close());
    unawaited(coordinateChanges.close());
    unawaited(executionChanges.close());
    unawaited(factChanges.close());
    async.flushMicrotasks();
  });

  group('the validation result', () {
    for (var seed = 0; seed < 8; seed++) {
      test('matches a fresh check (seed $seed)', () => check(seed));
    }
  });
}
