import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('MachineProfile programDirectory', () {
    test('defaults to null when unset', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      expect(profile.programDirectory, isNull);
    });

    test('constructor sets programDirectory', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        programDirectory: '/home/operator/nc_files',
      );

      expect(profile.programDirectory, '/home/operator/nc_files');
    });

    test('copyWith sets programDirectory', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
      );

      final updated = profile.copyWith(
        programDirectory: '/home/operator/nc_files',
      );

      expect(updated.programDirectory, '/home/operator/nc_files');
    });

    test('copyWith preserves programDirectory when not overridden', () {
      final profile = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        programDirectory: '/home/operator/nc_files',
      );

      final copied = profile.copyWith(name: 'Updated');

      expect(copied.name, 'Updated');
      expect(copied.programDirectory, '/home/operator/nc_files');
    });

    test('Equatable props include programDirectory', () {
      final profileA = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        programDirectory: '/a',
      );

      final profileB = MachineProfile(
        id: 'test-id',
        name: 'Test',
        controllerAddress: 'ws://localhost:81',
        programDirectory: '/b',
      );

      expect(profileA, isNot(equals(profileB)));
    });
  });
}
