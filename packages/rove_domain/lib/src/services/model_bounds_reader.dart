import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:vector_math/vector_math_64.dart' as vm;

/// Names a model file and where the scene places it: the inputs a model's
/// bounds in machine coordinates are read from (§spec:model-bounds).
///
/// Two keys are equal when they name the same file at the same position
/// and scale, so a result read for one placement is not used for another.
final class ModelBoundsKey extends Equatable {
  /// Creates the key of the model at [assetPath], with its origin at
  /// [position] in machine coordinates, drawn at [scale].
  ModelBoundsKey({
    required this.assetPath,
    required vm.Vector3 position,
    this.scale = 1.0,
  }) : x = position.x,
       y = position.y,
       z = position.z;

  /// Path of the model file, as the scene's model element names it. A
  /// bundled model's path is its bundle key, such as
  /// `assets/models/tree.glb`, with or without the `asset://` scheme.
  /// Keys compare the path as written, so the two forms of one file make
  /// two keys.
  final String assetPath;

  /// Components of the model origin, held apart so the key cannot change
  /// after it is made.
  final double x;
  final double y;
  final double z;

  /// Uniform scale the model is drawn at.
  final double scale;

  /// Model origin in machine coordinates.
  vm.Vector3 get position => vm.Vector3(x, y, z);

  @override
  List<Object?> get props => [assetPath, x, y, z, scale];
}

/// Reads a model file's bounds (§spec:model-bounds).
///
/// The scene asks through this port because reading a file is I/O, which
/// infrastructure implements (§spec:layered-design).
abstract interface class ModelBoundsReader {
  /// Returns the bounds of the model [key] names, in machine coordinates
  /// as [key] places it, or null when they cannot be read.
  Future<BoundingBox?> read(ModelBoundsKey key);
}
