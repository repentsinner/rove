import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:test/test.dart';

void main() {
  group('UserTaskType sort order', () {
    test('info sorts after guidance', () {
      expect(UserTaskType.info.index, greaterThan(UserTaskType.guidance.index));
    });

    test('enum order is error > warning > guidance > info', () {
      const values = UserTaskType.values;
      expect(values[0], UserTaskType.error);
      expect(values[1], UserTaskType.warning);
      expect(values[2], UserTaskType.guidance);
      expect(values[3], UserTaskType.info);
    });

    test('info has display name Info', () {
      expect(UserTaskType.info.displayName, 'Info');
    });
  });
}
