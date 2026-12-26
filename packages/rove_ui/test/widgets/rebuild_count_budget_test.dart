// Count budget tier of §spec:frame-budget-ratchet: widget rebuilds per
// widget type while simulated status reports arrive at 125 Hz and a
// simulated program streams, gated against the committed baseline in
// `.rebuild-budget.json` at the repository root.
//
// The count is exact on any machine, so the gate has no tolerance. A count
// above its baseline is a widened rebuild scope and fails. A count below its
// baseline also fails, so the commit that makes a build cheaper lowers the
// baseline with it. Rewrite the baseline from the measured counts with:
//
//   REBUILD_BUDGET_UPDATE=1 flutter test test/widgets/rebuild_count_budget_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show FakeReportFreshness;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';
import 'package:rove_ui/src/widgets/destinations/destination_card.dart';
import 'package:rove_ui/src/widgets/panels/machine_state/machine_definition_view.dart';

import '../helpers/build_counts.dart';
import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';
import '../helpers/stub_source.dart';
import '../helpers/visualizer_harness.dart';

/// Baseline file, found by walking up from the package directory.
const _baselineFileName = '.rebuild-budget.json';

/// Environment variable that rewrites the baseline from the measured counts.
const _updateEnvVar = 'REBUILD_BUDGET_UPDATE';

/// Status-report rate the budget is measured under (§spec:frame-budget).
const _statusReportHz = 125;

/// Simulated wall-clock length of each scenario.
const _simulatedSeconds = 1;

/// Status reports between two advances of the executing line.
const _reportsPerLine = 5;

/// Length of the simulated program.
const _programLineCount = 2000;

const _reportInterval = Duration(
  microseconds: Duration.microsecondsPerSecond ~/ _statusReportHz,
);

/// Display refresh rate the orbit scenario drives gestures at.
const _displayHz = 120;

const _frameInterval = Duration(
  microseconds: Duration.microsecondsPerSecond ~/ _displayHz,
);

/// Longer than the Visualizer's texture-settling delay.
const _settleDuration = Duration(seconds: 1);

