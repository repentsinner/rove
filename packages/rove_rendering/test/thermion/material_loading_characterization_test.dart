import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rove_rendering/src/bundled_material_loader.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_lines/tech_lines.dart' show ScreenLineRenderer;
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

/// A Filament app that records the bytes of each material it creates.
class _RecordingApp implements FilamentApp<dynamic> {
  final created = <Uint8List>[];

  @override
  Future<Material<dynamic>> createMaterial(Uint8List data) async {
    created.add(data);

    return _InertMaterial();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

class _InertMaterial implements Material<dynamic> {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _InertViewer implements ThermionViewer {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// The file of an asset [key]: the app's own for an unprefixed key, the
/// package's for a `packages/<name>/` key, located through the
/// workspace's package config.
String _assetPath(String key) {
  const prefix = 'packages/';
  if (!key.startsWith(prefix)) return '../../$key';
  final rest = key.substring(prefix.length);
  final slash = rest.indexOf('/');
  final name = rest.substring(0, slash);
  final configFile = File('../../.dart_tool/package_config.json');
  final config =
      jsonDecode(configFile.readAsStringSync()) as Map<String, Object?>;
  final package = (config['packages']! as List<Object?>)
      .cast<Map<String, Object?>>()
      .firstWhere((p) => p['name'] == name);
  final rootUri = package['rootUri']! as String;
  final root = configFile.absolute.uri.resolve(
    rootUri.endsWith('/') ? rootUri : '$rootUri/',
  );

  return root.resolve(rest.substring(slash + 1)).toFilePath();
}

/// [bytes] with its package version one past what it records, as a
/// material compiled for another Filament release reads.
Uint8List _stale(Uint8List bytes) {
  final copy = Uint8List.fromList(bytes);
  final data = ByteData.sublistView(copy, 12, 16);
  data.setUint32(0, data.getUint32(0, Endian.little) + 1, Endian.little);

  return copy;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// @spec §spec:renderer-interface — each material loads from its asset key, and a stale material never reaches Filament, pinned before loading moves to the caller's loader
  group('material loading', () {
    late _RecordingApp app;
    late List<String> requested;
    late Map<String, Uint8List> served;
    var staleKeys = <String>{};

    setUp(() {
      app = _RecordingApp();
      FilamentApp.instance = app;
      requested = [];
      served = {};
      staleKeys = {};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/assets', (message) async {
            final key = utf8.decode(message!.buffer.asUint8List());
            requested.add(key);
            final file = await File(_assetPath(key)).readAsBytes();
            final bytes = staleKeys.contains(key) ? _stale(file) : file;
            served[key] = bytes;

            return ByteData.sublistView(bytes);
          });
    });

    tearDown(() {
      FilamentApp.instance = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/assets', null);
    });

    test('the ground fill creates its material from its asset', () async {
      final service = GroundFillMaterialService(groundFillMaterialAsset);

      await service.initialize(loadBundledMaterial);

      expect(requested, ['assets/materials/ground_fill.filamat']);
      expect(app.created, [served[requested.single]]);
      expect(service.isInitialized, isTrue);
    });

    test('the ground fill rejects a stale material', () async {
      staleKeys = {'assets/materials/ground_fill.filamat'};
      final service = GroundFillMaterialService(groundFillMaterialAsset);

      await service.initialize(loadBundledMaterial);

      expect(app.created, isEmpty);
      expect(service.isInitialized, isFalse);
    });

    test('the tool indicator creates its still and spinning materials from '
        'their assets', () async {
      final service = ToolIndicatorMaterialService();

      await service.initialize(loadBundledMaterial);

      expect(requested, [
        'assets/materials/tool_indicator.filamat',
        'assets/materials/spinning_tool.filamat',
      ]);
      expect(app.created, [for (final key in requested) served[key]]);
      expect(service.isInitialized, isTrue);
    });

    test('a stale spinning material leaves the still tool drawable', () async {
      staleKeys = {'assets/materials/spinning_tool.filamat'};
      final service = ToolIndicatorMaterialService();

      await service.initialize(loadBundledMaterial);

      expect(app.created, [served['assets/materials/tool_indicator.filamat']]);
      expect(service.isInitialized, isTrue);
    });

    test('the tool indicator rejects a stale material', () async {
      staleKeys = {'assets/materials/tool_indicator.filamat'};
      final service = ToolIndicatorMaterialService();

      await service.initialize(loadBundledMaterial);

      expect(app.created, isEmpty);
      expect(service.isInitialized, isFalse);
    });

    test('the billboard creates its material from its asset', () async {
      final service = BillboardMaterialService();

      await service.initialize(loadBundledMaterial);

      expect(requested, [
        'packages/tech_vis_thermion/assets/materials/billboard.filamat',
      ]);
      expect(app.created, [served[requested.single]]);
      expect(service.material, isNotNull);
    });

    test('the billboard rejects a stale material', () async {
      staleKeys = {
        'packages/tech_vis_thermion/assets/materials/billboard.filamat',
      };
      final service = BillboardMaterialService();

      await service.initialize(loadBundledMaterial);

      expect(app.created, isEmpty);
      expect(service.material, isNull);
    });

    test(
      'the lines create their materials, then the ground grid style',
      () async {
        final service = cncSceneLines();

        await service.initialize(_InertViewer(), loadBundledMaterial);

        expect(requested, [
          ScreenLineRenderer.bodyMaterialAsset,
          ScreenLineRenderer.edgeMaterialAsset,
          groundGridStyleAssets.body,
          groundGridStyleAssets.edge,
        ]);
        expect(app.created, [for (final key in requested) served[key]]);
        expect(service.isInitialized, isTrue);
        expect(service.groundGridStyle, isNotNull);
      },
    );

    test('the lines reject a stale line material', () async {
      staleKeys = {ScreenLineRenderer.bodyMaterialAsset};
      final service = cncSceneLines();

      await service.initialize(_InertViewer(), loadBundledMaterial);

      expect(app.created, isEmpty);
      expect(service.isInitialized, isFalse);
    });
  });
}
