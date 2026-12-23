import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

void main() {
  group('PerformanceMonitoringBloc', () {
    test('initial state is PerformanceMonitoringInitial', () {
      final bloc = PerformanceMonitoringBloc(
        link: FakeConnectionStateProvider(),
      );
      expect(bloc.state, isA<PerformanceMonitoringInitial>());
      bloc.close();
    });

    group('transition table audit', () {
      /// @spec §spec:fsm-type-safety — Exhaustive sealed-type transition validation
      test('valid transitions from Initial', () {
        const initial = PerformanceMonitoringInitial();
        const loading = PerformanceMonitoringLoading();
        final loaded = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final error = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );

        expect(
          PerformanceMonitoringBloc.isValidTransition(initial, loading),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(initial, loaded),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(initial, error),
          isFalse,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(initial, initial),
          isFalse,
        );
      });

      test('valid transitions from Loading', () {
        const initial = PerformanceMonitoringInitial();
        const loading = PerformanceMonitoringLoading();
        final loaded = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final error = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );

        expect(
          PerformanceMonitoringBloc.isValidTransition(loading, loaded),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loading, error),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loading, initial),
          isFalse,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loading, loading),
          isFalse,
        );
      });

      test('valid transitions from Loaded (self-transition allowed)', () {
        const initial = PerformanceMonitoringInitial();
        const loading = PerformanceMonitoringLoading();
        final loaded = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final loaded2 = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final error = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );

        // Loaded -> Loaded (self-transition for updated data)
        expect(
          PerformanceMonitoringBloc.isValidTransition(loaded, loaded2),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loaded, error),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loaded, initial),
          isFalse,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(loaded, loading),
          isFalse,
        );
      });

      test('valid transitions from Error', () {
        const initial = PerformanceMonitoringInitial();
        const loading = PerformanceMonitoringLoading();
        final loaded = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final error = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );
        final error2 = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );

        expect(
          PerformanceMonitoringBloc.isValidTransition(error, loaded),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(error, error2),
          isTrue,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(error, initial),
          isFalse,
        );
        expect(
          PerformanceMonitoringBloc.isValidTransition(error, loading),
          isFalse,
        );
      });

      test('exhaustive source-state mapping — every state is a source', () {
        // Every sealed subtype must appear as a source in isValidTransition.
        // This test ensures compile-time exhaustiveness coverage.
        const initial = PerformanceMonitoringInitial();
        const loading = PerformanceMonitoringLoading();
        final loaded = PerformanceMonitoringLoaded(
          metrics: CalculatedPerformanceMetrics.empty(),
        );
        final error = PerformanceMonitoringError(
          currentMetrics: CalculatedPerformanceMetrics.empty(),
        );

        final allStates = <PerformanceMonitoringState>[
          initial,
          loading,
          loaded,
          error,
        ];

        // Every source state must produce at least one valid transition
        for (final source in allStates) {
          final hasValidTarget = allStates.any(
            (target) =>
                PerformanceMonitoringBloc.isValidTransition(source, target),
          );
          expect(
            hasValidTarget,
            isTrue,
            reason: '${source.runtimeType} must have at least one valid target',
          );
        }
      });
    });

    group('behavioral', () {
      blocTest<PerformanceMonitoringBloc, PerformanceMonitoringState>(
        'emits [Loading, Loaded] on LoadRequested',
        build: () =>
            PerformanceMonitoringBloc(link: FakeConnectionStateProvider()),
        act: (bloc) => bloc.add(const PerformanceMonitoringLoadRequested()),
        expect: () => [
          isA<PerformanceMonitoringLoading>(),
          isA<PerformanceMonitoringLoaded>(),
        ],
      );

      blocTest<PerformanceMonitoringBloc, PerformanceMonitoringState>(
        'CalculationRequested emits Loaded from Initial (direct transition)',
        build: () =>
            PerformanceMonitoringBloc(link: FakeConnectionStateProvider()),
        act: (bloc) {
          // Cancel the periodic timer to control timing
          bloc.add(const PerformanceMonitoringCalculationRequested());
        },
        expect: () => [isA<PerformanceMonitoringLoaded>()],
      );
    });

    /// @spec §spec:performance-indicator — with no machine connected the
    /// link takes no part in the level and shows no figure; the connection
    /// state decides, not whether reports arrive
    group('link rate', () {
      late FakeConnectionStateProvider link;
      late PerformanceMonitoringBloc bloc;
      late DateTime now;

      const open = CncConnected(
        url: FakeConnectionStateProvider.openedUrl,
        machineStatus: MachineStatus.idle,
        backend: ControllerBackend.grblHal,
      );

      Future<double> linkRate() async {
        bloc.add(const PerformanceMonitoringCalculationRequested());
        await Future<void>.delayed(Duration.zero);
        return (bloc.state as PerformanceMonitoringLoaded).metrics.getRate(
          const CommunicationSource(),
        );
      }

      Future<CalculatedPerformanceMetrics> metricsAfterReports() async {
        bloc
          ..recordEvent(const CommunicationSource())
          ..recordEvent(const CommunicationSource())
          ..add(const PerformanceMonitoringCalculationRequested());
        await Future<void>.delayed(Duration.zero);
        return (bloc.state as PerformanceMonitoringLoaded).metrics;
      }

      setUp(() {
        link = FakeConnectionStateProvider();
        now = DateTime(2026);
        bloc = PerformanceMonitoringBloc(link: link, clock: () => now)
          ..registerSource(const VisualizerSource())
          ..registerSource(const CommunicationSource());
      });

      tearDown(() async {
        await bloc.close();
        await link.close();
      });

      test('holds no link rate while the link has never opened', () async {
        final metrics = await metricsAfterReports();

        expect(metrics.hasDataFor(const CommunicationSource()), isFalse);
        expect(metrics.hasDataFor(const VisualizerSource()), isTrue);
      });

      test('rates the link while it is open', () async {
        link.emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );

        final metrics = await metricsAfterReports();

        expect(metrics.hasDataFor(const CommunicationSource()), isTrue);
      });

      test('drops the link rate when the link closes', () async {
        link.emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
        await metricsAfterReports();

        link.emit(const CncDisconnected());
        bloc.add(const PerformanceMonitoringCalculationRequested());
        await Future<void>.delayed(Duration.zero);

        final metrics = (bloc.state as PerformanceMonitoringLoaded).metrics;
        expect(metrics.hasDataFor(const CommunicationSource()), isFalse);
        expect(metrics.hasDataFor(const VisualizerSource()), isTrue);
      });
      test('starts a new link at its target rate', () async {
        link.emit(open);

        expect(await linkRate(), const CommunicationSource().targetRate);
      });

      test('starts a reopened link at its target rate', () async {
        link.emit(open);
        await metricsAfterReports();
        link.emit(const CncDisconnected());
        await linkRate();

        link.emit(open);

        expect(await linkRate(), const CommunicationSource().targetRate);
      });

      test('measures a link that stays silent past one window', () async {
        link.emit(open);
        await linkRate();

        now = now.add(const Duration(seconds: 3));

        expect(
          await linkRate(),
          lessThan(const CommunicationSource().targetRate),
        );
      });
    });
  });
}
