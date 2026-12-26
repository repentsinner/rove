import 'dart:async';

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

    /// @spec §spec:digital-readout — last known values draw faded, in place
    testWidgets('fades its values in place while reports are overdue', (
      tester,
    ) async {
      final live = DROViewState(
        isOperational: true,
        machinePosition: Point.xyz(15.123, 25.456, 35.789),
      );
      final states = StreamController<DROViewState>();
      addTearDown(states.close);
      whenListen(mockDroCubit, states.stream, initialState: live);
      await tester.pumpWidget(_buildDro(mockDroCubit));

      double opacity() => tester
          .widget<Opacity>(
            find.descendant(
              of: find.byType(DRODisplay),
              matching: find.byType(Opacity),
            ),
          )
          .opacity;
      final row = find.textContaining('15.123');
      final place = tester.getRect(row);
      expect(opacity(), 1);

      states.add(live.copyWith(reportsOverdue: true));
      await tester.pumpAndSettle();
      expect(opacity(), lessThan(1));
      expect(opacity(), greaterThan(0));
      expect(tester.getRect(row), place);

      states.add(live);
      await tester.pumpAndSettle();
      expect(opacity(), 1);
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
