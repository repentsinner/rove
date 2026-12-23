import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/scene_composer.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:test/test.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../services/scene_manager_harness.dart';

const text = FakeLabelTextResolver();

void main() {
  _coincidentCalloutTests();

  /// @spec §spec:billboard-labels — Callout billboard labels in 3D view
  group('SceneComposer.createMachinePositionCallout', () {
    test('returns empty list when no machine position', () {
      const config = SceneConfiguration.empty();

      final result = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).views;

      expect(result, isEmpty);
    });

    test('returns SceneObject with correct properties when machine position '
        'is available', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(10.5, 20.25, -3.0),
        isInitialized: true,
      );

      final result = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).views;

      expect(result, hasLength(1));

      final obj = result.first;
      expect(obj.kind, ElementKind.callout);
      expect(obj.calloutQuadrant, CalloutQuadrant.topRight);
      expect(obj.id, 'machine_position_callout');
    });

    test('anchors at the origin, where the tool category places the tool '
        'tip', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(10.5, 20.25, -3.0),
        isInitialized: true,
      );

      final callout = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).single;

      expect((callout as CalloutElement).anchor, vm.Vector3.zero());
    });

    /// @spec §spec:callout-label-size — two lines stand twice one line
    test('sets each of its lines at the height of a one-line label', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(10.5, 20.25, -3.0),
        workCoordinateOffset: vm.Vector3(1, 2, 3),
        isInitialized: true,
      );

      final callout = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).views.single;

      // The work row over the machine row.
      const lines = 2;
      expect(callout.labelPixelSize, lines * FakeLabelTextResolver.lineHeight);
    });

    test('draws its leader and border in the machine position chrome', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(10.5, 20.25, -3.0),
        isInitialized: true,
      );

      final callout = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).single;

      expect(
        (callout as CalloutElement).chromeKey,
        LineCategory.machinePositionCallout,
      );
    });

    test('tags the work position with the work coordinate system', () {
      expect(
        SceneComposer.machinePositionCalloutText(
          vm.Vector3(10, 20, 5),
          workPosition: vm.Vector3(4, 15, 5),
          wcsLabel: 'G55',
        ),
        [
          PositionReadout.row('WPos (G55)', 4, 15, 5),
          PositionReadout.row('MPos', 10, 20, 5),
        ].join('\n'),
      );
    });

    test('shows the machine position alone without a work position', () {
      expect(
        SceneComposer.machinePositionCalloutText(vm.Vector3(1, 2, 3)),
        PositionReadout.row('MPos', 1, 2, 3),
      );
    });

    test('shows the readout of the machine position', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3(1.5, -2.75, 0.0),
        isInitialized: true,
      );

      final result = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).views;
      final obj = result.first;

      expect(
        obj.text,
        SceneComposer.machinePositionCalloutText(vm.Vector3(1.5, -2.75, 0)),
      );
    });

    test('uses callout theme label type and semantic category', () {
      final config = SceneConfiguration(
        machinePosition: vm.Vector3.zero(),
        isInitialized: true,
      );

      final result = SceneComposer.createMachinePositionCallout(
        config,
        text,
      ).views;
      final obj = result.first;

      expect(obj.labelType, LabelType.calloutLabel);
      expect(obj.lineCategory, LineCategory.machinePosition);
    });
  });

  group('CalloutQuadrant', () {
    test('has exactly 4 values', () {
      expect(CalloutQuadrant.values, hasLength(4));
    });

    test('contains expected quadrant directions', () {
      expect(
        CalloutQuadrant.values,
        containsAll([
          CalloutQuadrant.topRight,
          CalloutQuadrant.topLeft,
          CalloutQuadrant.bottomRight,
          CalloutQuadrant.bottomLeft,
        ]),
      );
    });
  });

  group('Destination callout billboards', () {
    late SceneConfiguration configWithPosition;
    late List<Destination> routeDestinations;

    setUp(() {
      routeDestinations = <Destination>[
        NamedDestination(
          id: 'dest-1',
          label: 'Home',
          coordinates: Point.xyz(10.0, 20.0, 5.0),
        ),
        NamedDestination(
          id: 'dest-2',
          label: 'Corner',
          coordinates: Point.xyz(50.0, 50.0, 0.0),
        ),
      ];
      configWithPosition = SceneConfiguration(
        machinePosition: vm.Vector3(0, 0, 0),
        isInitialized: true,
      );
    });

    test('emits a callout billboard for each destination', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callouts = objects.where((o) => o.kind == ElementKind.callout);

      expect(callouts.length, equals(2));
    });

    test('callout uses destination name as text', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callouts = objects
          .where((o) => o.kind == ElementKind.callout)
          .toList();

      expect(callouts[0].text, 'Home');
      expect(callouts[1].text, 'Corner');
    });

    test('callout uses destinationLabel label type', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callout = objects.firstWhere((o) => o.kind == ElementKind.callout);

      expect(callout.labelType, LabelType.destinationLabel);
    });

    /// @spec §spec:callout-label-size — a label takes its text's size
    test('callout label takes the size its text sets', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callout = objects.firstWhere((o) => o.kind == ElementKind.callout);

      expect(
        callout.labelPixelSize,
        text.label('Home', LabelType.destinationLabel).heightPixels,
      );
    });

    test('callout id matches destination_callout_<id> pattern', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callouts = objects
          .where((o) => o.kind == ElementKind.callout)
          .toList();

      expect(callouts[0].id, 'destination_callout_dest-1');
      expect(callouts[1].id, 'destination_callout_dest-2');
    });

    test('callout center matches destination position', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callout = objects.firstWhere(
        (o) => o.id == 'destination_callout_dest-1',
      );

      expect(callout.center!.x, 10.0);
      expect(callout.center!.y, 20.0);
      expect(callout.center!.z, 5.0);
    });

    test('callouts draw their leader and border in the destination '
        'chrome', () {
      final callouts = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).whereType<CalloutElement>();

      expect(callouts, isNotEmpty);
      for (final callout in callouts) {
        expect(callout.chromeKey, LineCategory.destinationCallout);
      }
    });

    test('callout uses topRight quadrant', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callout = objects.firstWhere((o) => o.kind == ElementKind.callout);

      expect(callout.calloutQuadrant, CalloutQuadrant.topRight);
    });

    test('favorite destination callout uses destinationFavorite category', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final favoriteCallout = objects.firstWhere(
        (o) => o.id == 'destination_callout_dest-1',
      );

      expect(favoriteCallout.lineCategory, LineCategory.destinationFavorite);
    });

    test('all destination callouts use destinationFavorite category', () {
      final objects = SceneComposer.createRoutePaths(
        configWithPosition,
        text,
        destinations: routeDestinations,
      ).views;

      final callout = objects.firstWhere(
        (o) => o.id == 'destination_callout_dest-2',
      );

      // All destinations now use favorite category (no manual/standard split)
      expect(callout.lineCategory, LineCategory.destinationFavorite);
    });

    test('returns no callouts when no destinations', () {
      const config = SceneConfiguration.empty();

      final objects = SceneComposer.createRoutePaths(
        config,
        text,
        destinations: const [],
      ).views;

      final callouts = objects.where((o) => o.kind == ElementKind.callout);

      expect(callouts, isEmpty);
    });
  });

  group('LabelType.destinationLabel', () {
    test('exists in LabelType enum', () {
      expect(LabelType.values, contains(LabelType.destinationLabel));
    });
  });
}

