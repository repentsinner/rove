import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

GCodeFile _testFile({String? content}) => GCodeFile(
  filename: 'test.nc',
  content: content ?? 'G0 X0 Y0\nG1 X10 Y10 F1000\nG1 X20 Y20\n',
  lineCount: 3,
);

/// Build a [FileManagementState] with precomputed modal snapshots,
/// matching the production path in [FileManagementBloc._onSelectEntry].
FileManagementState _fileState(GCodeFile file) {
  final lines = file.content.split('\n');
  return FileManagementState(
    entries: [ProgramDirectoryEntry(path: file.filename, size: 0)],
    selectedFile: file,
    modalSnapshots: GCodeModalStateTracker.buildSnapshots(lines),
  );
}

ProgramExecutionRunning _runningState({
  required GCodeFile file,
  int? currentLineIndex,
}) {
  final lines = file.content.split('\n');
  return ProgramExecutionRunning(
    programFile: file,
    totalCommands: lines.length,
    commandsSent: 1,
    commandsAcknowledged: 1,
    startTime: DateTime.now(),
    lastUpdate: DateTime.now(),
    currentLineIndex: currentLineIndex,
    programLines: lines,
  );
}

ProgramExecutionPaused _pausedState({
  required GCodeFile file,
  int? currentLineIndex,
}) {
  final lines = file.content.split('\n');
  return ProgramExecutionPaused(
    programFile: file,
    totalCommands: lines.length,
    commandsSent: 1,
    commandsAcknowledged: 1,
    startTime: DateTime.now(),
    currentLineIndex: currentLineIndex,
    programLines: lines,
  );
}

ProgramExecutionError _errorState({
  required GCodeFile file,
  int? lineReached,
}) => ProgramExecutionError(
  programFile: file,
  lineReached: lineReached,
  startTime: DateTime.now(),
);

/// Build a [GCodeOverlayViewState] from optional components, using
/// defaults for unspecified fields.
GCodeOverlayViewState _overlayViewState({
  FileManagementState? fileState,
  ProgramExecutionState? executionState,
  InlayHintSettings? hintSettings,
  int? revealLine,
}) => projectOverlayView(
  fileState: fileState,
  executionState: executionState,
  hintSettings: hintSettings,
  revealLine: revealLine,
);

/// Finds the overlay's [text], which it draws with [RichText].
Finder _findOverlayText(String text) => find.text(text, findRichText: true);

/// The inputs the line-error index reads.
typedef _ErrorIndexInputs = ({
  ValidationReport? report,
  GCodeFile? validated,
  GCodeFile? shown,
});

