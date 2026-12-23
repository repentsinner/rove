import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:gcode_core/gcode_core.dart' hide Axis;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/jog_controls/z_jog_controls.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../helpers/mock_blocs.dart';
import '../../helpers/pump_helpers.dart';

final _testTheme = applyWorkbenchChrome(
  ThemeData.dark(),
  WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  ),
);

/// Configuration reporting an explicit Z max rate ($112) for the
/// distance-cap tests.
MachineConfiguration _configWithZRate(double zRate) {
  return MachineConfiguration(
    settings: {112: ConfigurationEntry(index: 112, value: zRate.toString())},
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
    registerFallbackValue(
      JoggingDiscreteRequested(axis: cnc.Axis.z, distance: Distance.mm(1.0)),
    );
    registerFallbackValue(
      JoggingSettingsUpdated(selectedZDistance: Distance.mm(1.0)),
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
          child: ZDirectionButtons(
            canJog: canJog,
            mode: JogMode.discrete,
            selectedZDistance: 1.0,
            selectedRatePercent: 1.0,
          ),
        ),
      ),
    );
  }

  group('ZDirectionButtons', () {
    testWidgets('renders Z+ / Z- buttons', (tester) async {
      await tester.pumpWidget(buildWidget());

      // Arrow-only square buttons; the Z+/Z- identity lives in the
      // tooltip, with a shared "Z" axis label between them.
      expect(find.byTooltip('Z+'), findsOneWidget);
      expect(find.byTooltip('Z-'), findsOneWidget);
      expect(find.text('Z'), findsOneWidget);
    });

    /// @spec §spec:jogging — Step-mode direction buttons dispatch
    /// [JoggingDiscreteRequested]. The feedRate field carries a
    /// placeholder (1.0 mm/min) during the per-axis-rate-resolution
    /// migration; [JoggingBloc._onDiscreteRequested] resolves the
    /// actual dispatch rate from `$112` at the use-case boundary.
    testWidgets('Z+ emits positive Z axis distance', (tester) async {
      await tester.pumpWidget(buildWidget());

      await tester.tap(find.byTooltip('Z+'));

      verify(
        () => joggingBloc.add(
          JoggingDiscreteRequested(
            axis: cnc.Axis.z,
            distance: Distance.mm(1.0),
          ),
        ),
      ).called(1);
    });

    testWidgets('Z- emits negative Z axis distance', (tester) async {
      await tester.pumpWidget(buildWidget());

      await tester.tap(find.byTooltip('Z-'));

      verify(
        () => joggingBloc.add(
          JoggingDiscreteRequested(
            axis: cnc.Axis.z,
            distance: Distance.mm(-1.0),
          ),
        ),
      ).called(1);
    });
  });

  group('ZDistanceSelector', () {
    Widget buildSelector({double selectedZDistance = 1.0, bool canJog = true}) {
      return MaterialApp(
        theme: _testTheme,
        home: Scaffold(
          body: MultiBlocProvider(
            providers: [
              BlocProvider<JoggingBloc>.value(value: joggingBloc),
              BlocProvider<MachineConfigurationCubit>.value(value: configCubit),
            ],
            child: ZDistanceSelector(
              selectedZDistance: selectedZDistance,
              canJog: canJog,
            ),
          ),
        ),
      );
    }

    testWidgets('renders 5 Z distance segments', (tester) async {
      await tester.pumpWidget(buildSelector());

      expect(find.byType(SegmentedButton<double>), findsOneWidget);
      for (final label in ['0.1', '1', '10', '50', '100']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('selecting a distance emits the Z distance update', (
      tester,
    ) async {
      await tester.pumpWidget(buildSelector());

      await tester.tap(find.text('10'));

      verify(
        () => joggingBloc.add(
          JoggingSettingsUpdated(selectedZDistance: Distance.mm(10.0)),
        ),
      ).called(1);
    });

    /// @spec §spec:jogging — Z buttons enable per-axis against `5 s × $112`.
    testWidgets(r'with $112 = 300 mm/min: only 0.1/1/10 enabled', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(configuration: _configWithZRate(300.0)),
      );
      await tester.pumpWidget(buildSelector());

      for (final label in ['0.1', '1', '10']) {
        expect(segmentByLabel(tester, label).onPressed, isNotNull);
      }
      for (final label in ['50', '100']) {
        expect(segmentByLabel(tester, label).onPressed, isNull);
      }
    });

    testWidgets('disabled Z segment carries a cap-explaining tooltip', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(configuration: _configWithZRate(300.0)),
      );
      await tester.pumpWidget(buildSelector());

      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: find.text('100'), matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, isNotNull);
      expect(tooltip.message!.toLowerCase(), contains('z max rate'));
    });

    testWidgets('disabled Z segment does not dispatch', (tester) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(configuration: _configWithZRate(300.0)),
      );
      await tester.pumpWidget(buildSelector());

      await tester.tap(find.text('100'), warnIfMissed: false);
      await tester.pump();

      verifyNever(() => joggingBloc.add(any()));
    });
  });
}
