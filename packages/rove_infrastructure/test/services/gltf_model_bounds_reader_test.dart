import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show CachingAssetBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/services/gltf_model_bounds_reader.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

const _tolerance = 1e-9;

/// The app's bundled models, relative to this package.
const _bundledModels = '../../assets/models';
const _idleModel = '$_bundledModels/bonsai.glb';
const _sphereModel = '$_bundledModels/sphere.glb';

const _glbMagic = 0x46546C67;
const _glbVersion = 2;
const _jsonChunkType = 0x4E4F534A;
const _glbHeaderBytes = 12;
const _chunkHeaderBytes = 8;

/// A GLB header and a chunk header are fields of four bytes each.
const _uint32Bytes = 4;

/// Where a GLB header holds the container's version and its total length.
const _glbVersionOffset = _uint32Bytes;
const _glbLengthOffset = 2 * _uint32Bytes;

/// Where a chunk header holds the chunk's type, after its length.
const _chunkTypeOffset = _uint32Bytes;

/// The glTF component type of 32-bit floats, which positions are stored as.
const _floatComponentType = 5126;

/// Vertices each test accessor claims. The bounds read no vertex, so any
/// count serves.
const _vertexCount = 8;

/// Bytes cut from the end of a GLB to leave its JSON chunk incomplete.
const _truncatedBytes = 10;

/// A GLB container holding [document] as its JSON chunk and no binary
/// chunk, which is all the bounds read.
Uint8List _glb(Map<String, Object?> document) {
  final json = utf8.encode(jsonEncode(document));
  final total = _glbHeaderBytes + _chunkHeaderBytes + json.length;
  final bytes = Uint8List(total);
  ByteData.sublistView(bytes)
    ..setUint32(0, _glbMagic, Endian.little)
    ..setUint32(_glbVersionOffset, _glbVersion, Endian.little)
    ..setUint32(_glbLengthOffset, total, Endian.little)
    ..setUint32(_glbHeaderBytes, json.length, Endian.little)
    ..setUint32(
      _glbHeaderBytes + _chunkTypeOffset,
      _jsonChunkType,
      Endian.little,
    );
  bytes.setAll(_glbHeaderBytes + _chunkHeaderBytes, json);
  return bytes;
}

/// A number in a document that [_withOverflowingLiteral] rewrites.
const _overflowMarker = 12345.5;

/// A number literal past the largest double, which JSON allows and a
/// decoder reads as infinity.
const _overflowingLiteral = '1e999';

/// The glTF JSON of [document] with each [_overflowMarker] written as
/// [_overflowingLiteral], which an encoder cannot write itself.
Uint8List _withOverflowingLiteral(Map<String, Object?> document) {
  final json = jsonEncode(document);
  if (!json.contains('$_overflowMarker')) {
    throw ArgumentError('the document holds no $_overflowMarker');
  }
  return Uint8List.fromList(
    utf8.encode(json.replaceAll('$_overflowMarker', _overflowingLiteral)),
  );
}

/// A finite number whose square is past the largest double.
const _huge = 1e200;

/// Nodes in a graph that doubles its paths at every node, so walking each
/// path would take 2^59 visits.
const _doublingNodes = 60;

/// Nodes in a single chain, more than the frames the Dart stack holds.
const _chainNodes = 100000;

/// Long enough for a walk that visits each node once, and far short of one
/// that walks every path.
const _walkTimeout = Timeout(Duration(seconds: 20));

/// A glTF document whose mesh `i` has one primitive with the position
/// bounds `boxes[i]`, drawn by [nodes] under the root nodes [roots].
Map<String, Object?> _document({
  required List<({List<double>? min, List<double>? max})> boxes,
  required List<Map<String, Object?>> nodes,
  List<int> roots = const [0],
}) => {
  'asset': {'version': '2.0'},
  'scene': 0,
  'scenes': [
    {'nodes': roots},
  ],
  'nodes': nodes,
  'meshes': [
    for (var i = 0; i < boxes.length; i++)
      {
        'primitives': [
          {
            'attributes': {'POSITION': i},
          },
        ],
      },
  ],
  'accessors': [
    for (final box in boxes)
      {
        'componentType': _floatComponentType,
        'count': _vertexCount,
        'type': 'VEC3',
        'min': ?box.min,
        'max': ?box.max,
      },
  ],
};

