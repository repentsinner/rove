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
  group('DRODisplay Integration', () {
    late MockDROViewCubit mockDroCubit;

    setUp(() {
      mockDroCubit = MockDROViewCubit();
    });

    testWidgets('displays machine coordinates when connected with data', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(10.123, 20.456, 30.789),
          machinePosition: Point.xyz(15.123, 25.456, 35.789),
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('10.123'), findsOneWidget);
      expect(find.textContaining('20.456'), findsOneWidget);
      expect(find.textContaining('30.789'), findsOneWidget);

      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('15.123'), findsOneWidget);
      expect(find.textContaining('25.456'), findsOneWidget);
      expect(find.textContaining('35.789'), findsOneWidget);
    });

    testWidgets('hides display when not connected', (tester) async {
      when(() => mockDroCubit.state).thenReturn(const DROViewState());

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsNothing);
      expect(find.textContaining('MPos'), findsNothing);
    });

    testWidgets('hides display when in address configured state', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(const DROViewState());

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsNothing);
      expect(find.textContaining('MPos'), findsNothing);
    });

    testWidgets('shows not set when connected but no coordinates', (
      tester,
    ) async {
      when(
        () => mockDroCubit.state,
      ).thenReturn(const DROViewState(isOperational: true));

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('not set'), findsNWidgets(2));
    });
  });
}
