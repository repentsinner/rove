import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

// ── Mocks ──────────────────────────────────────────────────────────────

class MockOverrideService extends Mock implements OverrideService {}

class MockFileManagementBloc
    extends MockBloc<FileManagementEvent, FileManagementState>
    implements FileManagementBloc {}

class MockProgramExecutionBloc
    extends MockBloc<ProgramExecutionEvent, ProgramExecutionState>
    implements ProgramExecutionBloc {}

class MockMachinePerformanceCubit extends MockCubit<MachinePerformanceState>
    implements MachinePerformanceCubit {}

class MockSystemLifecycleCubit extends MockCubit<SystemLifecycleState>
    implements SystemLifecycleCubit {}

class MockPreRunValidationCubit extends MockCubit<PreRunValidationState>
    implements PreRunValidationCubit {}

class MockRunJobPanelCubit extends MockCubit<RunJobViewState>
    implements RunJobPanelCubit {}

// ── Fallback values ────────────────────────────────────────────────────

final _testWorkbenchTheme = WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);
final _testTheme = ThemeData(extensions: <ThemeExtension>[_testWorkbenchTheme]);

/// The capabilities the three override rows read.
const _overrides = {
  MachineCapability.canOverrideFeed,
  MachineCapability.canOverrideRapid,
  MachineCapability.canOverrideSpindle,
};

