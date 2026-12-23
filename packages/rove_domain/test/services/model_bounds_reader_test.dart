import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

ModelBoundsKey _key({
  String assetPath = 'assets/models/tree.glb',
  vm.Vector3? position,
  double? scale,
}) => scale == null
    ? ModelBoundsKey(
        assetPath: assetPath,
        position: position ?? vm.Vector3(1, 2, 3),
      )
    : ModelBoundsKey(
        assetPath: assetPath,
        position: position ?? vm.Vector3(1, 2, 3),
        scale: scale,
      );

/// @spec §spec:model-bounds — bounds are keyed by the model file and its placement
void main() {
  group('ModelBoundsKey', () {
    test('two keys of the same file at the same placement are equal', () {
      expect(_key(), _key());
      expect(_key().hashCode, _key().hashCode);
    });

    test('another file is another key', () {
      expect(_key(assetPath: 'assets/models/rock.glb'), isNot(_key()));
    });

    test('a position that differs on any axis is another key', () {
      expect(_key(position: vm.Vector3(9, 2, 3)), isNot(_key()));
      expect(_key(position: vm.Vector3(1, 9, 3)), isNot(_key()));
      expect(_key(position: vm.Vector3(1, 2, 9)), isNot(_key()));
    });

    test('another scale is another key', () {
      expect(_key(scale: 2), isNot(_key()));
    });

    test('a model given no scale is drawn at its own size', () {
      expect(_key().scale, 1);
      expect(_key(scale: 1), _key());
    });

    test('holds the position it was made with', () {
      expect(_key().position, vm.Vector3(1, 2, 3));
    });

    test('does not change when the position it was made from does', () {
      final position = vm.Vector3(1, 2, 3);
      final key = _key(position: position);

      position.x = 50;

      expect(key, _key());
    });
  });
}
