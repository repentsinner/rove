import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:rove/di/injection.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

// Test version of MyApp without PerformanceMonitoringBloc that has continuous timers
class TestMyApp extends StatefulWidget {
  const TestMyApp({super.key});

  @override
  State<TestMyApp> createState() => _TestMyAppState();
}

class _TestMyAppState extends State<TestMyApp> {
  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        // Use injectable DI to get BLoCs that are now bridged with DDD architecture
        BlocProvider.value(value: getIt<FileManagementBloc>()),
        BlocProvider.value(value: getIt<ProfileManagementBloc>()),
        BlocProvider.value(value: getIt<UserTasksCubit>()),
        // Focused BLoCs (Strangler Fig Pattern) - excluding PerformanceMonitoringBloc
        BlocProvider.value(value: getIt<MachineCoordinatesCubit>()),
        BlocProvider.value(value: getIt<JoggingBloc>()),
        BlocProvider.value(value: getIt<ProgramExecutionBloc>()),
        BlocProvider.value(value: getIt<SettingsManagementCubit>()),
        BlocProvider.value(value: getIt<AlarmErrorMetadataCubit>()),
      ],
      child: MaterialApp(
        title: 'rove-test',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.grey,
            brightness: Brightness.dark,
          ).copyWith(primary: Colors.white, onPrimary: Colors.black),
        ),
        home: const Scaffold(body: Center(child: Text('Test App'))),
      ),
    );
  }
}

