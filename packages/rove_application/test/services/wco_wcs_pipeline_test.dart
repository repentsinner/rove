import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

/// @spec §spec:work-zero-setup — WCO/WCS data pipeline from distributor to cubit
void main() {
  group('CoordinateUpdate carries WCO/WCS', () {
    test('stores workCoordinateOffsets when provided', () {
      final update = CoordinateUpdate(
        workPosition: Point.xyz(0, 0, 0),
        machinePosition: Point.xyz(10, 20, 30),
        workCoordinateOffsets: Point.xyz(10, 20, 30),
      );
      expect(update.workCoordinateOffsets, isNotNull);
      expect(update.workCoordinateOffsets!.x, equals(10));
      expect(update.workCoordinateOffsets!.y, equals(20));
      expect(update.workCoordinateOffsets!.z, equals(30));
    });

    test('stores workCoordinateSystem when provided', () {
      const update = CoordinateUpdate(
        workCoordinateSystem: WorkCoordinateSystem(systemNumber: 0),
      );
      expect(update.workCoordinateSystem, isNotNull);
      expect(update.workCoordinateSystem!.gCodeName, equals('G54'));
    });

    test('defaults to null when WCO/WCS omitted', () {
      final update = CoordinateUpdate(machinePosition: Point.xyz(1, 2, 3));
      expect(update.workCoordinateOffsets, isNull);
      expect(update.workCoordinateSystem, isNull);
    });
  });

  group('MachineCoordinatesCubit forwards WCO/WCS from stream', () {
    late MachineCoordinatesCubit cubit;
    late MockMachineMessageDistributor mockDistributor;
    late StreamController<CoordinateUpdate> coordController;

    setUp(() {
      mockDistributor = MockMachineMessageDistributor();
      coordController = StreamController<CoordinateUpdate>.broadcast();

      when(
        () => mockDistributor.coordinateUpdates,
      ).thenAnswer((_) => coordController.stream);

      cubit = MachineCoordinatesCubit(
        mockDistributor,
        link: FakeConnectionStateProvider.opened(),
      );
    });

    tearDown(() {
      cubit.close();
      coordController.close();
    });

    test('cubit state includes WCO when distributor sends it', () async {
      coordController.add(
        CoordinateUpdate(
          workPosition: Point.xyz(0, 0, 0),
          machinePosition: Point.xyz(10, 20, 30),
          workCoordinateOffsets: Point.xyz(10, 20, 30),
          workCoordinateSystem: const WorkCoordinateSystem(systemNumber: 0),
        ),
      );

      // Give the stream listener time to process
      await Future<void>.delayed(Duration.zero);

      final state = cubit.state;
      expect(
        state,
        isA<MachineCoordinatesUpdated>()
            .having((s) => s.workCoordinateOffsets?.x, 'wco.x', equals(10.0))
            .having((s) => s.workCoordinateOffsets?.y, 'wco.y', equals(20.0))
            .having((s) => s.workCoordinateOffsets?.z, 'wco.z', equals(30.0))
            .having(
              (s) => s.workCoordinateSystem?.gCodeName,
              'wcs',
              equals('G54'),
            ),
      );
    });

    test('cubit state has null WCO/WCS when not in report', () async {
      coordController.add(
        CoordinateUpdate(
          workPosition: Point.xyz(5, 5, 5),
          machinePosition: Point.xyz(15, 15, 15),
        ),
      );

      await Future<void>.delayed(Duration.zero);

      final state = cubit.state;
      expect(
        state,
        isA<MachineCoordinatesUpdated>()
            .having((s) => s.workCoordinateOffsets, 'wco', isNull)
            .having((s) => s.workCoordinateSystem, 'wcs', isNull),
      );
    });
  });
}
