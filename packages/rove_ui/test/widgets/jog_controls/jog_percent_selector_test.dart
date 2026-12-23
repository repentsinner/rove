import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/jog_controls/jog_percent_selector.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../helpers/mock_blocs.dart';

final _testTheme = applyWorkbenchChrome(
  ThemeData.dark(),
  WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  ),
);

MachineConfiguration _configWithRates(double x, double y, double z) {
  return MachineConfiguration(
    settings: {
      110: ConfigurationEntry(index: 110, value: x.toString()),
      111: ConfigurationEntry(index: 111, value: y.toString()),
      112: ConfigurationEntry(index: 112, value: z.toString()),
    },
    isComplete: true,
  );
}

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
    registerFallbackValue(const JoggingSettingsUpdated(selectedRatePercent: 1));
  });

  Widget buildWidget({double selectedPercent = 1.0, bool canJog = true}) {
    return MaterialApp(
      theme: _testTheme,
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<JoggingBloc>.value(value: joggingBloc),
            BlocProvider<MachineConfigurationCubit>.value(value: configCubit),
          ],
          child: JogPercentSelector(
            selectedPercent: selectedPercent,
            canJog: canJog,
          ),
        ),
      ),
    );
  }

  group('JogPercentSelector', () {
    testWidgets('renders 25/50/75/100% segments', (tester) async {
      await tester.pumpWidget(buildWidget());

      expect(find.byType(SegmentedButton<double>), findsOneWidget);
      for (final label in ['25%', '50%', '75%', '100%']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('the selected percent is the segmented selection', (
      tester,
    ) async {
      await tester.pumpWidget(buildWidget(selectedPercent: 0.5));

      final segmented = tester.widget<SegmentedButton<double>>(
        find.byType(SegmentedButton<double>),
      );
      expect(segmented.selected, {0.5});
    });

    testWidgets('selecting 50% emits the rate update', (tester) async {
      await tester.pumpWidget(buildWidget());

      await tester.tap(find.text('50%'));

      verify(
        () => joggingBloc.add(
          const JoggingSettingsUpdated(selectedRatePercent: 0.5),
        ),
      ).called(1);
    });

    testWidgets('segment carries a resolved-rates tooltip when rates known', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithRates(4000, 4000, 1000),
        ),
      );
      await tester.pumpWidget(buildWidget());

      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: find.text('50%'), matching: find.byType(Tooltip)),
      );
      // 50% of 4000 = 2000 (X/Y), 50% of 1000 = 500 (Z).
      expect(tooltip.message, contains('2000'));
      expect(tooltip.message, contains('500'));
      expect(tooltip.message, contains('mm/min'));
    });

    testWidgets('disabled (canJog false) does not dispatch', (tester) async {
      await tester.pumpWidget(buildWidget(canJog: false));

      await tester.tap(find.text('50%'), warnIfMissed: false);
      await tester.pump();

      verifyNever(() => joggingBloc.add(any()));
    });
  });
}
