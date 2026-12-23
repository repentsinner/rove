import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show AssetBundle;
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

final _log = Logger('GltfModelBoundsReader');

/// Loads the bytes of the model file at a path.
typedef ModelFileLoader = Future<Uint8List> Function(String assetPath);

/// The scheme a bundled asset's path may carry. The renderer's engine
/// loads a bundled model by a URI with it.
const _assetScheme = 'asset://';

/// Returns a loader of the model files [bundle] holds.
///
/// The loader takes the path the bundle keys a file by, such as
/// `assets/models/tree.glb`, with or without the `asset://` scheme, the
/// two forms the renderer takes for a model.
ModelFileLoader bundledModelFileLoader(AssetBundle bundle) =>
    (assetPath) async {
      final key = assetPath.startsWith(_assetScheme)
          ? assetPath.substring(_assetScheme.length)
          : assetPath;
      final data = await bundle.load(key);

      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    };

/// The four bytes `glTF` that open a GLB container, read little-endian.
const _glbMagic = 0x46546C67;

/// The chunk type `JSON`, read little-endian. A GLB container's first
/// chunk has it.
const _glbJsonChunkType = 0x4E4F534A;

/// A GLB header: magic, version and total length, four bytes each.
const _glbHeaderBytes = 12;

/// A GLB chunk header: chunk length and chunk type, four bytes each.
const _glbChunkHeaderBytes = 8;

const _uint32Bytes = 4;

/// Components of a position, and of a node's translation and scale.
const _vec3Length = 3;

/// Components of a node's rotation quaternion.
const _quaternionLength = 4;

/// Components of a node's matrix.
const _matrixLength = 16;

/// Returns the bounds of the scenes of the glTF file [bytes], a GLB
/// container or glTF JSON, or null when the file records none or is
/// malformed.
///
/// The bounds are the box around the corners of every drawn mesh's
/// position accessor `min` and `max`, each carried through its node's
/// transforms and then through [placement]. Without [placement] they are
/// in the file's own space. No vertex is read (§spec:model-bounds).
BoundingBox? gltfSceneBounds(Uint8List bytes, {vm.Matrix4? placement}) {
  try {
    final scene = _SceneBounds(_document(bytes))
      ..include(placement ?? vm.Matrix4.identity());
    final bounds = scene.bounds;
    // Finite numbers can still overflow as the transforms multiply them.
    if (bounds != null && !_isFinite(bounds)) {
      throw const FormatException('the bounds are not finite');
    }

    return bounds;
  } on FormatException catch (error) {
    _log.warning('glTF bounds unreadable: ${error.message}');

    return null;
  }
}

/// Whether every corner coordinate of [box] is a finite number.
bool _isFinite(BoundingBox box) =>
    !box.minBounds.isInfinite &&
    !box.minBounds.isNaN &&
    !box.maxBounds.isInfinite &&
    !box.maxBounds.isNaN;

/// The JSON document of the glTF file [bytes].
Map<String, Object?> _document(Uint8List bytes) {
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(_jsonBytes(bytes)));
  } on FormatException {
    throw const FormatException('the file holds no glTF JSON');
  }
  if (json is! Map<String, Object?>) {
    throw const FormatException('the glTF JSON is not an object');
  }

  return json;
}

/// The bytes of the JSON in [bytes]: the first chunk of a GLB container,
/// or the whole of a glTF JSON file.
Uint8List _jsonBytes(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final isGlb =
      bytes.length >= _uint32Bytes &&
      data.getUint32(0, Endian.little) == _glbMagic;
  if (!isGlb) return bytes;

  const start = _glbHeaderBytes + _glbChunkHeaderBytes;
  if (bytes.length < start) {
    throw const FormatException('the GLB container has no chunk');
  }
  final length = data.getUint32(_glbHeaderBytes, Endian.little);
  final type = data.getUint32(_glbHeaderBytes + _uint32Bytes, Endian.little);
  if (type != _glbJsonChunkType || start + length > bytes.length) {
    throw const FormatException('the GLB container has no whole JSON chunk');
  }

  return Uint8List.sublistView(bytes, start, start + length);
}

/// The box around the meshes a glTF document's scenes draw.
final class _SceneBounds {
  _SceneBounds(this._document);

  final Map<String, Object?> _document;

  /// The box, or null while no mesh is included.
  BoundingBox? bounds;

  /// Includes every mesh of every scene, placed by [root].
  ///
  /// The renderer's engine makes an entity of each scene's nodes and
  /// draws them all, whichever scene the file names as its default, so
  /// the bounds cover every scene. A root node that several scenes share
  /// is drawn once and read once.
  ///
  /// glTF requires the nodes to form a strict tree, so a node reached a
  /// second time ends the read. That covers a node under two parents, a
  /// node listed twice and a node that is its own descendant, and bounds
  /// the work by the file's node count. The nodes yet to read wait on a
  /// list, so a deep chain of nodes takes no call stack.
  void include(vm.Matrix4 root) {
    final pending = [
      for (final index in _rootNodes()) (index: index, parent: root),
    ];
    final visited = <int>{};
    while (pending.isNotEmpty) {
      final (:index, :parent) = pending.removeLast();
      if (!visited.add(index)) {
        throw const FormatException('a node is reached twice');
      }
      final node = _object(_list(_document['nodes'], 'nodes'), index, 'node');
      final world = parent.multiplied(_localTransform(node));
      final mesh = node['mesh'];
      if (mesh != null) _includeMesh(_index(mesh), world);
      final children = node['children'] ?? const <Object?>[];
      for (final child in _list(children, 'children')) {
        pending.add((index: _index(child), parent: world));
      }
    }
  }

