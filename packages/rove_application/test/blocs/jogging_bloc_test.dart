import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

class MockDiscreteJogUseCase extends Mock implements DiscreteJogUseCase {}

class MockHoldJogUseCase extends Mock implements HoldJogUseCase {}

class MockContinuousJogUseCase extends Mock implements ContinuousJogUseCase {}

class MockMachineConfigurationCubit extends Mock
    implements MachineConfigurationCubit {}

class MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

class MockMachineCoordinatesCubit extends Mock
    implements MachineCoordinatesCubit {}

class MockProgramExecutionBloc extends Mock implements ProgramExecutionBloc {}

void main() {
  group('JoggingBloc', () {
    late JoggingBloc joggingBloc;
    late MockDiscreteJogUseCase mockDiscreteJogUseCase;
    late MockContinuousJogUseCase mockContinuousJogUseCase;
    late MockHoldJogUseCase mockHoldJogUseCase;
    late MockMachineConfigurationCubit mockConfigurationCubit;
    late MockSystemLifecycleCubit mockLifecycleCubit;
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;
    late EventJournal journal;

    /// The tasks the bloc published for the operator to review, oldest first.

    List<UserTask> reported() => [
      for (final entry in journal.state.entries) ?entry.event.attention,
    ];

    late MockProgramExecutionBloc mockProgramExecutionBloc;
    late FakeLinkMotionRecord linkRecord;

    /// Holds a discrete jog's send open until the test completes it, as a
    /// link does for as long as the write takes.
    late Completer<void> sendCompletes;

    void holdDiscreteSendOpen(Result<DiscreteJogResult, JogError> result) {
      sendCompletes = Completer<void>();
      when(() => mockDiscreteJogUseCase.execute(any())).thenAnswer((_) async {
        await sendCompletes.future;
        return result;
      });
    }

    /// Requests a discrete jog, lets the bloc see the send in flight, and
    /// then lets the send finish.
    Future<void> jogThroughASend(JoggingBloc bloc) async {
      bloc.add(
        JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
      );
      await pumpEventQueue();
      sendCompletes.complete();
      await pumpEventQueue();
    }

    JoggingBloc buildJogging() => JoggingBloc(
      discreteJogUseCase: mockDiscreteJogUseCase,
      continuousJogUseCase: mockContinuousJogUseCase,
      holdJogUseCase: mockHoldJogUseCase,
      systemLifecycleCubit: mockLifecycleCubit,
      configurationCubit: mockConfigurationCubit,
      machineCoordinatesCubit: mockMachineCoordinatesCubit,
      eventJournal: journal,
      programExecutionBloc: mockProgramExecutionBloc,
      jogActivity: JogActivity(linkRecord),
    );

    setUpAll(() {
      registerFallbackValue(
        DiscreteJogRequest(
          axis: Axis.x,
          distance: 1.0,
          feedRate: FeedRate.mmPerMin(100.0),
        ),
      );
      registerFallbackValue(
        ContinuousJogRequest(
          xInput: 0.0,
          yInput: 0.0,
          feedRate: FeedRate.mmPerMin(100.0),
          baseDistance: 1.0,
        ),
      );
      registerFallbackValue(
        UserTask(
          id: '',
          type: .error,
          source: .machineState,
          title: '',
          description: '',
          defaultAction: dismissAction,
        ),
      );
      registerFallbackValue(UserTaskSource.machineState);
      registerFallbackValue(vm.Vector3.zero());
      registerFallbackValue(vm.Vector2.zero());
      registerFallbackValue(Axis.x);
      registerFallbackValue(FeedRate.mmPerMin(1));
      registerFallbackValue(
        WorkEnvelope(
          bounds: BoundingBox.fromCoordinates(
            minX: -300,
            maxX: 0,
            minY: -300,
            maxY: 0,
            minZ: -80,
            maxZ: 0,
          ),
        ),
      );
    });

    setUp(() {
      mockDiscreteJogUseCase = MockDiscreteJogUseCase();
      mockContinuousJogUseCase = MockContinuousJogUseCase();
      mockHoldJogUseCase = MockHoldJogUseCase();
      mockConfigurationCubit = MockMachineConfigurationCubit();
      mockLifecycleCubit = MockSystemLifecycleCubit();
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();
      journal = EventJournal();
      addTearDown(journal.close);
      mockProgramExecutionBloc = MockProgramExecutionBloc();
      linkRecord = FakeLinkMotionRecord();
      when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);

      // Set up default cubit states. Provide a neutral definition with
      // axis max rates so discrete-jog tests can dispatch; the §spec:jogging/§spec:machine-definition-status-split
      // BLoC handler refuses when the per-axis rate is absent.
      final defaultConfig = MachineConfiguration(
        settings: const {
          110: ConfigurationEntry(index: 110, value: '1000'),
          111: ConfigurationEntry(index: 111, value: '1000'),
          112: ConfigurationEntry(index: 112, value: '1000'),
          // The travel limits a discrete jog is clamped to. Without them
          // the handler refuses the jog.
          130: ConfigurationEntry(index: 130, value: '300'),
          131: ConfigurationEntry(index: 131, value: '300'),
          132: ConfigurationEntry(index: 132, value: '80'),
        },
        isComplete: true,
      );
      when(() => mockConfigurationCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: defaultConfig,
          definition: _definitionWith(),
        ),
      );
      when(() => mockLifecycleCubit.state).thenReturn(
        SystemLifecycleState(
          SystemLifecycle.operational(
            capabilities: const {
              MachineCapability.canJog,
              MachineCapability.canRunProgram,
              MachineCapability.canMdi,
              MachineCapability.canHome,
              MachineCapability.canOverrideFeed,
              MachineCapability.canOverrideRapid,
              MachineCapability.canOverrideSpindle,
            },
          ),
        ),
      );
      when(
        () => mockLifecycleCubit.stream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockMachineCoordinatesCubit.state,
      ).thenReturn(const MachineCoordinatesInitial());
      when(
        () => mockProgramExecutionBloc.state,
      ).thenReturn(const ProgramExecutionInitial());
      when(
        () => mockProgramExecutionBloc.stream,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockProgramExecutionBloc.startRefusalChanges,
      ).thenAnswer((_) => const Stream.empty());

      // Set up use case default responses
      when(() => mockDiscreteJogUseCase.execute(any())).thenAnswer(
        (_) async => const Result.success(
          DiscreteJogResult(
            commandSent: 'G91 X1.0 F1000',
            actualDistance: 1.0,
            requestedDistance: 1.0,
            wasFiltered: false,
            axis: Axis.x,
          ),
        ),
      );
      when(() => mockContinuousJogUseCase.startContinuousJog(any())).thenAnswer(
        (_) async => Result.success(
          ContinuousJogStartResult(
            commandSent: 'G91 X1.0 F1000',
            filteredInput: vm.Vector2(1.0, 0.0),
            filteredInput3D: vm.Vector3(1.0, 0.0, 0.0),
            originalInput: vm.Vector2(1.0, 0.0),
            wasFiltered: false,
            scaledFeedRate: 1000.0,
            calculatedIntervalMs: 8,
            bufferUtilization: 0.5,
            shouldSendCommand: true,
          ),
        ),
      );
      when(() => mockContinuousJogUseCase.stopContinuousJog()).thenAnswer(
        (_) async =>
            const Result.success(ContinuousJogStopResult(commandSent: '0x85')),
      );
      when(
        () => mockHoldJogUseCase.stopHold(),
      ).thenAnswer((_) async => const Result.success(null));
      when(
        () => mockHoldJogUseCase.startHold(any(), any(), any()),
      ).thenAnswer((_) async => const Result.success(null));

      joggingBloc = buildJogging();
    });

    tearDown(() {
      joggingBloc.close();
    });

    /// @spec §spec:derived-state — the first state is derived from the
    /// facts, as every later one is
    group('First state', () {
      test('is ready with the default settings on an operational '
          'lifecycle', () {
        expect(
          joggingBloc.state,
          JoggingReady(settings: JogSettings.defaultSettings),
        );
      });

      test('is disabled on a closed link', () {
        when(
          () => mockLifecycleCubit.state,
        ).thenReturn(SystemLifecycleState(SystemLifecycle.disconnected()));
        final bloc = buildJogging();
        addTearDown(bloc.close);

        expect(bloc.state, isA<JoggingDisabled>());
      });

      test('is active while the record shows a jog in motion', () {
        linkRecord.jogInMotion = true;
        final bloc = buildJogging();
        addTearDown(bloc.close);

        expect(bloc.state, isA<JoggingActive>());
      });
    });

    /// @spec §spec:jogging — Jogging settings (mode, distance, feed rate)
    group('Settings Management', () {
      blocTest<JoggingBloc, JoggingState>(
        'should update settings and preserve mode',
        build: () => joggingBloc,
        seed: () => JoggingReady(
          settings: JogSettings(
            mode: .continuous,
            selectedDistance: Distance.mm(1.0),
            selectedZDistance: Distance.mm(1.0),
            selectedRatePercent: 1.0,
          ),
        ),
        act: (bloc) => bloc.add(
          JoggingSettingsUpdated(
            mode: .discrete,
            selectedDistance: Distance.mm(0.1),
            selectedRatePercent: 0.5,
          ),
        ),
        expect: () => [
          isA<JoggingReady>()
              .having((state) => state.settings.mode, 'mode', JogMode.discrete)
              .having(
                (state) => state.settings.selectedDistance,
                'selectedDistance',
                Distance.mm(0.1),
              )
              .having(
                (state) => state.settings.selectedRatePercent,
                'selectedRatePercent',
                0.5,
              ),
        ],
      );
    });

    group('REGRESSION TEST: State Persistence After Stopping', () {
      blocTest<JoggingBloc, JoggingState>(
        'SHOULD preserve jog mode settings when stopping jogging',
        build: () => joggingBloc,
        seed: () => JoggingReady(
          settings: JogSettings(
            mode: .discrete,
            selectedDistance: Distance.mm(1.0),
            selectedZDistance: Distance.mm(1.0),
            selectedRatePercent: 1.0,
          ),
        ),
        act: (bloc) {
          bloc.add(
            JoggingSettingsUpdated(
              mode: .continuous,
              selectedDistance: Distance.mm(1.0),
            ),
          );
          bloc.add(const JoggingStopRequested());
        },
        expect: () => [
          // The settings update. The stop changes no fact the state is
          // derived from.
          isA<JoggingReady>().having(
            (state) => state.settings.mode,
            'mode',
            JogMode.continuous,
          ),
        ],
        verify: (bloc) {
          verify(() => mockHoldJogUseCase.stopHold()).called(1);
          // After stop, mode is preserved as continuous
          final currentState = bloc.state as JoggingReady;
          expect(currentState.settings.mode, JogMode.continuous);
        },
      );
    });

    /// @spec §spec:jogging — Discrete and continuous jog use case dispatch
    group('Use Case Integration', () {
      blocTest<JoggingBloc, JoggingState>(
        'should call discrete jog use case for discrete movements',
        build: () => joggingBloc,
        seed: () => JoggingReady(
          settings: JogSettings(
            mode: .discrete,
            selectedDistance: Distance.mm(1.0),
            selectedZDistance: Distance.mm(1.0),
            selectedRatePercent: 1.0,
          ),
        ),
        act: (bloc) {
          bloc.add(
            JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
          );
        },
        verify: (_) {
          verify(() => mockDiscreteJogUseCase.execute(any())).called(1);
        },
      );

      blocTest<JoggingBloc, JoggingState>(
        'should handle discrete jog errors gracefully',
        build: () => joggingBloc,
        setUp: () {
          holdDiscreteSendOpen(
            const Result.failure(
              JogError(type: .communicationFailed, message: 'Test error'),
            ),
          );
        },
        seed: () => JoggingReady(
          settings: JogSettings(
            mode: .discrete,
            selectedDistance: Distance.mm(1.0),
            selectedZDistance: Distance.mm(1.0),
            selectedRatePercent: 1.0,
          ),
        ),
        act: jogThroughASend,
        expect: () => [
          // Active while the send holds its claim
          isA<JoggingActive>(),
          // Returns to ready state after error
          isA<JoggingReady>().having(
            (s) => s.settings.mode,
            'mode',
            JogMode.discrete,
          ),
        ],
        verify: (_) {
          verify(() => mockDiscreteJogUseCase.execute(any())).called(1);
        },
      );
    });

    /// @spec §spec:jogging — a step jog is checked against the work envelope
    group('Step jog and the work envelope', () {
      JoggingBloc buildEnvelopeBloc({
        required MachineCoordinatesState coordState,
        required MachineConfigurationState configState,
      }) {
        when(() => mockMachineCoordinatesCubit.state).thenReturn(coordState);
        when(() => mockConfigurationCubit.state).thenReturn(configState);

        return JoggingBloc(
          discreteJogUseCase: mockDiscreteJogUseCase,
          continuousJogUseCase: mockContinuousJogUseCase,
          holdJogUseCase: mockHoldJogUseCase,
          systemLifecycleCubit: mockLifecycleCubit,
          configurationCubit: mockConfigurationCubit,
          machineCoordinatesCubit: mockMachineCoordinatesCubit,
          eventJournal: journal,
          programExecutionBloc: mockProgramExecutionBloc,
          jogActivity: JogActivity(linkRecord),
        );
      }

      group('Discrete jog on a homed machine', () {
        blocTest<JoggingBloc, JoggingState>(
          'sends a discrete jog the envelope holds whole',
          setUp: () {
            when(() => mockLifecycleCubit.state).thenReturn(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  capabilities: const {
                    MachineCapability.canJog,
                    MachineCapability.canRunProgram,
                    MachineCapability.canMdi,
                    MachineCapability.canHome,
                    MachineCapability.canOverrideFeed,
                    MachineCapability.canOverrideRapid,
                    MachineCapability.canOverrideSpindle,
                  },
                ),
                isHomed: true,
              ),
            );
          },
          build: () => buildEnvelopeBloc(
            coordState: MachineCoordinatesUpdated(
              workPosition: Point.xyz(-150, -150, -40),
              machinePosition: Point.xyz(-150, -150, -40),
            ),
            configState: _configState(300, 300, 80),
          ),
          seed: () => JoggingReady(settings: JogSettings.defaultSettings),
          act: (bloc) => bloc.add(
            JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
          ),
          verify: (_) {
            verify(() => mockDiscreteJogUseCase.execute(any())).called(1);
          },
        );

        blocTest<JoggingBloc, JoggingState>(
          'skips a discrete jog and says why when the envelope leaves no '
          'room',
          setUp: () {
            when(() => mockLifecycleCubit.state).thenReturn(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  capabilities: const {
                    MachineCapability.canJog,
                    MachineCapability.canRunProgram,
                    MachineCapability.canMdi,
                    MachineCapability.canHome,
                    MachineCapability.canOverrideFeed,
                    MachineCapability.canOverrideRapid,
                    MachineCapability.canOverrideSpindle,
                  },
                ),
                isHomed: true,
              ),
            );
          },
          build: () => buildEnvelopeBloc(
            coordState: MachineCoordinatesUpdated(
              workPosition: Point.xyz(0, 0, 0),
              machinePosition: Point.xyz(0, 0, 0),
            ),
            configState: _configState(300, 300, 80),
          ),
          seed: () => JoggingReady(settings: JogSettings.defaultSettings),
          act: (bloc) => bloc.add(
            JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
          ),
          // Bloc deduplicates the identical JoggingReady emission
          expect: () => <JoggingState>[],
          verify: (_) {
            verifyNever(() => mockDiscreteJogUseCase.execute(any()));
            // The refusal answers the gesture: a toast and History, no
            // task (§spec:event-journal, which events reach the panel).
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

        blocTest<JoggingBloc, JoggingState>(
          'refuses a step jog the envelope cannot hold whole, naming it in '
          'work coordinates',
          setUp: () {
            when(() => mockLifecycleCubit.state).thenReturn(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  capabilities: const {
                    MachineCapability.canJog,
                    MachineCapability.canRunProgram,
                    MachineCapability.canMdi,
                    MachineCapability.canHome,
                    MachineCapability.canOverrideFeed,
                    MachineCapability.canOverrideRapid,
                    MachineCapability.canOverrideSpindle,
                  },
                ),
                isHomed: true,
              ),
            );
          },
          build: () => buildEnvelopeBloc(
            coordState: MachineCoordinatesUpdated(
              // 2 mm of room: the clamp stops 1 mm inside the end at 0.
              workPosition: Point.xyz(48, 0, 0),
              machinePosition: Point.xyz(-3, 0, 0),
            ),
            configState: _configState(300, 300, 80),
          ),
          seed: () => JoggingReady(settings: JogSettings.defaultSettings),
          act: (bloc) => bloc.add(
            JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(10.0)),
          ),
          // A step jog moves exactly as far as asked or not at all
          // (§spec:jogging). The DRO shows work coordinates, 51 mm from
          // machine ones here, so the refusal does too.
          verify: (_) {
            verifyNever(() => mockDiscreteJogUseCase.execute(any()));
            expect(reported(), isEmpty);
            expect(journal.state.entries.map((entry) => entry.event.summary), [
              'X+ jog of 10 mm not sent: it would end at X 58.000, past the '
                  'limit at X 50.000.',
            ]);
          },
        );
      });

      /// @spec §spec:jogging — Discrete jog resolves its dispatch rate from
      /// the per-axis `$11x` setting. When the machine configuration
      /// hasn't reported that setting yet, the BLoC refuses the jog
      /// and surfaces a UserTask rather than dispatching at an
      /// unknown rate.
      group('Refuses discrete jog when configuration unavailable', () {
        blocTest<JoggingBloc, JoggingState>(
          'discrete jog is refused when the machine definition is absent',
          setUp: () {
            when(() => mockLifecycleCubit.state).thenReturn(
              SystemLifecycleState(
                SystemLifecycle.operational(
                  capabilities: const {
                    MachineCapability.canJog,
                    MachineCapability.canRunProgram,
                    MachineCapability.canMdi,
                    MachineCapability.canHome,
                    MachineCapability.canOverrideFeed,
                    MachineCapability.canOverrideRapid,
                    MachineCapability.canOverrideSpindle,
                  },
                ),
                isHomed: true,
              ),
            );
          },
          build: () => buildEnvelopeBloc(
            coordState: MachineCoordinatesUpdated(
              workPosition: Point.xyz(0, 0, 0),
              machinePosition: Point.xyz(0, 0, 0),
            ),
            configState: const MachineConfigurationInitial(),
          ),
          seed: () => JoggingReady(settings: JogSettings.defaultSettings),
          act: (bloc) => bloc.add(
            JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
          ),
          verify: (_) {
            // Use case must not be called — the BLoC refuses before
            // dispatch because the per-axis rate is unknown.
            verifyNever(() => mockDiscreteJogUseCase.execute(any()));
            // Operator is informed via the UserTask channel.
            expect(reported(), hasLength(1));
          },
        );
      });
    });

    /// @spec §spec:program-execution — no jog during a tool change
    group('Jog during tool change', () {
      blocTest<JoggingBloc, JoggingState>(
        'blocks discrete jog during a tool change',
        setUp: () {
          // Tool state carries no canJog capability.
          when(
            () => mockLifecycleCubit.state,
          ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
          // The run waits on the tool change.
          when(() => mockProgramExecutionBloc.state).thenReturn(
            ProgramExecutionToolChange(
              programFile: GCodeFile(filename: 'test.nc', content: 'G0 X0\n'),
              totalCommands: 1,
              commandsSent: 1,
              commandsAcknowledged: 1,
              startTime: DateTime(2026),
            ),
          );
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(
          JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
        ),
        expect: () => <JoggingState>[
          // No state change — jog rejected, bloc stays in Ready
        ],
        verify: (_) {
          verifyNever(() => mockDiscreteJogUseCase.execute(any()));
        },
      );
    });

    /// @spec §spec:jogging — a jog stays active until the machine shows rest
    /// @spec §spec:derived-state — whether a jog is active is read from the
    /// jog activity, which the claim and the link's record own
    group('Jog activity', () {
      final settings = JogSettings.defaultSettings;

      blocTest<JoggingBloc, JoggingState>(
        'a selector change while a jog moves shows in the state, and the '
        'jog stays active',
        setUp: () => linkRecord.jogInMotion = true,
        build: () => joggingBloc,
        seed: () => JoggingActive(settings: settings),
        act: (bloc) =>
            bloc.add(const JoggingSettingsUpdated(selectedRatePercent: 0.25)),
        expect: () => [
          JoggingActive(settings: settings.copyWith(selectedRatePercent: 0.25)),
        ],
      );

      blocTest<JoggingBloc, JoggingState>(
        'a jog the record shows in motion is active whoever sent it, until '
        'the record shows rest',
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: settings),
        act: (bloc) async {
          linkRecord.jogInMotion = true;
          await pumpEventQueue();
          linkRecord.jogInMotion = false;
        },
        expect: () => [
          JoggingActive(settings: settings),
          JoggingReady(settings: settings),
        ],
      );

      blocTest<JoggingBloc, JoggingState>(
        'a jog on a link whose record sees no jog line is active only '
        'while it is sent, with no release',
        setUp: () {
          holdDiscreteSendOpen(
            const Result.success(
              DiscreteJogResult(
                commandSent: 'G91 X1.0 F1000',
                actualDistance: 1.0,
                requestedDistance: 1.0,
                wasFiltered: false,
                axis: Axis.x,
              ),
            ),
          );
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: settings),
        act: jogThroughASend,
        expect: () => [
          JoggingActive(settings: settings),
          JoggingReady(settings: settings),
        ],
      );

      blocTest<JoggingBloc, JoggingState>(
        'a jog stays active after its send while the record shows it in '
        'motion',
        setUp: () {
          when(() => mockDiscreteJogUseCase.execute(any())).thenAnswer((
            _,
          ) async {
            linkRecord.jogInMotion = true;
            return const Result.success(
              DiscreteJogResult(
                commandSent: 'G91 X1.0 F1000',
                actualDistance: 1.0,
                requestedDistance: 1.0,
                wasFiltered: false,
                axis: Axis.x,
              ),
            );
          });
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: settings),
        act: (bloc) => bloc.add(
          JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
        ),
        expect: () => [JoggingActive(settings: settings)],
      );

      blocTest<JoggingBloc, JoggingState>(
        'a release cancels a jog the record shows in motion, whatever the '
        'bloc state says',
        setUp: () {
          linkRecord
            ..jogInMotion = true
            ..unansweredRunLines = 2;
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(const JoggingStopRequested()),
        verify: (_) {
          verify(() => mockHoldJogUseCase.stopHold()).called(1);
        },
      );

      blocTest<JoggingBloc, JoggingState>(
        'a hold jog requested while a sender-paced run starts is refused and '
        'reported',
        setUp: () {
          when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(true);
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(
          const HoldJogStarted(
            axis: Axis.x,
            direction: JogDirection.positive,
            percent: 0.5,
          ),
        ),
        expect: () => <JoggingState>[],
        verify: (_) {
          verifyNever(() => mockHoldJogUseCase.startHold(any(), any(), any()));
          expect(reported(), hasLength(1));
        },
      );
    });

    /// @spec §spec:jogging — the stop control always stops a jog in motion
    group('Jog cancel and a feeding run', () {
      ProgramExecutionRunning runHoldingLines() => ProgramExecutionRunning(
        programFile: GCodeFile(filename: 'test.nc', content: 'G0 X0\n'),
        totalCommands: 3,
        commandsSent: 3,
        commandsAcknowledged: 1,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
      );

      blocTest<JoggingBloc, JoggingState>(
        'a release whose jog the record shows at rest sends no cancel while '
        'a sender-paced run has unanswered lines, whatever the bloc state',
        setUp: () {
          when(
            () => mockProgramExecutionBloc.state,
          ).thenReturn(runHoldingLines());
          when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);
          linkRecord.unansweredRunLines = 2;
        },
        build: () => joggingBloc,
        // A hold jog that reached the envelope edge while still held.
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(const JoggingStopRequested()),
        verify: (_) {
          verifyNever(() => mockHoldJogUseCase.stopHold());
        },
      );

      test('jog availability is published again when a run ends with the '
          'machine idle', () async {
        final phases = StreamController<ProgramExecutionState>.broadcast(
          sync: true,
        );
        addTearDown(phases.close);
        when(
          () => mockProgramExecutionBloc.stream,
        ).thenAnswer((_) => phases.stream);
        when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(true);
        final bloc = buildJogging();
        addTearDown(bloc.close);
        final published = <bool>[];
        bloc.jogAvailableChanges.listen(published.add);
        expect(bloc.jogAvailable, isFalse);

        when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);
        phases.add(const ProgramExecutionIdle());

        expect(published, [true]);
        expect(bloc.jogAvailable, isTrue);
      });

      blocTest<JoggingBloc, JoggingState>(
        'a release with no jog in motion sends no cancel while a '
        'sender-paced run has unanswered lines',
        setUp: () {
          when(
            () => mockProgramExecutionBloc.state,
          ).thenReturn(runHoldingLines());
          when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);
          linkRecord.unansweredRunLines = 2;
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(const JoggingStopRequested()),
        verify: (_) {
          verifyNever(() => mockHoldJogUseCase.stopHold());
        },
      );

      // A run that ended in error leaves its lines in the buffer, and the
      // controller still executes them. No run is in progress, so no one
      // paces one, and the record's count alone withholds the cancel.
      blocTest<JoggingBloc, JoggingState>(
        'a release with no jog in motion sends no cancel while the lines of '
        'a run that ended wait in the receive buffer',
        setUp: () {
          when(() => mockProgramExecutionBloc.state).thenReturn(
            ProgramExecutionError(
              programFile: GCodeFile(filename: 'test.nc', content: 'G0 X0\n'),
              alarmCode: 2,
              startTime: DateTime(2026),
            ),
          );
          when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);
          linkRecord.unansweredRunLines = 2;
        },
        build: () => joggingBloc,
        seed: () => JoggingReady(settings: JogSettings.defaultSettings),
        act: (bloc) => bloc.add(const JoggingStopRequested()),
        verify: (_) {
          verifyNever(() => mockHoldJogUseCase.stopHold());
        },
      );
    });

    /// @spec §spec:derived-state — the operator owns the jog settings; the
    /// lifecycle drives only whether jogging is enabled.
    /// @spec §spec:jogging — the availability follows a start past the
    /// gate, which no execution state shows
    test('a start that fails makes a jog available again', () async {
      final verdicts = StreamController<StartRefusal?>.broadcast(sync: true);
      addTearDown(verdicts.close);
      when(
        () => mockProgramExecutionBloc.startRefusalChanges,
      ).thenAnswer((_) => verdicts.stream);
      await joggingBloc.close();
      joggingBloc = buildJogging();
      final published = <bool>[];
      final sub = joggingBloc.jogAvailableChanges.listen(published.add);
      addTearDown(sub.cancel);
      expect(joggingBloc.jogAvailable, isTrue);

      // The start passed the gate and awaits its program.
      when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(true);
      verdicts.add(StartRefusal.notIdle);
      // The start failed, and the execution state never changed.
      when(() => mockProgramExecutionBloc.runExcludesJog).thenReturn(false);
      verdicts.add(null);

      expect(published, [false, true]);
    });

    group('Lifecycle level', () {
      late StreamController<SystemLifecycleState> lifecycle;
      late SystemLifecycleState current;
      final operational = SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canJog},
        ),
      );
      final disconnected = SystemLifecycleState(SystemLifecycle.disconnected());

      setUp(() async {
        await joggingBloc.close();
        lifecycle = StreamController<SystemLifecycleState>.broadcast();
        current = operational;
        when(() => mockLifecycleCubit.state).thenAnswer((_) => current);
        when(
          () => mockLifecycleCubit.stream,
        ).thenAnswer((_) => lifecycle.stream);
        joggingBloc = buildJogging();
      });

      tearDown(() => lifecycle.close());

      Future<void> drive(SystemLifecycleState next) async {
        current = next;
        lifecycle.add(next);
        await pumpEventQueue();
      }

      test('a reconnect keeps the operator selected step, rate, and '
          'mode', () async {
        final chosen = JogSettings.defaultSettings.copyWith(
          selectedDistance: Distance.mm(10.0),
          selectedRatePercent: 0.25,
          mode: JogMode.continuous,
        );
        joggingBloc.add(
          JoggingSettingsUpdated(
            selectedDistance: chosen.selectedDistance,
            selectedRatePercent: chosen.selectedRatePercent,
            mode: chosen.mode,
          ),
        );
        await pumpEventQueue();

        await drive(disconnected);
        expect(joggingBloc.state, isA<JoggingDisabled>());
        await drive(operational);

        expect(joggingBloc.state, JoggingReady(settings: chosen));
      });

      test('a settings change on a closed link leaves jogging '
          'disabled', () async {
        await drive(disconnected);

        joggingBloc.add(const JoggingSettingsUpdated(mode: JogMode.discrete));
        await pumpEventQueue();

        expect(joggingBloc.state, isA<JoggingDisabled>());
      });

      test('a settings change on a closed link shows the new '
          'settings', () async {
        await drive(disconnected);

        joggingBloc.add(const JoggingSettingsUpdated(mode: JogMode.continuous));
        await pumpEventQueue();

        expect(
          joggingBloc.state,
          isA<JoggingDisabled>().having(
            (s) => s.settings.mode,
            'mode',
            JogMode.continuous,
          ),
        );
      });

      test('a jog refused on a closed link leaves jogging disabled', () async {
        await drive(disconnected);

        joggingBloc.add(
          JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1.0)),
        );
        await pumpEventQueue();

        expect(joggingBloc.state, isA<JoggingDisabled>());
      });

      test('the lifecycle sets the state before any initialize '
          'event', () async {
        await drive(disconnected);
        expect(joggingBloc.state, isA<JoggingDisabled>());
      });
    });
  });
}

