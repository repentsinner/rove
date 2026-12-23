import 'dart:ui' show Color;

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_rendering/src/thermion/cnc_scene_drawing.dart';
import 'package:rove_rendering/src/thermion/filament_space.dart';
import 'package:rove_rendering/src/thermion/thermion_label_text_resolver.dart';
import 'package:rove_rendering/src/thermion/tool_indicator_material_service.dart';
import 'package:tech_lines/tech_lines.dart'
    show
        ConsumerStyle,
        LineBatch,
        LineSegments,
        LineStyle,
        LinearRgba,
        PackedLines,
        packLineSegments;
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

class MockThermionViewer extends Mock implements ThermionViewer {}

class MockThermionAsset extends Mock implements ThermionAsset<dynamic> {}

class MockSceneLineService extends Mock implements SceneLineService {}

class MockLineBatch extends Mock implements LineBatch {}

class MockGroundFillMaterialService extends Mock
    implements GroundFillMaterialService {}

/// The ground grid style a mocked line service hands out.
class _GroundGridStyle implements ConsumerStyle {
  @override
  String get name => 'ground_grid';
}

/// One batch the converter asked the line service for.
typedef _BatchRequest = ({
  PackedLines lines,
  LineStyle style,
  String category,
  bool carriesProgress,
  ConsumerStyle? consumerStyle,
});

class MockToolIndicatorMaterialService extends Mock
    implements ToolIndicatorMaterialService {}

class MockMaterialInstance extends Mock implements MaterialInstance<dynamic> {}

class FakeGeometry extends Fake implements Geometry {}

class FakeMatrix4 extends Fake implements Matrix4 {}

/// A style resolver that gives every key one [color], one pixel wide.
class _OneColorResolver implements SceneStyleResolver {
  const _OneColorResolver(this.color);

  final SceneColor color;

  @override
  SceneColor colorOf(Object? key) => color;

  @override
  SceneLineStyle lineStyleOf(Object? key) =>
      const SceneLineStyle(widthPixels: 1);
}

