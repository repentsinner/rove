import 'package:collection/collection.dart';
import 'package:gcode_core/gcode_core.dart' show Axis;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/execution_time_profile_builder.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockUseCase extends Mock implements ProgramExecutionUseCase {}

class _MockUserTasks extends Mock implements UserTasksRepository {}

class _MockPerformance extends Mock implements MachinePerformanceCubit {}

class _MockLifecycle extends Mock implements SystemLifecycleCubit {}

class _MockMetadata extends Mock implements AlarmErrorMetadataCubit {}

class _MockConfiguration extends Mock implements MachineConfigurationCubit {}

/// The inputs the run time profile reads: the selected program, which may
/// be absent, and the machine definition, which a disconnect clears.
typedef _Inputs = ({GCodeFile? program, MachineDefinition? definition});

/// Programs with a rapid and feeds of different lengths, so each program
/// and each rapid rate gives its own total.
const _contents = [
  'G0 X50\nG1 X100 F1000\nM2\n',
  'G0 Y20\nG1 Y80 F500\nG1 Y0 F500\nM2\n',
  'G0 Z5\nG1 X10 F200\nM2\n',
];

/// Each content read twice, so a draw can be the held value or a re-read
/// of the same bytes, which is another key.
final _programs = [
  for (final content in _contents)
    for (var read = 0; read < 2; read++)
      GCodeFile(filename: 'p.nc', content: content, lineCount: 3),
];

const _rates = [1000.0, 3000.0, 6000.0];

/// Each rate set built twice, for the same reason as [_programs].
final _definitions = [
  for (final rate in _rates)
    for (var build = 0; build < 2; build++)
      MachineDefinition(
        axisMaxRates: {Axis.x: rate, Axis.y: rate, Axis.z: rate},
      ),
];

ExecutionTimeProfile? _fresh(_Inputs s) => switch (s.program) {
  null => null,
  final program => buildExecutionTimeProfile(
    content: program.content,
    definition: s.definition,
  ),
};

bool _sameProfile(ExecutionTimeProfile? a, ExecutionTimeProfile? b) =>
    (a == null && b == null) ||
    (a != null &&
        b != null &&
        a.totalTime == b.totalTime &&
        const ListEquality<Duration>().equals(
          a.cumulativeTimeAtLine,
          b.cumulativeTimeAtLine,
        ));

void main() {
  late _MockConfiguration configuration;
  late ProgramExecutionBloc bloc;

  setUp(() {
    final useCase = _MockUseCase();
    when(() => useCase.runStatus).thenReturn(const RunNotRunning());
    when(
      () => useCase.runStatusChanges,
    ).thenAnswer((_) => const Stream.empty());
    final performance = _MockPerformance();
    when(() => performance.state).thenReturn(const MachinePerformanceInitial());
    when(() => performance.stream).thenAnswer((_) => const Stream.empty());
    final lifecycle = _MockLifecycle();
    when(
      () => lifecycle.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    final metadata = _MockMetadata();
    when(() => metadata.state).thenReturn(const AlarmErrorMetadataInitial());
    configuration = _MockConfiguration();
    when(
      () => configuration.state,
    ).thenReturn(const MachineConfigurationInitial());

    bloc = ProgramExecutionBloc(
      machineCoordinatesCubit: NoMachinePosition(),
      programExecutionUseCase: useCase,
      userTasksRepository: _MockUserTasks(),
      eventJournal: EventJournal(),
      machinePerformanceCubit: performance,
      systemLifecycleCubit: lifecycle,
      alarmErrorMetadataCubit: metadata,
      machineConfigurationCubit: configuration,
      jogActivity: noJogActivity(),
    );
  });

  tearDown(() => bloc.close());

  /// @spec §spec:memoized-derivations — the run time profile the execution
  /// bloc holds equals a fresh build over the current program and machine
  /// definition after every change
  test('the run time profile matches a fresh build over its inputs', () {
    ExecutionTimeProfile? memo(_Inputs s) {
      when(() => configuration.state).thenReturn(switch (s.definition) {
        null => const MachineConfigurationInitial(),
        final definition => MachineConfigurationUpdated(
          configuration: MachineConfiguration(),
          definition: definition,
        ),
      });
      return bloc.timeProfileFor(s.program);
    }

    checkMemoEquivalence<_Inputs, ExecutionTimeProfile?>(
      seed: 1,
      initial: (program: _programs.first, definition: _definitions.first),
      inputs: [
        MemoInput<_Inputs, GCodeFile?>(
          'program',
          draw: (r) => _programs[r.nextInt(_programs.length)],
          write: (s, v) => (program: v, definition: s.definition),
          absent: (value: null),
        ),
        MemoInput<_Inputs, MachineDefinition?>(
          'definition',
          draw: (r) => _definitions[r.nextInt(_definitions.length)],
          write: (s, v) => (program: s.program, definition: v),
        ),
      ],
      link: MemoLink(
        disconnect: (s) => (program: s.program, definition: null),
        reconnect: (s, r) => (
          program: s.program,
          definition: _definitions[r.nextInt(_definitions.length)],
        ),
      ),
      memo: memo,
      fresh: _fresh,
      equals: _sameProfile,
    );
  });

  test('the memo returns the held profile while its key matches', () {
    final memo = RunTimeProfileMemo();
    final program = _programs.first;
    final definition = _definitions.first;

    final first = memo.profileFor(program, definition);
    expect(first, isNotNull);
    expect(memo.profileFor(program, definition), same(first));
    expect(memo.profileFor(_programs[1], definition), isNot(same(first)));
  });
}
