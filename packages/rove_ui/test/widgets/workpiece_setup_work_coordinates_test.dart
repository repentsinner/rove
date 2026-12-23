import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' as cnc;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_ui/rove_ui.dart';

import '../helpers/mock_blocs.dart';
import '../helpers/pump_helpers.dart';

/// §spec:work-coordinate-control — the Work Coordinates section fires typed
/// domain commands (SetWorkZeroCommand / SelectWorkCoordinateSystemCommand)
/// through CommunicationService.sendTypedCommand, never a hand-built grbl
/// string. The redundant `$#` fixture-table re-query is gone; the DRO
/// updates from the live status report.
/// A WCS other than G54, so a guessed default is told apart from the
/// reported one.
const _g55 = WorkCoordinateSystem(systemNumber: 1);

void main() {
  setUpAll(() {
    registerFallbackValue(const HomingRequested());
    registerFallbackValue(const StatusRequestCommand());
  });

  MachineProfile activeProfile() => MachineProfile(
    id: '1',
    name: 'Router',
    controllerAddress: 'ws://localhost:81',
  );

  /// Pumps the section with the controller reporting [wcs] active, or no
  /// active WCS when it is null.
  Future<MockCommunicationService> pumpWorkCoordinates(
    WidgetTester tester, {
    WorkCoordinateSystem? wcs = _g55,
  }) async {
    final lifecycle = MockSystemLifecycleCubit();
    when(() => lifecycle.state).thenReturn(operationalIdle());
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());

    final profile = MockProfileManagementBloc();
    when(() => profile.state).thenReturn(
      ProfileManagementLoaded(
        profiles: [activeProfile()],
        activeProfile: activeProfile(),
      ),
    );
    when(() => profile.stream).thenAnswer((_) => const Stream.empty());

    final comms = MockCommunicationService();
    when(
      () => comms.connectionStateStream,
    ).thenAnswer((_) => const Stream<CncConnectionState>.empty());
    when(() => comms.sendTypedCommand(any())).thenAnswer((_) async => true);
    when(() => comms.sendCommand(any())).thenAnswer((_) async => true);

    final coordinates = MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(
      MachineCoordinatesUpdated(
        workPosition: cnc.Point.xyz(0, 0, 0),
        machinePosition: cnc.Point.xyz(0, 0, 0),
        workCoordinateSystem: wcs,
      ),
    );
    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());

    await pumpWithProviders(
      tester,
      const WorkpieceSetup(),
      lifecycleCubit: lifecycle,
      profileBloc: profile,
      communicationService: comms,
      coordinatesCubit: coordinates,
    );
    return comms;
  }

  Future<void> tapZero(WidgetTester tester, String label) async {
    final button = find.widgetWithText(FilledButton, label);
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
  }

  // G10 L20 writes the slot it names, so a guessed WCS zeroes the wrong
  // slot (§spec:work-zero-setup).
  testWidgets('Set Work Zero is refused, with the reason, until the '
      'controller reports the active WCS', (tester) async {
    final comms = await pumpWorkCoordinates(tester, wcs: null);

    await tapZero(tester, 'X Zero');

    verifyNever(() => comms.sendTypedCommand(any()));
    expect(
      find.text(
        'Waiting for the controller to report the active work '
        'coordinate system.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('X Zero fires a typed SetWorkZeroCommand for X on the '
      'reported WCS', (tester) async {
    final comms = await pumpWorkCoordinates(tester);

    await tapZero(tester, 'X Zero');

    final captured = verify(
      () => comms.sendTypedCommand(captureAny()),
    ).captured;
    expect(captured, hasLength(1));
    expect(captured.single, SetWorkZeroCommand(axes: {cnc.Axis.x}, wcs: _g55));
  });

  testWidgets('XYZ Zero fires a typed SetWorkZeroCommand for all axes', (
    tester,
  ) async {
    final comms = await pumpWorkCoordinates(tester);

    await tapZero(tester, 'XYZ Zero');

    final captured = verify(
      () => comms.sendTypedCommand(captureAny()),
    ).captured;
    expect(
      captured.single,
      SetWorkZeroCommand(axes: {cnc.Axis.x, cnc.Axis.y, cnc.Axis.z}, wcs: _g55),
    );
  });

  testWidgets('setting work zero fires no raw `\$#` re-query', (tester) async {
    final comms = await pumpWorkCoordinates(tester);

    await tapZero(tester, 'Z Zero');
    // Allow any (removed) delayed re-query to fire if it still existed.
    await tester.pump(const Duration(milliseconds: 200));

    verifyNever(() => comms.sendCommand(any()));
  });
}
