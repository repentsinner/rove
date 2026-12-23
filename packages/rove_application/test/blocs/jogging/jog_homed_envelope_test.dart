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

/// The X axis settings the jog reads: rate, then travel.
const _xMaxRate = 110;
const _yMaxRate = 111;
const _zMaxRate = 112;
const _xMaxTravel = 130;
const _yMaxTravel = 131;
const _zMaxTravel = 132;

/// @spec §spec:jogging — the work envelope places machine positions only
/// once the controller reports the machine homed. A hold-jog runs to the
/// envelope edge, so it is refused until then. A discrete jog is bounded
/// by its own distance, so it runs unclamped until then.
///
/// The jogging bloc and the configuration cubit are the real components.
void main() {
  late _MockDiscreteJogUseCase discreteJog;
  late _MockHoldJogUseCase holdJog;
  late EventJournal journal;

  /// The tasks the bloc published for the operator to review, oldest first.

  List<UserTask> reported() => [
    for (final entry in journal.state.entries) ?entry.event.attention,
  ];

  /// How many of the published tasks [matcher] matches.

  int reportedMatching(Matcher matcher) =>
      reported().where((task) => matcher.matches(task, {})).length;
  late _MockSystemLifecycleCubit lifecycle;
  late _MockMachineCoordinatesCubit coordinates;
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
    registerFallbackValue(Axis.x);
    registerFallbackValue(FeedRate.mmPerMin(100.0));
  });

  setUp(() {
    discreteJog = _MockDiscreteJogUseCase();
    when(() => discreteJog.execute(any())).thenAnswer(
      (_) async => const Result.success(
        DiscreteJogResult(
          commandSent: r'$J=G21G91X10.0F1000.0',
          actualDistance: 10.0,
          requestedDistance: 10.0,
          wasFiltered: false,
          axis: Axis.x,
        ),
      ),
    );
    holdJog = _MockHoldJogUseCase();
    when(
      () => holdJog.startHold(any(), any(), any()),
    ).thenAnswer((_) async => const Result.success(null));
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
    for (final (setting, value) in const [
      (_xMaxRate, '1000'),
      (_yMaxRate, '1000'),
      (_zMaxRate, '500'),
      (_xMaxTravel, '300'),
      (_yMaxTravel, '300'),
      (_zMaxTravel, '80'),
    ]) {
      settings.add(
        ConfigurationSettingUpdate(settingNumber: setting, value: value),
      );
    }

    lifecycle = _MockSystemLifecycleCubit();
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    // Each test states the homed state; jog is offered throughout.
    when(() => lifecycle.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canJog},
        ),
      ),
    );
    // The machine sits 5 mm inside the top corner of the envelope a
    // homed machine with the default settings has.
    coordinates = _MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(-5, -5, -5),
        machinePosition: Point.xyz(-5, -5, -5),
      ),
    );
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
      holdJogUseCase: holdJog,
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

  void reportHomed(bool? isHomed) => when(() => lifecycle.state).thenReturn(
    SystemLifecycleState(
      SystemLifecycle.operational(
        capabilities: const {MachineCapability.canJog},
      ),
      isHomed: isHomed,
    ),
  );

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Matcher taskWithId(String id) =>
      isA<UserTask>().having((task) => task.id, 'id', id);

  group('a hold-jog', () {
    Future<void> holdNegativeX() async {
      bloc.add(
        const HoldJogStarted(
          axis: Axis.x,
          direction: JogDirection.negative,
          percent: 1.0,
        ),
      );
      await settle();
    }

    for (final isHomed in const [false, null]) {
      test(
        'is refused, with a task, while the homed state is $isHomed',
        () async {
          reportHomed(isHomed);

          await holdNegativeX();

          verifyNever(() => holdJog.startHold(any(), any(), any()));
          expect(
            reportedMatching(
              taskWithId(UserTaskIds.joggingContinuousOperationFailed),
            ),
            1,
          );
        },
      );
    }

    // A machine past the edge it heads for, as after a settings change
    // shrank the travel: the jog has no room, and never runs the other
    // way.
    test(
      'past the edge it heads for, is refused rather than reversed',
      () async {
        reportHomed(true);
        when(() => coordinates.state).thenReturn(
          MachineCoordinatesUpdated(
            workPosition: Point.xyz(-305, -5, -5),
            machinePosition: Point.xyz(-305, -5, -5),
          ),
        );

        await holdNegativeX();

        verifyNever(() => holdJog.startHold(any(), any(), any()));
        // The refusal answers the gesture: a toast and History, no task
        // (§spec:event-journal, which events reach the panel).
        expect(reported(), isEmpty);
        expect(
          journal.state.entries
              .map((entry) => entry.event)
              .where(
                (event) =>
                    event.source == UserTaskSource.jogging &&
                    event.deliver &&
                    event.severity == UserTaskType.warning,
              ),
          hasLength(1),
        );
      },
    );

    test('runs to the envelope edge once the machine is homed', () async {
      reportHomed(true);

      await holdNegativeX();

      verify(() => holdJog.startHold(Axis.x, -295.0, any())).called(1);
    });
  });

  // Homing off means positions count from power-up, not that the
  // operator has yet to home (§spec:jogging).
  group('a refused hold-jog says why', () {
    Future<String> refusalWith({String? homingFlags, bool? isHomed}) async {
      if (homingFlags != null) {
        settings.add(
          ConfigurationSettingUpdate(settingNumber: 22, value: homingFlags),
        );
      }
      reportHomed(isHomed);
      bloc.add(
        const HoldJogStarted(
          axis: Axis.x,
          direction: JogDirection.negative,
          percent: 1.0,
        ),
      );
      await settle();
      final task = reported().last;
      return task.description;
    }

    test('homing is off', () async {
      expect(await refusalWith(homingFlags: '0'), contains('Homing is off'));
    });

    test('homing is on and the machine is not homed', () async {
      expect(
        await refusalWith(homingFlags: '1', isHomed: false),
        contains('Home the machine'),
      );
    });

    test('the homing settings are not yet known', () async {
      expect(await refusalWith(), contains('homing settings'));
    });
  });

  group('a discrete jog', () {
    // +10 mm leaves the envelope a homed machine has.
    Future<void> stepPositiveX() async {
      bloc.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(10)),
      );
      await settle();
    }

    test(
      'is not clamped to the envelope while the machine is not homed',
      () async {
        reportHomed(false);

        await stepPositiveX();

        final request =
            verify(() => discreteJog.execute(captureAny())).captured.single
                as DiscreteJogRequest;
        expect(request.distance, 10.0);
      },
    );

    // A step jog moves exactly as far as asked or not at all
    // (§spec:jogging).
    test(
      'is refused once the machine is homed and the envelope cannot hold it',
      () async {
        reportHomed(true);

        await stepPositiveX();

        verifyNever(() => discreteJog.execute(any()));
        expect(reported(), isEmpty);
        expect(
          journal.state.entries.single.event.summary,
          startsWith('X+ jog of 10 mm not sent'),
        );
      },
    );
  });

  // A controller that reports its soft limits, as LinuxCNC does, bounds
  // the jog at both ends of its range, not at -travel and 0
  // (§spec:work-envelope-protection).
  group('on reported soft limits of X 0..300', () {
    setUp(() {
      configuration.updateConfiguration(
        MachineConfiguration(
          settings: const {
            _xMaxTravel: ConfigurationEntry(index: _xMaxTravel, value: '300'),
            _yMaxTravel: ConfigurationEntry(index: _yMaxTravel, value: '300'),
            _zMaxTravel: ConfigurationEntry(index: _zMaxTravel, value: '80'),
          },
          softLimits: {
            Axis.x: (0.0, 300.0),
            Axis.y: (-150.0, 150.0),
            Axis.z: (-80.0, 0.0),
          },
          isComplete: true,
        ),
        definition: MachineDefinition(
          axisMaxRates: {Axis.x: 1000, Axis.y: 1000, Axis.z: 500},
        ),
      );
      reportHomed(true);
    });

    void machineAtX(double x) => when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(x, 0, -5),
        machinePosition: Point.xyz(x, 0, -5),
      ),
    );

    Future<double> stepX(double distance) async {
      bloc.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(distance)),
      );
      await settle();
      final request =
          verify(() => discreteJog.execute(captureAny())).captured.single
              as DiscreteJogRequest;
      return request.distance;
    }

    Future<void> refusedStepX(double distance) async {
      bloc.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(distance)),
      );
      await settle();
      verifyNever(() => discreteJog.execute(any()));
      expect(reported(), isEmpty);
    }

    Future<void> holdX(JogDirection direction) async {
      bloc.add(HoldJogStarted(axis: Axis.x, direction: direction, percent: 1));
      await settle();
    }

    // The validator keeps a 1 mm margin inside each edge.
    test('a step that fits below 299 runs whole', () async {
      machineAtX(295);

      expect(await stepX(4), closeTo(4.0, 1e-9));
    });

    test('a step past 299 is refused, naming where it would end', () async {
      machineAtX(295);

      await refusedStepX(10);

      expect(
        journal.state.entries.single.event.summary,
        'X+ jog of 10 mm not sent: it would end at X 305.000, past the '
        'limit at X 299.000.',
      );
    });

    test('a step past 1 is refused, naming where it would end', () async {
      machineAtX(5);

      await refusedStepX(-10);

      expect(
        journal.state.entries.single.event.summary,
        'X- jog of 10 mm not sent: it would end at X -5.000, past the '
        'limit at X 1.000.',
      );
    });

    test('a hold toward the top runs to 300', () async {
      machineAtX(5);

      await holdX(JogDirection.positive);

      verify(() => holdJog.startHold(Axis.x, 295.0, any())).called(1);
    });

    test('a hold toward the bottom runs to 0', () async {
      machineAtX(295);

      await holdX(JogDirection.negative);

      verify(() => holdJog.startHold(Axis.x, -295.0, any())).called(1);
    });

    // LinuxCNC reports ±1e99 for an axis its INI leaves unbounded. That
    // axis has no range, so the envelope is unknown and a homed jog is
    // refused rather than clamped to nothing.
    group('with Y left unconfigured', () {
      setUp(() {
        final current = configuration.currentConfiguration!;
        configuration.updateConfiguration(
          current.copyWith(
            softLimits: {...current.softLimits, Axis.y: (-1e99, 1e99)},
          ),
          definition: MachineDefinition(
            axisMaxRates: {Axis.x: 1000, Axis.y: 1000, Axis.z: 500},
          ),
        );
        machineAtX(5);
      });

      test('a step is refused', () async {
        bloc.add(
          JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(10)),
        );
        await settle();

        verifyNever(() => discreteJog.execute(any()));
      });

      test('a hold is refused', () async {
        await holdX(JogDirection.positive);

        verifyNever(() => holdJog.startHold(any(), any(), any()));
      });
    });
  });

  // The words the operator reads, whole. The decision names a reason and
  // the bloc owns the words, so each is pinned where it is published.
  group('the operator text of a refused jog', () {
    // The task wraps the reason in its own sentence.
    String discreteFailed(String reason) =>
        'Discrete jogging operation failed: $reason. Check machine '
        'connectivity and try again.';
    String continuousFailed(String reason) =>
        'Continuous jogging operation failed: $reason. Check machine '
        'connectivity and try again.';

    final rates = {Axis.x: 1000.0, Axis.y: 1000.0, Axis.z: 500.0};

    /// Soft limits with Y left unconfigured, so no envelope is known.
    void reportNoEnvelope() => configuration.updateConfiguration(
      MachineConfiguration(
        softLimits: {
          Axis.x: (0.0, 300.0),
          Axis.y: (-1e99, 1e99),
          Axis.z: (-80.0, 0.0),
        },
        isComplete: true,
      ),
      definition: MachineDefinition(axisMaxRates: rates),
    );

    Future<String> stepRefusal() async {
      bloc.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(10)),
      );
      await settle();
      verifyNever(() => discreteJog.execute(any()));
      return reported().single.description;
    }

    Future<String> holdRefusal() async {
      bloc.add(
        const HoldJogStarted(
          axis: Axis.x,
          direction: JogDirection.negative,
          percent: 1.0,
        ),
      );
      await settle();
      verifyNever(() => holdJog.startHold(any(), any(), any()));
      return reported().single.description;
    }

    test('a step while the axis rate is unknown', () async {
      configuration.updateConfiguration(
        configuration.currentConfiguration!,
        definition: MachineDefinition(),
      );
      reportHomed(true);

      expect(
        await stepRefusal(),
        discreteFailed(
          'Machine definition not yet reported; '
          'the per-axis max rate is required to dispatch a jog.',
        ),
      );
    });

    test('a step on a homed machine with no envelope', () async {
      reportNoEnvelope();
      reportHomed(true);

      expect(
        await stepRefusal(),
        discreteFailed(
          'The controller has not reported its travel limits, so the jog '
          'cannot be kept inside them.',
        ),
      );
    });

    test('a hold on a homed machine with no envelope', () async {
      reportNoEnvelope();
      reportHomed(true);

      expect(
        await holdRefusal(),
        continuousFailed(
          'The controller has not reported its travel limits or the '
          'machine position, so continuous jog has no edge to stop at.',
        ),
      );
    });

    test('a hold before the homing settings are known', () async {
      reportHomed(null);

      expect(
        await holdRefusal(),
        continuousFailed(
          'Continuous jog waits for the controller to report its homing '
          'settings.',
        ),
      );
    });

    test('a hold with homing off', () async {
      settings.add(
        const ConfigurationSettingUpdate(settingNumber: 22, value: '0'),
      );
      reportHomed(null);

      expect(
        await holdRefusal(),
        continuousFailed(
          'Homing is off on this controller, so positions count from power-up '
          'and continuous jog has no travel edge to stop at. Use Step mode.',
        ),
      );
    });

    test('a hold with homing on and the machine not homed', () async {
      settings.add(
        const ConfigurationSettingUpdate(settingNumber: 22, value: '1'),
      );
      reportHomed(false);

      expect(
        await holdRefusal(),
        continuousFailed(
          'Continuous jog requires a homed machine. Home the machine first.',
        ),
      );
    });

    test('a hold with the axis rate unknown says nothing', () async {
      configuration.updateConfiguration(
        configuration.currentConfiguration!,
        definition: MachineDefinition(axisMaxRates: {Axis.y: 1000}),
      );
      reportHomed(true);
      bloc.add(
        const HoldJogStarted(
          axis: Axis.x,
          direction: JogDirection.negative,
          percent: 1.0,
        ),
      );
      await settle();

      verifyNever(() => holdJog.startHold(any(), any(), any()));
      expect(journal.state.entries, isEmpty);
    });

    test('a hold at the envelope edge', () async {
      reportHomed(true);
      when(() => coordinates.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(-300, -5, -5),
          machinePosition: Point.xyz(-300, -5, -5),
        ),
      );
      bloc.add(
        const HoldJogStarted(
          axis: Axis.x,
          direction: JogDirection.negative,
          percent: 1.0,
        ),
      );
      await settle();

      expect(reported(), isEmpty);
      expect(
        journal.state.entries.single.event.summary,
        'Jog not sent: the machine is at the work envelope limit in '
        'that direction',
      );
    });
  });
}
