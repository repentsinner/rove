import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/src/widgets/destinations/destination_card.dart';

import '../../helpers/mock_blocs.dart';
import '../../helpers/pump_helpers.dart';

void main() {
  group('DestinationCard coordinates header', () {
    testWidgets('does not overflow at narrow panel width when the '
        '"Use Current Position" affordance is shown', (tester) async {
      // The "Use Current Position" affordance renders on its own row below
      // the axis fields rather than beside the "Machine Coordinates"
      // header: in `smallText` (11px/w600 per the chrome typography canon)
      // the label and button do not fit on one line at the destinations
      // sidebar's working width. This guards against regressing to a
      // single-row header that overflows.
      final coords = MockMachineCoordinatesCubit();
      when(() => coords.state).thenReturn(
        MachineCoordinatesUpdated(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(10, 20, 30),
        ),
      );
      when(() => coords.stream).thenAnswer((_) => const Stream.empty());

      await pumpWithProviders(
        tester,
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 242,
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
        coordinatesCubit: coords,
      );

      // A RenderFlex overflow is reported through FlutterError during
      // layout; tester.takeException surfaces it as a test failure.
      expect(tester.takeException(), isNull);
    });

    /// @spec §spec:widget-rebuild-scope — the button reads the position
    /// when pressed rather than rebuilding with every report
    testWidgets('"Use Current Position" copies the latest machine position', (
      tester,
    ) async {
      final reports = StreamController<MachineCoordinatesState>.broadcast();
      addTearDown(reports.close);
      MachineCoordinatesState current = MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(10, 20, 30),
      );
      final coords = MockMachineCoordinatesCubit();
      when(() => coords.state).thenAnswer((_) => current);
      when(() => coords.stream).thenAnswer((_) => reports.stream);

      final copied = <Point>[];
      await pumpWithProviders(
        tester,
        SingleChildScrollView(
          child: DestinationCard(
            destination: WellKnownDestination.withDefaults(
              WellKnownDestinationKind.toolSetter,
            ),
            onEnabledChanged: (_) {},
            onLabelChanged: (_) {},
            onCoordinatesChanged: copied.add,
          ),
        ),
        coordinatesCubit: coords,
      );

      current = MachineCoordinatesUpdated(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(40, 50, 60),
      );
      reports.add(current);
      await tester.pump();

      // The card disables its body until the destination is enabled, so
      // press the button directly.
      final button = tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text('Use Current Position'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );
      button.onPressed!();
      expect(copied, [Point.xyz(40, 50, 60)]);
    });
  });

  /// @spec §spec:derived-state — the card shows the destination the profile
  /// holds, and an edit reaches the profile or is dropped
  group('DestinationCard fields', () {
    WellKnownDestination destination({double x = 1, String? label}) =>
        WellKnownDestination(
          kind: WellKnownDestinationKind.toolSetter,
          label: label ?? 'Tool Setter',
          enabled: true,
          coordinates: Point.xyz(x, 2, 3),
        );

    Finder field(String label) => find.widgetWithText(TextField, label);

    String text(WidgetTester tester, String label) =>
        tester.widget<TextField>(field(label)).controller!.text;

    Future<void> blur(WidgetTester tester) async {
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
    }

    /// Pumps a card whose destination the test replaces through the
    /// returned notifier, as a profile emit does.
    Future<ValueNotifier<WellKnownDestination>> pumpCard(
      WidgetTester tester, {
      List<Point>? coordinates,
      List<String>? labels,
    }) async {
      final shown = ValueNotifier(destination());
      addTearDown(shown.dispose);
      await pumpWithProviders(
        tester,
        SingleChildScrollView(
          child: ValueListenableBuilder(
            valueListenable: shown,
            builder: (context, value, _) => DestinationCard(
              destination: value,
              onEnabledChanged: (_) {},
              onLabelChanged: (labels ?? []).add,
              onCoordinatesChanged: (coordinates ?? []).add,
            ),
          ),
        ),
      );
      return shown;
    }

    testWidgets('a profile change keeps the edit in the focused field', (
      tester,
    ) async {
      final shown = await pumpCard(tester);

      await tester.enterText(field('Y'), '25');
      shown.value = destination(x: 10);
      await tester.pump();

      expect(text(tester, 'Y'), '25');
      expect(text(tester, 'X'), '10.000');
    });

    /// @spec §spec:route-management — a route drives to the coordinates
    /// the profile holds, so a coordinate reaches the profile only when
    /// the operator submits it
    testWidgets('leaving an axis field drops the edit, a number included', (
      tester,
    ) async {
      final coordinates = <Point>[];
      await pumpCard(tester, coordinates: coordinates);

      // On the way to typing -55.2.
      await tester.enterText(field('Y'), '-5');
      await blur(tester);

      expect(coordinates, isEmpty);
      expect(text(tester, 'Y'), '2.000');
    });

    testWidgets('a submitted coordinate stays shown until the profile '
        'answers', (tester) async {
      final coordinates = <Point>[];
      final shown = await pumpCard(tester, coordinates: coordinates);

      await tester.enterText(field('Y'), '25');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(text(tester, 'Y'), '25');

      shown.value = WellKnownDestination(
        kind: WellKnownDestinationKind.toolSetter,
        label: 'Tool Setter',
        enabled: true,
        coordinates: coordinates.single,
      );
      await tester.pump();
      expect(text(tester, 'Y'), '25.000');
    });

    testWidgets('submitting an axis field commits the edit once', (
      tester,
    ) async {
      final coordinates = <Point>[];
      await pumpCard(tester, coordinates: coordinates);

      await tester.enterText(field('Y'), '25');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      expect(coordinates, [Point.xyz(1, 25, 3)]);
    });

    testWidgets('leaving an axis field with text that is not a number '
        "shows the profile's coordinate", (tester) async {
      final coordinates = <Point>[];
      await pumpCard(tester, coordinates: coordinates);

      await tester.enterText(field('Y'), 'two');
      await blur(tester);

      expect(coordinates, isEmpty);
      expect(text(tester, 'Y'), '2.000');
    });

    testWidgets('leaving the name field commits the edit', (tester) async {
      final labels = <String>[];
      await pumpCard(tester, labels: labels);

      await tester.enterText(field('Display Name'), ' Probe ');
      await blur(tester);

      expect(labels, ['Probe']);
    });

    testWidgets("leaving the name field empty shows the profile's name", (
      tester,
    ) async {
      final labels = <String>[];
      await pumpCard(tester, labels: labels);

      await tester.enterText(field('Display Name'), '  ');
      await blur(tester);

      expect(labels, isEmpty);
      expect(text(tester, 'Display Name'), 'Tool Setter');
    });
  });
}
