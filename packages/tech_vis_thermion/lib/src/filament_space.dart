import 'package:tech_vis/tech_vis.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// The render boundary between a scene's declared space and Filament.
///
/// The scene and every `tech_vis` call work in the space its
/// [CoordinateConvention] declares. Filament is right-handed and Y up. The
/// renderer converts a point or a transform here and nowhere else.
///
/// The mapping is a rotation that takes the declared up axis to Filament
/// +Y, the first axis of the convention's ground plane to Filament +X, and
/// the second to Filament -Z. For a right-handed Z-up scene that is
/// Filament.x = x, Filament.y = z, Filament.z = -y. A rotation
/// preserves handedness, so a winding or a cross product computed in the
/// declared space stays valid after conversion. glTF models are natively
/// Y-up, matching Filament without rotation.
final class FilamentSpace {
  /// Creates the mapping from the space [convention] declares to Filament.
  ///
  /// Throws an [ArgumentError] for a left-handed convention. Filament is
  /// right-handed, so reaching it takes a reflection, which reverses the
  /// winding of every mesh and turns its faces inside out.
  factory FilamentSpace(CoordinateConvention convention) {
    if (convention.handedness != Handedness.right) {
      throw ArgumentError.value(
        convention,
        'convention',
        'Filament is right-handed; a left-handed space needs a reflection',
      );
    }
    final (:u, :v) = convention.planeAxes;
    final x = u.index;
    final y = convention.up.index;
    final negZ = v.index;

    // Columns are the Filament images of the declared X, Y, and Z axes.
    final matrix = vm.Matrix4.zero()
      ..setEntry(0, x, 1)
      ..setEntry(1, y, 1)
      ..setEntry(2, negZ, -1)
      ..setEntry(3, 3, 1);

    return FilamentSpace._(convention, x, y, negZ, matrix);
  }

  FilamentSpace._(
    this.convention,
    this._x,
    this._y,
    this._negZ,
    this._fromDeclared,
  ) : _toDeclared = _fromDeclared.transposed();

  /// The convention of the declared space.
  final CoordinateConvention convention;

  /// Index of the declared axis that becomes Filament +X.
  final int _x;

  /// Index of the declared axis that becomes Filament +Y, the up axis.
  final int _y;

  /// Index of the declared axis that becomes Filament -Z.
  final int _negZ;

  /// The rotation from the declared space to Filament.
  final vm.Matrix4 _fromDeclared;

  /// The inverse of [_fromDeclared]. The mapping is a rotation, so it is
  /// the transpose.
  final vm.Matrix4 _toDeclared;

  /// [point] in Filament coordinates.
  vm.Vector3 point(vm.Vector3 point) {
    final (x, y, z) = components(point);

    return vm.Vector3(x, y, z);
  }

  /// The Filament components of [point] as a record, for loops that write
  /// them straight into typed buffers and would otherwise allocate a vector
  /// per point.
  @pragma('vm:prefer-inline')
  (double, double, double) components(vm.Vector3 point) =>
      (point[_x], point[_y], -point[_negZ]);

  /// [filament] in the declared space.
  vm.Vector3 fromFilament(vm.Vector3 filament) => vm.Vector3.zero()
    ..[_x] = filament.x
    ..[_y] = filament.y
    ..[_negZ] = -filament.z;

  /// A model transform that places geometry in the declared space,
  /// composed with the conversion so it places the same geometry in
  /// Filament world coordinates.
  vm.Matrix4 transform(vm.Matrix4 transform) =>
      _fromDeclared.multiplied(transform);

  /// A transform that moves geometry within the declared space, as the
  /// transform that moves the same geometry, already in Filament
  /// coordinates, within Filament world space.
  vm.Matrix4 placement(vm.Matrix4 transform) =>
      _fromDeclared.multiplied(transform)..multiply(_toDeclared);
}
