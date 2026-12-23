import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';

class MockDROViewCubit extends MockCubit<DROViewState>
    implements DROViewCubit {}

final _testTheme = ThemeData(
  extensions: <ThemeExtension>[
    WorkbenchTheme.fromVscodeColorMap(
      const VscodeColorMap(name: 'Test', baseType: 'vs-dark', colors: {}),
    ),
  ],
);

Widget _buildDro(MockDROViewCubit cubit) {
  return MaterialApp(
    theme: _testTheme,
    home: BlocProvider<DROViewCubit>.value(
      value: cubit,
      child: const Scaffold(body: DRODisplay()),
    ),
  );
}

void main() {
  group('DRO Coordinate Integration Tests', () {
    testWidgets('DRO displays coordinates when becoming operational', (
      tester,
    ) async {
      final mockDroCubit = MockDROViewCubit();

      // Start disconnected, then emit operational with coordinates.
      final operationalState = DROViewState(
        isOperational: true,
        workPosition: Point.xyz(10.5, 20.25, 5.125),
        machinePosition: Point.xyz(15.5, 25.25, 10.125),
      );

      whenListen(
        mockDroCubit,
        Stream.value(operationalState),
        initialState: const DROViewState(),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump(); // Process the stream event.

      expect(find.textContaining('10.500'), findsOneWidget);
      expect(find.textContaining('20.250'), findsOneWidget);
      expect(find.textContaining('5.125'), findsOneWidget);
      expect(find.textContaining('15.500'), findsOneWidget);
      expect(find.textContaining('25.250'), findsOneWidget);
      expect(find.textContaining('10.125'), findsOneWidget);
    });

    testWidgets('DRO updates when coordinates change', (tester) async {
      final mockDroCubit = MockDROViewCubit();

      final state1 = DROViewState(
        isOperational: true,
        workPosition: Point.xyz(1.0, 2.0, 3.0),
        machinePosition: Point.xyz(4.0, 5.0, 6.0),
      );
      final state2 = DROViewState(
        isOperational: true,
        workPosition: Point.xyz(7.5, 8.5, 9.5),
        machinePosition: Point.xyz(10.5, 11.5, 12.5),
      );

      whenListen(
        mockDroCubit,
        Stream.fromIterable([state1, state2]),
        initialState: state1,
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump(); // Process state1 (already initial).
      await tester.pump(); // Process state2 from stream.

      // After processing both events, final state should show state2.
      expect(find.textContaining('7.500'), findsOneWidget);
      expect(find.textContaining('8.500'), findsOneWidget);
      expect(find.textContaining('9.500'), findsOneWidget);

      expect(find.textContaining('1.000'), findsNothing);
      expect(find.textContaining('2.000'), findsNothing);
      expect(find.textContaining('3.000'), findsNothing);
    });
  });
}