  /// The root nodes of every scene, each once. A scene that lists a node
  /// twice ends the read.
  ///
  /// The engine also makes an entity of a parentless node that no scene
  /// lists. The read leaves such a node out, so a mesh under one is drawn
  /// outside the bounds.
  Set<int> _rootNodes() {
    final scenes = _list(_document['scenes'], 'scenes');
    final roots = <int>{};
    for (var i = 0; i < scenes.length; i++) {
      final nodes = _object(scenes, i, 'scene')['nodes'] ?? const <Object?>[];
      final ofScene = <int>{};
      for (final node in _list(nodes, 'nodes')) {
        if (!ofScene.add(_index(node))) {
          throw const FormatException('a scene lists a node twice');
        }
      }
      roots.addAll(ofScene);
    }

    return roots;
  }

  /// Includes the bounds each position accessor of the mesh [index]
  /// records, their eight corners carried through [world].
  void _includeMesh(int index, vm.Matrix4 world) {
    final mesh = _object(_list(_document['meshes'], 'meshes'), index, 'mesh');
    final primitives = _list(mesh['primitives'], 'primitives');
    for (var i = 0; i < primitives.length; i++) {
      final attributes = _object(primitives, i, 'primitive')['attributes'];
      if (attributes is! Map<String, Object?>) continue;
      // A primitive without positions draws nothing.
      final position = attributes['POSITION'];
      if (position == null) continue;
      final accessor = _object(
        _list(_document['accessors'], 'accessors'),
        _index(position),
        'accessor',
      );
      // Normalized integer positions record their bounds before the
      // decode, so the numbers are not the positions' own.
      if (accessor['normalized'] == true) {
        throw const FormatException('a position accessor is normalized');
      }
      final min = _numbers(accessor['min'], _vec3Length);
      final max = _numbers(accessor['max'], _vec3Length);
      if (min == null || max == null) {
        throw const FormatException('a position accessor records no bounds');
      }
      // The box type reads an inverted extent as empty, which would drop
      // the mesh from the bounds without a trace.
      for (var axis = 0; axis < _vec3Length; axis++) {
        if (min[axis] > max[axis]) {
          throw const FormatException(
            'a position accessor records a minimum above its maximum',
          );
        }
      }
      final box = BoundingBox(
        minBounds: vm.Vector3.array(min),
        maxBounds: vm.Vector3.array(max),
      ).transform(world);
      bounds = bounds?.union(box) ?? box;
    }
  }

  /// The transform [node] gives: its matrix, or its translation, rotation
  /// and scale, each the identity when left out.
  static vm.Matrix4 _localTransform(Map<String, Object?> node) {
    final matrix = _numbers(node['matrix'], _matrixLength);
    if (matrix != null) return vm.Matrix4.fromList(matrix);
    final translation = _numbers(node['translation'], _vec3Length);
    final rotation = _numbers(node['rotation'], _quaternionLength);
    final scale = _numbers(node['scale'], _vec3Length);

    return vm.Matrix4.compose(
      translation == null ? vm.Vector3.zero() : vm.Vector3.array(translation),
      rotation == null
          ? vm.Quaternion.identity()
          : vm.Quaternion(rotation[0], rotation[1], rotation[2], rotation[3]),
      scale == null ? vm.Vector3.all(1) : vm.Vector3.array(scale),
    );
  }

  static List<Object?> _list(Object? value, String name) =>
      value is List ? value : throw FormatException('"$name" is not a list');

  static Map<String, Object?> _object(
    List<Object?> list,
    int index,
    String name,
  ) {
    final value = index >= 0 && index < list.length ? list[index] : null;

    return value is Map<String, Object?>
        ? value
        : throw FormatException('the file has no $name $index');
  }

  static int _index(Object? value) => value is int
      ? value
      : throw const FormatException('an index is not an integer');

  /// [value] as [length] finite numbers, or null when [value] is absent.
  ///
  /// JSON allows a literal past the largest double, which decodes to
  /// infinity, so a number is checked as well as its type.
  static List<double>? _numbers(Object? value, int length) {
    if (value == null) return null;
    if (value is! List || value.length != length) {
      throw FormatException('expected $length finite numbers');
    }

    return [
      for (final number in value)
        number is num && number.isFinite
            ? number.toDouble()
            : throw FormatException('expected $length finite numbers'),
    ];
  }
}

/// Reads a model's bounds from the position accessors its glTF file
/// records, placed in machine coordinates (§spec:model-bounds).
final class GltfModelBoundsReader implements ModelBoundsReader {
  /// Creates a reader that loads model files with [_load].
  const GltfModelBoundsReader(this._load);

  final ModelFileLoader _load;

  @override
  Future<BoundingBox?> read(ModelBoundsKey key) async {
    // A missing asset is reported as an error, which a catch clause may
    // not name, so the failure is taken from the future.
    final bytes = await _load(key.assetPath).then<Uint8List?>(
      (loaded) => loaded,
      onError: (Object error) {
        _log.warning('model file unreadable: $error');

        return null;
      },
    );
    if (bytes == null) return null;

    return gltfSceneBounds(bytes, placement: _placement(key));
  }

  /// The transform from the file's space to machine coordinates: the
  /// file's Y-up axes stood up to Z-up, then the model's scale, then its
  /// position, as the renderer places the model (§spec:coordinate-system).
  static vm.Matrix4 _placement(ModelBoundsKey key) =>
      vm.Matrix4.translation(key.position)
        ..scaleByDouble(key.scale, key.scale, key.scale, 1)
        ..multiply(CoordinateConversionService.gltfYUpToZUpTransform);
}
