import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockDiscreteJogUseCase extends Mock implements DiscreteJogUseCase {}

class _MockHoldJogUseCase extends Mock implements HoldJogUseCase {}

class _MockContinuousJogUseCase extends Mock implements ContinuousJogUseCase {}

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class _MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class _MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

class _MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

/// grblHAL's settings, in the order its settings dump reports them: the
/// axis rates come before the axis travels.
const _xMaxRate = 110;
const _xMaxTravel = 130;
const _yMaxTravel = 131;
const _zMaxTravel = 132;

/// @spec §spec:jogging — a discrete jog on a homed machine is kept inside
/// the work envelope, so it is refused while the envelope is unknown.
///
/// The jogging bloc and the configuration cubit are the real components.
/// The configuration arrives one setting at a time, as a grblHAL settings
/// dump delivers it, so the rate is known before the travel limits are.
void main() {
  late _MockDiscreteJogUseCase discreteJog;
  late EventJournal journal;

  /// The tasks the bloc published for the operator to review, oldest first.

  List<UserTask> reported() => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// How many of the published tasks [matcher] matches.

  int reportedMatching(Matcher matcher) =>
      reported().where((task) => matcher.matches(task, {})).length;
  late StreamController<ConfigurationSettingUpdate> settings;
  late MachineConfigurationCubit configuration;
  late JoggingBloc bloc;

  setUpAll(() {
    registerFallbackValue(
      DiscreteJogRequest(
        axis: Axis.x,
        distance: 1.0,
        feedRate: FeedRate.mmPerMin(100.0),
      ),
    );
  });

  setUp(() {
    discreteJog = _MockDiscreteJogUseCase();
    when(() => discreteJog.execute(any())).thenAnswer(
      (_) async => const Result.success(
        DiscreteJogResult(
          commandSent: 'G91 X-1.0 F1000',
          actualDistance: -1.0,
          requestedDistance: -1.0,
          wasFiltered: false,
          axis: Axis.x,
        ),
      ),
    );
    journal = EventJournal();
    addTearDown(journal.close);

    final distributor = _MockMachineMessageDistributor();
    settings = StreamController.broadcast(sync: true);
    when(
      () => distributor.configurationUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.configurationSettingUpdates,
    ).thenAnswer((_) => settings.stream);
    configuration = MachineConfigurationCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );

    // The capability is granted and the machine is homed: this test is
    // about the handler's own refusal, which holds whatever the lifecycle
    // says.
    final lifecycle = _MockSystemLifecycleCubit();
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    when(() => lifecycle.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canJog},
        ),
        isHomed: true,
      ),
    );
    final coordinates = _MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());
    final execution = _MockProgramExecutionBloc();
    when(() => execution.state).thenReturn(const ProgramExecutionInitial());
    when(() => execution.stream).thenAnswer((_) => const Stream.empty());
    when(
      () => execution.startRefusalChanges,
    ).thenAnswer((_) => const Stream.empty());
    when(() => execution.runExcludesJog).thenReturn(false);

    bloc = JoggingBloc(
      discreteJogUseCase: discreteJog,
      continuousJogUseCase: _MockContinuousJogUseCase(),
      holdJogUseCase: _MockHoldJogUseCase(),
      systemLifecycleCubit: lifecycle,
      configurationCubit: configuration,
      machineCoordinatesCubit: coordinates,
      eventJournal: journal,
      programExecutionBloc: execution,
      jogActivity: noJogActivity(),
    );
  });

  tearDown(() async {
    await bloc.close();
    await configuration.close();
    await settings.close();
  });

  void report(int setting, String value) => settings.add(
    ConfigurationSettingUpdate(settingNumber: setting, value: value),
  );

  Future<void> requestJog() async {
    bloc.add(JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(-1)));
    await Future<void>.delayed(Duration.zero);
  }

  test('refuses a jog when the rate is known and the travel limits are '
      'not', () async {
    report(_xMaxRate, '1000');

    await requestJog();

    verifyNever(() => discreteJog.execute(any()));
    expect(
      reportedMatching(
        isA<UserTask>().having(
          (task) => task.id,
          'id',
          UserTaskIds.joggingDiscreteOperationFailed,
        ),
      ),
      1,
    );
  });

  test('refuses a jog while only some of the travel limits have arrived, '
      'as when a settings dump stops part-way', () async {
    report(_xMaxRate, '1000');
    report(_xMaxTravel, '300');
    report(_yMaxTravel, '300');

    await requestJog();

    verifyNever(() => discreteJog.execute(any()));
  });

  test('dispatches the jog once every travel limit has arrived', () async {
    report(_xMaxRate, '1000');
    report(_xMaxTravel, '300');
    report(_yMaxTravel, '300');
    report(_zMaxTravel, '80');

    await requestJog();

    verify(() => discreteJog.execute(any())).called(1);
  });
}