/// Builds per widget type while [run] executes, keyed by type name and
/// sorted.
Future<Map<String, int>> _countBuilds(Future<void> Function() run) async {
  final counts = await countBuilds(run);
  // Widget type names are the budget's keys, so the type's debug name is
  // exactly what the baseline records.
  final named = {for (final e in counts.entries) e.key.toString(): e.value};
  return Map.fromEntries(
    named.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}

String _programContent() => [
  for (var i = 0; i < _programLineCount; i++)
    'G1 X${i % 100}.000 Y${i % 50}.000 F1000',
].join('\n');

/// The editor area under test: [MainView] hosting the G-code overlay, the
/// DRO, and the feed-hold control over a renderer, with a program loaded.
///
/// Real view-model cubits project the mocked source blocs, so a count
/// covers the projections as well as the widgets.
class _EditorArea {
  _EditorArea({required bool running}) {
    file = GCodeFile(
      filename: 'budget.nc',
      content: _programContent(),
      lineCount: _programLineCount,
    );
    final lines = file.content.split('\n');
    lifecycle = StubSource(running ? operationalRunning() : operationalIdle());
    files = StubSource(
      FileManagementState(
        selectedFile: file,
        modalSnapshots: GCodeModalStateTracker.buildSnapshots(lines),
      ),
    );
    execution = StubSource(
      running
          ? ProgramExecutionRunning(
              programFile: file,
              totalCommands: _programLineCount,
              commandsSent: 0,
              commandsAcknowledged: 0,
              startTime: startTime,
              lastUpdate: startTime,
              currentLineIndex: 0,
              programLines: lines,
            )
          : const ProgramExecutionIdle(),
    );
  }

  final startTime = DateTime(2026);
  late final GCodeFile file;
  final coordinates = StubSource<MachineCoordinatesState>(
    const MachineCoordinatesInitial(),
  );
  final performance = StubSource<MachinePerformanceState>(
    const MachinePerformanceInitial(),
  );
  late final StubSource<SystemLifecycleState> lifecycle;
  final fixtures = StubSource<FixtureTableState>(FixtureTableState());
  late final StubSource<FileManagementState> files;
  late final StubSource<ProgramExecutionState> execution;
  final hints = StubSource<InlayHintSettings>(InlayHintSettings.defaults);
  final validation = StubSource<PreRunValidationState>(
    const PreRunValidationIdle(),
  );

  /// Pump the editor area over [renderer], under [wrap]'s providers.
  Future<void> pump(
    WidgetTester tester, {
    required Widget renderer,
    Widget Function(Widget child) wrap = _unwrapped,
  }) async {
    final coordinatesCubit = MockMachineCoordinatesCubit();
    final performanceCubit = MockMachinePerformanceCubit();
    final lifecycleCubit = MockSystemLifecycleCubit();
    final fixtureCubit = MockFixtureTableCubit();
    final fileBloc = MockFileManagementBloc();
    final executionBloc = MockProgramExecutionBloc();
    final hintsCubit = MockInlayHintSettingsCubit();
    final validationCubit = MockPreRunValidationCubit();
    // FeedHoldOverlay reads start availability from the run panel.
    final runJobCubit = MockRunJobPanelCubit();
    StubSource<RunJobViewState>(
      const RunJobViewState(startRefusal: null),
    ).stub(runJobCubit);
    coordinates.stub(coordinatesCubit);
    performance.stub(performanceCubit);
    lifecycle.stub(lifecycleCubit);
    fixtures.stub(fixtureCubit);
    files.stub(fileBloc);
    execution.stub(executionBloc);
    hints.stub(hintsCubit);
    validation.stub(validationCubit);

    final droView = DROViewCubit(
      coordinatesCubit: coordinatesCubit,
      performanceCubit: performanceCubit,
      lifecycleCubit: lifecycleCubit,
      fixtureTableCubit: fixtureCubit,
      freshness: FakeReportFreshness(),
    );
    final overlayView = GCodeOverlayViewCubit(
      fileManagementBloc: fileBloc,
      programExecutionBloc: executionBloc,
      inlayHintSettingsCubit: hintsCubit,
    );
    addTearDown(droView.close);
    addTearDown(overlayView.close);

    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: <ThemeExtension>[
            defaultTestWorkbenchTheme,
            RoveDomainTheme.defaults(),
          ],
        ),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<SystemLifecycleCubit>.value(value: lifecycleCubit),
            BlocProvider<FileManagementBloc>.value(value: fileBloc),
            BlocProvider<ProgramExecutionBloc>.value(value: executionBloc),
            BlocProvider<PreRunValidationCubit>.value(value: validationCubit),
            BlocProvider<RunJobPanelCubit>.value(value: runJobCubit),
            BlocProvider<DROViewCubit>.value(value: droView),
            BlocProvider<GCodeOverlayViewCubit>.value(value: overlayView),
          ],
          child: wrap(Scaffold(body: MainView(child: renderer))),
        ),
      ),
    );
    await tester.pump();
  }

  static Widget _unwrapped(Widget child) => child;
}

/// Program run: status reports move the machine and report the executing
/// line at 125 Hz, each report acknowledges a streamed command, and the
/// executing line advances every [_reportsPerLine] reports. The renderer is
/// a stand-in, so the count isolates the overlays.
Future<Map<String, int>> _programRunScenario(WidgetTester tester) async {
  final area = _EditorArea(running: true);
  await area.pump(tester, renderer: const SizedBox.expand());

  return _countBuilds(() async {
    const reports = _statusReportHz * _simulatedSeconds;
    for (var report = 1; report <= reports; report++) {
      final line = report ~/ _reportsPerLine;
      area.coordinates.emit(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(report * 0.01, report * 0.02, -1.0),
          machinePosition: Point.xyz(report * 0.01, report * 0.02, -11.0),
        ),
      );
      area.performance.emit(
        MachinePerformanceUpdated(
          feedSpindleStatus: const FeedSpindleStatus(
            feedRate: 1000,
            programmedSpindleRpm: 12000,
          ),
          executingLine: LineNumberUpdate(lineNumber: line + 1),
        ),
      );
      final running = area.execution.current as ProgramExecutionRunning;
      area.execution.emit(
        running.copyWith(
          commandsSent: report + 1,
          commandsAcknowledged: report,
          currentLineIndex: line,
          lastUpdate: area.startTime.add(_reportInterval * report),
        ),
      );
      await tester.pump(_reportInterval);
    }
  });
}

