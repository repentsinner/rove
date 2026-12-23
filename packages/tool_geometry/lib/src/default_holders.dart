import 'dart:convert';
import 'dart:math' as math;

import 'er_collet.dart';
import 'fusion_tool_library.dart';
import 'holder_definition.dart';

/// Front chamfer of a catalog nut as a fraction of its diameter.
const double _chamferPerDiameter = 0.1;

/// A front chamfer may take at most this share of the nut's front face,
/// so a slim nut keeps a flat ring around its bore.
const double _maxChamferShare = 0.5;

/// The size of the default holder's mini nut, common on hobby spindles.
const int _defaultSize = 16;

/// Fusion tool library format version the export declares.
const int _fusionVersion = 2;

/// One catalog nut's outside and its thread's major diameter, in mm,
/// and its fixed `guid`.
typedef _Nut = ({
  int size,
  double diameter,
  double length,
  double thread,
  String guid,
});

/// Standard nuts: diameter `d9`, length `l8`, and thread `d7` from ISO
/// 15488:2003 Table 3.
const List<_Nut> _standardNuts = [
  (
    size: 11,
    diameter: 19,
    length: 11.3,
    thread: 14,
    guid: 'eb52c693-7552-4108-a7c5-32dddf99a527',
  ),
  (
    size: 16,
    diameter: 32,
    length: 17.5,
    thread: 22,
    guid: 'b6e05078-9b47-4dcf-a40c-c8133c01f5bf',
  ),
  (
    size: 20,
    diameter: 35,
    length: 19,
    thread: 25,
    guid: 'ed163b37-6505-42ab-820d-829e2a86fe98',
  ),
  (
    size: 25,
    diameter: 42,
    length: 20,
    thread: 32,
    guid: '577696ff-1535-4553-8301-952b9b111a6a',
  ),
  (
    size: 32,
    diameter: 50,
    length: 22.5,
    thread: 40,
    guid: '509d8233-1407-4496-8b3e-648f3223fb26',
  ),
  (
    size: 40,
    diameter: 63,
    length: 25.5,
    thread: 50,
    guid: '94294ac5-3b6c-4f0c-ab88-c72970df812a',
  ),
];

/// Mini nuts, from a maker's published mini nut table.
const List<_Nut> _miniNuts = [
  (
    size: 8,
    diameter: 12,
    length: 11,
    thread: 10,
    guid: 'bffbec18-0c63-41dd-8dd2-d1d97bd4b65f',
  ),
  (
    size: 11,
    diameter: 16,
    length: 12,
    thread: 13,
    guid: 'f16fb1f3-16f7-435b-a8da-cf5b32e92059',
  ),
  (
    size: 16,
    diameter: 22,
    length: 18,
    thread: 19,
    guid: '208b511d-6902-401b-9c92-bbd7e5218a68',
  ),
  (
    size: 20,
    diameter: 28,
    length: 19.5,
    thread: 24,
    guid: '28787f73-11f4-4e45-b5b6-ff246242fd81',
  ),
  (
    size: 25,
    diameter: 35,
    length: 21,
    thread: 30,
    guid: '97aa567d-347c-45d3-94a1-ea9c7ecc3f06',
  ),
];

/// Bundled ER collet nuts for a profile's default holder.
///
/// Two families take the same ER collets: standard nuts, on the thread
/// ISO 15488 specifies, and mini nuts, on a smaller thread and a slimmer
/// holder nose. Each nut is round, with a chamfered front, a front bore
/// whose floor is the collet's face, and its gauge line at the holder face
/// it threads onto (§spec:tool-geometry-catalog). Its body above the gauge
/// line wraps the spindle nose, so it stays drawn.
///
/// That gauge line is the spindle's reference only on an ER-direct
/// spindle, whose shaft carries the collet pocket. A taper holder's gauge
/// line sits on its taper, with the holder body between it and the collet
/// seat, so a taper spindle's default holder should be a tool library
/// holder that includes the body.
class DefaultHolders {
  DefaultHolders._();

  /// Every catalog nut: the standard nuts, then the mini nuts.
  static List<HolderLibraryEntry> get entries =>
      _entries ??= List.unmodifiable([
        for (final nut in _standardNuts) _entry(nut, mini: false),
        for (final nut in _miniNuts) _entry(nut, mini: true),
      ]);

  /// The holder a new profile starts with: the ER16 mini nut, which
  /// assumes an ER-direct spindle.
  static HolderLibraryEntry get defaultEntry => mini(_defaultSize);

  /// The standard nut for ER [size]; throws [ArgumentError] when the
  /// catalog has none.
  static HolderLibraryEntry standard(int size) => _find(_standardNuts, size);

  /// The mini nut for ER [size]; throws [ArgumentError] when the catalog
  /// has none.
  static HolderLibraryEntry mini(int size) => _find(_miniNuts, size);

  /// The entry with [guid], or null when the catalog has none.
  static HolderLibraryEntry? byGuid(String guid) =>
      entries.where((entry) => entry.guid == guid).firstOrNull;

  /// The catalog as a Fusion tool library of holder entries, for import
  /// into Fusion.
  static String get fusionJson => jsonEncode({
    'version': _fusionVersion,
    'data': [
      for (final entry in entries)
        {
          'description': entry.description,
          'guid': entry.guid,
          'type': 'holder',
          'unit': 'millimeters',
          'gaugeLength': entry.holder.gaugeLength,
          'segments': [
            for (final segment in entry.holder.segments)
              {
                'height': segment.height,
                'lower-diameter': segment.lowerDiameter,
                'upper-diameter': segment.upperDiameter,
              },
          ],
        },
    ],
  });

  static List<HolderLibraryEntry>? _entries;

  static HolderLibraryEntry _find(List<_Nut> family, int size) {
    final guid = family.where((nut) => nut.size == size).firstOrNull?.guid;
    if (guid == null) {
      throw ArgumentError.value(size, 'size', 'has no catalog nut');
    }
    return byGuid(guid)!;
  }

  static HolderLibraryEntry _entry(_Nut nut, {required bool mini}) {
    final collet = ErCollet.forSize(nut.size);
    final chamfer = math.min(
      nut.diameter * _chamferPerDiameter,
      (nut.diameter - collet.nutBore) / 2 * _maxChamferShare,
    );
    return HolderLibraryEntry(
      description: 'ER${nut.size} ${mini ? 'mini ' : ''}collet nut',
      guid: nut.guid,
      holder: HolderDefinition(
        segments: [
          HolderSegment(
            height: chamfer,
            lowerDiameter: nut.diameter - 2 * chamfer,
            upperDiameter: nut.diameter,
          ),
          HolderSegment(
            height: nut.length - chamfer,
            lowerDiameter: nut.diameter,
            upperDiameter: nut.diameter,
          ),
        ],
        // The collet stands out of the pocket, and its face sits inside
        // the nut's front bore.
        gaugeLength: collet.standOut + collet.recess,
        bore: HolderBore(diameter: collet.nutBore, depth: collet.recess),
        wrapsSpindleNose: true,
        noseDiameter: nut.thread,
        colletSize: nut.size,
      ),
    );
  }
}
