import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        CncConnected,
        CncDisconnected,
        FirmwareWelcomeUpdate,
        LineNumberUpdate,
        MachineStatus;
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/blocs/machine_performance_cubit.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

/// §spec:linuxcnc-program-execution: the performance projection carries two
/// distinct line pointers — the executing line (motion, both backends) and the
/// interpreter read frontier (LinuxCNC `read_line`, ahead of the cut). The
/// cubit subscribes to both distributor streams and projects them as separate
/// fields. grblHAL never emits a read-frontier update, so [interpreterLine]
/// stays null there.
void main() {
  late MockMachineMessageDistributor distributor;
  late StreamController<LineNumberUpdate> lineNumberController;
  late StreamController<int> interpreterReadLineController;
  late StreamController<FirmwareWelcomeUpdate> welcomeController;

  setUp(() {
    distributor = MockMachineMessageDistributor();
    lineNumberController = StreamController<LineNumberUpdate>.broadcast();
    interpreterReadLineController = StreamController<int>.broadcast();
    welcomeController = StreamController<FirmwareWelcomeUpdate>.broadcast();

    when(
      () => distributor.spindleUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(() => distributor.feedUpdates).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.bufferStatusUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.overrideUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.lineNumberUpdates,
    ).thenAnswer((_) => lineNumberController.stream);
    when(
      () => distributor.interpreterReadLineUpdates,
    ).thenAnswer((_) => interpreterReadLineController.stream);
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => welcomeController.stream);
  });

  tearDown(() async {
    await lineNumberController.close();
    await interpreterReadLineController.close();
    await welcomeController.close();
  });

  /// @spec §spec:derived-state — the performance data are facts of the
  /// link they were reported on.
  test('a closed link reads initial and takes no report, and the next link '
      'starts from nothing', () async {
    final link = FakeConnectionStateProvider.opened();
    final cubit = MachinePerformanceCubit(distributor, link: link);
    addTearDown(cubit.close);
    addTearDown(link.close);

    lineNumberController.add(const LineNumberUpdate(lineNumber: 1015));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state, isA<MachinePerformanceUpdated>());

    link.emit(const CncDisconnected());
    expect(cubit.state, const MachinePerformanceInitial());

    lineNumberController.add(const LineNumberUpdate(lineNumber: 1016));
    await Future<void>.delayed(Duration.zero);
    expect(cubit.state, const MachinePerformanceInitial());

    link.emit(
      const CncConnected(
        url: 'ws://next.test',
        machineStatus: MachineStatus.idle,
        backend: .grblHal,
      ),
    );
    expect(cubit.state, const MachinePerformanceInitial());
  });

  test('projects the executing line from lineNumberUpdates', () async {
    final cubit = MachinePerformanceCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );
    addTearDown(cubit.close);

    lineNumberController.add(const LineNumberUpdate(lineNumber: 1015));
    await Future<void>.delayed(Duration.zero);

    final state = cubit.state as MachinePerformanceUpdated;
    expect(state.lineNumber, 1015);
    expect(state.lineHeld, isFalse);
    expect(state.interpreterLine, isNull);
  });

  /// @spec §spec:derived-state — a restart empties the planner, so a line
  /// reported before it belongs to no block the controller holds
  test('forgets the executing line when the controller restarts', () async {
    final cubit = MachinePerformanceCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );
    addTearDown(cubit.close);

    lineNumberController.add(const LineNumberUpdate(lineNumber: 84));
    await Future<void>.delayed(Duration.zero);
    expect((cubit.state as MachinePerformanceUpdated).lineNumber, 84);

    welcomeController.add(
      const FirmwareWelcomeUpdate(welcomeMessage: 'GrblHAL 1.1f'),
    );
    await Future<void>.delayed(Duration.zero);

    expect((cubit.state as MachinePerformanceUpdated).lineNumber, isNull);
  });

  /// @spec §spec:program-execution — a hold the backend reports without
  /// its line reaches the program counter with the executing line
  test('projects a held line with the executing line', () async {
    final cubit = MachinePerformanceCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );
    addTearDown(cubit.close);

    lineNumberController.add(const LineNumberUpdate(lineNumber: 12));
    lineNumberController.add(
      const LineNumberUpdate(lineNumber: 12, held: true),
    );
    await Future<void>.delayed(Duration.zero);

    final state = cubit.state as MachinePerformanceUpdated;
    expect(state.lineNumber, 12);
    expect(state.lineHeld, isTrue);

    // A report of another field keeps the line and its hold together.
    interpreterReadLineController.add(14);
    await Future<void>.delayed(Duration.zero);
    expect(
      (cubit.state as MachinePerformanceUpdated).executingLine,
      const LineNumberUpdate(lineNumber: 12, held: true),
    );
  });

  test(
    'projects the interpreter read frontier from interpreterReadLineUpdates',
    () async {
      final cubit = MachinePerformanceCubit(
        distributor,
        link: FakeConnectionStateProvider.opened(),
      );
      addTearDown(cubit.close);

      lineNumberController.add(const LineNumberUpdate(lineNumber: 1015));
      interpreterReadLineController.add(2019);
      await Future<void>.delayed(Duration.zero);

      final state = cubit.state as MachinePerformanceUpdated;
      expect(state.lineNumber, 1015);
      expect(state.interpreterLine, 2019);
    },
  );
}
