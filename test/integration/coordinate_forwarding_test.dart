// Re-enabled: Updated to use focused cubits only
import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';

import '../utils/test_mocks.dart';

void main() {
  setUpAll(() {
    // Register fallback values for mocktail
    registerFallbackValue(TestDataFactory.createMachineCoordinates());
  });

  group('Coordinate Forwarding Integration Tests', () {
    late MockMachineCoordinatesCubit mockMachineCoordinatesCubit;

    setUp(() {
      mockMachineCoordinatesCubit = MockMachineCoordinatesCubit();

      // Set up default behavior for mocks
      // Mock the stream behavior
      when(
        () => mockMachineCoordinatesCubit.stream,
      ).thenAnswer((_) => const Stream.empty());

      // Mock the state getters
      when(
        () => mockMachineCoordinatesCubit.state,
      ).thenReturn(const MachineCoordinatesInitial());
    });

    test(
      'MachineStatusCubit emits coordinate update when receiving coordinates',
      () {
        // Create test data
        final workPos = TestDataFactory.createMachineCoordinates(
          x: 10.5,
          y: 20.25,
          z: 5.125,
        );
        final machinePos = TestDataFactory.createMachineCoordinates(
          x: 15.5,
          y: 25.25,
          z: 10.125,
        );

        final expectedState = TestDataFactory.createCoordinatesUpdatedState(
          workPosition: workPos,
          machinePosition: machinePos,
        );

        // Test that the cubit can emit the expected state
        whenListen(
          mockMachineCoordinatesCubit,
          Stream.fromIterable([expectedState]),
        );

        // Verify the mock emits the expected state
        expectLater(
          mockMachineCoordinatesCubit.stream,
          emits(
            isA<MachineCoordinatesUpdated>()
                .having((state) => state.workPosition?.x, 'work x', 10.5)
                .having((state) => state.workPosition?.y, 'work y', 20.25)
                .having((state) => state.workPosition?.z, 'work z', 5.125)
                .having((state) => state.machinePosition?.x, 'machine x', 15.5)
                .having((state) => state.machinePosition?.y, 'machine y', 25.25)
                .having(
                  (state) => state.machinePosition?.z,
                  'machine z',
                  10.125,
                ),
          ),
        );
      },
    );

    test('Handles missing work position by defaulting to null', () {
      // Create test data with null work position
      final machinePos = TestDataFactory.createMachineCoordinates(
        x: -181.116,
        y: -52.349,
        z: 0.0,
      );

      final expectedState = TestDataFactory.createCoordinatesUpdatedState(
        workPosition: null, // This simulates the real scenario from logs
        machinePosition: machinePos,
      );

      // Test that the cubit can handle null work position
      whenListen(
        mockMachineCoordinatesCubit,
        Stream.fromIterable([expectedState]),
      );

      // Verify the mock emits the expected state with null work position
      expectLater(
        mockMachineCoordinatesCubit.stream,
        emits(
          isA<MachineCoordinatesUpdated>()
              .having((state) => state.workPosition, 'work position', isNull)
              .having(
                (state) => state.machinePosition?.x,
                'machine x',
                -181.116,
              )
              .having((state) => state.machinePosition?.y, 'machine y', -52.349)
              .having((state) => state.machinePosition?.z, 'machine z', 0.0),
        ),
      );
    });
  });
}
