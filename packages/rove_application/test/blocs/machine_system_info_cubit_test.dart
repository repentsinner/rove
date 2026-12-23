import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

class MockBuildInfoCacheRepository extends Mock
    implements BuildInfoCacheRepository {}

void main() {
  late MockMachineMessageDistributor mockDistributor;
  late MockBuildInfoCacheRepository mockCache;

  setUpAll(() {
    registerFallbackValue(
      const CachedBuildInfo(
        controllerUrl: '',
        plugins: {},
        systemInfo: {},
        cachedAt: '',
      ),
    );
  });

  setUp(() {
    mockDistributor = MockMachineMessageDistributor();
    mockCache = MockBuildInfoCacheRepository();

    // Stub all streams the cubit subscribes to
    when(
      () => mockDistributor.systemInfoUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mockDistributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => mockDistributor.pluginsDetectedUpdates,
    ).thenAnswer((_) => const Stream.empty());
  });

  group('MachineSystemInfoCubit build info cache', () {
    late FakeConnectionStateProvider link;

    setUp(() => link = FakeConnectionStateProvider());
    tearDown(() => link.close());

    /// The link connects to the controller at [url], and the cache load
    /// it starts runs to its end.
    Future<void> connectTo(String url) async {
      link.emit(
        CncConnected(
          url: url,
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      await pumpEventQueue();
    }

    test('loads cached build info when the link connects', () async {
      const cached = CachedBuildInfo(
        controllerUrl: 'ws://192.168.5.1:81',
        plugins: {'Bootloader Entry': 'v0.01'},
        systemInfo: {'Board': 'BTT SKR 2'},
        cachedAt: '2025-01-15T10:30:00.000Z',
      );
      when(
        () => mockCache.load('ws://192.168.5.1:81'),
      ).thenAnswer((_) async => cached);

      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );

      await connectTo('ws://192.168.5.1:81');

      final state = cubit.state;
      expect(state, isA<MachineSystemInfoUpdated>());
      final updated = state as MachineSystemInfoUpdated;
      expect(updated.plugins, equals({'Bootloader Entry': 'v0.01'}));
      expect(updated.systemInfo, equals({'Board': 'BTT SKR 2'}));

      await cubit.close();
    });

    test('does not overwrite live data with cache', () async {
      const cached = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {'Old Plugin': 'v0.01'},
        systemInfo: {},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      when(() => mockCache.load('ws://host')).thenAnswer((_) async => cached);
      when(() => mockCache.save(any())).thenAnswer((_) async {});

      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );

      // Live data arrives on the link before the cache load finishes.
      link.emit(
        const CncConnected(
          url: 'ws://host',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      cubit.updatePlugins({'Live Plugin': 'v1.0'});
      await pumpEventQueue();

      final state = cubit.state as MachineSystemInfoUpdated;
      // Live data should win
      expect(state.plugins, equals({'Live Plugin': 'v1.0'}));

      await cubit.close();
    });

    // The cache is keyed by address, and a different controller can
    // answer at the same address. Its live answer replaces what the cache
    // held, so no key of the earlier controller survives it.
    test('the live build info replaces the cached map', () async {
      const cached = CachedBuildInfo(
        controllerUrl: 'ws://host',
        plugins: {'Earlier Plugin': 'v0.01'},
        systemInfo: {'Board': 'Earlier board', 'Driver': 'Earlier driver'},
        cachedAt: '2025-01-01T00:00:00Z',
      );
      final systemInfo = StreamController<SystemInfoUpdate>.broadcast(
        sync: true,
      );
      when(
        () => mockDistributor.systemInfoUpdates,
      ).thenAnswer((_) => systemInfo.stream);
      when(() => mockCache.load('ws://host')).thenAnswer((_) async => cached);
      when(() => mockCache.save(any())).thenAnswer((_) async {});
      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );
      await connectTo('ws://host');

      systemInfo
        ..add(const SystemInfoUpdate(systemInfo: {'Board': 'Live board'}))
        ..add(const SystemInfoUpdate(systemInfo: {'Firmware': 'grblHAL'}));

      final state = cubit.state as MachineSystemInfoUpdated;
      expect(
        state.systemInfo,
        equals({'Board': 'Live board', 'Firmware': 'grblHAL'}),
      );
      expect(state.plugins, isEmpty);

      await cubit.close();
      await systemInfo.close();
    });

    test('saves to cache when live data arrives', () async {
      when(() => mockCache.save(any())).thenAnswer((_) async {});

      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );

      // Set the URL first
      when(() => mockCache.load('ws://host')).thenAnswer((_) async => null);
      await connectTo('ws://host');

      // Simulate live plugin data
      cubit.updatePlugins({'New Plugin': 'v2.0'});

      // Allow async save to complete
      await Future<void>.delayed(Duration.zero);

      final captured = verify(() => mockCache.save(captureAny())).captured;
      expect(captured, isNotEmpty);
      final saved = captured.last as CachedBuildInfo;
      expect(saved.controllerUrl, equals('ws://host'));
      expect(saved.plugins, equals({'New Plugin': 'v2.0'}));

      await cubit.close();
    });

    test('takes no build info, and saves none, while the link is '
        'closed', () async {
      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );

      cubit.updatePlugins({'Plugin': 'v1.0'});

      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, const MachineSystemInfoInitial());
      verifyNever(() => mockCache.save(any()));

      await cubit.close();
    });

    test('a link that closed saves nothing under its address', () async {
      when(() => mockCache.load('ws://host')).thenAnswer((_) async => null);
      when(() => mockCache.save(any())).thenAnswer((_) async {});

      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        buildInfoCache: mockCache,
        link: link,
      );

      await connectTo('ws://host');
      link.emit(const CncDisconnected());

      cubit.updatePlugins({'Plugin': 'v1.0'});
      await Future<void>.delayed(Duration.zero);

      verifyNever(() => mockCache.save(any()));

      await cubit.close();
    });

    test('works without cache repository (backward compatible)', () async {
      // Uses mockDistributor (streams already stubbed) but no cache
      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        link: FakeConnectionStateProvider.opened(),
      );

      // Should not throw
      cubit.updatePlugins({'Plugin': 'v1.0'});
      expect(cubit.state, isA<MachineSystemInfoUpdated>());

      await cubit.close();
    });
  });

  // §spec:linuxcnc-system-info — the LinuxCNC backend parser derives the
  // system-info and firmware-welcome updates from the bridge hello. They
  // flow through the same distributor streams the cubit already consumes,
  // so a LinuxCNC connection populates the System Info section without a
  // cubit change.
  group('LinuxCNC system info from bridge hello', () {
    test('hello-derived updates populate version and identity', () async {
      final systemInfo = StreamController<SystemInfoUpdate>.broadcast();
      final firmwareWelcome =
          StreamController<FirmwareWelcomeUpdate>.broadcast();
      when(
        () => mockDistributor.systemInfoUpdates,
      ).thenAnswer((_) => systemInfo.stream);
      when(
        () => mockDistributor.firmwareWelcomeUpdates,
      ).thenAnswer((_) => firmwareWelcome.stream);

      final cubit = MachineSystemInfoCubit(
        mockDistributor,
        link: FakeConnectionStateProvider.opened(),
      );

      firmwareWelcome.add(
        const FirmwareWelcomeUpdate(
          welcomeMessage: 'LinuxCNC 2.9.8',
          firmwareVersion: '2.9.8',
        ),
      );
      systemInfo.add(
        const SystemInfoUpdate(
          systemInfo: {
            'LinuxCNC Version': '2.9.8',
            'Server': 'linuxcnc-ws',
            'Server Version': '0.1.0',
          },
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final state = cubit.state as MachineSystemInfoUpdated;
      expect(state.firmwareVersion, '2.9.8');
      expect(state.systemInfo['LinuxCNC Version'], '2.9.8');
      expect(state.systemInfo['Server'], 'linuxcnc-ws');
      expect(state.systemInfo['Server Version'], '0.1.0');

      await cubit.close();
      await systemInfo.close();
      await firmwareWelcome.close();
    });
  });
}
