import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

void main() {
  group('WorkpieceSetup jogControls slot', () {
    late MockSystemLifecycleCubit lifecycleCubit;
    late MockProfileManagementBloc profileBloc;

    setUp(() {
      lifecycleCubit = MockSystemLifecycleCubit();
      profileBloc = MockProfileManagementBloc();
      when(() => lifecycleCubit.state).thenReturn(disconnectedState());
      when(() => lifecycleCubit.stream).thenAnswer((_) => const Stream.empty());
      when(() => profileBloc.state).thenReturn(const ProfileManagementEmpty());
      when(() => profileBloc.stream).thenAnswer((_) => const Stream.empty());
    });

    testWidgets('renders default jog controls when no jogControls slot', (
      tester,
    ) async {
      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
      );

      // Default jog controls contain the "XY Jog Distance (mm)" label
      expect(find.text('XY Jog Distance (mm)'), findsOneWidget);
    });

    testWidgets('renders slot override when jogControls builder registered', (
      tester,
    ) async {
      final registry = SlotRegistry(
        builders: {.jogControls: (_) => const Text('Custom Jog Controls')},
      );

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
        slotRegistry: registry,
      );

      // Custom override renders instead of default
      expect(find.text('Custom Jog Controls'), findsOneWidget);
      // Default controls should not be present
      expect(find.text('XY Jog Distance (mm)'), findsNothing);
    });

    testWidgets('renders Navigation alongside slot override', (tester) async {
      // Pro slot override replaces only the jog pad — Navigation remains.
      final registry = SlotRegistry(
        builders: {.jogControls: (_) => const Text('Custom Jog Controls')},
      );

      await pumpWithProviders(
        tester,
        const WorkpieceSetup(),
        lifecycleCubit: lifecycleCubit,
        profileBloc: profileBloc,
        slotRegistry: registry,
      );

      // Override wins for the jog pad.
      expect(find.text('Custom Jog Controls'), findsOneWidget);
      // Navigation still renders as its own subsection within the Manual
      // Control pane, independent of the slot. RoveSubsection renders the
      // title as written (not uppercased, unlike the pane header).
      expect(find.text('Navigation'), findsOneWidget);
      // Default jog pad markers must NOT appear (override replaced them).
      expect(find.text('XY Jog Distance (mm)'), findsNothing);
    });
  });
}