/// Orbit and zoom: with a program loaded, the operator drags the 3D view
/// and scrolls to zoom on every display frame. The [Visualizer] renders a
/// stand-in for the 3D view, and its ticker runs every frame as in the app.
Future<Map<String, int>> _orbitScenario(WidgetTester tester) async {
  final area = _EditorArea(running: false);
  final visualizer = VisualizerHarness();
  await area.pump(
    tester,
    renderer: Visualizer(buildView: visualizer.buildView),
    wrap: visualizer.wrap,
  );
  // Let the renderer initialize and its spinner settle.
  await tester.pump(_settleDuration);

  final center = tester.getCenter(find.byType(Visualizer));
  final mouse = TestPointer(2, PointerDeviceKind.mouse);
  tester.binding.handlePointerEvent(mouse.hover(center));

  return _countBuilds(() async {
    final drag = await tester.startGesture(center);
    const frames = _displayHz * _simulatedSeconds;
    for (var frame = 1; frame <= frames; frame++) {
      await drag.moveBy(const Offset(2, 1));
      tester.binding.handlePointerEvent(mouse.scroll(const Offset(0, 1)));
      visualizer.cameraPose = VisualizerHarness.cameraAt(
        azimuthDegrees: 45 + frame * 0.5,
      );
      await tester.pump(_frameInterval);
    }
    await drag.up();
    await tester.pump(_frameInterval);
  });
}

/// Entries in the Configuration panel's simulated machine definition: more
/// than fit in the panel, so a lazy list builds only the visible rows.
const _definitionEntryCount = 120;

/// The sidebar panels under test, each fed by the same simulated telemetry:
/// status reports move the machine and update feed and spindle at 125 Hz,
/// and each report acknowledges a streamed command. The view-model cubits
/// the panels read re-emit with every report, as they do in the app.
class _PanelTelemetry {
  _PanelTelemetry() {
    file = GCodeFile(
      filename: 'budget.nc',
      content: _programContent(),
      lineCount: _programLineCount,
    );
    runJob = StubSource(_runJobAt(0));
    machineState = StubSource(_machineStateAt(coordinates.current));
  }

  final startTime = DateTime(2026);
  late final GCodeFile file;
  final coordinates = StubSource<MachineCoordinatesState>(_coordinatesAt(0));
  final performance = StubSource<MachinePerformanceState>(
    const MachinePerformanceInitial(),
  );
  final lifecycle = StubSource<SystemLifecycleState>(operationalRunning());
  final profile = StubSource<ProfileManagementState>(
    ProfileManagementLoaded(profiles: [_profile], activeProfile: _profile),
  );
  late final StubSource<RunJobViewState> runJob;
  late final StubSource<MachineStatePanelState> machineState;

  static final _profile = MachineProfile(
    id: 'budget',
    name: 'Budget',
    controllerAddress: 'ws://localhost:81',
  );

  static final _definition = MachineDefinition(
    entries: [
      for (var i = 0; i < _definitionEntryCount; i++)
        DefinitionEntry(
          path: 'setting.$i',
          label: 'Setting $i',
          value: '$i.000',
          unit: 'mm',
          group: 'Group ${i ~/ 10}',
          editable: i.isEven,
        ),
    ],
  );

  static MachineCoordinatesState _coordinatesAt(int report) =>
      MachineCoordinatesUpdated(
        workPosition: Point.xyz(report * 0.01, report * 0.02, -1.0),
        machinePosition: Point.xyz(report * 0.01, report * 0.02, -11.0),
        workCoordinateSystem: WorkCoordinateSystem.g54,
      );

