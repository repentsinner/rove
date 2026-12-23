import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/services/machine_initialization_service.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockMachineStatusService extends Mock implements StatusPoller {}

/// A controllable [ControllerInitialization].
class _FakeInitialization implements ControllerInitialization {
  _FakeInitialization(
    this._onProgress, {
    this.isComplete = false,
    this.isCommandGated = false,
  });

  final void Function() _onProgress;

  @override
  bool isComplete;

  @override
  bool isCommandGated;

  /// Changes what the initialization says of itself and tells its
  /// listener, as a backend does from its message handler.
  void progress({bool? complete, bool? gated}) {
    isComplete = complete ?? isComplete;
    isCommandGated = gated ?? isCommandGated;
    _onProgress();
  }

  bool disposed = false;

  @override
  void dispose() => disposed = true;
}

/// Records each [start] and hands out a fresh [_FakeInitialization].
class _FakeInitializer implements ControllerInitializer {
  _FakeInitializer(
    this.backend, {
    this.completeAtStart = false,
    this.gatedAtStart = false,
  });

  @override
  final ControllerBackend backend;

  final bool completeAtStart;
  final bool gatedAtStart;

  final List<MachineStatus> startStatuses = [];
  final List<_FakeInitialization> initializations = [];

  @override
  ControllerInitialization start({
    required MachineStatus initialStatus,
    required void Function() onProgress,
  }) {
    startStatuses.add(initialStatus);
    final initialization = _FakeInitialization(
      onProgress,
      isComplete: completeAtStart,
      isCommandGated: gatedAtStart,
    );
    initializations.add(initialization);
    return initialization;
  }
}

/// @spec §spec:backend-seam — the application starts whichever backend's
/// initializer matches the connection and owns only the lifecycle around
/// it: completion, status polling, and teardown.
void main() {
  late MockMachineStatusService machineStatusService;
  late StreamController<CncConnectionState> connectionStates;
  late _FakeInitializer sequenced;
  late _FakeInitializer immediate;
  late MachineInitializationService service;

  CncConnected connected(
    ControllerBackend backend, {
    MachineStatus status = MachineStatus.idle,
  }) => CncConnected(
    url: 'ws://controller',
    machineStatus: status,
    backend: backend,
  );

  void build({bool gated = false}) {
    sequenced = _FakeInitializer(
      ControllerBackend.grblHal,
      gatedAtStart: gated,
    );
    immediate = _FakeInitializer(
      ControllerBackend.linuxCnc,
      completeAtStart: true,
    );
    service = MachineInitializationService(connectionStates.stream, [
      sequenced,
      immediate,
    ], machineStatusService)..startWatching();
  }

  setUp(() {
    machineStatusService = MockMachineStatusService();
    when(
      () => machineStatusService.startStatusUpdates(),
    ).thenAnswer((_) async => true);
    when(() => machineStatusService.stopStatusUpdates()).thenReturn(true);
    connectionStates = StreamController<CncConnectionState>.broadcast(
      sync: true,
    );
  });

  tearDown(() {
    service.dispose();
    connectionStates.close();
  });

  group('on connection', () {
    test('starts the connected backend\'s initializer with the handshake '
        'status', () {
      build();

      connectionStates.add(
        connected(ControllerBackend.grblHal, status: MachineStatus.alarm),
      );

      expect(sequenced.startStatuses, [MachineStatus.alarm]);
      expect(immediate.startStatuses, isEmpty);
      expect(service.isInitializationActive, isTrue);
      expect(service.isInitializationComplete, isFalse);
    });

    // The connection state is re-emitted on the same link when the
    // controller's banner names the device, after every restart. The
    // initialization of that link carries on: its backend handles the
    // restart, and a fresh one would dump the settings again.
    test('a connection state re-emitted on the same link starts no second '
        'initialization', () {
      build();
      connectionStates.add(connected(ControllerBackend.grblHal));
      final first = sequenced.initializations.single;

      connectionStates.add(
        const CncConnected(
          url: 'ws://controller',
          machineStatus: MachineStatus.idle,
          deviceInfo: 'grblHAL 1.1f',
          backend: ControllerBackend.grblHal,
        ),
      );

      expect(sequenced.initializations, [first]);
      expect(first.disposed, isFalse);
      verify(() => machineStatusService.startStatusUpdates()).called(1);
    });

    test('a backend that is complete at start is read as complete when its '
        'start is reported, and status polling starts', () {
      build();
      final completeWhenTold = <bool>[];
      service.onProgress = () =>
          completeWhenTold.add(service.isInitializationComplete);

      connectionStates.add(connected(ControllerBackend.linuxCnc));

      expect(completeWhenTold, [true]);
      verify(() => machineStatusService.startStatusUpdates()).called(1);
    });

    test('a command-gated start is read as gated when it is reported', () {
      build(gated: true);
      final gatedWhenTold = <bool>[];
      service.onProgress = () => gatedWhenTold.add(service.isCommandGated);

      connectionStates.add(connected(ControllerBackend.grblHal));

      expect(gatedWhenTold, [true]);
    });

    test('passes on each change the initialization reports, when it '
        'reports it', () {
      build();
      connectionStates.add(connected(ControllerBackend.grblHal));
      final told = <({bool complete, bool gated})>[];
      service.onProgress = () => told.add((
        complete: service.isInitializationComplete,
        gated: service.isCommandGated,
      ));

      // The machine moves off, comes to rest, and answers.
      sequenced.initializations.single.progress(gated: true);
      sequenced.initializations.single.progress(gated: false);
      sequenced.initializations.single.progress(complete: true);

      expect(told, [
        (complete: false, gated: true),
        (complete: false, gated: false),
        (complete: true, gated: false),
      ]);
    });

    test('status polling starts with a sequenced backend\'s initialization, '
        'not at its completion', () {
      build();
      connectionStates.add(connected(ControllerBackend.grblHal));
      expect(service.isInitializationComplete, isFalse);
      verify(() => machineStatusService.startStatusUpdates()).called(1);

      sequenced.initializations.single.progress(complete: true);

      verifyNever(() => machineStatusService.startStatusUpdates());
    });

    test('disconnect disposes the initialization and stops polling', () {
      build();
      connectionStates.add(connected(ControllerBackend.grblHal));

      connectionStates.add(const CncDisconnected());

      expect(sequenced.initializations.single.disposed, isTrue);
      expect(service.isInitializationActive, isFalse);
      verify(() => machineStatusService.stopStatusUpdates()).called(1);
    });
  });
}