/// A pause at [position] on [line].
PointOfInterest _pause(int line, Point position) => PointOfInterest(
  type: .pause,
  position: position,
  lineIndex: line,
  rawLine: 'M0',
);

/// The callouts of [pois], composed as the program's points of interest.
List<ElementView> _poiCallouts(List<PointOfInterest> pois) {
  final config = SceneConfiguration(
    gcodePath: GCodePath.fromBounds(
      motionCommands: [],
      pointsOfInterest: pois,
      minBounds: vm.Vector3.zero(),
      maxBounds: vm.Vector3(100, 100, 10),
      totalOperations: 0,
    ),
    machinePosition: vm.Vector3.zero(),
    isInitialized: true,
  );

  return SceneComposer.createPointsOfInterest(
    config,
    text,
  ).views.where((o) => o.kind == ElementKind.callout).toList();
}

void _coincidentCalloutTests() {
  /// @spec §spec:coincident-callouts — callouts at one point draw as one
  group('Coincident callouts', () {
    test('stack program entries at one point in line order', () {
      final callouts = _poiCallouts([
        PointOfInterest(
          type: .homeReturn,
          position: Point.xyz(10, 20, 5),
          lineIndex: 7705,
          rawLine: 'G28',
        ),
        _pause(7703, Point.xyz(10, 20, 5)),
      ]);

      final stack = callouts.single;
      expect(stack.text, 'Pause (L7703)\nHome Return (L7705)');
      expect(stack.position, vm.Vector3(10, 20, 5));
      expect(stack.labelPixelSize, 2 * FakeLabelTextResolver.lineHeight);
    });

    test('keeps a marker for every entry of a stack', () {
      final config = SceneConfiguration(
        gcodePath: GCodePath.fromBounds(
          motionCommands: [],
          pointsOfInterest: [
            _pause(1, Point.xyz(1, 1, 1)),
            _pause(2, Point.xyz(1, 1, 1)),
          ],
          minBounds: vm.Vector3.zero(),
          maxBounds: vm.Vector3(100, 100, 10),
          totalOperations: 0,
        ),
        isInitialized: true,
      );

      final markers = SceneComposer.createPointsOfInterest(
        config,
        text,
      ).views.where((o) => o.kind == ElementKind.marker);

      expect(markers, hasLength(2));
    });

    test('stack points that display the same coordinates', () {
      final callouts = _poiCallouts([
        _pause(1, Point.xyz(1, 1, 1)),
        _pause(2, Point.xyz(1.0004, 1, 1)),
      ]);

      expect(callouts.single.text, 'Pause (L1)\nPause (L2)');
    });

    test('keep apart points that display different coordinates', () {
      final callouts = _poiCallouts([
        _pause(1, Point.xyz(1, 1, 1)),
        _pause(2, Point.xyz(1.002, 1, 1)),
      ]);

      expect(callouts.map((c) => c.text), ['Pause (L1)', 'Pause (L2)']);
    });

    test('show four entries in full', () {
      final callouts = _poiCallouts([
        for (var line = 1; line <= 4; line++) _pause(line, Point.xyz(1, 1, 1)),
      ]);

      expect(
        callouts.single.text,
        'Pause (L1)\nPause (L2)\nPause (L3)\nPause (L4)',
      );
    });

    test('elide entries past three lines and count them', () {
      final callouts = _poiCallouts([
        for (var line = 1; line <= 6; line++) _pause(line, Point.xyz(1, 1, 1)),
      ]);

      expect(
        callouts.single.text,
        'Pause (L1)\nPause (L2)\nPause (L3)\n+3 more',
      );
    });

    test('draw an elided stack as live text sized for every window', () {
      final stack = _poiCallouts([
        for (var line = 1; line <= 5; line++) _pause(line, Point.xyz(1, 1, 1)),
      ]).single;

      final label = (stack.element as CalloutElement).label;
      expect(label.value, isA<LabelText>().having((l) => l.live, 'live', true));
      expect(label.heightPixels, 4 * FakeLabelTextResolver.lineHeight);
    });

    test('draw a stack that fits as fixed text', () {
      final stack = _poiCallouts([
        _pause(1, Point.xyz(1, 1, 1)),
        _pause(2, Point.xyz(1, 1, 1)),
      ]).single;

      final label = (stack.element as CalloutElement).label;
      expect((label.value! as LabelText).live, isFalse);
    });

    test('stack destinations at one point in the order listed', () {
      final objects = SceneComposer.createRoutePaths(
        SceneConfiguration(
          machinePosition: vm.Vector3(5, 5, 0),
          isInitialized: true,
        ),
        text,
        destinations: [
          NamedDestination(
            id: 'b',
            label: 'Park',
            coordinates: Point.xyz(0, 0, 0),
          ),
          NamedDestination(
            id: 'a',
            label: 'Setter',
            coordinates: Point.xyz(0, 0, 0),
          ),
        ],
      ).views;

      final callout = objects.singleWhere((o) => o.kind == ElementKind.callout);
      expect(callout.text, 'Park\nSetter');
    });
  });
}