  RunJobViewState _runJobAt(int report) => RunJobViewState(
    elapsedObserved: true,
    selectedFile: file,
    programExecutionState: ProgramExecutionRunning(
      programFile: file,
      totalCommands: _programLineCount,
      commandsSent: report + 1,
      commandsAcknowledged: report,
      startTime: startTime,
      lastUpdate: startTime.add(_reportInterval * report),
      currentLineIndex: report ~/ _reportsPerLine,
    ),
  );

  MachineStatePanelState _machineStateAt(MachineCoordinatesState coords) =>
      MachineStatePanelState(
        lifecycle: lifecycle.current,
        coordinates: coords,
        performance: performance.current,
        safety: const MachineSafetyInitial(),
        settings: const SettingsManagementInitial(),
        configuration: const MachineConfigurationInitial(),
        systemInfo: const MachineSystemInfoInitial(),
        definition: _definition,
      );

  /// Pump [panel] under the providers the sidebars read.
  Future<void> pump(WidgetTester tester, Widget panel) async {
    final coordinatesCubit = MockMachineCoordinatesCubit();
    final performanceCubit = MockMachinePerformanceCubit();
    final lifecycleCubit = MockSystemLifecycleCubit();
    final profileBloc = MockProfileManagementBloc();
    final runJobCubit = MockRunJobPanelCubit();
    final machineStateCubit = MockMachineStatePanelCubit();
    coordinates.stub(coordinatesCubit);
    performance.stub(performanceCubit);
    lifecycle.stub(lifecycleCubit);
    profile.stub(profileBloc);
    runJob.stub(runJobCubit);
    machineState.stub(machineStateCubit);

    await pumpWithProviders(
      tester,
      panel,
      coordinatesCubit: coordinatesCubit,
      machinePerformanceCubit: performanceCubit,
      lifecycleCubit: lifecycleCubit,
      profileBloc: profileBloc,
      runJobPanelCubit: runJobCubit,
      machineStatePanelCubit: machineStateCubit,
    );
    await tester.pump();
  }

  /// Stream one simulated second of status reports, counting builds.
  Future<Map<String, int>> run(WidgetTester tester) {
    return _countBuilds(() async {
      const reports = _statusReportHz * _simulatedSeconds;
      for (var report = 1; report <= reports; report++) {
        coordinates.emit(_coordinatesAt(report));
        performance.emit(
          MachinePerformanceUpdated(
            feedSpindleStatus: FeedSpindleStatus(
              feedRate: 1000.0 + report,
              programmedSpindleRpm: 12000,
            ),
            executingLine: LineNumberUpdate(
              lineNumber: report ~/ _reportsPerLine + 1,
            ),
          ),
        );
        runJob.emit(_runJobAt(report));
        machineState.emit(_machineStateAt(coordinates.current));
        await tester.pump(_reportInterval);
      }
    });
  }
}

/// [panel] under 125 Hz telemetry.
Future<Map<String, int>> _panelScenario(
  WidgetTester tester,
  Widget panel,
) async {
  final telemetry = _PanelTelemetry();
  await telemetry.pump(tester, panel);
  return telemetry.run(tester);
}

class _MockSettingsManagementCubit extends MockCubit<SettingsManagementState>
    implements SettingsManagementCubit {}

class _MockMachineSystemInfoCubit extends MockCubit<MachineSystemInfoState>
    implements MachineSystemInfoCubit {}

class _MockPinsSignalsCubit extends MockCubit<PinsSignalsState>
    implements PinsSignalsCubit {}

class _MockPinnedStatusItemsCubit extends MockCubit<PinnedStatusItemsState>
    implements PinnedStatusItemsCubit {}

class _MockPinnedSamplesCubit extends MockCubit<PinnedSamplesState>
    implements PinnedSamplesCubit {}

