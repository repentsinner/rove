import 'package:test/test.dart';
import 'package:tool_geometry/tool_geometry.dart';

/// Millimeters per inch.
const _mmPerInch = 25.4;

/// Tolerance for comparing converted lengths, in mm.
const _tolerance = 1e-9;

/// A synthesized Fusion library shaped like a real export: an inch cutter
/// whose embedded holder is metric, a standalone holder entry, and a type
/// the library does not draw.
Map<String, dynamic> _library() => {
  'version': 36,
  'data': [
    {
      'description': 'Example holder',
      'type': 'holder',
      'unit': 'millimeters',
      'gaugeLength': 20.0,
      'segments': [
        {'height': 10.0, 'lower-diameter': 20.0, 'upper-diameter': 20.0},
      ],
    },
    {
      'description': 'Example 1/4in end mill',
      'guid': '00000000-0000-4000-8000-000000000001',
      'type': 'flat end mill',
      'unit': 'inches',
      'geometry': {
        'DC': 0.25,
        'OAL': 2.0,
        'LCF': 0.5,
        'LB': 1.0,
        'NOF': 3,
        'HAND': true,
        'SFDM': 0.25,
        'assemblyGaugeLength': 1.0 + 20.0 / _mmPerInch,
      },
      'holder': {
        'description': 'Example holder',
        'type': 'holder',
        'unit': 'millimeters',
        'gaugeLength': 20.0,
        'segments': [
          {'height': 5.0, 'lower-diameter': 18.0, 'upper-diameter': 20.0},
          {'height': 15.0, 'lower-diameter': 20.0, 'upper-diameter': 20.0},
          {'height': 30.0, 'lower-diameter': 20.0, 'upper-diameter': 15.0},
        ],
      },
    },
    {
      'description': 'Example thread mill',
      'type': 'thread mill',
      'unit': 'millimeters',
      'geometry': {'DC': 6.0, 'OAL': 50.0},
    },
  ],
};

void main() {
  group('ToolDefinition.fromFusionJson defaults', () {
    final tool = ToolDefinition.fromFusionJson({
      'type': 'flat end mill',
      'unit': 'millimeters',
      'geometry': {'DC': 6.0, 'OAL': 50.0},
    });

    test('a missing LCF defaults to OAL', () {
      expect(tool.fluteLength, 50.0);
    });

    test('a missing SFDM defaults to DC', () {
      expect(tool.shankDiameter, 6.0);
    });

    test('a missing shoulder-length defaults to LCF', () {
      expect(tool.shoulderLength, tool.fluteLength);
    });

    test('a missing shoulder-diameter defaults to SFDM', () {
      expect(tool.shoulderDiameter, tool.shankDiameter);
    });

    test('a missing NOF defaults to 2 flutes', () {
      expect(tool.fluteCount, 2);
    });

    test('a missing HAND defaults to clockwise', () {
      expect(tool.clockwise, isTrue);
      expect(tool.helixHand, HelixHand.right);
    });

    test('a missing LB or assemblyGaugeLength stays absent', () {
      expect(tool.lengthBelowHolder, isNull);
      expect(tool.assemblyGaugeLength, isNull);
    });
  });

  group('ToolDefinition.fromFusionJson fields', () {
    final tool = ToolDefinition.fromFusionJson({
      'type': 'flat end mill',
      'unit': 'inches',
      'geometry': {
        'DC': 0.25,
        'OAL': 2.0,
        'LB': 1.0,
        'NOF': 3,
        'HAND': false,
        'assemblyGaugeLength': 1.5,
      },
    });

    test('LB converts to mm', () {
      expect(tool.lengthBelowHolder, closeTo(_mmPerInch, _tolerance));
    });

    test('assemblyGaugeLength converts to mm', () {
      expect(tool.assemblyGaugeLength, closeTo(1.5 * _mmPerInch, _tolerance));
    });

    test('NOF sets the flute count', () {
      expect(tool.fluteCount, 3);
    });

    test('HAND false cuts counterclockwise with a left-hand helix', () {
      expect(tool.clockwise, isFalse);
      expect(tool.helixHand, HelixHand.left);
    });
  });

  group('helix', () {
    ToolDefinition ofType(ToolType type) =>
        ToolDefinition(type: type, diameter: 6.0, overallLength: 50.0);

    test('end mills and drills default to a 30° helix', () {
      for (final type in [
        ToolType.flatEndMill,
        ToolType.ballEndMill,
        ToolType.bullNoseEndMill,
        ToolType.drill,
      ]) {
        expect(ofType(type).helixAngle, 30, reason: '$type');
      }
    });

    test('chamfer mills and countersinks default to straight flutes', () {
      expect(ofType(.chamferMill).helixAngle, 0);
      expect(ofType(.counterSink).helixAngle, 0);
    });

    test('a caller can override the helix angle and hand', () {
      final tool = ToolDefinition(
        type: .flatEndMill,
        diameter: 6.0,
        overallLength: 50.0,
        helixAngle: 45,
        helixHand: .left,
      );

      expect(tool.helixAngle, 45);
      expect(tool.clockwise, isTrue);
      expect(tool.helixHand, HelixHand.left);
    });
  });

  group('HolderDefinition.fromFusionJson', () {
    final segments = [
      {'height': 1.0, 'lower-diameter': 1.0, 'upper-diameter': 2.0},
      {'height': 2.0, 'lower-diameter': 2.0, 'upper-diameter': 2.0},
    ];

    test('an inch holder converts segments and gauge length to mm', () {
      final holder = HolderDefinition.fromFusionJson({
        'unit': 'inches',
        'gaugeLength': 2.5,
        'segments': segments,
      })!;

      expect(holder.segments[0].height, closeTo(_mmPerInch, _tolerance));
      expect(
        holder.segments[0].upperDiameter,
        closeTo(2 * _mmPerInch, _tolerance),
      );
      expect(holder.gaugeLength, closeTo(2.5 * _mmPerInch, _tolerance));
    });

    test('a holder without a unit reads millimeters', () {
      final holder = HolderDefinition.fromFusionJson({'segments': segments})!;

      expect(holder.segments[1].height, 2.0);
    });

    test('a missing gaugeLength defaults to the total segment height', () {
      final holder = HolderDefinition.fromFusionJson({'segments': segments})!;

      expect(holder.gaugeLength, 3.0);
    });
  });

  group('FusionToolLibrary.parse', () {
    final entries = FusionToolLibrary.parse(_library());

    test('keeps cutters and skips holder and unsupported entries', () {
      expect(entries, hasLength(1));
      expect(entries.single.description, 'Example 1/4in end mill');
    });

    test("reads each cutter's guid", () {
      expect(entries.single.guid, '00000000-0000-4000-8000-000000000001');
    });

    test("reads the embedded holder in the holder's own unit", () {
      final holder = entries.single.holder!;

      expect(holder.segments, hasLength(3));
      expect(holder.segments[1].height, 15.0);
      expect(holder.gaugeLength, 20.0);
    });

    test('assemblyGaugeLength equals LB plus the holder gauge length', () {
      final entry = entries.single;

      expect(
        entry.tool.assemblyGaugeLength,
        closeTo(
          entry.tool.lengthBelowHolder! + entry.holder!.gaugeLength,
          1e-6,
        ),
      );
    });

    test('an entry without a holder has none', () {
      final library = _library();
      ((library['data'] as List)[1] as Map<String, dynamic>).remove('holder');

      expect(FusionToolLibrary.parse(library).single.holder, isNull);
    });
  });
}
