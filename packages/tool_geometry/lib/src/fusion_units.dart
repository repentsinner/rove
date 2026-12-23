/// Millimeters per inch.
const double _mmPerInch = 25.4;

/// The factor that converts lengths in a Fusion entry's [unit] to mm.
///
/// Fusion tool, holder, and library entries each carry their own `unit`;
/// anything other than `"inches"` reads as millimeters.
double fusionLengthScale(Object? unit) =>
    unit is String && unit.toLowerCase() == 'inches' ? _mmPerInch : 1.0;