/// HAL nodes in the simulated Pins & Signals enumeration: a LinuxCNC
/// machine reports hundreds.
const _halNodeCount = 300;

/// The Status panel, focused, under 125 Hz telemetry, through the real
/// view model. Every other report moves the machine, so the position rows
/// change; the reports between change a setting, which moves the panel
/// state but no Status row. Every report also re-emits the performance
/// state with the same content. The Pins & Signals enumeration holds
/// still, as it does between its slow polls.
///
/// Returns the build counts, and through [treeBuilds] the number of source
/// emits the view model built the Status tree for.
Future<Map<String, int>> _statusPanelScenario(
  WidgetTester tester, {
  void Function(int treeBuilds)? treeBuilds,
}) async {
  final lifecycle = StubSource<SystemLifecycleState>(operationalRunning());
  final coordinates = StubSource<MachineCoordinatesState>(
    _PanelTelemetry._coordinatesAt(0),
  );
  const feed = MachinePerformanceUpdated(
    feedSpindleStatus: FeedSpindleStatus(
      feedRate: 1000,
      programmedSpindleRpm: 12000,
    ),
  );
  final performance = StubSource<MachinePerformanceState>(feed);
  final safety = StubSource<MachineSafetyState>(const MachineSafetyInitial());
  final settings = StubSource<SettingsManagementState>(
    const SettingsManagementInitial(),
  );
  final configuration = StubSource<MachineConfigurationState>(
    const MachineConfigurationInitial(),
  );
  final systemInfo = StubSource<MachineSystemInfoState>(
    const MachineSystemInfoInitial(),
  );
  final pins = StubSource<PinsSignalsState>(
    PinsSignalsLoaded([
      for (var i = 0; i < _halNodeCount; i++)
        IntrospectionNode(
          name: 'joint.${i ~/ 10}.pin-$i',
          kind: IntrospectionKind.pin,
          type: IntrospectionType.float,
          direction: IntrospectionDirection.out,
          value: '$i.000',
        ),
    ]),
  );

  final lifecycleCubit = MockSystemLifecycleCubit();
  final coordinatesCubit = MockMachineCoordinatesCubit();
  final performanceCubit = MockMachinePerformanceCubit();
  final safetyCubit = MockMachineSafetyCubit();
  final settingsCubit = _MockSettingsManagementCubit();
  final configurationCubit = MockMachineConfigurationCubit();
  final systemInfoCubit = _MockMachineSystemInfoCubit();
  final pinsCubit = _MockPinsSignalsCubit();
  lifecycle.stub(lifecycleCubit);
  coordinates.stub(coordinatesCubit);
  performance.stub(performanceCubit);
  safety.stub(safetyCubit);
  settings.stub(settingsCubit);
  configuration.stub(configurationCubit);
  systemInfo.stub(systemInfoCubit);
  pins.stub(pinsCubit);

  final pinned = _MockPinnedStatusItemsCubit();
  StubSource(const PinnedStatusItemsState()).stub(pinned);
  final samples = _MockPinnedSamplesCubit();
  StubSource(const PinnedSamplesState()).stub(samples);

  final panel = MachineStatePanelCubit(
    lifecycleCubit: lifecycleCubit,
    coordinatesCubit: coordinatesCubit,
    performanceCubit: performanceCubit,
    safetyCubit: safetyCubit,
    settingsCubit: settingsCubit,
    configurationCubit: configurationCubit,
    systemInfoCubit: systemInfoCubit,
    pinsSignalsCubit: pinsCubit,
    freshness: FakeReportFreshness(),
  );
  addTearDown(panel.close);
  final focus = PanelLifecycleController(initialFocused: true);
  addTearDown(focus.dispose);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        extensions: <ThemeExtension>[
          defaultTestWorkbenchTheme,
          RoveDomainTheme.defaults(),
        ],
      ),
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<MachineStatePanelCubit>.value(value: panel),
            BlocProvider<PinnedStatusItemsCubit>.value(value: pinned),
            BlocProvider<PinnedSamplesCubit>.value(value: samples),
          ],
          child: HierarchicalMachineStateView(lifecycle: focus),
        ),
      ),
    ),
  );
  await tester.pump();

  var sourceEmits = 0;
  final counts = await _countBuilds(() async {
    const reports = _statusReportHz * _simulatedSeconds;
    for (var report = 1; report <= reports; report++) {
      if (report.isEven) {
        coordinates.emit(_PanelTelemetry._coordinatesAt(report));
      } else {
        // A settings change moves the panel state but no Status row.
        settings.emit(
          settings.current is SettingsManagementError
              ? const SettingsManagementInitial()
              : const SettingsManagementError(),
        );
      }
      sourceEmits++;
      performance.emit(
        const MachinePerformanceUpdated(
          feedSpindleStatus: FeedSpindleStatus(
            feedRate: 1000,
            programmedSpindleRpm: 12000,
          ),
        ),
      );
      sourceEmits++;
      await tester.pump(_reportInterval);
    }
  });
  treeBuilds?.call(sourceEmits);
  return counts;
}