/// Build a [MachineConfiguration] with axis travel values and
/// max rates set. The rates default to 1000 mm/min per axis so
/// discrete-jog tests that route through
/// [JoggingBloc._onDiscreteRequested] resolve a valid feed rate;
/// tests that care only about travel can ignore them.
MachineConfiguration _configWithTravel(
  double xTravel,
  double yTravel,
  double zTravel, {
  double xMaxRate = 1000,
  double yMaxRate = 1000,
  double zMaxRate = 1000,
}) {
  return MachineConfiguration(
    settings: {
      110: ConfigurationEntry(index: 110, value: xMaxRate.toString()),
      111: ConfigurationEntry(index: 111, value: yMaxRate.toString()),
      112: ConfigurationEntry(index: 112, value: zMaxRate.toString()),
      130: ConfigurationEntry(index: 130, value: xTravel.toString()),
      131: ConfigurationEntry(index: 131, value: yTravel.toString()),
      132: ConfigurationEntry(index: 132, value: zTravel.toString()),
    },
  );
}

/// Build the neutral [MachineDefinition] jog now resolves its dispatch
/// rate from (§spec:machine-definition-status-split). Rates default to 1000 mm/min per axis so
/// discrete- and hold-jog tests resolve a valid feed.
MachineDefinition _definitionWith({
  double xMaxRate = 1000,
  double yMaxRate = 1000,
  double zMaxRate = 1000,
}) {
  return MachineDefinition(
    axisMaxRates: {Axis.x: xMaxRate, Axis.y: yMaxRate, Axis.z: zMaxRate},
  );
}

/// A [MachineConfigurationUpdated] carrying both the grbl-shaped travel
/// configuration (the envelope source) and the neutral definition (the
/// jog rate source).
MachineConfigurationState _configState(
  double xTravel,
  double yTravel,
  double zTravel, {
  double xMaxRate = 1000,
  double yMaxRate = 1000,
  double zMaxRate = 1000,
}) {
  return MachineConfigurationUpdated(
    configuration: _configWithTravel(
      xTravel,
      yTravel,
      zTravel,
      xMaxRate: xMaxRate,
      yMaxRate: yMaxRate,
      zMaxRate: zMaxRate,
    ),
    definition: _definitionWith(
      xMaxRate: xMaxRate,
      yMaxRate: yMaxRate,
      zMaxRate: zMaxRate,
    ),
  );
}
