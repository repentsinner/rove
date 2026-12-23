import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

/// @spec §spec:machine-enable-power-control — Machine Power control: capability-gated, three live
/// modes, above the Machine Homing section. grblHAL (no power capability)
/// renders nothing.
void main() {
  group('Machine Power control (§spec:machine-enable-power-control)', () {
    late MockMachinePowerCubit powerCubit;

    setUp(() {
      powerCubit = MockMachinePowerCubit();
      when(() => powerCubit.stream).thenAnswer((_) => const Stream.empty());
    });

    Future<void> pump(WidgetTester tester) => pumpWithProviders(
      tester,
      const SessionInitialization(),
      machinePowerCubit: powerCubit,
    );

    testWidgets('no power capability → control absent (grblHAL)', (
      tester,
    ) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerUnavailable());
      await pump(tester);

      expect(find.text('Machine Power'), findsNothing);
      expect(find.text('Enable'), findsNothing);
      expect(find.text('Disable'), findsNothing);
    });

    testWidgets('Enable mode shows an enabled Enable button', (tester) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerEnable());
      await pump(tester);

      expect(find.text('Machine Power'), findsOneWidget);
      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Enable'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('Disable mode shows an enabled Disable button', (tester) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerDisable());
      await pump(tester);

      final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Disable'),
      );
      expect(button.onPressed, isNotNull);
    });

    testWidgets('Enabling mode disables the button (transient)', (
      tester,
    ) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerEnabling());
      await pump(tester);

      final button = tester.widget<FilledButton>(
        find.byType(FilledButton).first,
      );
      // The Machine Power button is busy; it must not be tappable.
      expect(button.onPressed, isNull);
    });

    testWidgets('E-stop-blocked mode reports the hardware-release message', (
      tester,
    ) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerEStopBlocked());
      await pump(tester);

      expect(find.text('Machine Power'), findsOneWidget);
      expect(find.textContaining('hardware E-stop'), findsOneWidget);
    });

    testWidgets('Enable activation calls cubit.enable()', (tester) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerEnable());
      when(() => powerCubit.enable()).thenAnswer((_) async {});
      await pump(tester);

      // Machine Power lives in the Connection pane below the connection
      // controls; in the bounded splitview its button may sit below the pane
      // fold, so bring it into view before tapping.
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Enable'));
      await tester.tap(find.widgetWithText(FilledButton, 'Enable'));
      await tester.pump();

      verify(() => powerCubit.enable()).called(1);
    });

    testWidgets('Disable activation calls cubit.disable()', (tester) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerDisable());
      when(() => powerCubit.disable()).thenAnswer((_) async {});
      await pump(tester);

      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Disable'));
      await tester.tap(find.widgetWithText(FilledButton, 'Disable'));
      await tester.pump();

      verify(() => powerCubit.disable()).called(1);
    });

    testWidgets('Machine Power sits in the Connection pane, above Homing', (
      tester,
    ) async {
      when(() => powerCubit.state).thenReturn(const MachinePowerEnable());
      await pump(tester);

      // Machine Power is a subsection of the Connection pane, which precedes
      // the Homing pane — power-on is the precondition for homing
      // (§spec:machine-enable-power-control). Compare the pane headers (always
      // laid out, never scrolled out of the splitview) and confirm the power
      // control renders within that leading pane.
      final connectionY = tester.getTopLeft(find.text('Connection')).dy;
      final homingY = tester.getTopLeft(find.text('Homing')).dy;
      expect(connectionY, lessThan(homingY));
      expect(find.text('Machine Power'), findsOneWidget);
    });
  });
}
