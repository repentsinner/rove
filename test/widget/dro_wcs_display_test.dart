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
  group('DRO WCS Display', () {
    late MockDROViewCubit mockDroCubit;

    setUp(() {
      mockDroCubit = MockDROViewCubit();
    });

    testWidgets('displays WCS information next to WPos label when available', (
      tester,
    ) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(10.123, 20.456, 30.789),
          machinePosition: Point.xyz(15.123, 25.456, 35.789),
          workCoordinateSystem: WorkCoordinateSystem(systemNumber: 0),
          wcsLabel: 'G54',
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos (G54)'), findsOneWidget);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('10.123'), findsOneWidget);
      expect(find.textContaining('20.456'), findsOneWidget);
      expect(find.textContaining('30.789'), findsOneWidget);
    });

    testWidgets('displays plain WPos label when WCS is not available', (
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
      expect(find.textContaining('WPos (G54)'), findsNothing);
      expect(find.textContaining('MPos'), findsOneWidget);
      expect(find.textContaining('10.123'), findsOneWidget);
    });

    testWidgets('displays different WCS systems correctly', (tester) async {
      when(() => mockDroCubit.state).thenReturn(
        DROViewState(
          isOperational: true,
          workPosition: Point.xyz(5.0, 10.0, 15.0),
          machinePosition: Point.xyz(8.0, 13.0, 18.0),
          workCoordinateSystem: WorkCoordinateSystem(systemNumber: 1),
          wcsLabel: 'G55',
        ),
      );

      await tester.pumpWidget(_buildDro(mockDroCubit));
      await tester.pump();

      expect(find.textContaining('WPos (G55)'), findsOneWidget);
    });
  });
}
