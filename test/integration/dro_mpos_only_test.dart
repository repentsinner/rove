import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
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
  group('DRO MPos Only Tests', () {
    late MockDROViewCubit mockDroCubit;

    setUp(() {
      mockDroCubit = MockDROViewCubit();
    });

    testWidgets('DRO shows "not set" for WPos when WPos is null', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          machinePosition: Point.xyz(15.5, 25.25, 10.125),
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('not set'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('15.500'), findsOneWidget);
      expect(find.textContaining('25.250'), findsOneWidget);
      expect(find.textContaining('10.125'), findsOneWidget);
    });

    testWidgets('DRO shows coordinates for WPos when WPos is provided', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(10.5, 20.25, 5.125),
          machinePosition: Point.xyz(15.5, 25.25, 10.125),
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('not set'), findsNothing);
      expect(find.textContaining('10.500'), findsOneWidget);
      expect(find.textContaining('20.250'), findsOneWidget);
      expect(find.textContaining('5.125'), findsOneWidget);
      expect(find.textContaining('15.500'), findsOneWidget);
      expect(find.textContaining('25.250'), findsOneWidget);
      expect(find.textContaining('10.125'), findsOneWidget);
    });
  });
}
