import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_scroll_kit/repl_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/panels/console.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

Widget _buildConsoleHarness({
  required MockConsoleMessageService consoleService,
  required MockSystemLifecycleCubit lifecycleCubit,
}) {
  return MaterialApp(
    theme: ThemeData(extensions: <ThemeExtension>[defaultTestWorkbenchTheme]),
    home: MultiBlocProvider(
      providers: [
        BlocProvider<SystemLifecycleCubit>.value(value: lifecycleCubit),
      ],
      child: RepositoryProvider<ConsoleMessageService>.value(
        value: consoleService,
        child: const Scaffold(body: Console()),
      ),
    ),
  );
}

void main() {
  group('Console sticky scroll integration', () {
    late MockConsoleMessageService consoleService;
    late MockSystemLifecycleCubit lifecycleCubit;
    late StreamController<ConsoleHistoryChange> messagesController;

    setUp(() {
      consoleService = MockConsoleMessageService();
      lifecycleCubit = MockSystemLifecycleCubit();
      messagesController = StreamController<ConsoleHistoryChange>.broadcast();

      when(() => consoleService.messages).thenReturn([]);
      when(
        () => consoleService.changes,
      ).thenAnswer((_) => messagesController.stream);
      when(() => consoleService.canAcceptInput).thenReturn(false);

      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    tearDown(() {
      messagesController.close();
    });

    testWidgets('renders messages through ReplView', (tester) async {
      final messages = [
        ConsoleMessage.fromUser('\$\$'),
        ConsoleMessage.fromMachine('[VER:1.1]'),
        ConsoleMessage.fromMachine('ok'),
      ];
      when(() => consoleService.messages).thenReturn(messages);

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      // Verify the REPL view is used for messages.
      expect(
        find.byType(ReplView<ConsoleEntry>, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('command messages become sticky sections', (tester) async {
      // Build a list with enough items to force scrolling.
      // Command at top, 20 responses, then another command.
      final messages = <ConsoleMessage>[
        ConsoleMessage.fromUser('G0 X10'),
        for (int i = 0; i < 20; i++) ConsoleMessage.fromMachine('ok'),
        ConsoleMessage.fromUser('G0 X20'),
        ConsoleMessage.fromMachine('ok'),
      ];
      when(() => consoleService.messages).thenReturn(messages);

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      // Verify the REPL view received an entry per message.
      final replView = tester.widget<ReplView<ConsoleEntry>>(
        find.byType(ReplView<ConsoleEntry>, skipOffstage: false),
      );
      expect(replView.entries.length, messages.length);

      // Input entries become sticky sections, responses are leaves.
      expect(replView.entries[0].isInput, true);
      expect(replView.entries[1].isInput, false);
    });

    // The service owns the history. On each change the console shows the
    // history the service holds, whatever the change event says of it.
    // A change reaches the console between frames, and the next frame
    // shows it.
    testWidgets("shows the service's history after each change", (
      tester,
    ) async {
      final command = ConsoleMessage.fromUser('G0 X10');
      final ack = ConsoleMessage.fromMachine('ok');
      var history = [command, ack];
      when(() => consoleService.messages).thenAnswer((_) => history);

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      List<String> values() => tester
          .widget<ReplView<ConsoleEntry>>(
            find.byType(ReplView<ConsoleEntry>, skipOffstage: false),
          )
          .entries
          .map((e) => '${e.value}x${e.count}')
          .toList();

      final coalesced = ack.coalesceWith('ok');
      history = [command, coalesced];
      messagesController.add(ConsoleMessageCoalesced(1, coalesced));
      await tester.pump();
      await tester.pump();
      expect(values(), ['G0 X10x1', 'okx2']);

      final appended = ConsoleMessage.fromMachine('[MSG]');
      history = [coalesced, appended];
      messagesController.add(ConsoleMessageAppended(appended, evicted: 1));
      await tester.pump();
      await tester.pump();
      expect(values(), ['okx2', '[MSG]x1']);

      history = [];
      messagesController.add(const ConsoleHistoryCleared());
      await tester.pump();
      await tester.pump();
      expect(values(), isEmpty);
    });
  });

  // Console availability gates on the operator-input capability, not just
  // connection (§spec:mdi-console). The TextField is enabled only when the
  // active backend advertises canMdi.
  group('Console operator-input gating', () {
    late MockConsoleMessageService consoleService;
    late MockSystemLifecycleCubit lifecycleCubit;
    late StreamController<ConsoleHistoryChange> messagesController;

    setUp(() {
      consoleService = MockConsoleMessageService();
      lifecycleCubit = MockSystemLifecycleCubit();
      messagesController = StreamController<ConsoleHistoryChange>.broadcast();

      when(() => consoleService.messages).thenReturn([]);
      when(
        () => consoleService.changes,
      ).thenAnswer((_) => messagesController.stream);
      // The service and the widget read the same lifecycle fact.
      when(() => consoleService.canAcceptInput).thenAnswer(
        (_) => ConsoleMessageService.acceptsInput(lifecycleCubit.state),
      );
      when(() => consoleService.sendCommand(any())).thenAnswer((_) async {});

      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    tearDown(() {
      messagesController.close();
    });

    SystemLifecycleState operationalWith(Set<MachineCapability> caps) =>
        SystemLifecycleState(SystemLifecycle.operational(capabilities: caps));

    TextField inputField(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField));

    testWidgets('input enabled when operational with canMdi', (tester) async {
      when(
        () => lifecycleCubit.state,
      ).thenReturn(operationalWith(const {MachineCapability.canMdi}));

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      expect(inputField(tester).enabled, isTrue);
    });

    testWidgets('input disabled when operational without canMdi (busy)', (
      tester,
    ) async {
      // e.g. grbl alarm or LinuxCNC running — connected but no operator input.
      when(
        () => lifecycleCubit.state,
      ).thenReturn(operationalWith(const {MachineCapability.canClearAlarm}));

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      expect(inputField(tester).enabled, isFalse);
    });

    testWidgets('a typed line submitted while enabled calls sendCommand', (
      tester,
    ) async {
      when(
        () => lifecycleCubit.state,
      ).thenReturn(operationalWith(const {MachineCapability.canMdi}));

      await tester.pumpWidget(
        _buildConsoleHarness(
          consoleService: consoleService,
          lifecycleCubit: lifecycleCubit,
        ),
      );
      await tester.pump();

      await tester.enterText(find.byType(TextField), 'G0 X10');
      // The Console submits via the input FocusNode's Enter key handler,
      // not onSubmitted — drive a physical Enter press on the focused field.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      verify(() => consoleService.sendCommand('G0 X10')).called(1);
    });
  });
}
