import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/src/widgets/jog_controls/jog_distance_selector.dart';
import 'package:workbench_shell/workbench_shell.dart';

import '../../helpers/mock_blocs.dart';
import '../../helpers/pump_helpers.dart';

final _testTheme = applyWorkbenchChrome(
  ThemeData.dark(),
  WorkbenchTheme.fromVscodeColorMap(
    const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
  ),
);

/// Build a minimal MachineConfiguration with explicit X/Y max rates
/// for the cap-availability tests.
MachineConfiguration _configWithXyRates(double xRate, double yRate) {
  return MachineConfiguration(
    settings: {
      110: ConfigurationEntry(index: 110, value: xRate.toString()),
      111: ConfigurationEntry(index: 111, value: yRate.toString()),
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
    registerFallbackValue(
      JoggingSettingsUpdated(
        selectedDistance: Distance.mm(1.0),
        mode: .discrete,
      ),
    );
  });

  Widget buildWidget(double selectedDistance) {
    return MaterialApp(
      theme: _testTheme,
      home: Scaffold(
        body: MultiBlocProvider(
          providers: [
            BlocProvider<JoggingBloc>.value(value: joggingBloc),
            BlocProvider<MachineConfigurationCubit>.value(value: configCubit),
          ],
          child: JogDistanceSelector(selectedDistance: selectedDistance),
        ),
      ),
    );
  }

  group('JogDistanceSelector', () {
    testWidgets('renders 5 segments: 0.1, 1, 10, 50, 100', (tester) async {
      await tester.pumpWidget(buildWidget(1.0));

      expect(find.byType(SegmentedButton<double>), findsOneWidget);
      expect(find.text('0.1'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('10'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
    });

    testWidgets('selecting 0.1 emits correct event', (tester) async {
      await tester.pumpWidget(buildWidget(1.0));

      await tester.tap(find.text('0.1'));

      verify(
        () => joggingBloc.add(
          JoggingSettingsUpdated(
            selectedDistance: Distance.mm(0.1),
            mode: .discrete,
          ),
        ),
      ).called(1);
    });

    testWidgets('the selected distance is the segmented selection', (
      tester,
    ) async {
      await tester.pumpWidget(buildWidget(10.0));

      final segmented = tester.widget<SegmentedButton<double>>(
        find.byType(SegmentedButton<double>),
      );
      expect(segmented.selected, {10.0});
    });

    /// @spec §spec:jogging — Discrete distance ladder enable/disable becomes
    /// per-axis: XY pad segments compare against `5 s × min($110, $111)`.
    testWidgets(r'with min XY $11x = 1000 mm/min: 0.1/1/10/50 enabled, '
        '100 disabled', (tester) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(1000.0, 1000.0),
        ),
      );
      await tester.pumpWidget(buildWidget(1.0));

      for (final label in ['0.1', '1', '10', '50']) {
        expect(
          segmentByLabel(tester, label).onPressed,
          isNotNull,
          reason: '$label should be enabled',
        );
      }
      expect(
        segmentByLabel(tester, '100').onPressed,
        isNull,
        reason: '100 mm needs >=1200 mm/min XY rate',
      );
    });

    testWidgets(r'with XY $11x = 4000 mm/min: all five enabled', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(4000.0, 4000.0),
        ),
      );
      await tester.pumpWidget(buildWidget(1.0));

      for (final label in ['0.1', '1', '10', '50', '100']) {
        expect(
          segmentByLabel(tester, label).onPressed,
          isNotNull,
          reason: '$label should be enabled',
        );
      }
    });

    testWidgets(r'with XY $11x = 300 mm/min: only 0.1/1/10 enabled', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(300.0, 300.0),
        ),
      );
      await tester.pumpWidget(buildWidget(1.0));

      for (final label in ['0.1', '1', '10']) {
        expect(
          segmentByLabel(tester, label).onPressed,
          isNotNull,
          reason: '$label should be enabled',
        );
      }
      for (final label in ['50', '100']) {
        expect(
          segmentByLabel(tester, label).onPressed,
          isNull,
          reason: '$label should be disabled at 300 mm/min',
        );
      }
    });

    testWidgets('disabled segments carry a cap-explaining tooltip', (
      tester,
    ) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(1000.0, 1000.0),
        ),
      );
      await tester.pumpWidget(buildWidget(1.0));

      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: find.text('100'), matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, isNotNull);
      expect(tooltip.message!.toLowerCase(), contains('5'));
    });

    testWidgets('reactively re-enables segments when XY rate rises', (
      tester,
    ) async {
      final controller =
          StreamController<MachineConfigurationState>.broadcast();
      addTearDown(controller.close);

      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(1000.0, 1000.0),
        ),
      );
      when(() => configCubit.stream).thenAnswer((_) => controller.stream);

      await tester.pumpWidget(buildWidget(1.0));
      expect(segmentByLabel(tester, '100').onPressed, isNull);

      // Raise the XY rate live.
      final updated = MachineConfigurationUpdated(
        configuration: _configWithXyRates(4000.0, 4000.0),
      );
      when(() => configCubit.state).thenReturn(updated);
      controller.add(updated);
      await tester.pump();

      expect(segmentByLabel(tester, '100').onPressed, isNotNull);
    });

    testWidgets('disabled segment does not dispatch event', (tester) async {
      when(() => configCubit.state).thenReturn(
        MachineConfigurationUpdated(
          configuration: _configWithXyRates(1000.0, 1000.0),
        ),
      );
      await tester.pumpWidget(buildWidget(1.0));

      await tester.tap(find.text('100'), warnIfMissed: false);
      await tester.pump();

      verifyNever(() => joggingBloc.add(any()));
    });
  });
}