void main() {
  late MockOverrideService mockOverrideService;
  late MockFileManagementBloc mockFileManagementBloc;
  late MockProgramExecutionBloc mockProgramExecutionBloc;
  late MockMachinePerformanceCubit mockPerformanceCubit;
  late MockSystemLifecycleCubit mockLifecycleCubit;
  late MockPreRunValidationCubit mockValidationCubit;
  late MockRunJobPanelCubit mockRunJobCubit;

  setUpAll(() {
    registerFallbackValue(FeedOverrideAction.reset);
    registerFallbackValue(RapidOverrideAction.reset);
    registerFallbackValue(SpindleOverrideAction.reset);
  });

  setUp(() {
    mockOverrideService = MockOverrideService();
    mockFileManagementBloc = MockFileManagementBloc();
    mockProgramExecutionBloc = MockProgramExecutionBloc();
    mockPerformanceCubit = MockMachinePerformanceCubit();
    mockLifecycleCubit = MockSystemLifecycleCubit();
    mockValidationCubit = MockPreRunValidationCubit();
    mockRunJobCubit = MockRunJobPanelCubit();

    // Default states
    when(
      () => mockValidationCubit.state,
    ).thenReturn(const PreRunValidationIdle());
    when(
      () => mockValidationCubit.stream,
    ).thenAnswer((_) => const Stream.empty());
    when(() => mockFileManagementBloc.state).thenReturn(FileManagementState());
    when(
      () => mockProgramExecutionBloc.state,
    ).thenReturn(const ProgramExecutionInitial());
    when(
      () => mockPerformanceCubit.state,
    ).thenReturn(const MachinePerformanceInitial());
    // Operational so override buttons are enabled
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

    // RunJobPanelCubit default: idle, no file, every override offered
    when(() => mockRunJobCubit.state).thenReturn(
      const RunJobViewState(capabilities: _overrides, startRefusal: null),
    );

    // Default service stubs (void return type)
    when(() => mockOverrideService.adjustFeedOverride(any())).thenReturn(null);
    when(() => mockOverrideService.adjustRapidOverride(any())).thenReturn(null);
    when(
      () => mockOverrideService.adjustSpindleOverride(any()),
    ).thenReturn(null);
  });

  Widget buildSubject() {
    return MaterialApp(
      theme: _testTheme,
      home: Scaffold(
        body: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<OverrideService>.value(
              value: mockOverrideService,
            ),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<FileManagementBloc>.value(
                value: mockFileManagementBloc,
              ),
              BlocProvider<ProgramExecutionBloc>.value(
                value: mockProgramExecutionBloc,
              ),
              BlocProvider<MachinePerformanceCubit>.value(
                value: mockPerformanceCubit,
              ),
              BlocProvider<SystemLifecycleCubit>.value(
                value: mockLifecycleCubit,
              ),
              BlocProvider<PreRunValidationCubit>.value(
                value: mockValidationCubit,
              ),
              BlocProvider<RunJobPanelCubit>.value(value: mockRunJobCubit),
            ],
            child: const RunJob(),
          ),
        ),
      ),
    );
  }

  /// Ensure the test surface is tall enough for all RunJob content.
  void ensureTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  group('Override controls', () {
    testWidgets('displays "--%" when no override data available', (
      tester,
    ) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // Three "--%" labels (feed, rapid, spindle)
      expect(find.text('--%'), findsNWidgets(3));
    });

    testWidgets('displays machine-reported override values', (tester) async {
      ensureTallSurface(tester);
      when(() => mockPerformanceCubit.state).thenReturn(
        const MachinePerformanceUpdated(
          overrides: OverrideStatus(
            feedOverride: 110,
            rapidsOverride: 50,
            spindleOverride: 90,
          ),
        ),
      );

      await tester.pumpWidget(buildSubject());

      expect(find.text('110%'), findsOneWidget);
      expect(find.text('50%'), findsAtLeastNWidgets(1));
      expect(find.text('90%'), findsOneWidget);
    });

    testWidgets('feed +10% button dispatches coarseIncrease', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // The feed row has a "++" button (coarse increase)
      // Find all "++" buttons - first one is feed
      final plusPlusButtons = find.text('++');
      expect(plusPlusButtons, findsNWidgets(2)); // feed and spindle
      await tester.tap(plusPlusButtons.first);
      await tester.pumpAndSettle();

      verify(
        () => mockOverrideService.adjustFeedOverride(.coarseIncrease),
      ).called(1);
    });

    testWidgets('feed -10% button dispatches coarseDecrease', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // The "--" buttons: first is feed, second is spindle
      final minusMinusButtons = find.text('--');
      expect(minusMinusButtons, findsNWidgets(2));
      await tester.tap(minusMinusButtons.first);
      await tester.pumpAndSettle();

      verify(
        () => mockOverrideService.adjustFeedOverride(.coarseDecrease),
      ).called(1);
    });

    testWidgets('rapid 50% button dispatches half', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // Rapid row has "25%", "50%", "100%" buttons
      // "50%" appears as a button label in the rapid row
      // There may be other "50%" text if override is reported as 50%,
      // but with initial state (no data) only the button label exists.
      final fiftyPercentButton = find.widgetWithText(FilledButton, '50%');
      expect(fiftyPercentButton, findsOneWidget);
      await tester.tap(fiftyPercentButton);
      await tester.pumpAndSettle();

      verify(() => mockOverrideService.adjustRapidOverride(.half)).called(1);
    });

    testWidgets('rapid 25% button dispatches quarter', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      final quarterButton = find.widgetWithText(FilledButton, '25%');
      expect(quarterButton, findsOneWidget);
      await tester.tap(quarterButton);
      await tester.pumpAndSettle();

      verify(() => mockOverrideService.adjustRapidOverride(.quarter)).called(1);
    });

    testWidgets('rapid 100% button dispatches reset', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      final fullButton = find.widgetWithText(FilledButton, '100%');
      expect(fullButton, findsOneWidget);
      await tester.tap(fullButton);
      await tester.pumpAndSettle();

      verify(() => mockOverrideService.adjustRapidOverride(.reset)).called(1);
    });

    testWidgets('spindle +1% button dispatches fineIncrease', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // "+" buttons: first is feed, second is spindle
      final plusButtons = find.widgetWithText(FilledButton, '+');
      expect(plusButtons, findsNWidgets(2));
      await tester.tap(plusButtons.last); // spindle is the second one
      await tester.pumpAndSettle();

      verify(
        () => mockOverrideService.adjustSpindleOverride(.fineIncrease),
      ).called(1);
    });

    testWidgets('feed Reset button dispatches reset', (tester) async {
      ensureTallSurface(tester);
      await tester.pumpWidget(buildSubject());

      // "Reset" buttons: first is feed, second is spindle
      final resetButtons = find.widgetWithText(FilledButton, 'Reset');
      expect(resetButtons, findsNWidgets(2));
      await tester.tap(resetButtons.first);
      await tester.pumpAndSettle();

      verify(() => mockOverrideService.adjustFeedOverride(.reset)).called(1);
    });

    /// @spec §spec:capability-provenance — each override row takes its
    /// enabled state from its own capability
    group('each row reads its own capability', () {
      /// Every filled button of the panel in order, as its label and
      /// whether it is enabled.
      List<(String?, bool)> buttons() => [
        for (final element in find.byType(FilledButton).evaluate())
          (
            find
                .descendant(
                  of: find.byElementPredicate((e) => e == element),
                  matching: find.byType(Text),
                )
                .evaluate()
                .map((e) => (e.widget as Text).data)
                .firstOrNull,
            (element.widget as FilledButton).onPressed != null,
          ),
      ];

      /// Whether each of the [count] buttons from [start] is enabled.
      List<bool> row(List<(String?, bool)> all, int start, int count) => [
        for (final (_, enabled) in all.sublist(start, start + count)) enabled,
      ];

      // The feed row leads with "--", the rapid row with "25%", and the
      // spindle row with the second "--".
      const feedButtons = 5;
      const rapidButtons = 3;
      const spindleButtons = 5;

      for (final capability in _overrides) {
        testWidgets('without ${capability.name}, its row alone is '
            'disabled', (tester) async {
          ensureTallSurface(tester);
          when(() => mockRunJobCubit.state).thenReturn(
            RunJobViewState(
              capabilities: _overrides.difference({capability}),
              startRefusal: null,
            ),
          );
          await tester.pumpWidget(buildSubject());

          final all = buttons();
          final labels = [for (final (label, _) in all) label];
          final feed = row(all, labels.indexOf('--'), feedButtons);
          final rapid = row(all, labels.indexOf('25%'), rapidButtons);
          final spindle = row(all, labels.lastIndexOf('--'), spindleButtons);

          expect(
            feed,
            everyElement(capability != MachineCapability.canOverrideFeed),
          );
          expect(
            rapid,
            everyElement(capability != MachineCapability.canOverrideRapid),
          );
          expect(
            spindle,
            everyElement(capability != MachineCapability.canOverrideSpindle),
          );
        });
      }

      testWidgets('with no capability, no override button is enabled', (
        tester,
      ) async {
        ensureTallSurface(tester);
        when(
          () => mockRunJobCubit.state,
        ).thenReturn(const RunJobViewState(startRefusal: null));
        await tester.pumpWidget(buildSubject());

        for (final label in ['--', '-', 'Reset', '+', '++', '25%', '50%']) {
          for (final button in tester.widgetList<FilledButton>(
            find.widgetWithText(FilledButton, label),
          )) {
            expect(button.onPressed, isNull, reason: label);
          }
        }
      });
    });
  });
}
