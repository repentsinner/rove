import 'package:bloc_test/bloc_test.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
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
  group('DRO Display WCS Tests', () {
    late MockDROViewCubit mockDroCubit;

    setUp(() {
      mockDroCubit = MockDROViewCubit();
    });

    testWidgets('DRO shows WCS info even when work position is null', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          machinePosition: Point.create(x: 10.0, y: 20.0, z: 30.0),
          workCoordinateSystem: WorkCoordinateSystem(systemNumber: 0),
          wcsLabel: 'G54',
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pumpAndSettle();

      expect(find.textContaining('WPos (G54)'), findsOneWidget);
      expect(find.textContaining('not set'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('10.000'), findsOneWidget);
      expect(find.textContaining('20.000'), findsOneWidget);
      expect(find.textContaining('30.000'), findsOneWidget);
    });

    testWidgets('DRO shows WCS info with different work coordinate systems', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          machinePosition: Point.create(x: 5.0, y: 10.0, z: 15.0),
          workCoordinateSystem: WorkCoordinateSystem(systemNumber: 1),
          wcsLabel: 'G55',
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pumpAndSettle();

      expect(find.textContaining('WPos (G55)'), findsOneWidget);
      expect(find.textContaining('not set'), findsOneWidget);
    });

    testWidgets('DRO shows both WCS info and work position when available', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          workPosition: Point.create(x: 1.0, y: 2.0, z: 3.0),
          machinePosition: Point.create(x: 11.0, y: 22.0, z: 33.0),
          workCoordinateSystem: WorkCoordinateSystem(systemNumber: 2),
          wcsLabel: 'G56',
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pumpAndSettle();

      expect(find.textContaining('WPos (G56)'), findsOneWidget);
      final wposText = tester.widget<Text>(find.textContaining('WPos (G56)'));
      expect(wposText.data, contains('1.000'));
      expect(wposText.data, contains('2.000'));
      expect(wposText.data, contains('3.000'));

      expect(find.textContaining('MPos'), findsOneWidget);
      final mposText = tester.widget<Text>(find.textContaining('MPos'));
      expect(mposText.data, contains('11.000'));
      expect(mposText.data, contains('22.000'));
      expect(mposText.data, contains('33.000'));
    });

    testWidgets('DRO shows plain WPos when no WCS info available', (
      tester,
    ) async {
      when(
        () => mockDroCubit.state,
      ).thenReturn(const DROViewState(isOperational: true));

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pumpAndSettle();

      expect(find.textContaining('WPos'), findsOneWidget);
      expect(find.textContaining('G5'), findsNothing);
      // Both WPos and MPos show "not set" when no coordinates available.
      expect(find.textContaining('not set'), findsNWidgets(2));
    });
  });
}
