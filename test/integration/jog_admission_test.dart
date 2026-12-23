import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/use_cases/continuous_jog_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_infrastructure/src/repositories/communication_repository_impl.dart';
import 'package:rove_infrastructure/src/repositories/movement_repository_impl.dart';

import '../utils/scripted_link.dart';
import '../utils/test_mocks.dart';

/// The jog cancel real-time byte.
const _jogCancel = 0x85;

const _fillerLine = 'G4 P0.01';

/// A receive capacity that two of [_fillerLine] fill beside the room the
/// record keeps for its markers, leaving no room for a jog line.
final _rxCapacity =
    2 * GrblProtocolService.wireByteCount(_fillerLine) +
    GrblOriginRouter.maxHeldMarkers * GrblProtocolService.wireByteCount(r'$G');

const _travel = 300.0;
const _maxRate = 1000.0;

class _MockContinuousJogUseCase extends Mock implements ContinuousJogUseCase {}

/// A jog line that finds the controller's receive buffer full is refused,
/// and never moves the machine after the operator let go
/// (§spec:grblhal-message-routing). The jogging bloc, the hold-jog use
/// case, the movement repository, the communication repository, and the
/// message plane are the real components; the wire is the stand-in.
void main() {
  late ScriptedLink link;
  late ScriptedWire wire;
  late CommunicationRepositoryImpl communication;
  late EventJournal journal;
  late JoggingBloc jogging;
  late GrblOriginRouter router;

  Iterable<String> jogLines() =>
      wire.sent.whereType<String>().where((line) => line.startsWith(r'$J='));

  Future<void> settle() => pumpEventQueue();

  setUpAll(() {
    registerFallbackValue(
      WorkEnvelope(
        bounds: BoundingBox.fromCoordinates(
          minX: -_travel,
          maxX: 0,
          minY: -_travel,
          maxY: 0,
          minZ: -_travel,
          maxZ: 0,
        ),
      ),
    );
  });

  setUp(() async {
    link = await ScriptedLink.open();
    wire = link.wire;
    communication = link.communication;
    router = link.router;
    wire.controllerSays('<Idle|MPos:-150,-150,-40|Bf:35,$_rxCapacity>');
    await settle();

    final movement = MovementRepositoryImpl(communication);
    // A hold-jog runs to the envelope edge, which only a homed machine has.
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    when(() => lifecycle.state).thenReturn(
      SystemLifecycleState(
        SystemLifecycle.operational(
          capabilities: const {MachineCapability.canJog},
        ),
        isHomed: true,
      ),
    );
    final configuration = MockMachineConfigurationCubit();
    when(() => configuration.state).thenReturn(
      MachineConfigurationUpdated(
        configuration: MachineConfiguration(
          settings: {
            for (final axis in [0, 1, 2]) ...{
              110 + axis: ConfigurationEntry(
                index: 110 + axis,
                value: '$_maxRate',
              ),
              130 + axis: ConfigurationEntry(
                index: 130 + axis,
                value: '$_travel',
              ),
            },
          },
        ),
        definition: MachineDefinition(
          axisMaxRates: {Axis.x: _maxRate, Axis.y: _maxRate, Axis.z: _maxRate},
        ),
      ),
    );
    final coordinates = MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(-150, -150, -40),
        machinePosition: Point.xyz(-150, -150, -40),
      ),
    );
    final execution = MockProgramExecutionBloc();
    when(() => execution.state).thenReturn(const ProgramExecutionInitial());
    when(() => execution.runExcludesJog).thenReturn(false);
    when(() => execution.stream).thenAnswer((_) => const Stream.empty());
    when(
      () => execution.startRefusalChanges,
    ).thenAnswer((_) => const Stream.empty());
    journal = EventJournal();
    jogging = JoggingBloc(
      discreteJogUseCase: DiscreteJogUseCase(movementRepository: movement),
      continuousJogUseCase: _MockContinuousJogUseCase(),
      holdJogUseCase: HoldJogUseCase(movementRepository: movement),
      systemLifecycleCubit: lifecycle,
      configurationCubit: configuration,
      machineCoordinatesCubit: coordinates,
      eventJournal: journal,
      programExecutionBloc: execution,
      jogActivity: JogActivity(router),
    );
    await settle();
  });

  tearDown(() async {
    await jogging.close();
    await journal.close();
    await link.close();
  });

  /// Another subsystem's lines fill the controller's receive buffer.
  Future<void> fillReceiveBuffer() async {
    unawaited(communication.sendCommand(const SystemCommand(_fillerLine)));
    unawaited(communication.sendCommand(const SystemCommand(_fillerLine)));
    await settle();
    expect(wire.sent, [_fillerLine, _fillerLine]);
  }

  const holdX = HoldJogStarted(
    axis: Axis.x,
    direction: JogDirection.positive,
    percent: 0.5,
  );

  test('a hold jog with room in the receive buffer goes at once', () async {
    jogging.add(holdX);
    await settle();

    expect(jogLines(), hasLength(1));
    expect(jogging.state, isA<JoggingActive>());
  });

  test('a hold jog that finds the receive buffer full is refused, and is '
      'not sent when the operator lets go and room appears', () async {
    await fillReceiveBuffer();

    jogging.add(holdX);
    await settle();

    expect(jogLines(), isEmpty);
    expect(jogging.state, isA<JoggingReady>());
    expect(
      attentionTasks(journal.state.entries).map((task) => task.id),
      contains(UserTaskIds.joggingContinuousOperationFailed),
    );

    // The operator lets go: the jog cancel goes out at once.
    jogging.add(const JoggingStopRequested());
    await settle();
    expect(wire.sent.last, _jogCancel);

    // The controller answers what it holds, which frees the room the jog
    // wanted. Nothing is left to take it.
    wire
      ..controllerSays('ok')
      ..controllerSays('ok');
    await settle();

    expect(jogLines(), isEmpty);
  });

  test('a discrete jog that finds the receive buffer full is refused, and '
      'is not sent when room appears', () async {
    await fillReceiveBuffer();

    jogging.add(
      JoggingDiscreteRequested(axis: Axis.x, distance: Distance.mm(1)),
    );
    await settle();
    wire
      ..controllerSays('ok')
      ..controllerSays('ok');
    await settle();

    expect(jogLines(), isEmpty);
    expect(jogging.state, isA<JoggingReady>());
  });
}
