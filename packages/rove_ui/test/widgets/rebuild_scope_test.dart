// Verifies §spec:widget-rebuild-scope Widget Rebuild Scope: leaf widgets extracted from
// the status bar, DRO, and run-job action panel subscribe to
// per-slice `BlocSelector`s so an unrelated state change no longer
// rebuilds sibling leaves.
//
// The tests assert element identity: if a leaf's `BlocSelector` slice
// is unchanged across an emission, Flutter must reuse the same Element
// (the framework's `canUpdate` contract). A changed element means the
// leaf rebuilt — which is exactly what we're trying to suppress.

import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';
import 'package:rove_ui/src/views/viewport_overlays.dart'
    show ViewportTopInset, ViewportTopInsetScope;

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';
import '../helpers/stub_source.dart';

class _MockUserTasksCubit extends MockCubit<List<UserTask>>
    implements UserTasksCubit {}

WorkbenchTheme _theme() => WorkbenchTheme.fromVscodeColorMap(
  const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
);

void main() {
  group('§spec:widget-rebuild-scope StatusBar leaf-widget rebuild scope', () {
    testWidgets('performance-only tick does not rebuild the connection leaf', (
      tester,
    ) async {
      final userTasks = _MockUserTasksCubit();
      when(() => userTasks.state).thenReturn(const <UserTask>[]);
      when(
        () => userTasks.stream,
      ).thenAnswer((_) => const Stream<List<UserTask>>.empty());

      final statusBar = MockStatusBarViewCubit();
      final source = StubSource(
        const StatusBarViewState(
          phase: SystemPhase.operational,
          isOperational: true,
          deviceInfo: 'grblHAL v1.1f',
          performanceDisplayText: '125 Hz',
        ),
      )..stub(statusBar);
      addTearDown(source.close);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension>[_theme(), RoveDomainTheme.defaults()],
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<UserTasksCubit>.value(value: userTasks),
              BlocProvider<StatusBarViewCubit>.value(value: statusBar),
            ],
            child: const Scaffold(body: StatusBar()),
          ),
        ),
      );

      final connectionTextFinder = find.text('grblHAL v1.1f');
      final performanceTextFinder = find.text('125 Hz');
      expect(connectionTextFinder, findsOneWidget);
      expect(performanceTextFinder, findsOneWidget);

      final connectionElementBefore = tester.element(connectionTextFinder);

      // Emit a perf-only change. phase/deviceInfo are unchanged so
      // the connection leaf's selected slice equals the prior value
      // — the framework must not rebuild it.
      source.emit(
        const StatusBarViewState(
          phase: SystemPhase.operational,
          isOperational: true,
          deviceInfo: 'grblHAL v1.1f',
          performanceLevel: PerformanceLevel.poor,
          performanceDisplayText: '42 Hz',
        ),
      );
      await tester.pump();

      // The performance leaf re-rendered the new text.
      expect(find.text('42 Hz'), findsOneWidget);

      // Connection leaf element identity preserved — BlocSelector
      // suppressed its rebuild.
      final connectionElementAfter = tester.element(find.text('grblHAL v1.1f'));
      expect(
        identical(connectionElementBefore, connectionElementAfter),
        isTrue,
        reason:
            'Connection leaf rebuilt on a performance-only change — '
            'BlocSelector slicing is not effective',
      );
    });
  });

  /// @spec §spec:performance-indicator — disclosure by level, and every
  /// figure on hover
  group('StatusBar performance indicator', () {
    Future<StubSource<StatusBarViewState>> pump(
      WidgetTester tester,
      StatusBarViewState state,
    ) async {
      final userTasks = _MockUserTasksCubit();
      when(() => userTasks.state).thenReturn(const <UserTask>[]);
      when(
        () => userTasks.stream,
      ).thenAnswer((_) => const Stream<List<UserTask>>.empty());
      final statusBar = MockStatusBarViewCubit();
      final source = StubSource(state)..stub(statusBar);
      addTearDown(source.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            extensions: <ThemeExtension>[_theme(), RoveDomainTheme.defaults()],
          ),
          home: MultiBlocProvider(
            providers: [
              BlocProvider<UserTasksCubit>.value(value: userTasks),
              BlocProvider<StatusBarViewCubit>.value(value: statusBar),
            ],
            child: const Scaffold(body: StatusBar()),
          ),
        ),
      );
      return source;
    }

    testWidgets('a healthy gauge has no text and shows its figures on hover', (
      tester,
    ) async {
      final source = await pump(
        tester,
        const StatusBarViewState(performanceDetails: 'Frame rate: 60 FPS'),
      );
      final gauge = find.byIcon(Symbols.speed_rounded);
      expect(gauge, findsOneWidget);
      expect(find.textContaining('FPS'), findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(gauge));
      await tester.pumpAndSettle();
      expect(find.textContaining('60 FPS', findRichText: true), findsOneWidget);

      // The figures keep up while the pointer rests there.
      source.emit(
        const StatusBarViewState(performanceDetails: 'Frame rate: 59 FPS'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('59 FPS', findRichText: true), findsOneWidget);
    });

    testWidgets('a new hover figure does not rebuild the gauge', (
      tester,
    ) async {
      final source = await pump(
        tester,
        const StatusBarViewState(performanceDetails: 'Frame rate: 60 FPS'),
      );
      Widget item() => tester.widget(
        find.ancestor(
          of: find.byIcon(Symbols.speed_rounded),
          matching: find.byType(WorkbenchStatusBarItem),
        ),
      );
      final before = item();
      source.emit(
        const StatusBarViewState(performanceDetails: 'Frame rate: 59 FPS'),
      );
      await tester.pump();
      expect(item(), same(before));
    });
  });

  group('§spec:widget-rebuild-scope DRO leaf-widget rebuild scope', () {
    testWidgets(
      'feed/spindle tick does not rebuild WPos/MPos coordinate leaves',
      (tester) async {
        final dro = MockDROViewCubit();
        final source = StubSource(
          DROViewState(
            isOperational: true,
            hasPerformanceData: true,
            feedRate: 1000,
            spindleRpm: 12000,
            workPosition: Point.xyz(1.0, 2.0, 3.0),
            machinePosition: Point.xyz(10.0, 20.0, 30.0),
            wcsLabel: 'G54',
          ),
        )..stub(dro);
        addTearDown(source.close);

        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: <ThemeExtension>[_theme()]),
            home: BlocProvider<DROViewCubit>.value(
              value: dro,
              child: const Scaffold(body: DRODisplay()),
            ),
          ),
        );

        Finder wPosFinder() => find.byWidgetPredicate(
          (w) =>
              w is Text &&
              (w.data ?? '').contains('WPos (G54)') &&
              (w.data ?? '').contains('1.000'),
        );
        Finder mPosFinder() => find.byWidgetPredicate(
          (w) =>
              w is Text &&
              (w.data ?? '').contains('MPos') &&
              (w.data ?? '').contains('10.000'),
        );

        expect(wPosFinder(), findsOneWidget);
        expect(mPosFinder(), findsOneWidget);

        final wPosElementBefore = tester.element(wPosFinder());
        final mPosElementBefore = tester.element(mPosFinder());

        // Feed/spindle-only change — positions unchanged.
        source.emit(
          DROViewState(
            isOperational: true,
            hasPerformanceData: true,
            feedRate: 1500,
            spindleRpm: 15000,
            workPosition: Point.xyz(1.0, 2.0, 3.0),
            machinePosition: Point.xyz(10.0, 20.0, 30.0),
            wcsLabel: 'G54',
          ),
        );
        await tester.pump();

        expect(
          identical(wPosElementBefore, tester.element(wPosFinder())),
          isTrue,
          reason:
              'WPos row rebuilt on a feed/spindle-only change — '
              'BlocSelector slicing is not effective',
        );
        expect(
          identical(mPosElementBefore, tester.element(mPosFinder())),
          isTrue,
          reason:
              'MPos row rebuilt on a feed/spindle-only change — '
              'BlocSelector slicing is not effective',
        );
      },
    );

    testWidgets('MPos-only tick does not rebuild the WPos row', (tester) async {
      final dro = MockDROViewCubit();
      final source = StubSource(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(1.0, 2.0, 3.0),
          machinePosition: Point.xyz(10.0, 20.0, 30.0),
          wcsLabel: 'G54',
        ),
      )..stub(dro);
      addTearDown(source.close);

      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: <ThemeExtension>[_theme()]),
          home: BlocProvider<DROViewCubit>.value(
            value: dro,
            child: const Scaffold(body: DRODisplay()),
          ),
        ),
      );

      Finder wPosFinder() => find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data ?? '').contains('WPos (G54)') &&
            (w.data ?? '').contains('1.000'),
      );
      final wPosElementBefore = tester.element(wPosFinder());

      source.emit(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(1.0, 2.0, 3.0),
          machinePosition: Point.xyz(11.0, 21.0, 31.0),
          wcsLabel: 'G54',
        ),
      );
      await tester.pump();

      // New MPos value rendered.
      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data ?? '').contains('11.000'),
        ),
        findsOneWidget,
      );

      // WPos element unchanged.
      expect(
        identical(wPosElementBefore, tester.element(wPosFinder())),
        isTrue,
        reason:
            'WPos row rebuilt on an MPos-only change — '
            'BlocSelector slicing is not effective',
      );
    });
  });

  group('§spec:widget-rebuild-scope MainView overlay repaint boundaries', () {
    /// The nearest repaint boundary that paints [finder]'s render object.
    RenderObject boundaryOf(WidgetTester tester, Finder finder) {
      RenderObject? node = tester.renderObject(finder);
      while (node != null && !node.isRepaintBoundary) {
        node = node.parent;
      }
      return node!;
    }

    /// The first layer [boundary] painted. Repainting a boundary replaces
    /// its layers, so an unchanged first layer means it did not repaint.
    /// The boundary's paint counters also tick when only its parent
    /// paints, so they cannot tell the two apart.
    Layer? paintedLayer(RenderObject boundary) =>
        boundary.debugLayer?.firstChild;

    testWidgets('a DRO tick repaints neither the G-code overlay nor the '
        'floating controls', (tester) async {
      final file = GCodeFile(
        filename: 'test.nc',
        content: 'G0 X0 Y0\nG1 X10 Y10 F1000\nM6 T1\n',
        lineCount: 3,
      );
      final fileState = FileManagementState(selectedFile: file);
      final files = MockFileManagementBloc();
      when(() => files.state).thenReturn(fileState);
      when(() => files.stream).thenAnswer((_) => const Stream.empty());
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        projectOverlayView(
          fileState: fileState,
          executionState: const ProgramExecutionIdle(),
          hintSettings: InlayHintSettings.defaults,
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final dro = MockDROViewCubit();
      final source = StubSource(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(1.0, 2.0, 3.0),
          machinePosition: Point.xyz(10.0, 20.0, 30.0),
          wcsLabel: 'G54',
        ),
      )..stub(dro);
      addTearDown(source.close);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpWithProviders(
        tester,
        BlocProvider<DROViewCubit>.value(
          value: dro,
          child: const MainView(child: SizedBox.expand()),
        ),
        fileManagementBloc: files,
        gCodeOverlayViewCubit: overlayView,
      );
      // Run the first frame's follow-up frame so the layers captured below
      // reflect the DRO tick alone.
      await tester.pump();

      final droBoundary = boundaryOf(tester, find.byType(DRODisplay));
      final overlayBoundary = boundaryOf(tester, find.byType(GCodeOverlay));
      final controlsBoundary = boundaryOf(tester, find.byType(FeedHoldOverlay));
      expect(droBoundary, isNot(same(overlayBoundary)));
      expect(droBoundary, isNot(same(controlsBoundary)));
      expect(overlayBoundary, isNot(same(controlsBoundary)));

      final droLayer = paintedLayer(droBoundary);
      final overlayLayer = paintedLayer(overlayBoundary);
      final controlsLayer = paintedLayer(controlsBoundary);

      source.emit(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(1.5, 2.0, 3.0),
          machinePosition: Point.xyz(10.5, 20.0, 30.0),
          wcsLabel: 'G54',
        ),
      );
      // Deliver the stream event before the frame, so this one pump both
      // rebuilds and paints the DRO.
      await Future<void>.value();
      await tester.pump();

      expect(
        find.byWidgetPredicate(
          (w) => w is Text && (w.data ?? '').contains('10.500'),
        ),
        findsOneWidget,
      );

      expect(paintedLayer(droBoundary), isNot(same(droLayer)));
      expect(
        paintedLayer(overlayBoundary),
        same(overlayLayer),
        reason: 'a DRO tick repainted the G-code overlay',
      );
      expect(
        paintedLayer(controlsBoundary),
        same(controlsLayer),
        reason: 'a DRO tick repainted the floating controls',
      );
    });

    /// @spec §spec:viewport-overlays — the cube stays below the controls over the view
    testWidgets('the DRO reports its inset without scheduling a build '
        'during layout', (tester) async {
      final dro = MockDROViewCubit();
      final source = StubSource(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(1.0, 2.0, 3.0),
          machinePosition: Point.xyz(10.0, 20.0, 30.0),
          wcsLabel: 'G54',
        ),
      )..stub(dro);
      addTearDown(source.close);

      ViewportTopInset? inset;
      await pumpWithProviders(
        tester,
        BlocProvider<DROViewCubit>.value(
          value: dro,
          // Reads the inset as the visualizer does.
          child: MainView(
            child: Builder(
              builder: (context) {
                inset = ViewportTopInsetScope.maybeOf(context);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(inset?.value, greaterThan(0));
    });
  });

  group('§spec:widget-rebuild-scope G-code overlay rebuild scope', () {
    const lineCount = 30;
    const visibleLines = 10;
    const lineHeight = 20.0;
    const verticalPadding = 16.0;

    testWidgets('an active-line move rebuilds only the lines it changes', (
      tester,
    ) async {
      final file = GCodeFile(
        filename: 'test.nc',
        content: [for (var i = 0; i < lineCount; i++) 'G1 X$i'].join('\n'),
        lineCount: lineCount,
      );
      final fileState = FileManagementState(selectedFile: file);
      ProgramExecutionRunning running(int line) => ProgramExecutionRunning(
        programFile: file,
        totalCommands: lineCount,
        commandsSent: line + 1,
        commandsAcknowledged: line,
        startTime: DateTime(2026),
        lastUpdate: DateTime(2026),
        currentLineIndex: line,
        programLines: file.content.split('\n'),
      );

      final overlayView = MockGCodeOverlayViewCubit();
      final source = StubSource(
        projectOverlayView(fileState: fileState, executionState: running(15)),
      )..stub(overlayView);
      addTearDown(source.close);

      await pumpWithProviders(
        tester,
        const SizedBox(
          height: visibleLines * lineHeight + verticalPadding,
          child: GCodeOverlay(),
        ),
        gCodeOverlayViewCubit: overlayView,
      );

      // Line 13 sits in the window's history with the active line on 16
      // and on 17. It is active in neither, and its opacity is applied
      // around the row, so the row is unchanged by the move.
      Finder overlayText(String text) => find.text(text, findRichText: true);
      final steadyBefore = tester.widget(overlayText('13'));
      final activeBefore = tester.widget(overlayText('16'));

      source.emit(
        GCodeOverlayViewState(
          program: source.current.program,
          lines: source.current.lines,
          activeLineIndex: 16,
          modalSnapshots: source.current.modalSnapshots,
          hintSettings: source.current.hintSettings,
        ),
      );
      await Future<void>.value();
      await tester.pump();

      expect(overlayText('>'), findsOneWidget);
      expect(
        tester.widget(overlayText('13')),
        same(steadyBefore),
        reason: 'an active-line move rebuilt a row it did not change',
      );
      expect(
        tester.widget(overlayText('16')),
        isNot(same(activeBefore)),
        reason: 'the row that lost the active line kept its old styling',
      );
    });
  });

  group('§spec:widget-rebuild-scope Run-Job action-button rebuild scope', () {
    testWidgets(
      'progress tick under the same execution variant does not rebuild Stop',
      (tester) async {
        // Build a RunJob sidebar with the real leaf buttons. Drive
        // RunJobPanelCubit directly so we can emit progress ticks
        // that keep the sealed variant stable (Running → Running).
        final panelCubit = MockRunJobPanelCubit();
        final file = GCodeFile(filename: 'test.nc', sizeBytes: 100);
        final startTime = DateTime(2025, 6, 15);
        final source = StubSource(
          RunJobViewState(
            selectedFile: file,
            programExecutionState: ProgramExecutionRunning(
              programFile: file,
              totalCommands: 10,
              commandsSent: 1,
              commandsAcknowledged: 1,
              startTime: startTime,
              lastUpdate: startTime,
            ),
          ),
        )..stub(panelCubit);
        addTearDown(source.close);

        final fileBloc = MockFileManagementBloc();
        when(
          () => fileBloc.state,
        ).thenReturn(FileManagementState(selectedFile: file));
        when(() => fileBloc.stream).thenAnswer((_) => const Stream.empty());

        await pumpWithProviders(
          tester,
          const RunJob(),
          runJobPanelCubit: panelCubit,
          fileManagementBloc: fileBloc,
        );

        final stopFinder = find.text('Stop Job');
        expect(stopFinder, findsOneWidget);
        final stopElementBefore = tester.element(stopFinder);

        // Progress tick — still Running, canStop still true — the
        // selector returns the same boolean, so BlocSelector must
        // suppress the rebuild.
        source.emit(
          RunJobViewState(
            selectedFile: file,
            programExecutionState: ProgramExecutionRunning(
              programFile: file,
              totalCommands: 10,
              commandsSent: 5,
              commandsAcknowledged: 5,
              startTime: startTime,
              lastUpdate: startTime.add(const Duration(seconds: 5)),
            ),
          ),
        );
        await tester.pump();

        expect(
          identical(stopElementBefore, tester.element(find.text('Stop Job'))),
          isTrue,
          reason:
              'Stop button rebuilt on a progress tick — '
              'BlocSelector slicing is not effective',
        );
      },
    );

    testWidgets('a progress tick rebuilds only the Current Job progress '
        'figures', (tester) async {
      final panelCubit = MockRunJobPanelCubit();
      final file = GCodeFile(filename: 'part.nc', sizeBytes: 100);
      final startTime = DateTime(2025, 6, 15);
      RunJobViewState at(int line) => RunJobViewState(
        elapsedObserved: true,
        selectedFile: file,
        programExecutionState: ProgramExecutionRunning(
          programFile: file,
          totalCommands: 10,
          commandsSent: line + 1,
          commandsAcknowledged: line,
          startTime: startTime,
          lastUpdate: startTime.add(Duration(seconds: line)),
          currentLineIndex: line,
        ),
      );
      final source = StubSource(at(1))..stub(panelCubit);
      addTearDown(source.close);

      await pumpWithProviders(
        tester,
        const RunJob(),
        runJobPanelCubit: panelCubit,
      );
      expect(find.text('2/10'), findsOneWidget);

      // Record the text of every Text the tick rebuilds.
      final rebuilt = <String>[];
      final previous = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, _) {
        if (element.widget case Text(:final data?)) rebuilt.add(data);
      };
      try {
        source.emit(at(4));
        await tester.pump();
      } finally {
        debugOnRebuildDirtyWidget = previous;
      }

      expect(find.text('5/10'), findsOneWidget);
      expect(find.text('50.0%'), findsOneWidget);
      expect(
        rebuilt,
        unorderedEquals(['5/10', '50.0%', '0m 4s', '0m 8s']),
        reason:
            'the line, progress, elapsed, and estimated figures change and '
            'the remaining time holds, so only those four rebuild '
            '(§spec:widget-rebuild-scope)',
      );
    });
  });
}
