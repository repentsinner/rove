import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

void main() {
  /// @spec §spec:digital-readout — MachineCoordinatesCubit provides DRO position updates
  group('MachineCoordinatesCubit', () {
    late MachineCoordinatesCubit cubit;
    late MockMachineMessageDistributor mockDistributor;
    late FakeConnectionStateProvider link;

    setUp(() {
      mockDistributor = MockMachineMessageDistributor();

      // Mock the coordinateUpdates stream to return empty stream
      when(
        () => mockDistributor.coordinateUpdates,
      ).thenAnswer((_) => const Stream.empty());

      link = FakeConnectionStateProvider.opened();
      cubit = MachineCoordinatesCubit(mockDistributor, link: link);
    });

    tearDown(() {
      cubit.close();
    });

    test('should start with initial state', () {
      expect(cubit.state, isA<MachineCoordinatesInitial>());
    });

    test('should update machine coordinates', () {
      // Arrange
      final machinePosition = Point.xyz(10.0, 20.0, -5.0);

      final workPosition = Point.xyz(0.0, 0.0, 0.0);

      // Act
      cubit.updateCoordinates(
        workPosition,
        machinePosition,
        workCoordinateSystem: const WorkCoordinateSystem(
          systemNumber: 0,
        ), // G54
      );

      // Assert
      expect(
        cubit.state,
        isA<MachineCoordinatesUpdated>()
            .having(
              (s) => s.machinePosition?.x,
              'machinePosition.x',
              equals(10.0),
            )
            .having(
              (s) => s.machinePosition?.y,
              'machinePosition.y',
              equals(20.0),
            )
            .having(
              (s) => s.machinePosition?.z,
              'machinePosition.z',
              equals(-5.0),
            )
            .having((s) => s.workPosition?.x, 'workPosition.x', equals(0.0))
            .having((s) => s.workPosition?.y, 'workPosition.y', equals(0.0))
            .having((s) => s.workPosition?.z, 'workPosition.z', equals(0.0))
            .having(
              (s) => s.workCoordinateSystem?.systemNumber,
              'workCoordinateSystem',
              equals(0),
            ),
      );
    });

    test('should update only machine position when work position is null', () {
      // Arrange
      final machinePosition = Point.xyz(50.0, 100.0, -25.0);

      // Act
      cubit.updateCoordinates(null, machinePosition);

      // Assert
      expect(
        cubit.state,
        isA<MachineCoordinatesUpdated>()
            .having(
              (s) => s.machinePosition?.x,
              'machinePosition.x',
              equals(50.0),
            )
            .having(
              (s) => s.machinePosition?.y,
              'machinePosition.y',
              equals(100.0),
            )
            .having(
              (s) => s.machinePosition?.z,
              'machinePosition.z',
              equals(-25.0),
            )
            .having((s) => s.workPosition, 'workPosition', isNull),
      );
    });

    test('should update work coordinate offsets', () {
      // Arrange
      final offsets = Point.xyz(1.0, 2.0, 3.0);

      // Act
      cubit.updateCoordinates(null, null, workCoordinateOffsets: offsets);

      // Assert
      expect(
        cubit.state,
        isA<MachineCoordinatesUpdated>().having(
          (s) => s.workCoordinateOffsets,
          'workCoordinateOffsets',
          equals(offsets),
        ),
      );
    });

    test('should clear coordinates to initial state', () {
      // Arrange - first update coordinates
      cubit.updateCoordinates(
        Point.xyz(10.0, 10.0, 10.0),
        Point.xyz(20.0, 20.0, 20.0),
      );
      expect(
        cubit.state,
        isA<MachineCoordinatesUpdated>().having(
          (s) => s.machinePosition,
          'machinePosition',
          isNotNull,
        ),
      );

      // Act
      link.emit(const CncDisconnected());

      // Assert
      expect(cubit.state, isA<MachineCoordinatesInitial>());

      // A report the closed link delivers late is not taken, and the next
      // link starts with no offset of the last one.
      cubit.updateCoordinates(
        null,
        Point.xyz(1, 2, 3),
        workCoordinateOffsets: Point.xyz(4, 5, 6),
      );
      expect(cubit.state, isA<MachineCoordinatesInitial>());
      link.emit(
        const CncConnected(
          url: 'ws://next.test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      cubit.updateCoordinates(null, Point.xyz(1, 2, 3));
      expect(
        (cubit.state as MachineCoordinatesUpdated).workCoordinateOffsets,
        isNull,
      );
    });

    test('should derive WPos from MPos and WCO when WPos is null', () {
      // Arrange: set WCO first
      cubit.updateCoordinates(
        Point.xyz(0, 0, 0),
        Point.xyz(100, 200, -50),
        workCoordinateOffsets: Point.xyz(100, 200, -50),
      );

      // Act: update with MPos only (no WPos), as grblHAL does when $10=1
      cubit.updateCoordinates(null, Point.xyz(110, 210, -45));

      // Assert: WPos derived as MPos - WCO
      final state = cubit.state as MachineCoordinatesUpdated;
      expect(state.workPosition?.x, equals(10.0));
      expect(state.workPosition?.y, equals(10.0));
      expect(state.workPosition?.z, equals(5.0));
      expect(state.machinePosition?.x, equals(110.0));
    });

    test('should derive MPos from WPos and WCO when MPos is null', () {
      // Arrange: set WCO first
      cubit.updateCoordinates(
        Point.xyz(0, 0, 0),
        Point.xyz(100, 200, -50),
        workCoordinateOffsets: Point.xyz(100, 200, -50),
      );

      // Act: update with WPos only (no MPos), as grblHAL does when $10=0
      cubit.updateCoordinates(Point.xyz(5, 10, 3), null);

      // Assert: MPos derived as WPos + WCO
      final state = cubit.state as MachineCoordinatesUpdated;
      expect(state.machinePosition?.x, equals(105.0));
      expect(state.machinePosition?.y, equals(210.0));
      expect(state.machinePosition?.z, equals(-47.0));
      expect(state.workPosition?.x, equals(5.0));
    });

    test('should handle multiple coordinate updates', () {
      // Act - update multiple times
      cubit.updateCoordinates(null, Point.xyz(1.0, 1.0, 1.0));

      cubit.updateCoordinates(
        null,
        Point.xyz(2.0, 2.0, 2.0),
        workCoordinateSystem: const WorkCoordinateSystem(
          systemNumber: 1,
        ), // G55
      );

      // Assert - should have latest values
      expect(
        cubit.state,
        isA<MachineCoordinatesUpdated>()
            .having(
              (s) => s.machinePosition?.x,
              'machinePosition.x',
              equals(2.0),
            )
            .having(
              (s) => s.machinePosition?.y,
              'machinePosition.y',
              equals(2.0),
            )
            .having(
              (s) => s.machinePosition?.z,
              'machinePosition.z',
              equals(2.0),
            )
            .having(
              (s) => s.workCoordinateSystem?.systemNumber,
              'workCoordinateSystem',
              equals(1),
            ),
      );
    });
  });

  group('MachineCoordinatesState', () {
    test('reports no machine position or system before an update', () {
      const MachineCoordinatesState state = MachineCoordinatesInitial();

      expect(state.machinePosition, isNull);
      expect(state.workCoordinateSystem, isNull);
    });

    test('reports the machine position and system once updated', () {
      final MachineCoordinatesState state = MachineCoordinatesUpdated(
        workPosition: null,
        machinePosition: Point.xyz(1.0, 2.0, 3.0),
        workCoordinateSystem: WorkCoordinateSystem.g55,
      );

      expect(state.machinePosition, Point.xyz(1.0, 2.0, 3.0));
      expect(state.workCoordinateSystem, WorkCoordinateSystem.g55);
    });
  });
}
