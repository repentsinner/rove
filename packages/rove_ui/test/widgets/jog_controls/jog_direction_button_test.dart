import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart' show JogDirection;
import 'package:rove_ui/src/widgets/jog_controls/_helpers.dart';

import '../../helpers/mock_blocs.dart';

const _hold = HoldJogStarted(
  axis: cnc.Axis.x,
  direction: JogDirection.positive,
  percent: 0.5,
);

/// @spec §spec:jogging — a hold jog is cancelled when its button is
/// released. A button that can no longer see the release reports it.
void main() {
  late MockJoggingBloc joggingBloc;

  setUpAll(() => registerFallbackValue(const JoggingStopRequested()));

  setUp(() {
    joggingBloc = MockJoggingBloc();
    when(
      () => joggingBloc.state,
    ).thenReturn(JoggingReady(settings: JogSettings.defaultSettings));
  });

  /// The app with the button in [mode], or with no button when [mode] is
  /// null: the pane that held it is collapsed. [hidden] keeps the button
  /// in the tree out of sight, the way the shell hides a side bar.
  Widget app(JogMode? mode, {bool hidden = false}) => MaterialApp(
    home: Scaffold(
      body: BlocProvider<JoggingBloc>.value(
        value: joggingBloc,
        child: mode == null
            ? const SizedBox.shrink()
            : Offstage(
                offstage: hidden,
                child: TickerMode(
                  enabled: !hidden,
                  child: Center(
                    child: JogDirectionButton(
                      canJog: true,
                      mode: mode,
                      axis: cnc.Axis.x,
                      distanceMm: 1.0,
                      percent: 0.5,
                      child: const Text('X+'),
                    ),
                  ),
                ),
              ),
      ),
    ),
  );

  int stopsReported() =>
      verify(() => joggingBloc.add(const JoggingStopRequested())).callCount;

  Future<TestGesture> holdButton(WidgetTester tester) async {
    await tester.pumpWidget(app(JogMode.continuous));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('X+')),
    );
    await tester.pump();
    verify(() => joggingBloc.add(_hold)).called(1);
    verifyNever(() => joggingBloc.add(const JoggingStopRequested()));
    return gesture;
  }

  testWidgets('releasing a held button stops the jog once', (tester) async {
    final gesture = await holdButton(tester);

    await gesture.up();
    await tester.pump();

    expect(stopsReported(), 1);
  });

  testWidgets('a held button that leaves the tree stops the jog, and the '
      'later pointer-up reports nothing more', (tester) async {
    final gesture = await holdButton(tester);

    // The pane collapses under the held pointer.
    await tester.pumpWidget(app(null));

    expect(stopsReported(), 1);

    await gesture.up();
    await tester.pump();
    verifyNever(() => joggingBloc.add(const JoggingStopRequested()));
  });

  testWidgets('a held button that the shell hides stops the jog, and the '
      'later pointer-up reports nothing more', (tester) async {
    final gesture = await holdButton(tester);

    // The side bar is toggled from the keyboard under the held pointer.
    await tester.pumpWidget(app(JogMode.continuous, hidden: true));

    expect(stopsReported(), 1);

    await gesture.up();
    await tester.pump();
    verifyNever(() => joggingBloc.add(const JoggingStopRequested()));

    // Shown again, the button takes a press as before.
    await tester.pumpWidget(app(JogMode.continuous));
    final again = await tester.startGesture(tester.getCenter(find.text('X+')));
    await tester.pump();
    verify(() => joggingBloc.add(_hold)).called(1);
    await again.up();
    await tester.pump();
    expect(stopsReported(), 1);
  });

  testWidgets('a button hidden during a hold and shown again before the '
      'pointer comes up renders spent until it does', (tester) async {
    bool enabled() =>
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed !=
        null;
    final gesture = await holdButton(tester);

    await tester.pumpWidget(app(JogMode.continuous, hidden: true));
    await tester.pumpWidget(app(JogMode.continuous));
    await tester.pump();

    // The pointer that started the hold is still down, and the jog it
    // drove is cancelled.
    expect(enabled(), isFalse);

    await gesture.up();
    await tester.pump();
    expect(enabled(), isTrue);
    expect(stopsReported(), 1);
  });

  testWidgets('a button that left continuous mode during a hold is enabled '
      'when the mode returns', (tester) async {
    final gesture = await holdButton(tester);

    await tester.pumpWidget(app(JogMode.discrete));
    await gesture.up();
    await tester.pumpWidget(app(JogMode.continuous));
    await tester.pump();

    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
  });

  testWidgets('a held button that leaves continuous mode stops the jog, and '
      'the later pointer-up reports nothing more', (tester) async {
    final gesture = await holdButton(tester);

    await tester.pumpWidget(app(JogMode.discrete));

    expect(stopsReported(), 1);

    await gesture.up();
    await tester.pump();
    verifyNever(() => joggingBloc.add(const JoggingStopRequested()));
    verifyNever(
      () => joggingBloc.add(any(that: isA<JoggingDiscreteRequested>())),
    );
  });

  testWidgets('a button that leaves the tree with no hold in progress '
      'reports nothing', (tester) async {
    await tester.pumpWidget(app(JogMode.continuous));

    await tester.pumpWidget(app(null));

    verifyNever(() => joggingBloc.add(any()));
  });
}
