import 'fusion_units.dart';
import 'tool_type.dart';

/// Flute count assumed when a tool library omits `NOF`.
const int _defaultFluteCount = 2;

/// Helix angle, in degrees, for helically fluted cutters without one.
const double _defaultHelixAngle = 30;

/// Parametric CNC tool definition.
///
/// All length fields are stored in millimeters regardless of the
/// input unit. Use [fromFusionJson] to parse Autodesk Fusion tool
/// library entries with automatic unit conversion.
class ToolDefinition {
  final ToolType type;

  /// Cutting diameter (DC), mm.
  final double diameter;

  /// Overall length (OAL), mm.
  final double overallLength;

  /// Length of cutting flutes (LCF), mm.
  final double fluteLength;

  /// Length below the holder base (LB, stickout), mm; null when absent.
  final double? lengthBelowHolder;

  /// Shank diameter (SFDM), mm.
  final double shankDiameter;

  /// Corner radius (RE), mm. 0 = sharp corner.
  final double cornerRadius;

  /// Taper angle (TA), degrees. 0 = no taper.
  final double taperAngle;

  /// Included point angle (SIG) for V-bits and countersinks, degrees.
  final double signatureAngle;

  /// Number of flutes (NOF).
  final int fluteCount;

  /// Whether the tool cuts with clockwise spindle rotation (HAND).
  final bool clockwise;

  /// The direction the flutes wind; follows [clockwise] unless overridden.
  final HelixHand helixHand;

  /// Flute helix angle, degrees. Fusion stores none, so it defaults per
  /// [type]: straight flutes on cone cutters, 30° on the rest.
  final double helixAngle;

  /// Holder gauge line to tool tip (assemblyGaugeLength), mm; null when
  /// absent.
  final double? assemblyGaugeLength;

  /// Diameter at tip, mm.
  final double tipDiameter;

  /// Length of tip, mm.
  final double tipLength;

  /// Length from tip to shoulder, mm.
  final double shoulderLength;

  /// Diameter at shoulder, mm.
  final double shoulderDiameter;

  ToolDefinition({
    required this.type,
    required this.diameter,
    required this.overallLength,
    double? fluteLength,
    this.lengthBelowHolder,
    double? shankDiameter,
    this.cornerRadius = 0,
    this.taperAngle = 0,
    this.signatureAngle = 0,
    this.fluteCount = _defaultFluteCount,
    this.clockwise = true,
    HelixHand? helixHand,
    double? helixAngle,
    this.assemblyGaugeLength,
    double? tipDiameter,
    this.tipLength = 0,
    double? shoulderLength,
    double? shoulderDiameter,
  }) : fluteLength = fluteLength ?? overallLength,
       shankDiameter = shankDiameter ?? diameter,
       helixHand = helixHand ?? (clockwise ? .right : .left),
       helixAngle = helixAngle ?? _defaultHelixAngleFor(type),
       tipDiameter = tipDiameter ?? diameter,
       shoulderLength = shoulderLength ?? (fluteLength ?? overallLength),
       shoulderDiameter = shoulderDiameter ?? (shankDiameter ?? diameter) {
    if (diameter <= 0) {
      throw ArgumentError.value(diameter, 'diameter', 'must be positive');
    }
    if (overallLength <= 0) {
      throw ArgumentError.value(
        overallLength,
        'overallLength',
        'must be positive',
      );
    }
  }

  /// Parse a tool definition from an Autodesk Fusion tool library JSON entry.
  ///
  /// Expects the full tool object (the element inside the `data` array),
  /// which contains top-level `type` and `unit` fields plus a nested
  /// `geometry` object. An unrecognized `type` parses as a flat end mill.
  ///
  /// All length values are converted to mm. When `unit` is `"inches"`,
  /// lengths are multiplied by 25.4. A missing optional length takes the
  /// constructor's default.
  factory ToolDefinition.fromFusionJson(Map<String, dynamic> json) {
    final type =
        ToolType.fromFusion(json['type'] as String? ?? '') ?? .flatEndMill;
    final scale = fusionLengthScale(json['unit']);
    final geo = json['geometry'] as Map<String, dynamic>? ?? {};

    double? length(String key) {
      final value = geo[key] as num?;
      return value == null ? null : value.toDouble() * scale;
    }

    // Angles are not scaled — they're always degrees.
    double angle(String key) => (geo[key] as num?)?.toDouble() ?? 0;

    final dc = length('DC') ?? 0;
    final oal = length('OAL') ?? 0;

    if (dc <= 0) {
      throw ArgumentError('Fusion tool JSON: DC (diameter) must be positive');
    }
    if (oal <= 0) {
      throw ArgumentError(
        'Fusion tool JSON: OAL (overall length) must be positive',
      );
    }

    return ToolDefinition(
      type: type,
      diameter: dc,
      overallLength: oal,
      fluteLength: length('LCF'),
      lengthBelowHolder: length('LB'),
      shankDiameter: length('SFDM'),
      cornerRadius: length('RE') ?? 0,
      taperAngle: angle('TA'),
      signatureAngle: angle('SIG'),
      fluteCount: (geo['NOF'] as num?)?.toInt() ?? _defaultFluteCount,
      clockwise: geo['HAND'] as bool? ?? true,
      assemblyGaugeLength: length('assemblyGaugeLength'),
      // A missing tip diameter is a sharp tip, not the constructor's
      // full-diameter default.
      tipDiameter: length('tip-diameter') ?? 0,
      tipLength: length('tip-length') ?? 0,
      shoulderLength: length('shoulder-length'),
      shoulderDiameter: length('shoulder-diameter'),
    );
  }

  static double _defaultHelixAngleFor(ToolType type) => switch (type) {
    .chamferMill || .counterSink => 0,
    .flatEndMill ||
    .ballEndMill ||
    .bullNoseEndMill ||
    .drill => _defaultHelixAngle,
  };
}
