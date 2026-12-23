import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/thermion/filament_space.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

void main() {
  /// @spec §spec:coordinate-system — CNC Z-up converts to Filament Y-up at the render boundary
  group('cncFilamentSpace', () {
    test('maps CNC (x, y, z) to Filament (x, z, -y)', () {
      expect(
        cncFilamentSpace.point(vm.Vector3(10, 20, 30)),
        vm.Vector3(10, 30, -20),
      );
    });
  });
}
