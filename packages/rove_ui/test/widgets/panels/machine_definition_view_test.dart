import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as gx show Axis;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/src/widgets/panels/machine_state/machine_definition_view.dart';
import 'package:workbench_shell/workbench_shell.dart';

class _MockPanelCubit extends MockCubit<MachineStatePanelState>
    implements MachineStatePanelCubit {}

class _MockConfigurationUseCase extends Mock
    implements ConfigurationManagementUseCase {}

class _MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

MachineStatePanelState _stateWith(MachineDefinition definition) {
  return MachineStatePanelState(
    lifecycle: SystemLifecycleState(SystemLifecycle.disconnected()),
    coordinates: const MachineCoordinatesInitial(),
    performance: const MachinePerformanceInitial(),
    safety: const MachineSafetyInitial(),
    settings: const SettingsManagementInitial(),
    configuration: MachineConfigurationUpdated(
      configuration: MachineConfiguration(),
      definition: definition,
    ),
    systemInfo: const MachineSystemInfoInitial(),
    // The panel renders the composed definition the cubit exposes
    // (grbl `$ES` tree joined to axis fields), not configuration.definition.
    definition: definition,
  );
}

Future<void> _pump(
  WidgetTester tester,
  MachineDefinition definition, {
  ConfigurationManagementUseCase? useCase,
}) async {
  final cubit = _MockPanelCubit();
  when(() => cubit.state).thenReturn(_stateWith(definition));

  final theme = WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  );

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: <ThemeExtension>[theme]),
      home: RepositoryProvider<ConfigurationManagementUseCase>.value(
        value: useCase ?? _MockConfigurationUseCase(),
        child: BlocProvider<MachineStatePanelCubit>.value(
          value: cubit,
          child: const Scaffold(body: MachineDefinitionView()),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() {
    registerFallbackValue(
      const DefinitionEntry(path: 'p', label: 'l', value: 'v', group: 'g'),
    );
    registerFallbackValue(const SettingsRequestCommand());
  });

  group('MachineDefinitionView', () {
    testWidgets('renders LinuxCNC read-only entries with catalog labels', (
      tester,
    ) async {
      const entries = [
        DefinitionEntry(
          path: 'AXIS_X.MAX_VELOCITY',
          label: 'X-axis maximum velocity',
          value: '6000.000',
          unit: 'mm/min',
          group: 'Axis',
        ),
        DefinitionEntry(
          path: 'AXIS_X.MAX_LIMIT',
          label: 'X-axis travel',
          value: '1235.000',
          unit: 'mm',
          group: 'Axis',
        ),
      ];
      final definition = MachineDefinition(
        axisMaxRates: {gx.Axis.x: 6000.0},
        axisMaxTravels: {gx.Axis.x: 1235.0},
        entries: entries,
      );

      await _pump(tester, definition);

      expect(find.text('X-axis maximum velocity'), findsOneWidget);
      expect(find.text('X-axis travel'), findsOneWidget);
      // Value and unit render in separate (aligned) columns.
      expect(find.text('6000.000'), findsOneWidget);
      expect(find.text('mm/min'), findsOneWidget);
      // No edit affordance for read-only LinuxCNC entries.
      expect(find.byIcon(Icons.edit), findsNothing);
    });

    testWidgets('grbl editable entries expose an edit affordance', (
      tester,
    ) async {
      final definition = MachineDefinition(
        axisMaxRates: {gx.Axis.x: 5000.0},
        entries: const [
          DefinitionEntry(
            path: r'$110',
            label: 'X-axis maximum rate',
            value: '5000.000',
            unit: 'mm/min',
            group: 'Axis',
            editable: true,
          ),
        ],
      );

      await _pump(tester, definition);

      expect(find.text('X-axis maximum rate'), findsOneWidget);
      expect(find.byIcon(Icons.edit), findsOneWidget);
    });

    testWidgets('applying an edit writes the entry through the use case and '
        'reports the outcome', (tester) async {
      const entry = DefinitionEntry(
        path: r'$110',
        settingId: 110,
        label: 'X-axis maximum rate',
        value: '5000.000',
        unit: 'mm/min',
        group: 'Axis',
        editable: true,
        requiresIdle: true,
      );
      final useCase = _MockConfigurationUseCase();
      when(
        () => useCase.updateSetting(
          entry: any(named: 'entry'),
          value: any(named: 'value'),
        ),
      ).thenAnswer(
        (_) async => const Result.success(
          ConfigurationResult(description: r'Update $110 to "6000"'),
        ),
      );

      await _pump(
        tester,
        MachineDefinition(
          axisMaxRates: {gx.Axis.x: 5000.0},
          entries: const [entry],
        ),
        useCase: useCase,
      );
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '6000');
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      verify(
        () => useCase.updateSetting(entry: entry, value: '6000'),
      ).called(1);
      expect(find.text(r'Update $110 to "6000"'), findsOneWidget);
    });

    /// @spec §spec:state-management — the write is judged against the
    /// machine's state when Apply is pressed
    testWidgets('a run that starts while the dialog is open refuses a '
        'setting that needs an idle machine', (tester) async {
      const entry = DefinitionEntry(
        path: r'$110',
        settingId: 110,
        label: 'X-axis maximum rate',
        value: '5000.000',
        unit: 'mm/min',
        group: 'Axis',
        editable: true,
        requiresIdle: true,
      );
      final repository = _MockCommunicationRepository();
      when(() => repository.canCarryText(any())).thenReturn(true);
      when(() => repository.sendCommand(any())).thenAnswer((_) async => true);
      var lifecycle = SystemLifecycle.operational();
      final useCase = ConfigurationManagementUseCase(
        repository,
        readLifecycle: () => lifecycle,
      );

      await _pump(
        tester,
        MachineDefinition(
          axisMaxRates: {gx.Axis.x: 5000.0},
          entries: const [entry],
        ),
        useCase: useCase,
      );
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '6000');

      lifecycle = SystemLifecycle.operational(
        activityState: const ActivityExecuting(
          context: ExecutionContext.program,
        ),
      );
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      verifyNever(() => repository.sendCommand(any()));
      expect(
        find.text(
          'X-axis maximum rate can only be changed when idle. Wait for the '
          'machine to stop, then apply it again.',
        ),
        findsOneWidget,
      );
    });

    /// @spec §spec:grblhal-message-routing — a value the wire cannot carry
    /// is rejected inline, before anything is sent
    testWidgets('a value the wire cannot carry is rejected in the dialog', (
      tester,
    ) async {
      const entry = DefinitionEntry(
        path: r'$73',
        settingId: 73,
        label: 'Wi-Fi password',
        value: 'secret',
        group: 'Network',
        editable: true,
      );
      const refusal =
          "Wi-Fi password can't contain !, ? or ~, or a control character. "
          'Choose a value without them.';
      final useCase = _MockConfigurationUseCase();
      when(() => useCase.valueRefusal(entry, any())).thenAnswer(
        (invocation) =>
            (invocation.positionalArguments[1] as String).contains('!')
            ? refusal
            : null,
      );

      await _pump(
        tester,
        MachineDefinition(entries: const [entry]),
        useCase: useCase,
      );
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'pass!word');
      await tester.pump();

      expect(find.text(refusal), findsOneWidget);
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      verifyNever(
        () => useCase.updateSetting(
          entry: any(named: 'entry'),
          value: any(named: 'value'),
        ),
      );

      await tester.enterText(find.byType(TextField), 'password');
      await tester.pump();
      expect(find.text(refusal), findsNothing);
    });

    testWidgets('empty definition shows a placeholder', (tester) async {
      await _pump(tester, MachineDefinition());

      expect(find.byIcon(Icons.edit), findsNothing);
      expect(find.textContaining('Connect'), findsOneWidget);
    });
  });
}