/// Console under a message burst: the history is full, and at 125 Hz the
/// controller alternates a new response line, which evicts the oldest, with
/// a repeat that coalesces into it.
Future<Map<String, int>> _consoleBurstScenario(WidgetTester tester) async {
  const retained = ConsoleMessageService.maxConsoleMessages;
  final console = MockConsoleMessageService();
  final changes = StreamController<ConsoleHistoryChange>.broadcast();
  addTearDown(changes.close);
  // The service owns the history and hands out a copy of it, as the
  // service does.
  final history = [
    for (var i = 0; i < retained; i++) ConsoleMessage.fromMachine('line $i'),
  ];
  when(() => console.messages).thenAnswer((_) => List.unmodifiable(history));
  when(() => console.changes).thenAnswer((_) => changes.stream);
  when(() => console.canAcceptInput).thenReturn(true);
  final lifecycleCubit = MockSystemLifecycleCubit();
  StubSource(operationalIdle()).stub(lifecycleCubit);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(extensions: <ThemeExtension>[defaultTestWorkbenchTheme]),
      home: BlocProvider<SystemLifecycleCubit>.value(
        value: lifecycleCubit,
        child: RepositoryProvider<ConsoleMessageService>.value(
          value: console,
          child: const Scaffold(body: Console()),
        ),
      ),
    ),
  );
  await tester.pump();

  return _countBuilds(() async {
    const messages = _statusReportHz * _simulatedSeconds;
    var tail = ConsoleMessage.fromMachine('response 0');
    for (var message = 1; message <= messages; message++) {
      if (message.isOdd) {
        tail = ConsoleMessage.fromMachine('response $message');
        history
          ..add(tail)
          ..removeAt(0);
        changes.add(ConsoleMessageAppended(tail, evicted: 1));
      } else {
        tail = tail.coalesceWith('response $message');
        history[retained - 1] = tail;
        changes.add(ConsoleMessageCoalesced(retained - 1, tail));
      }
      await tester.pump(_reportInterval);
    }
  });
}

File _baselineFile() {
  var dir = Directory.current;
  while (true) {
    final candidate = File('${dir.path}/$_baselineFileName');
    if (candidate.existsSync()) return candidate;
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        '$_baselineFileName not found above ${Directory.current}',
      );
    }
    dir = parent;
  }
}

/// Differences between [measured] and [baseline], one line per widget type.
List<String> _diff(Map<String, int> measured, Map<String, int> baseline) {
  final types = {...measured.keys, ...baseline.keys}.toList()..sort();
  return [
    for (final type in types)
      if ((measured[type] ?? 0) != (baseline[type] ?? 0))
        '  $type: ${measured[type] ?? 0} (baseline ${baseline[type] ?? 0})',
  ];
}