class MockFilamentApp extends Mock implements FilamentApp<dynamic> {}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeGeometry());
    registerFallbackValue(FakeMatrix4());
    registerFallbackValue(const Color(0xFFFFFFFF));
    registerFallbackValue(const SceneColor(1, 1, 1, 1));
    registerFallbackValue(AlphaMode.OPAQUE);
    registerFallbackValue(CullingMode.NONE);
    registerFallbackValue(
      packLineSegments(LineSegments(endpoints: Float32List(6)), widthPixels: 1),
    );
    registerFallbackValue(
      const LineStyle(widthPixels: 1, color: LinearRgba(1, 1, 1)),
    );
    registerFallbackValue(
      GroundFadeParameters(
        center: vm.Vector3.zero(),
        u: vm.Vector3(1, 0, 0),
        v: vm.Vector3(0, 0, -1),
        radius: 1,
      ),
    );
    registerFallbackValue(<double>[]);
  });

  /// @spec §spec:renderer-architecture — ThermionObjectConverter maps scene elements to Filament entities
  group('ThermionObjectConverter', () {
    late ThermionObjectConverter converter;
    late MockThermionViewer mockViewer;
    late MockSceneLineService mockLines;

    /// Answers every batch request with a batch of one asset, and returns
    /// the requests as they arrive.
    List<_BatchRequest> stubLines() {
      final captured = <_BatchRequest>[];
      when(
        () => mockLines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((invocation) async {
        final lines = invocation.positionalArguments[0] as PackedLines;
        captured.add((
          lines: lines,
          style: invocation.positionalArguments[1] as LineStyle,
          category: invocation.namedArguments[#category] as String,
          carriesProgress: invocation.namedArguments[#carriesProgress] as bool,
          consumerStyle:
              invocation.namedArguments[#consumerStyle] as ConsumerStyle?,
        ));
        final batch = MockLineBatch();
        when(() => batch.assets).thenReturn([MockThermionAsset()]);
        when(() => batch.vertexCount).thenReturn(lines.vertexCount);
        when(() => batch.hasVertexColors).thenReturn(lines.hasVertexColors);

        return batch;
      });

      return captured;
    }

    late MockToolIndicatorMaterialService mockToolIndicatorMaterialService;

    setUp(() {
      mockLines = MockSceneLineService();
      mockToolIndicatorMaterialService = MockToolIndicatorMaterialService();
      converter = cncObjectConverter(
        mockLines,
        mockToolIndicatorMaterialService,
        rasterizer: ThermionLabelTextResolver(),
        groundFillMaterialService: GroundFillMaterialService(
          groundFillMaterialAsset,
        ),
      );
      mockViewer = MockThermionViewer();
    });

    group('convertCategory', () {
      test('returns empty result for null category', () async {
        final result = await converter.convertCategory(
          mockViewer,
          null,
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        expect(result.billboardMetadata, isEmpty);
        verifyNever(() => mockViewer.createGeometry(any()));
      });

      test('returns empty result for category with no objects', () async {
        const category = SceneCategory(name: 'test', elements: []);
        final result = await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        expect(result.billboardMetadata, isEmpty);
      });

      // Destination sphere test lives in its own group (requires FilamentApp setup)
    });

    group('line batching', () {
      test("packs the category's own lines and leaves its toolpath to the "
          'geometry worker', () {
        final category = SceneCategory(
          name: 'test',
          elements: [
            const ToolpathSource(
              program: ToolpathProgram(
                text: 'G0 X0 Y0 Z1\nG1 X10 F300\n',
                startDistanceMode: .absolute,
                startUnits: .millimeters,
              ),
              style: ToolpathStyle(),
            ),
            PrimitiveElement(
              QuadPrimitive(
                corners: [
                  vm.Vector3.zero(),
                  vm.Vector3(10, 0, 0),
                  vm.Vector3(10, 10, 0),
                  vm.Vector3(0, 10, 0),
                ],
                key: LineCategory.workEnvelope,
              ),
            ),
            PrimitiveElement(
              LinePrimitive(
                start: vm.Vector3(100, 0, 0),
                end: vm.Vector3(110, 0, 0),
                widthPixels: 1,
                key: LineCategory.workEnvelope,
              ),
            ),
          ],
        );

        final packed = converter.packOwnLines(category);

        // Only the one line: a quad is a face, not an outline.
        expect(packed, hasLength(1));
        expect(packed.last.key, LineCategory.workEnvelope);
        expect(packed.last.vertexCount, 4);
        expect(packed.last.lines.positions.sublist(0, 3), [100, 0, 0]);
      });

      SceneCategory linesOf(List<LinePrimitive> lines) => SceneCategory(
        name: 'test',
        elements: [for (final line in lines) PrimitiveElement(line)],
      );

      test('uploads one line batch per category in its theme color', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3(0, 0, 0),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
            LinePrimitive(
              start: vm.Vector3(1, 0, 0),
              end: vm.Vector3(2, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
            LinePrimitive(
              start: vm.Vector3(0, 1, 0),
              end: vm.Vector3(1, 1, 0),
              widthPixels: 1,
              key: LineCategory.zAxis,
            ),
          ]),
          categoryName: 'test',
        );

        expect(captured.map((c) => c.lines.segmentCount), [2, 1]);
        expect(captured.map((c) => c.style.color), [
          linearRgbaOf(converter.styles.colorOf(LineCategory.xAxis)),
          linearRgbaOf(converter.styles.colorOf(LineCategory.zAxis)),
        ]);
        expect(captured.every((c) => c.category == 'test'), isTrue);
        expect(captured.any((c) => c.carriesProgress), isFalse);
      });

      test('draws each batch in the color the style resolver gives its '
          'key', () async {
        final captured = stubLines();
        const color = SceneColor(0.2, 0.4, 0.6, 1);
        converter.styles = const _OneColorResolver(color);

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3(0, 0, 0),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
          ]),
          categoryName: 'test',
        );

        expect(captured.map((c) => c.style.color), [linearRgbaOf(color)]);
      });

      test("draws a batch at its lines' opacity", () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.workEnvelope,
              opacity: 0.3,
            ),
          ]),
          categoryName: 'test',
        );

        expect(captured.single.style.opacity, 0.3);
      });

      test('marks toolpath batches for the progress cursor', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: const ToolpathSegmentKey(
                category: .linearMove,
                progressEnd: 0,
              ),
            ),
          ]),
          categoryName: 'test',
        );

        expect(captured.single.carriesProgress, isTrue);
      });

      test('packs screen-space attributes in Filament coordinates', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3(10, 20, 30),
              end: vm.Vector3(40, 50, 60),
              widthPixels: 5,
              key: LineCategory.xAxis,
            ),
          ]),
          categoryName: 'test',
        );

        final lines = captured.single.lines;
        // CNC(10,20,30) → Filament(10, 30, -20); CNC(40,50,60) → (40, 60, -50).
        // Corners 0 and 1 sit at the start, 2 and 3 at the end.
        expect(lines.positions, [
          10, 30, -20, 10, 30, -20, 40, 60, -50, 40, 60, -50, //
        ]);
        // Each corner carries the other endpoint and the width.
        expect(lines.attribute0.sublist(0, 4), [40, 60, -50, 5]);
        expect(lines.attribute0.sublist(8, 12), [10, 30, -20, 5]);
        expect(lines.uvs, [-1, 0, 1, 0, 1, 1, -1, 1]);
        expect(lines.indices, [0, 1, 2, 0, 2, 3]);
      });

      test('draws non-toolpath lines in their batch color', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
          ]),
          categoryName: 'test',
        );

        final lines = captured.single.lines;
        expect(lines.hasVertexColors, isFalse);
        expect(lines.colors, everyElement(1.0));
      });

      test('skips degenerate segments', () async {
        final captured = stubLines();

        final result = await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3(1, 2, 3),
              end: vm.Vector3(1, 2, 3),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
          ]),
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        expect(captured, isEmpty);
      });

      test('draws no lines while the line materials are missing', () async {
        when(
          () => mockLines.createBatch(
            any(),
            any(),
            category: any(named: 'category'),
            carriesProgress: any(named: 'carriesProgress'),
            consumerStyle: any(named: 'consumerStyle'),
          ),
        ).thenAnswer((_) async => null);

        final result = await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(1, 0, 0),
              widthPixels: 1,
              key: LineCategory.xAxis,
            ),
          ]),
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        expect(result.lineBatches, isEmpty);
      });

      /// @spec §spec:visualization-package-structure — Intra-segment cursor interpolation: per-vertex UV1.x range
      test('packs progressStart/End into UV1.x per vertex', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(10, 0, 0),
              widthPixels: 1,
              key: const ToolpathSegmentKey(
                category: .linearMove,
                progressStart: 0.25,
                progressEnd: 0.5,
              ),
            ),
          ]),
          categoryName: 'test',
        );

        final uvs1 = captured.single.lines.uvs1;
        expect(
          [for (var v = 0; v < 4; v++) uvs1[v * 2]],
          [0.25, 0.25, 0.5, 0.5],
        );
      });

      test('falls back to uniform UV1.x when progressStart is unset', () async {
        final captured = stubLines();

        await converter.convertCategory(
          mockViewer,
          linesOf([
            LinePrimitive(
              start: vm.Vector3.zero(),
              end: vm.Vector3(10, 0, 0),
              widthPixels: 1,
              key: const ToolpathSegmentKey(
                category: .linearMove,
                progressEnd: 0.75,
              ),
            ),
          ]),
          categoryName: 'test',
        );

        final uvs1 = captured.single.lines.uvs1;
        expect([for (var v = 0; v < 4; v++) uvs1[v * 2]], everyElement(0.75));
      });
    });

    group('filled rectangle', () {
      late MockFilamentApp mockFilamentApp;
      late MockMaterialInstance mockUnlitMaterial;

      setUp(() {
        mockFilamentApp = MockFilamentApp();
        mockUnlitMaterial = MockMaterialInstance();
        FilamentApp.instance = mockFilamentApp;

        when(
          () => mockFilamentApp.createUnlitMaterialInstance(),
        ).thenAnswer((_) async => mockUnlitMaterial);
        when(
          () => mockUnlitMaterial.setParameterFloat4(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async {});
      });

      tearDown(() {
        FilamentApp.instance = null;
      });

      test('generates correct vertices for XY plane', () async {
        final mockAsset = MockThermionAsset();
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;

          return Future.value(mockAsset);
        });

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              FilledRectangleFactory.createFilledRectangle(
                center: vm.Vector3(0, 0, 5),
                width: 10.0,
                height: 8.0,
                plane: RectanglePlane.xy,
                key: LineCategory.yAxis,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(capturedGeometry, isNotNull);
        expect(capturedGeometry!.primitiveType, PrimitiveType.TRIANGLES);
        // 4 vertices × 3 floats = 12
        expect(capturedGeometry!.vertices.length, 12);
        // 2 triangles × 3 indices = 6
        expect(capturedGeometry!.indices.length, 6);
      });

      test('generates correct vertices for XZ plane', () async {
        final mockAsset = MockThermionAsset();
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;

          return Future.value(mockAsset);
        });

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              FilledRectangleFactory.createFilledRectangle(
                center: vm.Vector3(0, 0, 0),
                width: 4.0,
                height: 6.0,
                plane: RectanglePlane.xz,
                key: LineCategory.yAxis,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(capturedGeometry, isNotNull);
        expect(capturedGeometry!.primitiveType, PrimitiveType.TRIANGLES);
        expect(capturedGeometry!.vertices.length, 12);
      });

      test('generates correct vertices for YZ plane', () async {
        final mockAsset = MockThermionAsset();
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;

          return Future.value(mockAsset);
        });

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              FilledRectangleFactory.createFilledRectangle(
                center: vm.Vector3(5, 0, 0),
                width: 4.0,
                height: 6.0,
                plane: RectanglePlane.yz,
                key: LineCategory.yAxis,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(capturedGeometry, isNotNull);
        expect(capturedGeometry!.primitiveType, PrimitiveType.TRIANGLES);
        expect(capturedGeometry!.vertices.length, 12);
      });

      test('uses transparent material when opacity < 1.0', () async {
        final mockAsset = MockThermionAsset();
        final mockUbershaderMaterial = MockMaterialInstance();

        when(
          () => mockFilamentApp.createUbershaderMaterialInstance(
            unlit: true,
            alphaMode: AlphaMode.BLEND,
          ),
        ).thenAnswer((_) async => mockUbershaderMaterial);
        when(
          () => mockUbershaderMaterial.setParameterFloat4(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async {});
        when(
          () => mockUbershaderMaterial.setDepthWriteEnabled(any()),
        ).thenAnswer((_) async {});
        when(
          () => mockUbershaderMaterial.setCullingMode(any()),
        ).thenAnswer((_) async {});

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((_) async => mockAsset);

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              FilledRectangleFactory.createFilledRectangle(
                center: vm.Vector3(0, 0, 0),
                width: 10.0,
                height: 10.0,
                plane: RectanglePlane.xy,
                key: LineCategory.xAxis,
                opacity: 0.04,
              ),
            ),
          ],
        );

        final result = await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(result.assets.length, 1);
        verify(
          () => mockFilamentApp.createUbershaderMaterialInstance(
            unlit: true,
            alphaMode: AlphaMode.BLEND,
          ),
        ).called(1);
        verify(
          () => mockUbershaderMaterial.setDepthWriteEnabled(false),
        ).called(1);
        verify(
          () => mockUbershaderMaterial.setCullingMode(CullingMode.NONE),
        ).called(1);
        // Should NOT have used the opaque unlit material
        verifyNever(() => mockFilamentApp.createUnlitMaterialInstance());
      });

      test('skips fully transparent rectangles', () async {
        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              FilledRectangleFactory.createFilledRectangle(
                center: vm.Vector3(0, 0, 0),
                width: 10.0,
                height: 10.0,
                plane: RectanglePlane.xy,
                key: LineCategory.xAxis,
                opacity: 0.0,
              ),
            ),
          ],
        );

        final result = await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        verifyNever(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        );
      });
    });

    group('destination sphere', () {
      late MockFilamentApp mockFilamentApp;
      late MockMaterialInstance mockUnlitMaterial;

      setUp(() {
        mockFilamentApp = MockFilamentApp();
        mockUnlitMaterial = MockMaterialInstance();
        FilamentApp.instance = mockFilamentApp;

        when(
          () => mockFilamentApp.createUnlitMaterialInstance(),
        ).thenAnswer((_) async => mockUnlitMaterial);
        when(
          () => mockUnlitMaterial.setParameterFloat4(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async {});
      });

      tearDown(() {
        FilamentApp.instance = null;
      });

      test(
        'uploads the shared sphere mesh and places it at its position',
        () async {
          final mockAsset = MockThermionAsset();
          Geometry? capturedGeometry;
          Matrix4? capturedTransform;

          when(
            () => mockViewer.createGeometry(
              any(),
              materialInstances: any(named: 'materialInstances'),
            ),
          ).thenAnswer((invocation) {
            capturedGeometry = invocation.positionalArguments[0] as Geometry;
            return Future.value(mockAsset);
          });

          when(() => mockAsset.setTransform(any())).thenAnswer((invocation) {
            capturedTransform = invocation.positionalArguments[0] as Matrix4;
            return Future.value();
          });

          final marker = MarkerFactory.create(
            position: vm.Vector3(10, 20, 30),
            convention: cncConvention,
            key: LineCategory.zAxis,
          );
          final category = SceneCategory(
            name: 'test',
            elements: [PrimitiveElement(marker)],
          );

          final result = await converter.convertCategory(
            mockViewer,
            category,
            categoryName: 'test',
          );

          expect(result.assets, hasLength(1));
          // The backend sizes the marker every frame from this entry.
          expect(result.markers, {mockAsset: marker});

          // The mesh is tech_vis's, uploaded as generated.
          expect(capturedGeometry!.vertices, marker.mesh.positions);
          expect(capturedGeometry!.indices, marker.mesh.indices);

          // CNC (10, 20, 30) → Filament (10, 30, -20)
          final translation = capturedTransform!.getColumn(3);
          expect(translation.x, closeTo(10.0, 0.001));
          expect(translation.y, closeTo(30.0, 0.001));
          expect(translation.z, closeTo(-20.0, 0.001));
        },
      );
    });

    group('billboard', () {
      test('skips a billboard whose content is not label text', () async {
        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              BillboardPrimitive(
                content: const BillboardContent(
                  value: 'not label text',
                  widthPixels: 10,
                  heightPixels: 10,
                ),
                anchor: vm.Vector3.zero(),
                key: LineCategory.generic,
              ),
            ),
          ],
        );

        final result = await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(result.assets, isEmpty);
        expect(result.billboardMetadata, isEmpty);
        verifyNever(() => mockViewer.createGeometry(any()));
      });
    });

    group('mesh', () {
      late MockFilamentApp mockFilamentApp;
      late MockMaterialInstance mockUnlitMaterial;
      late MockThermionAsset mockAsset;

      setUp(() {
        mockFilamentApp = MockFilamentApp();
        mockUnlitMaterial = MockMaterialInstance();
        mockAsset = MockThermionAsset();
        when(() => mockAsset.setTransform(any())).thenAnswer((_) async {});
        FilamentApp.instance = mockFilamentApp;

        when(
          () => mockToolIndicatorMaterialService.isInitialized,
        ).thenReturn(false);
        when(
          () => mockFilamentApp.createUnlitMaterialInstance(),
        ).thenAnswer((_) async => mockUnlitMaterial);
        when(
          () => mockUnlitMaterial.setParameterFloat4(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async {});
      });

      tearDown(() {
        FilamentApp.instance = null;
      });

      test('creates an asset for a mesh', () async {
        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((_) async => mockAsset);

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              MeshPrimitive(
                mesh: TriangleMesh(
                  positions: Float32List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9]),
                  normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
                  indices: Uint16List.fromList([0, 1, 2]),
                ),
                key: LineCategory.machinePosition,
              ),
            ),
          ],
        );

        final result = await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(result.assets, [mockAsset]);
        verify(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).called(1);
      });

      // The mesh's local transform converts to Filament, so converting the
      // vertices too would rotate it twice.
      test('uploads positions and normals in CNC coordinates', () async {
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;
          return Future.value(mockAsset);
        });

        final positions = <double>[1, 2, 3, 4, 5, 6, 7, 8, 9];
        final normals = <double>[0, 1, 0, 0, 0, 1, 1, 0, 0];
        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              MeshPrimitive(
                mesh: TriangleMesh(
                  positions: Float32List.fromList(positions),
                  normals: Float32List.fromList(normals),
                  indices: Uint16List.fromList([0, 1, 2]),
                ),
                key: LineCategory.machinePosition,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(capturedGeometry, isNotNull);
        expect(capturedGeometry!.vertices, positions);
        expect(capturedGeometry!.normals, normals);
      });

      // Its category's root moves the mesh in Filament space, so the local
      // transform carries the CNC-to-Filament conversion alone.
      test('converts the mesh to Filament with its local transform', () async {
        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((_) async => mockAsset);

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              MeshPrimitive(
                mesh: TriangleMesh(
                  positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
                  normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
                  indices: Uint16List.fromList([0, 1, 2]),
                ),
                key: LineCategory.machinePosition,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        final transform =
            verify(() => mockAsset.setTransform(captureAny())).captured.single
                as vm.Matrix4;
        expect(transform, cncFilamentSpace.transform(vm.Matrix4.identity()));
      });

      test('uses TRIANGLES primitive type', () async {
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;
          return Future.value(mockAsset);
        });

        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              MeshPrimitive(
                mesh: TriangleMesh(
                  positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
                  normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
                  indices: Uint16List.fromList([0, 1, 2]),
                ),
                key: LineCategory.machinePosition,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        expect(capturedGeometry!.primitiveType, PrimitiveType.TRIANGLES);
      });

      test('passes correct vertex and index counts', () async {
        Geometry? capturedGeometry;

        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) {
          capturedGeometry = invocation.positionalArguments[0] as Geometry;
          return Future.value(mockAsset);
        });

        // 3 vertices, 2 triangles (6 indices)
        final category = SceneCategory(
          name: 'test',
          elements: [
            PrimitiveElement(
              MeshPrimitive(
                mesh: TriangleMesh(
                  positions: Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
                  normals: Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]),
                  indices: Uint16List.fromList([0, 1, 2, 2, 1, 0]),
                ),
                key: LineCategory.machinePosition,
              ),
            ),
          ],
        );

        await converter.convertCategory(
          mockViewer,
          category,
          categoryName: 'test',
        );

        // 3 vertices × 3 floats = 9
        expect(capturedGeometry!.vertices.length, 9);
        // 6 indices
        expect(capturedGeometry!.indices.length, 6);
      });
    });
  });

  /// @spec §spec:billboard-labels — the model label is a coplanar edge tab on the top face
  group('modelAnnotations', () {
    final model = ModelElement(
      id: 'model',
      assetPath: 'assets/models/bonsai.glb',
      position: vm.Vector3.zero(),
      key: LineCategory.jobEnvelope,
      front: const SignedAxis(SpatialAxis.y),
    );
    final bounds = BoundingBox(
      minBounds: vm.Vector3(-10, -20, 0),
      maxBounds: vm.Vector3(30, 40, 50),
    );

    test('outlines the bounds with twelve edges and no faces', () {
      final primitives = modelAnnotations(
        model,
        bounds,
        ThermionLabelTextResolver(),
      );

      expect(primitives.whereType<LinePrimitive>(), hasLength(12));
      expect(primitives.whereType<QuadPrimitive>(), isEmpty);
    });

    test(
      'labels the file name flat on the top face at its front-left edge',
      () {
        final label = modelAnnotations(
          model,
          bounds,
          ThermionLabelTextResolver(),
        ).whereType<BillboardPrimitive>().single;

        expect(label.content.value, const LabelText('bonsai.glb', .modelLabel));
        expect(label.key, LineCategory.jobEnvelope);
        // Top face (max Z), front edge (min Y), left end (min X).
        expect(label.anchor, vm.Vector3(-10, -20, 50));

        final orientation = label.orientation as CoplanarOrientation;
        expect(orientation.normal, vm.Vector3(0, 0, 1));
        expect(orientation.right, vm.Vector3(1, 0, 0));
        // The tab's top-left corner sits on the edge, so it hangs in front.
        expect(label.alignment, vm.Vector2(0, 1));
      },
    );
  });

  /// @spec §spec:model-measurements — ground and dimension elements reach the backend for per-frame rebuilds
  group('ThermionObjectConverter measurements', () {
    late ThermionObjectConverter converter;
    late MockThermionViewer mockViewer;
    late MockSceneLineService mockLines;
    late MockGroundFillMaterialService mockFill;

    final ground = cncGroundPlane(
      id: 'g',
      origin: vm.Vector3(10, 20, 5),
      patch: const CircularGroundPatch(radius: 80),
    );
    final fade = GroundFadeParameters.ofElement(ground, cncFilamentSpace);

    /// Answers every batch request with a batch that takes style
    /// parameters, and returns the requests with their batches.
    List<(Invocation, MockLineBatch)> stubLines() {
      final requests = <(Invocation, MockLineBatch)>[];
      when(
        () => mockLines.createBatch(
          any(),
          any(),
          category: any(named: 'category'),
          carriesProgress: any(named: 'carriesProgress'),
          consumerStyle: any(named: 'consumerStyle'),
        ),
      ).thenAnswer((invocation) async {
        final batch = MockLineBatch();
        when(() => batch.assets).thenReturn([MockThermionAsset()]);
        when(
          () => batch.setStyleParameter(any(), any()),
        ).thenAnswer((_) async {});
        requests.add((invocation, batch));

        return batch;
      });

      return requests;
    }

    LinePrimitive groundLine(double y) => LinePrimitive(
      start: vm.Vector3(0, y, 0),
      end: vm.Vector3(10, y, 0),
      widthPixels: 1,
      key: LineCategory.groundMinor,
    );

    setUp(() {
      mockLines = MockSceneLineService();
      mockFill = MockGroundFillMaterialService();
      converter = cncObjectConverter(
        mockLines,
        MockToolIndicatorMaterialService(),
        rasterizer: ThermionLabelTextResolver(),
        groundFillMaterialService: mockFill,
      );
      mockViewer = MockThermionViewer();
    });

    test('passes ground planes and dimensions through without drawing '
        'them', () async {
      final dimension = cncDimension(
        id: 'd',
        from: vm.Vector3.zero(),
        to: vm.Vector3(10, 0, 0),
      );

      final result = await converter.convertCategory(
        mockViewer,
        SceneCategory(name: 'background', elements: [ground, dimension]),
        categoryName: 'background',
      );

      expect(result.assets, isEmpty);
      expect(result.groundPlanes, [ground]);
      expect(result.dimensions, [dimension]);
    });

    test('draws ground lines in the ground grid style with the fade set, '
        'at the theme color', () async {
      final style = _GroundGridStyle();
      when(() => mockLines.groundGridStyle).thenReturn(style);
      final requests = stubLines();

      await converter.convertCategory(
        mockViewer,
        SceneCategory(
          name: 'background',
          elements: [
            PrimitiveElement(groundLine(0)),
            PrimitiveElement(groundLine(1)),
          ],
        ),
        categoryName: 'ground',
        groundFade: fade,
      );

      // Both lines in one batch, drawn in the style.
      final (invocation, batch) = requests.single;
      expect(invocation.namedArguments[#consumerStyle], same(style));
      expect(
        (invocation.positionalArguments[0] as PackedLines).vertexCount,
        2 * 4,
      );
      final lineStyle = invocation.positionalArguments[1] as LineStyle;
      expect(
        lineStyle.color,
        linearRgbaOf(converter.styles.colorOf(LineCategory.groundMinor)),
      );
      for (final MapEntry(:key, :value) in fade.values.entries) {
        verify(() => batch.setStyleParameter(key, value)).called(1);
      }
    });

    test('draws ground lines unfaded when the style has not loaded', () async {
      when(() => mockLines.groundGridStyle).thenReturn(null);
      final requests = stubLines();

      await converter.convertCategory(
        mockViewer,
        SceneCategory(
          name: 'background',
          elements: [PrimitiveElement(groundLine(0))],
        ),
        categoryName: 'ground',
        groundFade: fade,
      );

      final (invocation, batch) = requests.single;
      expect(invocation.namedArguments[#consumerStyle], isNull);
      verifyNever(() => batch.setStyleParameter(any(), any()));
    });

    test('leaves lines other than the grid\'s in the built-in style', () async {
      when(() => mockLines.groundGridStyle).thenReturn(_GroundGridStyle());
      final requests = stubLines();

      await converter.convertCategory(
        mockViewer,
        SceneCategory(
          name: 'background',
          elements: [
            PrimitiveElement(
              LinePrimitive(
                start: vm.Vector3.zero(),
                end: vm.Vector3(1, 0, 0),
                widthPixels: 1,
                key: LineCategory.dimension,
              ),
            ),
          ],
        ),
        categoryName: 'ground',
        groundFade: fade,
      );

      expect(requests.single.$1.namedArguments[#consumerStyle], isNull);
    });

    group('ground fill', () {
      test('draws one quad over the patch in the fill material, first among '
          'translucent geometry', () async {
        const fillColor = SceneColor(0.2, 0.4, 0.6, 0.06);
        converter.styles = const _OneColorResolver(fillColor);
        final fillMaterial = MockMaterialInstance();
        when(
          () => mockFill.createInstance(
            any(),
            category: any(named: 'category'),
            fade: any(named: 'fade'),
          ),
        ).thenAnswer((_) async => fillMaterial);
        final asset = MockThermionAsset();
        when(() => asset.entity).thenReturn(42);
        final geometries = <Geometry>[];
        when(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        ).thenAnswer((invocation) async {
          geometries.add(invocation.positionalArguments[0] as Geometry);
          expect(invocation.namedArguments[#materialInstances], [fillMaterial]);
          return asset;
        });
        when(
          () => mockViewer.setPriority(any(), any()),
        ).thenAnswer((_) async {});

        final result = await converter.convertGroundFill(
          mockViewer,
          ground,
          fade: fade,
          categoryName: 'ground',
        );

        expect(result, same(asset));
        // One quad: four corners, two triangles, in Filament space.
        final geometry = geometries.single;
        expect(geometry.indices, hasLength(6));
        expect(geometry.vertices.toList(), [
          for (final corner in groundFillCorners(ground, cncConvention))
            ...cncFilamentSpace.point(corner).storage,
        ]);
        // The fill tints in the color the resolver gives its fill key.
        final captured = verify(
          () => mockFill.createInstance(
            captureAny(),
            category: 'ground',
            fade: captureAny(named: 'fade'),
          ),
        ).captured;
        expect(ground.fillKey, LineCategory.groundFill);
        expect(captured[0], fillColor);
        expect(captured[1], same(fade));
        verify(
          () => mockViewer.setPriority(
            42,
            ThermionObjectConverter.groundFillPriority,
          ),
        ).called(1);
        expect(ThermionObjectConverter.groundFillPriority, 0);
      });

      test('draws nothing when the fill material is unavailable', () async {
        when(
          () => mockFill.createInstance(
            any(),
            category: any(named: 'category'),
            fade: any(named: 'fade'),
          ),
        ).thenAnswer((_) async => null);

        final result = await converter.convertGroundFill(
          mockViewer,
          ground,
          fade: fade,
          categoryName: 'ground',
        );

        expect(result, isNull);
        verifyNever(
          () => mockViewer.createGeometry(
            any(),
            materialInstances: any(named: 'materialInstances'),
          ),
        );
      });
    });
  });
}
