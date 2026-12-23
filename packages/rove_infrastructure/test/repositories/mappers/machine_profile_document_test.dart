import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_infrastructure/src/repositories/mappers/machine_profile_mapper.dart';
import 'package:test/test.dart';

/// @spec §spec:layered-design — a profile crosses the repository port as
/// an opaque document. Only the mapper knows its format.
void main() {
  group('MachineProfileMapper document form', () {
    test('a profile survives the round trip through a document', () {
      final profile = MachineProfile(
        id: 'p1',
        name: 'Bench router',
        controllerAddress: 'ws://192.168.1.100:81',
      );

      final restored = MachineProfileMapper.fromDocument(
        MachineProfileMapper.toDocument(profile),
      );

      expect(restored.id, 'p1');
      expect(restored.name, 'Bench router');
      expect(restored.controllerAddress, 'ws://192.168.1.100:81');
    });

    test('text that is not JSON is an invalid document', () {
      expect(
        () => MachineProfileMapper.fromDocument(
          const ProfileDocument('not json'),
        ),
        throwsA(
          isA<InvalidProfileDocument>().having(
            (e) => e.message,
            'message',
            'Invalid JSON file',
          ),
        ),
      );
    });

    test('JSON that is not an object is an invalid document', () {
      expect(
        () =>
            MachineProfileMapper.fromDocument(const ProfileDocument('[1, 2]')),
        throwsA(isA<InvalidProfileDocument>()),
      );
    });
  });
}