({List<double>? min, List<double>? max}) _box(
  List<double> min,
  List<double> max,
) => (min: min, max: max);

/// The quaternion of a turn of [degrees] about [axis], as glTF writes it.
List<double> _rotation(vm.Vector3 axis, double degrees) {
  final q = vm.Quaternion.axisAngle(axis, degrees * math.pi / 180);
  return [q.x, q.y, q.z, q.w];
}

void _expectBox(
  BoundingBox? actual,
  List<double> min,
  List<double> max, {
  double tolerance = _tolerance,
}) {
  expect(actual, isNotNull);
  for (var axis = 0; axis < 3; axis++) {
    expect(
      actual!.minBounds[axis],
      closeTo(min[axis], tolerance),
      reason: 'min axis $axis',
    );
    expect(
      actual.maxBounds[axis],
      closeTo(max[axis], tolerance),
      reason: 'max axis $axis',
    );
  }
}

/// A bundle holding [bytes] under every key, which records the keys it
/// is asked for.
final class _RecordingBundle extends CachingAssetBundle {
  _RecordingBundle(this.bytes);

  final Uint8List bytes;
  final asked = <String>[];

  @override
  Future<ByteData> load(String key) async {
    asked.add(key);
    return ByteData.sublistView(bytes);
  }
}

GltfModelBoundsReader _readerOf(Uint8List bytes) =>
    GltfModelBoundsReader((_) async => bytes);

ModelBoundsKey _key({
  String assetPath = 'model.glb',
  vm.Vector3? position,
  double scale = 1.0,
}) => ModelBoundsKey(
  assetPath: assetPath,
  position: position ?? vm.Vector3.zero(),
  scale: scale,
);

/// The world transform of every node that draws a mesh, paired with the
/// position bounds of each of that mesh's primitives, read from [bytes]
/// independently of the adapter. These are the renderables and local
/// boxes [_rendererBounds] measures, as the renderer walks them.
List<({vm.Matrix4 world, vm.Vector3 min, vm.Vector3 max})> _meshBoxes(
  Uint8List bytes,
) {
  final data = ByteData.sublistView(bytes);
  final jsonLength = data.getUint32(_glbHeaderBytes, Endian.little);
  const start = _glbHeaderBytes + _chunkHeaderBytes;
  final document =
      jsonDecode(utf8.decode(bytes.sublist(start, start + jsonLength)))
          as Map<String, Object?>;
  List<Object?> list(String name) => document[name]! as List<Object?>;
  vm.Vector3 vector(Object? value) {
    final numbers = (value! as List<Object?>).cast<num>();
    return vm.Vector3(
      numbers[0].toDouble(),
      numbers[1].toDouble(),
      numbers[2].toDouble(),
    );
  }

  final boxes = <({vm.Matrix4 world, vm.Vector3 min, vm.Vector3 max})>[];
  void visit(int index, vm.Matrix4 parent) {
    final node = list('nodes')[index]! as Map<String, Object?>;
    final rotation = (node['rotation'] as List<Object?>?)?.cast<num>();
    final local = vm.Matrix4.compose(
      node['translation'] == null
          ? vm.Vector3.zero()
          : vector(node['translation']),
      rotation == null
          ? vm.Quaternion.identity()
          : vm.Quaternion(
              rotation[0].toDouble(),
              rotation[1].toDouble(),
              rotation[2].toDouble(),
              rotation[3].toDouble(),
            ),
      node['scale'] == null ? vm.Vector3.all(1) : vector(node['scale']),
    );
    final world = parent.multiplied(local);
    if (node['mesh'] case final int mesh) {
      final primitives =
          (list('meshes')[mesh]! as Map<String, Object?>)['primitives']!
              as List<Object?>;
      for (final primitive in primitives) {
        final attributes =
            (primitive! as Map<String, Object?>)['attributes']!
                as Map<String, Object?>;
        final accessor =
            list('accessors')[attributes['POSITION']! as int]!
                as Map<String, Object?>;
        boxes.add((
          world: world,
          min: vector(accessor['min']),
          max: vector(accessor['max']),
        ));
      }
    }
    for (final child in (node['children'] as List<Object?>?) ?? const []) {
      visit(child! as int, world);
    }
  }

  final scene = list('scenes')[document['scene']! as int]!;
  for (final root in (scene as Map<String, Object?>)['nodes']! as List) {
    visit(root as int, vm.Matrix4.identity());
  }
  return boxes;
}