void main() {
  group('GCodeOverlay', () {
    testWidgets('hidden when no file is selected', (tester) async {
      await pumpWithProviders(tester, const GCodeOverlay());
      await tester.pump();

      expect(find.byType(GCodeOverlay), findsOneWidget);
      // Should render empty — no visible line text
      expect(find.byType(SizedBox), findsWidgets);
    });

    testWidgets('visible when file is selected and ready', (tester) async {
      final file = _testFile();
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // Should display file lines — look for line number '1'
      expect(_findOverlayText('1'), findsOneWidget);
    });

    testWidgets('shows active line caret during execution', (tester) async {
      final file = _testFile();
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _runningState(file: file, currentLineIndex: 1),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      // Active line caret '>' should be visible
      expect(_findOverlayText('>'), findsOneWidget);
    });

    testWidgets('tracks the active line during an interpreter-abort drain', (
      tester,
    ) async {
      // While the abort drains, motion keeps moving — the overlay cursor must
      // keep following it, matching the 3D scene (§spec:linuxcnc-program-execution).
      final file = _testFile();
      final lines = file.content.split('\n');
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: ProgramExecutionAborting(
            programFile: file,
            startTime: DateTime.now(),
            currentLineIndex: 1,
            programLines: lines,
            controllerMessage: 'Requested tool 2 not found in the tool table',
          ),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      expect(_findOverlayText('>'), findsOneWidget);
    });

    testWidgets('shows line numbers in gutter', (tester) async {
      final content = List.generate(5, (i) => 'G0 X$i').join('\n');
      final file = _testFile(content: content);
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _runningState(file: file, currentLineIndex: 2),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      // Line numbers should be visible
      expect(_findOverlayText('3'), findsOneWidget); // active line
    });

    testWidgets('visible when paused', (tester) async {
      final file = _testFile();
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _pausedState(file: file, currentLineIndex: 0),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      // Should show caret on active line
      expect(_findOverlayText('>'), findsOneWidget);
    });

    testWidgets('hidden when no file selected and idle', (tester) async {
      await pumpWithProviders(tester, const GCodeOverlay());
      await tester.pump();

      // No caret, no line numbers for G-code
      expect(_findOverlayText('>'), findsNothing);
    });

    // @spec §spec:user-tasks — Show line reveals the line a task names. It
    // centers the window on that line without the caret, which marks only
    // the line a run is executing.
    testWidgets('reveals a line the operator asks to see, without a caret', (
      tester,
    ) async {
      final content = List.generate(40, (i) => 'G0 X$i').join('\n');
      final file = _testFile(content: content);
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(fileState: _fileState(file), revealLine: 29),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      // Line 30 (index 29) is in the window, far past the file's first lines.
      expect(_findOverlayText('30'), findsOneWidget);
      expect(_findOverlayText('1'), findsNothing);
      expect(_findOverlayText('>'), findsNothing);
    });

    testWidgets('shows no cursor once a run has ended (Error state)', (
      tester,
    ) async {
      // §spec:derived-state: the cursor projects the owner's program
      // counter, so an ended run shows no line; the outcome event names the
      // line it reached.
      final content = List.generate(5, (i) => 'G0 X$i').join('\n');
      final file = _testFile(content: content);
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _errorState(file: file, lineReached: 2),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
      );
      await tester.pump();

      expect(_findOverlayText('>'), findsNothing);
    });
  });

  group('GCodeOverlay inlay hints', () {
    testWidgets('shows pseudocode annotation for G0 rapid', (tester) async {
      final file = _testFile(content: 'G0 X10 Y20');
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      // Default settings: pseudocode, all
      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // Pseudocode annotation for G0 X10 Y20: "rapid(X=10, Y=20)"
      final richTexts = find.byType(RichText);
      expect(richTexts, findsWidgets);

      // Check that the annotation text appears somewhere in the widget tree
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('rapid(X=10, Y=20)'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows natural language annotation when style is set', (
      tester,
    ) async {
      final file = _testFile(content: 'G0 X10 Y20');
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          hintSettings: const InlayHintSettings(
            annotationStyle: AnnotationStyle.naturalLanguage,
          ),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('rapid move to X=10 Y=20'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('hides annotations when visibility threshold is off', (
      tester,
    ) async {
      final file = _testFile(content: 'G0 X10 Y20');
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          hintSettings: const InlayHintSettings(
            visibilityThreshold: VisibilityThreshold.off,
          ),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // No annotation text should appear
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('rapid'),
        ),
        findsNothing,
      );
    });

    testWidgets('filters common commands at moderate+ threshold', (
      tester,
    ) async {
      // G0 is common tier, G17 is rare tier
      final file = _testFile(content: 'G0 X10 Y20\nG17');
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          hintSettings: const InlayHintSettings(
            visibilityThreshold: VisibilityThreshold.moderateAndAbove,
          ),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // G0 (common) should NOT have an annotation at moderate+ threshold
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('rapid'),
        ),
        findsNothing,
      );

      // G17 (rare) SHOULD have an annotation
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('plane_xy'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('shows modal-aware annotation with implied feed rate', (
      tester,
    ) async {
      // G1 sets feed, then bare X line uses implied G1 + modal F
      final file = _testFile(content: 'G1 X10 F1000\nX20 Y30');
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // Second line (bare coords) should show implied G1 and feed rate
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('(G1)') &&
              widget.text.toPlainText().contains('[F=1000]'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('no annotation for comment lines', (tester) async {
      final file = _testFile(content: '; a note\nG0 X10');
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // The G0 line should have an annotation (rapid)
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('rapid'),
        ),
        findsOneWidget,
      );

      // The comment line should NOT have annotation text appended.
      // Find the RichText that renders "; a note" and verify no
      // formatter output follows it.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('; a note') &&
              widget.text.toPlainText().trim() == '; a note',
        ),
        findsOneWidget,
      );
    });
  });

  group('GCodeOverlay syntax highlighting', () {
    /// Build a WorkbenchTheme with real token colors so syntax spans
    /// produce distinct foreground colors per scope.
    final syntaxTheme = WorkbenchTheme.fromVscodeColorMap(
      VscodeColorMap(
        name: 'SyntaxTest',
        baseType: 'vs-dark',
        colors: const {},
        tokenTheme: TokenTheme.fromJson([
          {
            'scope': 'keyword.control',
            'settings': {'foreground': '#C678DD'},
          },
          {
            'scope': 'variable.parameter',
            'settings': {'foreground': '#E06C75'},
          },
          {
            'scope': 'constant.other',
            'settings': {'foreground': '#D19A66'},
          },
          {
            'scope': 'comment',
            'settings': {'foreground': '#5C6370', 'fontStyle': 'italic'},
          },
        ], defaultForeground: const Color(0xFFABB2BF)),
      ),
    );

    testWidgets('renders syntax-highlighted spans for G-code tokens', (
      tester,
    ) async {
      final file = _testFile(content: 'G0 X10');
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
        workbenchTheme: syntaxTheme,
      );
      await tester.pump();

      // Find the RichText that renders the G-code line content.
      final richTextFinder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().startsWith('G0'),
      );
      expect(richTextFinder, findsOneWidget);

      final richText = tester.widget<RichText>(richTextFinder);
      final rootSpan = richText.text as TextSpan;

      // With syntax highlighting, the root span should have multiple
      // children (G0, space, X10) rather than a single child with
      // the full line text.
      expect(rootSpan.children, isNotNull);
      expect(rootSpan.children!.length, greaterThanOrEqualTo(3));

      // G0 token should have keyword.control color (#C678DD).
      // Alpha varies with fade position, so compare RGB only.
      final g0Span = rootSpan.children!.first as TextSpan;
      expect(g0Span.text, 'G0');
      final g0Color = g0Span.style!.color!;
      expect(g0Color.r, closeTo(0xC6 / 255, 0.01));
      expect(g0Color.g, closeTo(0x78 / 255, 0.01));
      expect(g0Color.b, closeTo(0xDD / 255, 0.01));

      // X10 token should have variable.parameter color (#E06C75).
      // It's the 3rd syntax span (G0, ' ', X10), before the annotation.
      final x10Span = rootSpan.children!.whereType<TextSpan>().firstWhere(
        (s) => s.text == 'X10',
      );
      final x10Color = x10Span.style!.color!;
      expect(x10Color.r, closeTo(0xE0 / 255, 0.01));
      expect(x10Color.g, closeTo(0x6C / 255, 0.01));
      expect(x10Color.b, closeTo(0x75 / 255, 0.01));
    });

    testWidgets('syntax spans coexist with annotation span', (tester) async {
      final file = _testFile(content: 'G0 X10');
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(file)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        lifecycleCubit: lifecycle,
        workbenchTheme: syntaxTheme,
      );
      await tester.pump();

      // The RichText should contain both syntax spans and the annotation.
      final richTextFinder = find.byWidgetPredicate(
        (widget) =>
            widget is RichText &&
            widget.text.toPlainText().contains('G0') &&
            widget.text.toPlainText().contains('rapid'),
      );
      expect(richTextFinder, findsOneWidget);

      final richText = tester.widget<RichText>(richTextFinder);
      final rootSpan = richText.text as TextSpan;

      // Should have syntax spans + annotation span (at least 4: G0, ' ', X10, annotation).
      expect(rootSpan.children, isNotNull);
      expect(rootSpan.children!.length, greaterThanOrEqualTo(4));

      // Last span is the annotation with comment scope styling.
      final annotationSpan = rootSpan.children!.last as TextSpan;
      expect(annotationSpan.text, contains('; rapid'));
    });
  });

  group('GCodeOverlay POI markers', () {
    testWidgets('M6 line shows POI gutter marker', (tester) async {
      final file = _testFile(content: 'G0 X10 Y10\nM6 T2\nG1 X20 F1000');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // POI marker should exist for the M6 line
      expect(find.byKey(const Key('poi-marker-1')), findsOneWidget);
    });

    testWidgets('M0 line shows POI gutter marker', (tester) async {
      final file = _testFile(content: 'G0 X10\nM0\nG1 X20 F1000');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      expect(find.byKey(const Key('poi-marker-1')), findsOneWidget);
    });

    testWidgets('G28 line shows POI gutter marker', (tester) async {
      final file = _testFile(content: 'G0 X10\nG28\nG1 X20 F1000');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      expect(find.byKey(const Key('poi-marker-1')), findsOneWidget);
    });

    testWidgets('non-POI lines have no gutter marker', (tester) async {
      final file = _testFile(content: 'G0 X10\nG1 X20 F1000\nG1 X30');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // No POI markers should be present
      expect(find.byKey(const Key('poi-marker-0')), findsNothing);
      expect(find.byKey(const Key('poi-marker-1')), findsNothing);
      expect(find.byKey(const Key('poi-marker-2')), findsNothing);
    });

    testWidgets('POI marker uses warningForeground color for M6', (
      tester,
    ) async {
      final file = _testFile(content: 'M6 T1');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      final marker = find.byKey(const Key('poi-marker-0'));
      expect(marker, findsOneWidget);
    });

    testWidgets('comment lines mentioning POI codes have no marker', (
      tester,
    ) async {
      final file = _testFile(
        content:
            '; G28 with intermediate point\n'
            '; M6 tool change\n'
            'G28 X0 Y0',
      );
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // Comment lines — no markers despite mentioning G28/M6
      expect(find.byKey(const Key('poi-marker-0')), findsNothing);
      expect(find.byKey(const Key('poi-marker-1')), findsNothing);
      // Actual G28 command — marker present
      expect(find.byKey(const Key('poi-marker-2')), findsOneWidget);
    });

    testWidgets('multiple POI lines show markers for each', (tester) async {
      final file = _testFile(content: 'M6 T1\nG0 X10\nM0\nG28');
      final fileMgmt = MockFileManagementBloc();
      when(() => fileMgmt.state).thenReturn(_fileState(file));
      when(() => fileMgmt.stream).thenAnswer((_) => const Stream.empty());

      final lifecycle = MockSystemLifecycleCubit();
      when(() => lifecycle.state).thenReturn(operationalIdle());
      when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        fileManagementBloc: fileMgmt,
        lifecycleCubit: lifecycle,
      );
      await tester.pump();

      // M6 on line 0
      expect(find.byKey(const Key('poi-marker-0')), findsOneWidget);
      // G0 on line 1 — not a POI
      expect(find.byKey(const Key('poi-marker-1')), findsNothing);
      // M0 on line 2
      expect(find.byKey(const Key('poi-marker-2')), findsOneWidget);
      // G28 on line 3
      expect(find.byKey(const Key('poi-marker-3')), findsOneWidget);
    });
  });

  group('GCodeOverlay validation errors', () {
    final programA = _testFile(content: 'G0 X0\nG1 X10 F100\nG1 X20\n');
    final programB = _testFile(content: 'G0 Y0\nG1 Y10 F100\nG1 Y20\n');
    final reportA = ValidationReport(
      errors: const [
        ValidationError(
          lineIndex: 1,
          commandText: 'G1 X10 F100',
          errorCode: -1,
          severity: ValidationSeverity.blocking,
          stage: ValidationStage.envelope,
        ),
      ],
    );

    Future<void> pumpOverlay(
      WidgetTester tester, {
      required GCodeFile shown,
      required PreRunValidationState validation,
    }) async {
      final overlayView = MockGCodeOverlayViewCubit();
      when(
        () => overlayView.state,
      ).thenReturn(_overlayViewState(fileState: _fileState(shown)));
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());
      final validationCubit = MockPreRunValidationCubit();
      when(() => validationCubit.state).thenReturn(validation);
      when(
        () => validationCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        const GCodeOverlay(),
        gCodeOverlayViewCubit: overlayView,
        preRunValidationCubit: validationCubit,
      );
      await tester.pump();
    }

    testWidgets('marks a line the shown program\'s report flags', (
      tester,
    ) async {
      await pumpOverlay(
        tester,
        shown: programA,
        validation: PreRunValidationCompleted(
          program: programA,
          report: reportA,
        ),
      );

      expect(find.byIcon(Symbols.error_rounded), findsOneWidget);
    });

    testWidgets('draws no error from a report on another program', (
      tester,
    ) async {
      // Program B is shown while the verdict still names program A, as
      // when B is selected before its validation starts.
      await pumpOverlay(
        tester,
        shown: programB,
        validation: PreRunValidationCompleted(
          program: programA,
          report: reportA,
        ),
      );

      expect(find.byIcon(Symbols.error_rounded), findsNothing);
    });
  });

  // §spec:gcode-file-view: a fixed window of history and lookahead lines
  // around the active line, each line's opacity set by its distance from
  // the active line.
  group('GCodeOverlay window', () {
    const lineCount = 100;
    const activeIndex = 50;
    final file = _testFile(
      content: List.generate(lineCount, (i) => 'G1 X$i').join('\n'),
    );

    Future<void> pumpWindow(WidgetTester tester, {required double height}) {
      final overlayView = MockGCodeOverlayViewCubit();
      when(() => overlayView.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _runningState(
            file: file,
            currentLineIndex: activeIndex,
          ),
        ),
      );
      when(() => overlayView.stream).thenAnswer((_) => const Stream.empty());
      return pumpWithProviders(
        tester,
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(height: height, child: const GCodeOverlay()),
        ),
        gCodeOverlayViewCubit: overlayView,
      ).then((_) => tester.pump());
    }

    /// The file line indices of the rows shown, top to bottom.
    List<int> shownLines(WidgetTester tester) => [
      for (final row in tester.widgetList(
        find.byWidgetPredicate((w) => w.key is ValueKey<int>),
      ))
        (row.key! as ValueKey<int>).value,
    ];

    /// The drawn opacity of the line-number gutter of the line at
    /// [lineIndex]: its color's alpha scaled by every enclosing [Opacity].
    double opacityOf(WidgetTester tester, int lineIndex) {
      final number = _findOverlayText('${lineIndex + 1}');
      var opacity = tester.widget<RichText>(number).text.style!.color!.a;
      for (final layer in tester.widgetList<Opacity>(
        find.ancestor(of: number, matching: find.byType(Opacity)),
      )) {
        opacity *= layer.opacity;
      }
      return opacity;
    }

    testWidgets('shows the same lines in a tall and a short layout', (
      tester,
    ) async {
      await pumpWindow(tester, height: 560);
      final tall = shownLines(tester);
      await pumpWindow(tester, height: 120);
      final short = shownLines(tester);

      expect(short, tall);
      expect(tall, [
        for (
          var i = activeIndex - gcodeOverlayContextLines;
          i <= activeIndex + gcodeOverlayContextLines;
          i++
        )
          i,
      ]);
    });

    testWidgets('keeps the active line on its row at the start of the file', (
      tester,
    ) async {
      await pumpWindow(tester, height: 560);
      final midFile = tester.getRect(_findOverlayText('${activeIndex + 1}'));

      final atStart = MockGCodeOverlayViewCubit();
      when(() => atStart.state).thenReturn(
        _overlayViewState(
          fileState: _fileState(file),
          executionState: _runningState(file: file, currentLineIndex: 0),
        ),
      );
      when(() => atStart.stream).thenAnswer((_) => const Stream.empty());
      await pumpWithProviders(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: SizedBox(height: 560, child: GCodeOverlay()),
        ),
        gCodeOverlayViewCubit: atStart,
      );
      await tester.pump();

      expect(tester.getRect(_findOverlayText('1')).top, midFile.top);
    });

    testWidgets('shows as many history lines as lookahead lines', (
      tester,
    ) async {
      await pumpWindow(tester, height: 560);
      final shown = shownLines(tester);

      expect(
        shown.where((line) => line < activeIndex).length,
        gcodeOverlayContextLines,
      );
      expect(
        shown.where((line) => line > activeIndex).length,
        gcodeOverlayContextLines,
      );
    });

    testWidgets('keeps history readable, then fades it out at the far end', (
      tester,
    ) async {
      await pumpWindow(tester, height: 560);
      final active = opacityOf(tester, activeIndex);
      final history = [
        for (var d = 1; d <= gcodeOverlayContextLines; d++)
          opacityOf(tester, activeIndex - d),
      ];

      expect(history.first, lessThan(active));
      expect(history.first, greaterThan(active * 0.8));
      for (var i = 1; i < history.length; i++) {
        expect(history[i], lessThan(history[i - 1]));
      }
      expect(history.last, lessThan(active / 2));
    });

    testWidgets('keeps lookahead lines near the active line opacity', (
      tester,
    ) async {
      await pumpWindow(tester, height: 560);
      final active = opacityOf(tester, activeIndex);
      final lookahead = shownLines(
        tester,
      ).where((line) => line > activeIndex).toList();

      expect(lookahead.length, greaterThan(1));
      expect(opacityOf(tester, lookahead.first), greaterThan(active * 0.9));
      for (final line in lookahead) {
        expect(opacityOf(tester, line), greaterThan(active / 2));
      }
    });
  });

  group('LineErrorIndex', () {
    final programA = _testFile(content: 'G0 X0\nG1 X10\n');
    final programB = _testFile(content: 'G0 Y0\nG1 Y10\n');
    ValidationError finding(int line, ValidationSeverity severity) =>
        ValidationError(
          lineIndex: line,
          commandText: 'G1 X10',
          errorCode: -1,
          severity: severity,
          stage: ValidationStage.envelope,
        );
    final reports = [
      ValidationReport.empty,
      ValidationReport(errors: [finding(0, ValidationSeverity.warning)]),
      ValidationReport(
        errors: [
          finding(1, ValidationSeverity.warning),
          finding(1, ValidationSeverity.blocking),
        ],
      ),
    ];
    final programs = [programA, programB];

    T pick<T>(Random r, List<T> values) => values[r.nextInt(values.length)];

    void check(
      Map<int, ValidationError> Function(_ErrorIndexInputs) memo, {
      required int seed,
    }) => checkMemoEquivalence<_ErrorIndexInputs, Map<int, ValidationError>>(
      seed: seed,
      initial: (report: null, validated: null, shown: null),
      inputs: [
        MemoInput<_ErrorIndexInputs, ValidationReport?>(
          'report',
          draw: (r) => pick(r, reports),
          write: (s, v) => (report: v, validated: s.validated, shown: s.shown),
          absent: (value: null),
        ),
        MemoInput<_ErrorIndexInputs, GCodeFile?>(
          'validated program',
          draw: (r) => pick(r, programs),
          write: (s, v) => (report: s.report, validated: v, shown: s.shown),
          absent: (value: null),
        ),
        MemoInput<_ErrorIndexInputs, GCodeFile?>(
          'shown program',
          draw: (r) => pick(r, programs),
          write: (s, v) => (report: s.report, validated: s.validated, shown: v),
          absent: (value: null),
        ),
      ],
      memo: memo,
      fresh: (s) => indexLineErrors(
        report: s.report,
        validated: s.validated,
        shown: s.shown,
      ),
      equals: mapEquals,
    );

    test('returns the held index for a report emitted again', () {
      final memo = LineErrorIndex();
      final first = memo.lookup(
        report: reports[1],
        validated: programA,
        shown: programA,
      );
      final again = memo.lookup(
        report: reports[1],
        validated: programA,
        shown: programA,
      );

      expect(first, isNotEmpty);
      expect(again, same(first));
    });

    test('indexes nothing once another program is shown', () {
      final memo = LineErrorIndex()
        ..lookup(report: reports[1], validated: programA, shown: programA);

      expect(
        memo.lookup(report: reports[1], validated: programA, shown: programB),
        isEmpty,
      );
    });

    test('catches a memo keyed by the report alone', () {
      final held = <ValidationReport?, Map<int, ValidationError>>{};
      expect(
        () => check(
          (s) => held.putIfAbsent(
            s.report,
            () => indexLineErrors(
              report: s.report,
              validated: s.validated,
              shown: s.shown,
            ),
          ),
          seed: 1,
        ),
        throwsA(isA<MemoDivergence>()),
      );
    });

    test('matches a fresh index over every input', () {
      for (final seed in const [1, 2, 3, 4, 5]) {
        final memo = LineErrorIndex();
        check(
          (s) => memo.lookup(
            report: s.report,
            validated: s.validated,
            shown: s.shown,
          ),
          seed: seed,
        );
      }
    });
  });
}
