import 'package:tech_vis_thermion/src/scene_entity_registry.dart';
import 'package:test/test.dart';

/// Stub asset for testing — real `ThermionAsset` requires Filament runtime.
class _StubAsset {
  const _StubAsset(this.name);
  final String name;
  @override
  String toString() => '_StubAsset($name)';
}

/// @spec §spec:scene-composition — SceneEntityRegistry centralizes entity handle tracking
void main() {
  group('SceneEntityRegistry', () {
    late SceneEntityRegistry<_StubAsset> registry;

    setUp(() {
      registry = SceneEntityRegistry<_StubAsset>();
    });

    test('register and query by category', () {
      const asset1 = _StubAsset('axis-x');
      const asset2 = _StubAsset('axis-y');

      registry.register(
        const SceneEntityHandle(
          asset: asset1,
          category: 'static',
          updateType: .none,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: asset2,
          category: 'static',
          updateType: .none,
        ),
      );

      final statics = registry.byCategory('static');
      expect(statics.length, equals(2));
      expect(statics.map((h) => h.asset), containsAll([asset1, asset2]));
    });

    test('query by update type', () {
      const marker = _StubAsset('marker');
      const staticAxis = _StubAsset('axis-x');
      const routeSeg = _StubAsset('route-seg-0');

      registry.register(
        const SceneEntityHandle(
          asset: marker,
          category: 'machine',
          updateType: .marker,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: staticAxis,
          category: 'static',
          updateType: .none,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: routeSeg,
          category: 'routes',
          updateType: .movableSegment,
        ),
      );

      final markers = registry.byUpdateType(.marker);
      expect(markers.length, equals(1));
      expect(markers.first.asset, equals(marker));

      final routeSegs = registry.byUpdateType(.movableSegment);
      expect(routeSegs.length, equals(1));
      expect(routeSegs.first.asset, equals(routeSeg));

      final nones = registry.byUpdateType(.none);
      expect(nones.length, equals(1));
    });

    test('clearCategory removes and returns assets', () {
      const asset1 = _StubAsset('sphere-1');
      const asset2 = _StubAsset('sphere-2');
      const otherAsset = _StubAsset('axis-x');

      registry.register(
        const SceneEntityHandle(
          asset: asset1,
          category: 'routes',
          updateType: .none,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: asset2,
          category: 'routes',
          updateType: .movableSegment,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: otherAsset,
          category: 'static',
          updateType: .none,
        ),
      );

      final removed = registry.clearCategory('routes');
      expect(removed.length, equals(2));
      expect(removed, containsAll([asset1, asset2]));

      // Routes should be empty now
      expect(registry.byCategory('routes'), isEmpty);

      // Static should be unaffected
      expect(registry.byCategory('static').length, equals(1));
    });

    test('version tracking', () {
      expect(registry.getVersion('machine'), equals(-1));

      registry.setVersion('machine', 5);
      expect(registry.getVersion('machine'), equals(5));

      registry.setVersion('machine', 6);
      expect(registry.getVersion('machine'), equals(6));
    });

    test('removeByObjectId removes and returns handle', () {
      const billboard = _StubAsset('billboard');
      const other = _StubAsset('axis-x');

      registry.register(
        const SceneEntityHandle(
          asset: billboard,
          category: 'machine',
          updateType: .billboard,
          objectId: 'callout_billboard',
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: other,
          category: 'machine',
          updateType: .none,
        ),
      );

      final removed = registry.removeByObjectId('callout_billboard');
      expect(removed, isNotNull);
      expect(removed!.asset, equals(billboard));

      // Should no longer be findable
      expect(registry.removeByObjectId('callout_billboard'), isNull);

      // Other handle in same category unaffected
      expect(registry.byCategory('machine').length, equals(1));

      // Removing nonexistent returns null
      expect(registry.removeByObjectId('nonexistent'), isNull);
    });

    test('removeByUpdateType removes across categories', () {
      const leader1 = _StubAsset('leader-angled');
      const leader2 = _StubAsset('leader-horiz');
      const other = _StubAsset('axis-x');

      registry.register(
        const SceneEntityHandle(
          asset: leader1,
          category: 'machine',
          updateType: .leaderSegment,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: leader2,
          category: 'background',
          updateType: .leaderSegment,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: other,
          category: 'machine',
          updateType: .none,
        ),
      );

      final removed = registry.removeByUpdateType(.leaderSegment);
      expect(removed.length, equals(2));
      expect(removed.map((h) => h.asset), containsAll([leader1, leader2]));

      // Leader handles gone from both categories
      expect(registry.byUpdateType(.leaderSegment), isEmpty);

      // Other handle unaffected
      expect(registry.byCategory('machine').length, equals(1));
    });

    test('clear removes all entries', () {
      registry.register(
        const SceneEntityHandle(
          asset: _StubAsset('a'),
          category: 'static',
          updateType: .none,
        ),
      );
      registry.register(
        const SceneEntityHandle(
          asset: _StubAsset('b'),
          category: 'machine',
          updateType: .marker,
        ),
      );

      registry.clear();

      expect(registry.byCategory('static'), isEmpty);
      expect(registry.byCategory('machine'), isEmpty);
      expect(registry.byUpdateType(.marker), isEmpty);
    });
  });
}
