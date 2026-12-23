import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:gcode_core/gcode_core.dart' hide Axis;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/jog_controls/xy_jog_pad.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../helpers/mock_blocs.dart';

final _testTheme = ThemeData(
  extensions: <ThemeExtension>[
    WorkbenchTheme.fromVscodeColorMap(
      const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
    ),
  ],
);

void main() {
  late MockJoggingBloc joggingBloc;
  late MockMachineConfigurationCubit configCubit;

  setUp(() {
    joggingBloc = MockJoggingBloc();
    when(
      () => joggingBloc.state,
    ).thenReturn(JoggingReady(settings: JogSettings.defaultSettings));
    when(() => joggingBloc.stream).thenAnswer((_) => const Stream.empty());
    configCubit = MockMachineConfigurationCubit();
    when(
      () => configCubit.state,
    ).thenReturn(const MachineConfigurationInitial());
    when(() => configCubit.stream).thenAnswer((_) => const Stream.empty());
  });

  setUpAll(() {
    registerFallbackValue(
      JoggingDiscreteRequested(axis: cnc.Axis.x, distance: Distance.mm(1.0)),
    );
  });

  Widget buildWidget({bool canJog = true}) {
    return MaterialApp(
      theme: _testTheme,
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<JoggingBloc>.value(value: joggingBloc),
            BlocProvider<MachineConfigurationCubit>.value(value: configCubit),
          ],
          child: XYJogPad(
            canJog: canJog,
            mode: JogMode.discrete,
            selectedDistance: 1.0,
            selectedRatePercent: 1.0,
          ),
        ),
      ),
    );
  }

  group('XYJogPad', () {
    testWidgets('renders 4 directional buttons and XY label', (tester) async {
      await tester.pumpWidget(buildWidget());

      expect(find.byTooltip('Y+'), findsOneWidget);
      expect(find.byTooltip('Y-'), findsOneWidget);
      expect(find.byTooltip('X+'), findsOneWidget);
      expect(find.byTooltip('X-'), findsOneWidget);
      expect(find.text('XY'), findsOneWidget);
    });

    testWidgets('tapping X+ emits correct axis and positive distance', (
      tester,
    ) async {
      await tester.pumpWidget(buildWidget());

      await tester.tap(find.byTooltip('X+'));

      verify(
        () => joggingBloc.add(
          JoggingDiscreteRequested(
            axis: cnc.Axis.x,
            distance: Distance.mm(1.0),
          ),
        ),
      ).called(1);
    });

    testWidgets('tapping Y- emits correct axis and negative distance', (
      tester,
    ) async {
      await tester.pumpWidget(buildWidget());

      await tester.tap(find.byTooltip('Y-'));

      verify(
        () => joggingBloc.add(
          JoggingDiscreteRequested(
            axis: cnc.Axis.y,
            distance: Distance.mm(-1.0),
          ),
        ),
      ).called(1);
    });

    testWidgets('buttons disabled when canJog is false', (tester) async {
      await tester.pumpWidget(buildWidget(canJog: false));

      await tester.tap(find.byTooltip('X+'));

      verifyNever(() => joggingBloc.add(any()));
    });
  });
}