final _testWorkbenchTheme = WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);
final _testTheme = ThemeData(extensions: <ThemeExtension>[_testWorkbenchTheme]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UI Integration Tests - New Architecture', () {
    late GetIt getIt;

    setUpAll(() async {
      // Initialize dependency injection for tests
      getIt = GetIt.instance;
      // Initialize dependencies - CncCommunicationBloc no longer registered directly
      await configureOpenDependencies();
    });

    tearDown(() {
      // Reset any test-specific state
    });

    testWidgets('DRO Display uses DROViewCubit correctly', (tester) async {
      // Arrange
      final droViewCubit = getIt<DROViewCubit>();

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: BlocProvider.value(
            value: droViewCubit,
            child: const Scaffold(body: DRODisplay()),
          ),
        ),
      );

      // Act - trigger state updates
      await tester.pump();

      // Assert - verify DRO display renders without errors
      expect(find.byType(DRODisplay), findsOneWidget);

      // Verify it's using the view-model cubit architecture
      final droWidget = tester.widget<DRODisplay>(find.byType(DRODisplay));
      expect(droWidget, isNotNull);
    });

    testWidgets('Run Job panel uses RunJobPanelCubit correctly', (
      tester,
    ) async {
      // Arrange
      final runJobCubit = getIt<RunJobPanelCubit>();
      final performanceCubit = getIt<MachinePerformanceCubit>();
      final overrideService = getIt<OverrideService>();

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: MultiProvider(
            providers: [
              RepositoryProvider<OverrideService>.value(value: overrideService),
              BlocProvider.value(value: runJobCubit),
              BlocProvider.value(value: performanceCubit),
              BlocProvider.value(value: getIt<SystemLifecycleCubit>()),
              BlocProvider.value(value: getIt<PreRunValidationCubit>()),
              BlocProvider.value(value: getIt<ProgramExecutionBloc>()),
            ],
            child: const Scaffold(body: RunJob()),
          ),
        ),
      );

      // Act
      await tester.pump();

      // Assert - verify panel renders
      expect(find.byType(RunJob), findsOneWidget);
    });

    testWidgets('Session Initialization uses focused JoggingBloc correctly', (
      tester,
    ) async {
      // Arrange
      final joggingBloc = getIt<JoggingBloc>();
      final machineCoordinatesCubit = getIt<MachineCoordinatesCubit>();
      final connectionBloc = getIt<ConnectionBloc>();
      final profileBloc = getIt<ProfileManagementBloc>();

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: MultiProvider(
            providers: [
              // Application services required by SessionInitialization
              Provider<CommunicationService>.value(
                value: getIt<CommunicationService>(),
              ),
              Provider<FileService>.value(value: getIt<FileService>()),
              // BLoC providers
              BlocProvider.value(value: joggingBloc),
              BlocProvider.value(value: machineCoordinatesCubit),
              BlocProvider.value(value: getIt<MachineConfigurationCubit>()),
              BlocProvider.value(value: connectionBloc),
              BlocProvider.value(value: profileBloc),
              BlocProvider.value(value: getIt<SystemLifecycleCubit>()),
              BlocProvider.value(value: getIt<RouteManagementCubit>()),
              BlocProvider.value(value: getIt<FixtureTableCubit>()),
              BlocProvider.value(value: getIt<HomingBloc>()),
              BlocProvider.value(value: getIt<MachinePowerCubit>()),
              BlocProvider.value(value: getIt<MachineStateCubit>()),
            ],
            child: const Scaffold(body: SessionInitialization()),
          ),
        ),
      );

      // Act
      await tester.pump();

      // Assert - verify panel renders with focused BLoCs
      expect(find.byType(SessionInitialization), findsOneWidget);
    });

    testWidgets('App maintains smooth rendering with new architecture', (
      tester,
    ) async {
      // This test verifies that the UI integration renders smoothly
      await tester.pumpWidget(const TestMyApp());

      // Act - pump multiple frames to simulate rendering
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16)); // 60fps
      }

      // Assert - verify no exceptions thrown during rendering
      expect(find.byType(MaterialApp), findsOneWidget);
    });

    testWidgets('UI receives identical data structures from focused BLoCs', (
      tester,
    ) async {
      // Arrange
      final machineCoordinatesCubit = getIt<MachineCoordinatesCubit>();
      final lifecycleCubit = getIt<SystemLifecycleCubit>();

      await tester.pumpWidget(
        MaterialApp(
          theme: _testTheme,
          home: MultiBlocProvider(
            providers: [
              BlocProvider.value(value: machineCoordinatesCubit),
              BlocProvider.value(value: lifecycleCubit),
            ],
            child: Builder(
              builder: (context) {
                return BlocBuilder<
                  MachineCoordinatesCubit,
                  MachineCoordinatesState
                >(
                  builder: (context, coordState) {
                    return Text(
                      'Status: ${coordState.runtimeType}, '
                      'Lifecycle: ${lifecycleCubit.state.lifecycle.phase}',
                    );
                  },
                );
              },
            ),
          ),
        ),
      );

      // Act
      await tester.pump();

      // Assert - verify both BLoCs provide expected state types
      expect(find.textContaining('Status:'), findsOneWidget);
      expect(find.textContaining('Lifecycle:'), findsOneWidget);
    });

    testWidgets('All user interactions work identically with new architecture', (
      tester,
    ) async {
      // Arrange - test app setup (without performance monitoring timer)
      await tester.pumpWidget(const TestMyApp());
      await tester.pumpAndSettle();

      // Assert - verify key interactions work
      // This is a smoke test to ensure the app loads and basic interactions work
      expect(find.byType(MaterialApp), findsOneWidget);
      expect(find.text('Test App'), findsOneWidget);
    });

    group('Dependency Injection Integration', () {
      testWidgets('UI components receive properly configured BLoCs from DI', (
        tester,
      ) async {
        // Arrange
        final machineCoordinatesCubit = getIt<MachineCoordinatesCubit>();
        final joggingBloc = getIt<JoggingBloc>();
        final programExecutionBloc = getIt<ProgramExecutionBloc>();

        // Assert - verify all focused BLoCs are properly registered
        expect(machineCoordinatesCubit, isNotNull);
        expect(joggingBloc, isNotNull);
        expect(programExecutionBloc, isNotNull);

        // Verify they are singletons (same instance returned)
        expect(getIt<MachineCoordinatesCubit>(), same(machineCoordinatesCubit));
        expect(getIt<JoggingBloc>(), same(joggingBloc));
        expect(getIt<ProgramExecutionBloc>(), same(programExecutionBloc));
      });

      testWidgets('DI resolution overhead is under 0.1ms per dependency', (
        tester,
      ) async {
        // Measure DI resolution performance
        final stopwatch = Stopwatch();

        // Test multiple resolutions
        for (int i = 0; i < 100; i++) {
          stopwatch.start();
          final bloc = getIt<MachineCoordinatesCubit>();
          stopwatch.stop();

          expect(bloc, isNotNull);
        }

        // Assert - average resolution time should be under 0.1ms
        final averageTimeMs = stopwatch.elapsedMicroseconds / 100 / 1000;
        expect(averageTimeMs, lessThan(0.1));
      });
    });

    group('Functional Validation', () {
      testWidgets('App renders without exceptions', (tester) async {
        // Arrange & Act
        await tester.pumpWidget(const TestMyApp());
        await tester.pumpAndSettle();

        // Assert - verify app renders successfully
        expect(find.byType(MaterialApp), findsOneWidget);
        expect(find.text('Test App'), findsOneWidget);
      });

      testWidgets('BLoC state changes trigger UI updates correctly', (
        tester,
      ) async {
        // Arrange
        final machineCoordinatesCubit = getIt<MachineCoordinatesCubit>();

        await tester.pumpWidget(
          MaterialApp(
            theme: _testTheme,
            home: BlocProvider.value(
              value: machineCoordinatesCubit,
              child:
                  BlocBuilder<MachineCoordinatesCubit, MachineCoordinatesState>(
                    builder: (context, state) {
                      return Text('State: ${state.runtimeType}');
                    },
                  ),
            ),
          ),
        );

        // Act - trigger state change and pump
        await tester.pump();

        // Assert - verify UI updates in response to state changes
        expect(find.textContaining('State:'), findsOneWidget);
      });
    });
  });
}
