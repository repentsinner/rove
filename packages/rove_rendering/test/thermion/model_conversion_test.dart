import 'dart:typed_data';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/thermion_label_text_resolver.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_lines/tech_lines.dart'
    show LineBatch, LineSegments, LineStyle, LinearRgba, packLineSegments;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart'
    show
        Geometry,
        Material,
        MaterialInstance,
        Matrix4,
        Texture,
        TextureSampler,
        ThermionAsset,
        ThermionEntity,
        ThermionViewer;
import 'package:vector_math/vector_math_64.dart' as vm;

class _MockViewer extends Mock implements ThermionViewer {}

class _MockLines extends Mock implements SceneLineService {}

class _MockLineBatch extends Mock implements LineBatch {}

class _FakeGeometry extends Fake implements Geometry {}

class _MockToolIndicatorMaterials extends Mock
    implements ToolIndicatorMaterialService {}

/// Answers every call with a completed future.
class _Inert
    implements
        ThermionAsset<dynamic>,
        Texture<dynamic>,
        TextureSampler,
        MaterialInstance<dynamic> {
  @override
  ThermionEntity get entity => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _InertMaterial implements Material<dynamic> {
  @override
  Future<MaterialInstance<dynamic>> createInstance() async => _Inert();

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('not faked: ${invocation.memberName}');
}

/// A loaded glTF.
class _ModelAsset implements ThermionAsset<dynamic> {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  /// @spec §spec:model-bounds — the renderer draws the model file and the elements it is handed
  group('ThermionObjectConverter model', () {
    setUpAll(() {
      registerFallbackValue(
        packLineSegments(
          LineSegments(endpoints: Float32List(6)),
          widthPixels: 1,
        ),
      );
      registerFallbackValue(
        const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
      );
      registerFallbackValue(Matrix4.identity());
      registerFallbackValue(_FakeGeometry());
    });

    test('draws the model file alone, composing no annotations', () async {
      final model = ModelElement(
        id: 'part',
        assetPath: 'models/parts/bracket.glb',
        position: vm.Vector3(300, 200, -50),
        scale: 2,
        key: LineCategory.jobEnvelope,
        front: const SignedAxis(SpatialAxis.x),
      );

      final viewer = _MockViewer();
      final asset = _ModelAsset();
      when(() => viewer.loadGltf(any())).thenAnswer((_) async => asset);

      final lines = _MockLines();
      when(
        () => lines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((_) async {
        final batch = _MockLineBatch();
        when(() => batch.assets).thenReturn([_Inert()]);
        return batch;
      });

      final text = ThermionLabelTextResolver();
      final converter = cncObjectConverter(
        lines,
        _MockToolIndicatorMaterials(),
        rasterizer: text,
        groundFillMaterialService: GroundFillMaterialService(
          groundFillMaterialAsset,
        ),
        billboardMaterialService: BillboardMaterialService.withMaterial(
          _InertMaterial(),
        ),
      );

      final result = await converter.convertCategory(
        viewer,
        SceneCategory(name: 'background', elements: [model]),
        categoryName: 'background',
      );

      verify(() => viewer.loadGltf('asset://models/parts/bracket.glb'));
      expect(result.assets, [same(asset)]);
      expect(result.assetsByObjectId['part'], same(asset));

      // No box, label, ground plane or dimension.
      verifyNever(
        () => lines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      );
      expect(result.lineBatches, isEmpty);
      expect(result.billboardMetadata, isEmpty);
      expect(result.groundPlanes, isEmpty);
      expect(result.dimensions, isEmpty);
    });
  });
}