/// The bounds the renderer measures for the model in [bytes] placed by
/// [key]: each renderable's minimum and maximum corner through its world
/// transform, then through the model transform, then from the engine's
/// Y-up space to machine coordinates (x, -z, y).
///
/// This mirrors `_convertModelWithAabb` in rove_rendering's
/// `thermion_object_converter.dart`, which carries two corners of each
/// box, so the tests can compare the reader with what the renderer
/// reports for the same file. Under a node turned off the axes those two
/// corners miss the box's extent. The reader carries all eight, which
/// gives the larger box that frames and annotates the model
/// conservatively (§spec:model-bounds).
BoundingBox _rendererBounds(Uint8List bytes, ModelBoundsKey key) {
  final lo = vm.Vector3.all(double.infinity);
  final hi = vm.Vector3.all(double.negativeInfinity);
  for (final box in _meshBoxes(bytes)) {
    for (final corner in [box.min, box.max]) {
      final engine = box.world.transformed3(corner) * key.scale;
      final machine = vm.Vector3(engine.x, -engine.z, engine.y) + key.position;
      vm.Vector3.min(lo, machine, lo);
      vm.Vector3.max(hi, machine, hi);
    }
  }
  return BoundingBox(minBounds: lo, maxBounds: hi);
}

/// @spec §spec:model-bounds — a model's bounds are read from its file's position accessors
void main() {
  group('glTF scene bounds', () {
    test('a mesh under an untransformed node has its accessor bounds', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([-1, -2, -3], [1, 2, 3]),
          ],
          nodes: [
            {'mesh': 0},
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [-1, -2, -3], [1, 2, 3]);
    });

    test('a quarter turn of the node swaps the axes it turns', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [2, 1, 1]),
          ],
          nodes: [
            {'mesh': 0, 'rotation': _rotation(vm.Vector3(0, 0, 1), 90)},
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [-1, 0, 0], [0, 2, 1]);
    });

    test('a node turned off the axes bounds all eight corners', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([-1, -1, -1], [1, 1, 1]),
          ],
          nodes: [
            {'mesh': 0, 'rotation': _rotation(vm.Vector3(0, 1, 0), 45)},
          ],
        ),
      );

      _expectBox(
        gltfSceneBounds(bytes),
        [-math.sqrt2, -1, -math.sqrt2],
        [math.sqrt2, 1, math.sqrt2],
      );
    });

    test('a scaled node scales the bounds on each axis', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([-1, 0, 1], [1, 1, 2]),
          ],
          nodes: [
            {
              'mesh': 0,
              'scale': [2, 3, 4],
            },
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [-2, 0, 4], [2, 3, 8]);
    });

    test('a child node takes its parent\'s transform', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
          ],
          nodes: [
            {
              'children': [1],
              'translation': [10, 0, 0],
              'scale': [2, 2, 2],
            },
            {
              'mesh': 0,
              'translation': [1, 0, 0],
            },
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [12, 0, 0], [14, 2, 2]);
    });

    test('a node placed by a matrix takes the matrix', () {
      final matrix = vm.Matrix4.translationValues(5, 6, 7)
        ..scaleByVector3(vm.Vector3(2, 2, 2));
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
          ],
          nodes: [
            {'mesh': 0, 'matrix': matrix.storage.toList()},
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [5, 6, 7], [7, 8, 9]);
    });

    test('several meshes give the box around all of them', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
            _box([-5, 2, 0], [-4, 3, 9]),
          ],
          nodes: [
            {'mesh': 0},
            {'mesh': 1},
          ],
          roots: [0, 1],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [-5, 0, 0], [1, 3, 9]);
    });

    // The renderer's engine makes an entity of every scene's nodes and
    // draws them all, so the bounds cover every scene.
    test('a file of several scenes gives the box around every scene\'s '
        'meshes', () {
      final bytes = _glb({
        ..._document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
            _box([-5, 2, 0], [-4, 3, 9]),
          ],
          nodes: [
            {'mesh': 0},
            {'mesh': 1},
          ],
        ),
        'scenes': [
          {
            'nodes': [0],
          },
          {
            'nodes': [1],
          },
        ],
      });

      _expectBox(gltfSceneBounds(bytes), [-5, 0, 0], [1, 3, 9]);
    });

    test('a root node two scenes share is read once', () {
      final bytes = _glb({
        ..._document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
          ],
          nodes: [
            {'mesh': 0},
          ],
        ),
        'scenes': [
          {
            'nodes': [0],
          },
          {
            'nodes': [0],
          },
        ],
      });

      _expectBox(gltfSceneBounds(bytes), [0, 0, 0], [1, 1, 1]);
    });

    test('a node outside every scene does not count', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
            _box([-50, -50, -50], [50, 50, 50]),
          ],
          nodes: [
            {'mesh': 0},
            {'mesh': 1},
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [0, 0, 0], [1, 1, 1]);
    });

    test('a file of glTF JSON reads as a GLB container does', () {
      final document = _document(
        boxes: [
          _box([-1, -2, -3], [1, 2, 3]),
        ],
        nodes: [
          {'mesh': 0},
        ],
      );
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(document)));

      _expectBox(gltfSceneBounds(bytes), [-1, -2, -3], [1, 2, 3]);
    });

    test('a position accessor that records no minimum gives no bounds', () {
      final bytes = _glb(
        _document(
          boxes: [
            (min: null, max: [1, 1, 1]),
          ],
          nodes: [
            {'mesh': 0},
          ],
        ),
      );

      expect(gltfSceneBounds(bytes), isNull);
    });

    test('a position accessor that records no maximum gives no bounds, '
        'whatever the other meshes record', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
            (min: [0, 0, 0], max: null),
          ],
          nodes: [
            {'mesh': 0},
            {'mesh': 1},
          ],
          roots: [0, 1],
        ),
      );

      expect(gltfSceneBounds(bytes), isNull);
    });

    test('a scene that draws no mesh gives no bounds', () {
      final bytes = _glb(_document(boxes: [], nodes: [{}]));

      expect(gltfSceneBounds(bytes), isNull);
    });

    test('a graph whose every node lists the next one twice gives no '
        'bounds without walking each of its paths', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
          ],
          nodes: [
            for (var i = 0; i < _doublingNodes - 1; i++)
              {
                'children': [i + 1, i + 1],
              },
            {'mesh': 0},
          ],
        ),
      );

      expect(gltfSceneBounds(bytes), isNull);
    }, timeout: _walkTimeout);

    test('a chain of nodes deeper than the call stack reads without '
        'overflowing it', () {
      final bytes = _glb(
        _document(
          boxes: [
            _box([0, 0, 0], [1, 1, 1]),
          ],
          nodes: [
            for (var i = 0; i < _chainNodes - 1; i++)
              {
                'children': [i + 1],
              },
            {'mesh': 0},
          ],
        ),
      );

      _expectBox(gltfSceneBounds(bytes), [0, 0, 0], [1, 1, 1]);
    }, timeout: _walkTimeout);

    group('a malformed file gives no bounds:', () {
      final malformed = <String, Uint8List>{
        'no bytes': Uint8List(0),
        'bytes that are neither GLB nor JSON': Uint8List.fromList([
          0xDE,
          0xAD,
          0xBE,
          0xEF,
          0x00,
          0x01,
        ]),
        'JSON that is not an object': Uint8List.fromList(utf8.encode('[1]')),
        'JSON nested deeper than the call stack': Uint8List.fromList(
          utf8.encode('[' * _chainNodes),
        ),
        'a GLB cut off inside its JSON chunk': () {
          final whole = _glb(
            _document(
              boxes: [
                _box([0, 0, 0], [1, 1, 1]),
              ],
              nodes: [
                {'mesh': 0},
              ],
            ),
          );
          return Uint8List.sublistView(
            whole,
            0,
            whole.length - _truncatedBytes,
          );
        }(),
        'a GLB header with no chunk': () {
          final header = Uint8List(_glbHeaderBytes);
          ByteData.sublistView(header)
            ..setUint32(0, _glbMagic, Endian.little)
            ..setUint32(_glbVersionOffset, _glbVersion, Endian.little)
            ..setUint32(_glbLengthOffset, _glbHeaderBytes, Endian.little);
          return header;
        }(),
        'a scene naming a node the file lacks': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {'mesh': 0},
            ],
            roots: [3],
          ),
        ),
        'a node naming a mesh the file lacks': _glb(
          _document(
            boxes: [],
            nodes: [
              {'mesh': 2},
            ],
          ),
        ),
        'a node that is its own descendant': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {
                'mesh': 0,
                'children': [1],
              },
              {
                'children': [0],
              },
            ],
          ),
        ),
        'a node under two parents': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {
                'children': [2],
              },
              {
                'children': [2],
              },
              {'mesh': 0},
            ],
            roots: [0, 1],
          ),
        ),
        'a node listed twice by its parent': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {
                'children': [1, 1],
              },
              {'mesh': 0},
            ],
          ),
        ),
        'a node listed twice by the scene': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {'mesh': 0},
            ],
            roots: [0, 0],
          ),
        ),
        'bounds of the wrong length': _glb(
          _document(
            boxes: [
              _box([0, 0], [1, 1, 1]),
            ],
            nodes: [
              {'mesh': 0},
            ],
          ),
        ),
        for (final (axis, min) in const [
          ('x', [2.0, 0.0, 0.0]),
          ('y', [0.0, 2.0, 0.0]),
          ('z', [0.0, 0.0, 2.0]),
        ])
          'a minimum above its maximum on $axis': _glb(
            _document(
              boxes: [
                _box(min, [1, 1, 1]),
              ],
              nodes: [
                {'mesh': 0},
              ],
            ),
          ),
        'a bound written past the largest double': _withOverflowingLiteral(
          _document(
            boxes: [
              _box([0, 0, 0], [1, _overflowMarker, 1]),
            ],
            nodes: [
              {'mesh': 0},
            ],
          ),
        ),
        'a transform written past the largest double': _withOverflowingLiteral(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {
                'mesh': 0,
                'translation': [0, _overflowMarker, 0],
              },
            ],
          ),
        ),
        'finite bounds a node scales past the largest double': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [_huge, 1, 1]),
            ],
            nodes: [
              {
                'mesh': 0,
                'scale': [_huge, 1, 1],
              },
            ],
          ),
        ),
        'a transform that is not numbers': _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [1, 1, 1]),
            ],
            nodes: [
              {'mesh': 0, 'translation': 'left'},
            ],
          ),
        ),
      };

      for (final MapEntry(key: name, value: bytes) in malformed.entries) {
        test(name, () => expect(gltfSceneBounds(bytes), isNull));
      }
    });
  });

  group('GltfModelBoundsReader', () {
    final upright = _glb(
      _document(
        boxes: [
          _box([-1, 0, -3], [1, 5, 2]),
        ],
        nodes: [
          {'mesh': 0},
        ],
      ),
    );

    /// @spec §spec:coordinate-system — a glTF model is Y-up and the scene is Z-up
    test('stands the model up in machine coordinates: the file\'s up axis '
        'becomes Z and its depth runs along -Y', () async {
      final bounds = await _readerOf(upright).read(_key());

      _expectBox(bounds, [-1, -2, 0], [1, 3, 5]);
    });

    test(
      'places the bounds by the model\'s scale, then its position',
      () async {
        final bounds = await _readerOf(
          upright,
        ).read(_key(position: vm.Vector3(100, 200, 300), scale: 2));

        _expectBox(bounds, [98, 196, 300], [102, 206, 310]);
      },
    );

    test('asks for the file the key names', () async {
      final asked = <String>[];
      final reader = GltfModelBoundsReader((path) async {
        asked.add(path);
        return upright;
      });

      await reader.read(_key(assetPath: 'assets/models/tree.glb'));

      expect(asked, ['assets/models/tree.glb']);
    });

    test('gives no bounds for a file that cannot be loaded', () async {
      final reader = GltfModelBoundsReader(
        (path) => Future.error(StateError('no such asset: $path')),
      );

      expect(await reader.read(_key()), isNull);
    });

    test('gives no bounds for a model its placement carries past the '
        'largest double', () async {
      final reader = _readerOf(
        _glb(
          _document(
            boxes: [
              _box([0, 0, 0], [_huge, 1, 1]),
            ],
            nodes: [
              {'mesh': 0},
            ],
          ),
        ),
      );

      expect(await reader.read(_key(scale: _huge)), isNull);
    });

    test('gives no bounds for a malformed file', () async {
      final reader = _readerOf(Uint8List.fromList([1, 2, 3]));

      expect(await reader.read(_key()), isNull);
    });
  });

  group('bundledModelFileLoader', () {
    const bundleKey = 'assets/models/tree.glb';
    final contents = Uint8List.fromList([1, 2, 3]);

    test('loads a path the bundle keys the file by', () async {
      final bundle = _RecordingBundle(contents);

      final loaded = await bundledModelFileLoader(bundle)(bundleKey);

      expect(bundle.asked, [bundleKey]);
      expect(loaded, contents);
    });

    test('loads a path carrying the asset scheme, as the renderer takes '
        'both forms', () async {
      final bundle = _RecordingBundle(contents);

      final loaded = await bundledModelFileLoader(bundle)('asset://$bundleKey');

      expect(bundle.asked, [bundleKey]);
      expect(loaded, contents);
    });

    test('loads the bytes of a view into a larger buffer', () async {
      final buffer = Uint8List.fromList([9, 1, 2, 3, 9]);
      final bundle = _RecordingBundle(Uint8List.sublistView(buffer, 1, 4));

      expect(await bundledModelFileLoader(bundle)(bundleKey), contents);
    });
  });

  group('bundled models', () {
    Uint8List load(String path) => File(path).readAsBytesSync();

    test('the reader measures a model with no turned node as the renderer '
        'does', () async {
      final bytes = load(_sphereModel);
      final key = _key(position: vm.Vector3(10, 20, 30), scale: 3);

      final bounds = await _readerOf(bytes).read(key);

      final rendered = _rendererBounds(bytes, key);
      _expectBox(
        bounds,
        rendered.minBounds.storage,
        rendered.maxBounds.storage,
      );
    });

    // The idle model's crown hangs under a node turned off the axes. The
    // renderer carries two corners of each mesh's box through the node
    // transforms, and the reader carries all eight (§spec:model-bounds), so
    // the reader's box is the larger on the axes the turn mixes.
    group('the idle model', () {
      // Millimetres. The values are far from one another, so a mistaken
      // axis or sign shows well outside it.
      const pinTolerance = 1e-3;
      late Uint8List bytes;
      late BoundingBox bounds;
      late BoundingBox rendered;

      setUp(() async {
        bytes = load(_idleModel);
        final key = _key(assetPath: 'assets/models/bonsai.glb');
        bounds = (await _readerOf(bytes).read(key))!;
        rendered = _rendererBounds(bytes, key);
      });

      test('has the bounds its file records', () {
        _expectBox(
          bounds,
          [-110.731, -59.087, -1.981],
          [128.332, 190.216, 288.560],
          tolerance: pinTolerance,
        );
      });

      test('is centred where the renderer centres it along Y, the axis '
          'no turned node reaches the ends of', () {
        expect(bounds.center.y, closeTo(rendered.center.y, pinTolerance));
        expect(bounds.minBounds.y, closeTo(rendered.minBounds.y, pinTolerance));
        expect(bounds.maxBounds.y, closeTo(rendered.maxBounds.y, pinTolerance));
      });

      test('stands on the same ground as the renderer measures', () {
        expect(bounds.minBounds.z, closeTo(rendered.minBounds.z, pinTolerance));
      });

      test('encloses the box the renderer measures', () {
        for (var axis = 0; axis < 3; axis++) {
          expect(
            bounds.minBounds[axis],
            lessThanOrEqualTo(rendered.minBounds[axis] + pinTolerance),
          );
          expect(
            bounds.maxBounds[axis],
            greaterThanOrEqualTo(rendered.maxBounds[axis] - pinTolerance),
          );
        }
      });

      test('is centred above the renderer\'s centre by the crown\'s '
          'conservative corners', () {
        final gap = bounds.center - rendered.center;

        expect(rendered.center.x, closeTo(6.492, pinTolerance));
        expect(rendered.center.z, closeTo(118.278, pinTolerance));
        expect(gap.x, closeTo(2.308, pinTolerance));
        expect(gap.y, closeTo(0, pinTolerance));
        expect(gap.z, closeTo(25.011, pinTolerance));
      });
    });
  });
}
