import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:rove/di/injection.dart';
// Application services
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
// Domain repositories
import 'package:rove_domain/rove_domain.dart';
// BLoCs and Cubits

// Infrastructure services
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_infrastructure/src/backends/controller_backend_drivers.dart';
import 'package:rove_infrastructure/src/backends/link_session_holder.dart';
import 'package:rove_infrastructure/src/backends/session_optional_members.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_rendering/rove_rendering.dart' show ThermionBackend;
import 'package:vector_math/vector_math_64.dart' as vm;

// Use cases

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// @spec §spec:dependency-injection — Injectable + GetIt dependency injection registration
  group('Injectable DI System', () {
    setUp(() async {
      await getIt.reset();
    });

    tearDown(() async {
      await getIt.reset();
    });

    group('Initialization', () {
      test('should initialize successfully without errors', () async {
        await configureOpenDependencies();
        expect(getIt.isRegistered<SafetyValidator>(), isTrue);
      });

      test('should initialize within startup time budget', () async {
        final stopwatch = Stopwatch()..start();
        await configureOpenDependencies();
        stopwatch.stop();

        // Should initialize quickly (well under 2s requirement)
        expect(stopwatch.elapsedMilliseconds, lessThan(100));
      });
    });

    group('Startup', () {
      test(
        'creates the setup task reporter, which nothing depends on',
        () async {
          await configureOpenDependencies();

          expect(
            getIt.checkLazySingletonInstanceExists<MachineSetupTaskReporter>(),
            isTrue,
          );
        },
      );
    });

    group('Domain Repositories', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all domain repository interfaces', () {
        expect(getIt.isRegistered<CommunicationRepository>(), isTrue);
        expect(getIt.isRegistered<FileRepository>(), isTrue);
        expect(getIt.isRegistered<MovementRepository>(), isTrue);
        expect(getIt.isRegistered<ProfileRepository>(), isTrue);
        expect(getIt.isRegistered<UserTasksRepository>(), isTrue);
        expect(getIt.isRegistered<SettingsRepository>(), isTrue);
        expect(getIt.isRegistered<AlarmErrorMetadataRepository>(), isTrue);
        expect(getIt.isRegistered<GCodeProcessorRepository>(), isTrue);
        expect(getIt.isRegistered<PerformanceRepository>(), isTrue);
      });

      test('should resolve repositories as singletons', () {
        final repo1 = getIt<CommunicationRepository>();
        final repo2 = getIt<CommunicationRepository>();
        expect(identical(repo1, repo2), isTrue);

        final fileRepo1 = getIt<FileRepository>();
        final fileRepo2 = getIt<FileRepository>();
        expect(identical(fileRepo1, fileRepo2), isTrue);
      });
    });

    group('Domain Services', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all domain services', () {
        expect(getIt.isRegistered<BufferManagementService>(), isTrue);
        expect(getIt.isRegistered<CommandTimingService>(), isTrue);
        expect(getIt.isRegistered<CoordinateConversionService>(), isTrue);
        expect(getIt.isRegistered<GCodeProcessingService>(), isTrue);
        expect(getIt.isRegistered<MachineStatusService>(), isTrue);
        expect(getIt.isRegistered<MessageDistributor>(), isTrue);
        expect(getIt.isRegistered<SafetyValidator>(), isTrue);
      });
    });

    group('Infrastructure Services', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all infrastructure services', () {
        expect(getIt.isRegistered<WebSocketTransportService>(), isTrue);
        // §spec:backend-detection: the registered protocol service is the backend router;
        // the grblHAL and LinuxCNC framers live inside it, not in DI.
        expect(getIt.isRegistered<SessionProtocolService>(), isTrue);
        expect(getIt.isRegistered<CommunicationCoordinationService>(), isTrue);
      });

      test('should bind the scene renderer backend in the app shell', () {
        // The binding lives in configureOpenDependencies, not in a package
        // module, so no generated initializer covers it.
        expect(getIt.isRegistered<CncSceneRendererBackend>(), isTrue);
      });

      test('should bind the renderer view to the bound backend', () {
        // The shell takes the visualizer's view from the Thermion backend,
        // so the interface binding must resolve to that same instance.
        expect(
          getIt<CncSceneRendererBackend>(),
          same(getIt<ThermionBackend>()),
        );
      });

      test('should resolve GCodeProcessor without static singleton', () {
        final processor = getIt<GCodeProcessor>();
        expect(processor, isNotNull);
        expect(processor, isA<GCodeProcessingService>());

        // Verify it is a singleton via DI, not via static field
        final processor2 = getIt<GCodeProcessor>();
        expect(identical(processor, processor2), isTrue);
      });
    });

    group('Application Services', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all application services', () {
        expect(getIt.isRegistered<CameraDirectorService>(), isTrue);
        expect(getIt.isRegistered<CommunicationService>(), isTrue);
        expect(getIt.isRegistered<ConsoleMessageService>(), isTrue);
        expect(getIt.isRegistered<FileService>(), isTrue);
        expect(getIt.isRegistered<MachineInitializationService>(), isTrue);
        expect(getIt.isRegistered<MachineMessageDistributor>(), isTrue);
        expect(getIt.isRegistered<SceneManager>(), isTrue);
      });
    });

    group('BLoCs and Cubits', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all BLoCs', () {
        expect(getIt.isRegistered<JoggingBloc>(), isTrue);
        expect(getIt.isRegistered<ProgramExecutionBloc>(), isTrue);
        expect(getIt.isRegistered<FileManagementBloc>(), isTrue);
        expect(getIt.isRegistered<ProfileManagementBloc>(), isTrue);
        expect(getIt.isRegistered<PerformanceMonitoringBloc>(), isTrue);
      });

      test('should resolve all Cubits', () {
        expect(getIt.isRegistered<MachineCoordinatesCubit>(), isTrue);
        expect(getIt.isRegistered<MachineStateCubit>(), isTrue);
        expect(getIt.isRegistered<MachinePerformanceCubit>(), isTrue);
        expect(getIt.isRegistered<MachineSafetyCubit>(), isTrue);
        expect(getIt.isRegistered<MachineSystemInfoCubit>(), isTrue);
        expect(getIt.isRegistered<MachineConfigurationCubit>(), isTrue);
        expect(getIt.isRegistered<ConnectionBloc>(), isTrue);
        expect(getIt.isRegistered<SettingsManagementCubit>(), isTrue);
        expect(getIt.isRegistered<AlarmErrorMetadataCubit>(), isTrue);
        expect(getIt.isRegistered<UserTasksCubit>(), isTrue);
      });
    });

    group('Use Cases', () {
      setUp(() async => await configureOpenDependencies());

      test('should resolve all use cases', () {
        expect(getIt.isRegistered<ContinuousJogUseCase>(), isTrue);
        expect(getIt.isRegistered<DiscreteJogUseCase>(), isTrue);
        expect(getIt.isRegistered<FileManagementUseCase>(), isTrue);
        expect(getIt.isRegistered<HomingUseCase>(), isTrue);
        expect(getIt.isRegistered<ManageAlarmErrorMetadataUseCase>(), isTrue);
        expect(getIt.isRegistered<ManageSettingsUseCase>(), isTrue);
        expect(getIt.isRegistered<ProfileManagementUseCase>(), isTrue);
        expect(getIt.isRegistered<ProgramExecutionUseCase>(), isTrue);
      });
    });

    group('Dependency Graph Integrity', () {
      test('should not have circular dependencies', () async {
        await configureOpenDependencies();

        // Resolve leaf services that depend on many others and verify types
        final jogging = getIt<JoggingBloc>();
        expect(jogging, isNotNull);

        final profiles = getIt<ProfileManagementBloc>();
        expect(profiles, isNotNull);

        final machineInit = getIt<MachineInitializationService>();
        expect(machineInit, isNotNull);

        final sceneManager = getIt<SceneManager>();
        expect(sceneManager, isNotNull);
      });

      test('should throw when service not registered', () {
        final testGetIt = GetIt.asNewInstance();
        expect(
          () => testGetIt<SafetyValidator>(),
          throwsA(
            isA<StateError>().having((e) => e.message, 'message', isNotNull),
          ),
        );
      });
    });

    group('Module Separation', () {
      setUp(() async => await configureOpenDependencies());

      test('infrastructure module provides transport and protocol', () {
        final transport = getIt<WebSocketTransportService>();
        final protocol = getIt<SessionProtocolService>();
        final coordination = getIt<CommunicationCoordinationService>();

        expect(transport, isNotNull);
        expect(protocol, isNotNull);
        expect(coordination, isNotNull);
      });

      test('domain module provides pure domain services', () {
        final safety = getIt<SafetyValidator>();
        final camera = getIt<CameraDirectorService>();
        final coordConversion = getIt<CoordinateConversionService>();

        expect(safety, isNotNull);
        expect(camera, isNotNull);
        expect(coordConversion, isNotNull);
      });

      test('bloc module provides only BLoCs and Cubits', () {
        final jogging = getIt<JoggingBloc>();
        final machineState = getIt<MachineStateCubit>();

        expect(jogging, isNotNull);
        expect(machineState, isNotNull);
      });
    });

    group('Behavioral Smoke Tests', () {
      setUp(() async => await configureOpenDependencies());

      test('CoordinateConversionService negates Y axis', () {
        final converter = getIt<CoordinateConversionService>();
        final cnc = vm.Vector3(10, 20, 5);
        final display = converter.cncToDisplay(cnc);
        expect(display.x, 10);
        expect(display.y, -20);
        expect(display.z, 5);
      });

      test('CoordinateConversionService round-trips correctly', () {
        final converter = getIt<CoordinateConversionService>();
        final original = vm.Vector3(3.5, -7.2, 11.0);
        final roundTripped = converter.displayToCnc(
          converter.cncToDisplay(original),
        );
        expect(roundTripped.x, closeTo(original.x, 1e-10));
        expect(roundTripped.y, closeTo(original.y, 1e-10));
        expect(roundTripped.z, closeTo(original.z, 1e-10));
      });

      test('BufferManagementService returns valid interval', () {
        final bufferService = getIt<BufferManagementService>();
        final interval = bufferService.calculateCommandInterval(10, 15);
        expect(interval, greaterThanOrEqualTo(8));
        expect(interval, lessThanOrEqualTo(33));
      });

      test('BufferManagementService defaults when buffer info is null', () {
        final bufferService = getIt<BufferManagementService>();
        final interval = bufferService.calculateCommandInterval(null, null);
        expect(interval, equals(8));
      });

      test('CommandTimingService allows first command immediately', () {
        final timing = getIt<CommandTimingService>();
        expect(
          timing.shouldSendCommand(null, 100, now: DateTime(2026)),
          isTrue,
        );
      });

      /// @spec §spec:backend-seam — the composition root registers one
      /// driver per backend, and shared code reaches a backend through
      /// the session its driver builds for the open link.
      test('registers one driver for every backend', () {
        final drivers = getIt<ControllerBackendDrivers>();

        expect(
          drivers.all.map((driver) => driver.backend),
          unorderedEquals(ControllerBackend.values),
        );
      });

      test('registers an initializer for every driver, in the drivers\' '
          'order', () {
        final backends = [
          for (final driver in getIt<ControllerBackendDrivers>().all)
            driver.backend,
        ];

        expect([
          for (final initializer in getIt<List<ControllerInitializer>>())
            initializer.backend,
        ], backends);
      });

      /// @spec §spec:backend-seam — a seam some backends do not implement
      /// is an optional member of the session. The composition root
      /// registers a port for each that asks the open link's session, and
      /// with no link open each reads as absent.
      test('registers a session port for each optional seam, which reads '
          'as absent with no link open', () async {
        expect(getIt<LinkMotionRecord>(), isA<SessionLinkMotionRecord>());
        expect(
          getIt<AlarmErrorMetadataRepository>(),
          isA<SessionAlarmErrorMetadataRepository>(),
        );
        expect(
          getIt<CommandStreamingServiceFactory>(),
          isA<SessionCommandStreamingServiceFactory>(),
        );
        expect(
          getIt<CheckModeValidationService>(),
          isA<SessionCheckModeValidationService>(),
        );
        expect(
          getIt<InterpreterValidationService>(),
          isA<SessionInterpreterValidationService>(),
        );
        expect(getIt<ProgramUploadClient>(), isA<SessionProgramUploadClient>());

        expect(getIt<LinkMotionRecord>().unansweredRunLines, 0);
        expect(getIt<AlarmErrorMetadataRepository>().alarmMetadata, isEmpty);
        expect(getIt<CommandStreamingServiceFactory>().create(), isNull);
        await expectLater(
          getIt<ProgramUploadClient>().upload('job.ngc', const []),
          throwsA(isA<ProgramUploadException>()),
        );
      });

      /// @spec §spec:backend-detection — the connection opens and closes
      /// a link through the one holder every port delegates to.
      test('gives the connection the holder the ports read', () {
        expect(getIt<LinkSessions>(), same(getIt<LinkSessionHolder>()));
      });

      /// @spec §spec:backend-detection — the ports the app holds behave
      /// as on a closed link while no session exists.
      test('delivers no message and sends no command with no link '
          'open', () async {
        final protocol = getIt<ProtocolService>();
        final framed = <String>[];
        final subscription = protocol.messageStream.listen(framed.add);

        protocol
          ..processRawMessage('ok\r\n')
          ..processRawMessage('{"type":"status"}');
        await pumpEventQueue();

        expect(framed, isEmpty);
        expect(getIt<LinkSessionHolder>().session, isNull);
        expect(
          await getIt<CommunicationRepository>().sendCommand(
            const StatusRequestCommand(),
          ),
          isFalse,
        );
        await subscription.cancel();
      });

      test('WebSocketTransportService starts disconnected', () {
        final transport = getIt<WebSocketTransportService>();
        expect(transport.isConnected, isFalse);
        expect(transport.currentUrl, isEmpty);
      });
    });

    group('Performance Requirements', () {
      test(
        'should resolve services within 0.1ms overhead requirement',
        () async {
          await configureOpenDependencies();

          // Warm up
          getIt<SafetyValidator>();

          final stopwatch = Stopwatch()..start();

          // Perform multiple resolutions to get average
          for (int i = 0; i < 1000; i++) {
            getIt<SafetyValidator>();
            getIt<CommunicationRepository>();
            getIt<CommunicationService>();
          }

          stopwatch.stop();
          final averageTimePerResolution = stopwatch.elapsedMicroseconds / 3000;

          // Should be under 100 microseconds (0.1ms)
          expect(averageTimePerResolution, lessThan(100));
        },
      );
    });

    group('Lifecycle Management', () {
      test('should handle reset and re-initialization', () async {
        await configureOpenDependencies();
        expect(getIt.isRegistered<SafetyValidator>(), isTrue);

        getIt<SafetyValidator>();

        await getIt.reset();
        expect(getIt.isRegistered<SafetyValidator>(), isFalse);

        await configureOpenDependencies();
        expect(getIt.isRegistered<SafetyValidator>(), isTrue);

        // Verify services resolve after re-initialization
        final service = getIt<SafetyValidator>();
        expect(service, isNotNull);
      });
    });
  });
}