/// Gate [measured] against the baseline recorded for [scenario], or record
/// it when [_updateEnvVar] is set.
void _expectWithinBudget(String scenario, Map<String, int> measured) {
  // Rebuild counting rides a debug-mode hook.
  expect(kDebugMode, isTrue, reason: 'rebuild counting needs debug mode');

  final file = _baselineFile();
  final baseline = (jsonDecode(file.readAsStringSync()) as Map)
      .cast<String, Object?>();
  if (Platform.environment[_updateEnvVar] == '1') {
    baseline[scenario] = measured;
    final sorted = Map.fromEntries(
      baseline.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    );
    const encoder = JsonEncoder.withIndent('  ');
    file.writeAsStringSync('${encoder.convert(sorted)}\n');
    return;
  }

  final recorded = (baseline[scenario] as Map? ?? const {}).cast<String, int>();
  final diff = _diff(measured, recorded);
  if (diff.isEmpty) return;
  final raised = measured.entries.any((e) => e.value > (recorded[e.key] ?? 0));
  fail(
    '$scenario ${raised ? 'exceeds' : 'is below'} its rebuild budget:\n'
    '${diff.join('\n')}\n'
    '${raised ? 'A higher count is a widened rebuild scope: narrow it.' : 'A lower count lowers the baseline in the same commit: rerun with $_updateEnvVar=1 and commit $_baselineFileName.'}',
  );
}

void main() {
  group('§spec:frame-budget-ratchet rebuild count budget', () {
    /// @spec §spec:frame-budget — budgets ratchet: rebuild counts gate CI
    /// @spec §spec:frame-budget-ratchet — count budget under 125 Hz reports
    testWidgets('program run under 125 Hz status reports', (tester) async {
      final measured = await _programRunScenario(tester);
      // The DRO rebuilds on every report, so an empty count means the
      // counting hook measured nothing.
      expect(measured, isNotEmpty, reason: 'the program run counted nothing');
      _expectWithinBudget('programRun', measured);
    });

    /// @spec §spec:frame-budget-ratchet — count budget while orbiting
    testWidgets('orbit and zoom with a program loaded', (tester) async {
      _expectWithinBudget('orbit', await _orbitScenario(tester));
    });

    /// @spec §spec:widget-rebuild-scope — a panel rebuilds only the slices
    /// it renders while status reports arrive
    testWidgets('Configuration panel under 125 Hz status reports', (
      tester,
    ) async {
      _expectWithinBudget(
        'configurationPanel',
        await _panelScenario(tester, const MachineDefinitionView()),
      );
    });

    /// @spec §spec:widget-rebuild-scope — the Status panel rebuilds only
    /// for a report that changes its rows
    testWidgets('Status panel under 125 Hz status reports', (tester) async {
      final measured = await _statusPanelScenario(tester);
      expect(measured, isNotEmpty, reason: 'the reports reached nothing');
      _expectWithinBudget('statusPanel', measured);
    });

    testWidgets('Run Job sidebar under 125 Hz status reports', (tester) async {
      _expectWithinBudget(
        'runJobSidebar',
        await _panelScenario(tester, const RunJob()),
      );
    });

    testWidgets('console under a 125 Hz message burst', (tester) async {
      final measured = await _consoleBurstScenario(tester);
      // The scrollback rebuilds with every message, so an empty count means
      // the burst reached nothing.
      expect(measured, isNotEmpty, reason: 'the burst counted nothing');
      _expectWithinBudget('consoleBurst', measured);
    });

    testWidgets('Workpiece Setup sidebar under 125 Hz status reports', (
      tester,
    ) async {
      _expectWithinBudget(
        'workpieceSetupSidebar',
        await _panelScenario(tester, const WorkpieceSetup()),
      );
    });

    testWidgets('destination card under 125 Hz status reports', (tester) async {
      _expectWithinBudget(
        'destinationCard',
        await _panelScenario(
          tester,
          SingleChildScrollView(
            child: DestinationCard(
              destination: WellKnownDestination.withDefaults(
                WellKnownDestinationKind.toolSetter,
              ),
              onEnabledChanged: (_) {},
              onLabelChanged: (_) {},
              onCoordinatesChanged: (_) {},
            ),
          ),
        ),
      );
    });
  });
}
