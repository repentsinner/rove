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
  group('DRO Coordinate Fix Tests', () {
    late MockDROViewCubit mockDroCubit;

    setUp(() {
      mockDroCubit = MockDROViewCubit();
    });

    testWidgets('DRO shows only MPos when work position is null (undefined)', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          machinePosition: Point.xyz(-181.116, -52.349, 0.0),
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('not set'), findsOneWidget);
      expect(find.textContaining('-181.116'), findsOneWidget);
      expect(find.textContaining('-52.349'), findsOneWidget);
      expect(find.textContaining('0.000'), findsOneWidget);
    });

    testWidgets(
      'DRO shows both WPos and MPos when work position is actually 0,0,0',
      (tester) async {
        when(() => mockDroCubit.state).thenReturn(
          DROViewState(
            isOperational: true,
            workPosition: Point.xyz(0.0, 0.0, 0.0),
            machinePosition: Point.xyz(-181.116, -52.349, 0.0),
          ),
        );

        await tester.pumpWidget(_buildDro(mockDroCubit));
        await tester.pump();

        expect(find.textContaining('WPos'), findsOneWidget);
        expect(find.textContaining('MPos'), findsOneWidget);

        final wposText = tester.widget<Text>(find.textContaining('WPos'));
        expect(wposText.data, contains('0.000'));

        final mposText = tester.widget<Text>(find.textContaining('MPos'));
        expect(mposText.data, contains('-181.116'));
        expect(mposText.data, contains('-52.349'));
        expect(mposText.data, contains('0.000'));
      },
    );
  });
}
