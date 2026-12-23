import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:material_ui/material_ui.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// CNC-specific theme extension for Rove.
///
/// Carries CNC domain semantics — alarm, feed-hold, probe, jog,
/// machine status, axis colors, G-code path categories, envelope
/// fills/edges — as **HCT [TonalPalette] entries** and resolves them
/// against the chrome's [WorkbenchTheme.surfaceTone] at read time.
/// See SPEC §spec:workbench-theme-ownership for the design rationale.
///
/// Rationale: Domain colors must remain semantically identifiable
/// across chrome themes (an alarm stays "red-identified" on dark and
/// light alike) while shifting tone to maintain contrast. HCT tonal
/// palettes give us perceptually uniform tone selection without
/// hand-maintaining a parallel light/dark palette per semantic.
///
/// Visualizer line weights and label styles fold into this extension
/// as plain (non-tonal) fields — they aren't colors and don't need
/// HCT resolution.
///
/// Accessed via `Theme.of(context).extension<RoveDomainTheme>()!`.
class RoveDomainTheme extends ThemeExtension<RoveDomainTheme> {
  // ==================== STATUS / SAFETY PALETTES ====================

  /// Alarm / E-Stop / safety violations. High-contrast red.
  final TonalPalette alarm;

  /// Feed-hold / pause. Amber/orange.
  final TonalPalette feedHold;

  /// Probe operations. Cyan/teal.
  final TonalPalette probe;

  /// Active jog feedback (incl. jogging activity state).
  final TonalPalette jogActive;

  /// Idle / ready / reachable destinations. Green-leaning.
  final TonalPalette machineIdle;

  /// Running / executing programs. Blue-leaning.
  final TonalPalette machineRunning;

  /// Door open / safety hold (non-alarm). Yellow-leaning.
  final TonalPalette machineDoor;

  /// Sleep / disconnected / inert. Neutral grey.
  final TonalPalette machineSleep;

  /// Homing operations. Purple-leaning.
  final TonalPalette machineHoming;

  /// Tool change. Magenta/purple-leaning.
  final TonalPalette machineToolChange;

  /// Check mode. Cyan-leaning (distinct from probe).
  final TonalPalette machineCheck;

  // ==================== AXIS PALETTES ====================

  final TonalPalette axisX;
  final TonalPalette axisY;
  final TonalPalette axisZ;

  /// Grayscale axis variants for the colorblind-safe / grayscale mode.
  /// Stored as palettes with chroma = 0 so they collapse to neutrals.
  final TonalPalette axisXGrayscale;
  final TonalPalette axisYGrayscale;
  final TonalPalette axisZGrayscale;

  // ==================== G-CODE PATH PALETTES ====================

  final TonalPalette pathRapid;
  final TonalPalette pathLinear;
  final TonalPalette pathArcCw;
  final TonalPalette pathArcCcw;

  // ==================== ENVELOPE PALETTES ====================

  final TonalPalette envelopeWork;
  final TonalPalette envelopeClearance;
  final TonalPalette envelopeJob;

  // ==================== LINE WEIGHTS ====================

  final double rapidMoveThickness;
  final double cuttingMoveThickness;
  final double arcMoveThickness;
  final double axisLineThickness;
  final double gridLineThickness;
  final double boundaryLineThickness;
  final double workAreaBoundaryThickness;
  final double safetyZoneBoundaryThickness;
  final double objectEdgeThickness;
  final double wireframeThickness;
  final double uiElementThickness;
  final double focusIndicatorThickness;

  // ==================== LABEL STYLES ====================

  final TextStyle axisLabelStyle;
  final TextStyle envelopeLabelStyle;
  final TextStyle worldAlignedLabelStyle;
  final TextStyle calloutLabelStyle;
  final TextStyle destinationLabelStyle;
  final TextStyle poiLabelStyle;

  const RoveDomainTheme({
    required this.alarm,
    required this.feedHold,
    required this.probe,
    required this.jogActive,
    required this.machineIdle,
    required this.machineRunning,
    required this.machineDoor,
    required this.machineSleep,
    required this.machineHoming,
    required this.machineToolChange,
    required this.machineCheck,
    required this.axisX,
    required this.axisY,
    required this.axisZ,
    required this.axisXGrayscale,
    required this.axisYGrayscale,
    required this.axisZGrayscale,
    required this.pathRapid,
    required this.pathLinear,
    required this.pathArcCw,
    required this.pathArcCcw,
    required this.envelopeWork,
    required this.envelopeClearance,
    required this.envelopeJob,
    required this.rapidMoveThickness,
    required this.cuttingMoveThickness,
    required this.arcMoveThickness,
    required this.axisLineThickness,
    required this.gridLineThickness,
    required this.boundaryLineThickness,
    required this.workAreaBoundaryThickness,
    required this.safetyZoneBoundaryThickness,
    required this.objectEdgeThickness,
    required this.wireframeThickness,
    required this.uiElementThickness,
    required this.focusIndicatorThickness,
    required this.axisLabelStyle,
    required this.envelopeLabelStyle,
    required this.worldAlignedLabelStyle,
    required this.calloutLabelStyle,
    required this.destinationLabelStyle,
    required this.poiLabelStyle,
  });

  // ==================== TONE SELECTION ====================

  /// Pick a palette tone (0–100) given the chrome [surfaceTone] and
  /// the semantic [role]'s contrast target.
  ///
  /// Rule (per SPEC §spec:workbench-theme-ownership):
  /// - dark chrome (`surfaceTone < 50`) → return a higher tone
  ///   (80 for high-contrast roles, 70 for medium, 60 for low).
  /// - light chrome (`surfaceTone >= 50`) → return a lower tone
  ///   (20 for high-contrast roles, 30 for medium, 40 for low).
  ///
  /// "High contrast" maps to roles where the user must immediately
  /// notice the indicator (alarms, errors). "Low contrast" maps to
  /// passive markers (axis legends, idle indicators).
  static int toneForRole(double surfaceTone, ContrastRole role) {
    final isDark = surfaceTone < 50;
    return switch ((isDark, role)) {
      (true, ContrastRole.high) => 80,
      (true, ContrastRole.medium) => 70,
      (true, ContrastRole.low) => 60,
      (false, ContrastRole.high) => 20,
      (false, ContrastRole.medium) => 30,
      (false, ContrastRole.low) => 40,
    };
  }

  /// Resolve [palette] to a concrete [Color] at [role]'s contrast
  /// target against the chrome [surfaceTone].
  ///
  /// Equivalent to `Color(palette.get(toneForRole(surfaceTone, role)))`
  /// but spelled out so call sites can grep for the resolution
  /// boundary.
  static Color resolve(
    TonalPalette palette,
    double surfaceTone, {
    ContrastRole role = ContrastRole.medium,
  }) {
    final tone = toneForRole(surfaceTone, role);
    return Color(palette.get(tone));
  }

  // ==================== SEMANTIC RESOLVERS ====================

  /// Convenience: resolve [alarm] at high contrast against [surfaceTone].
  Color alarmColor(double surfaceTone) =>
      resolve(alarm, surfaceTone, role: ContrastRole.high);

  /// Convenience: resolve [feedHold] at high contrast.
  Color feedHoldColor(double surfaceTone) =>
      resolve(feedHold, surfaceTone, role: ContrastRole.high);

  /// Convenience: resolve [probe] at medium contrast.
  Color probeColor(double surfaceTone) => resolve(probe, surfaceTone);

  /// Convenience: resolve [jogActive] at medium contrast.
  Color jogActiveColor(double surfaceTone) => resolve(jogActive, surfaceTone);

  // ==================== FACTORY ====================

  /// Build a [RoveDomainTheme] seeded from the legacy concrete colors
  /// in the legacy concrete theme values.
  ///
  /// Each palette fixes the HCT hue and chroma of the legacy color,
  /// preserving the visual identity (red stays red, blue stays blue)
  /// while letting the tone shift to match the chrome.
  factory RoveDomainTheme.defaults() {
    // Seed by converting the existing concrete colors to HCT and
    // fixing hue/chroma. Keep the source colors next to the palette
    // so future audits can reproduce the seed.
    TonalPalette palette(int argb) => TonalPalette.fromHct(Hct.fromInt(argb));

    // Grayscale palettes — chroma 0 so all tones collapse to neutrals.
    TonalPalette grey() => TonalPalette.of(0, 0);

    return RoveDomainTheme(
      // Status / safety — seeded from Material/legacy colors used in
      // the original status_color_providers and visualizer themes.
      alarm: palette(0xFFF44336), // Material red 500
      feedHold: palette(0xFFFF9800), // Material orange 500
      probe: palette(0xFF00CED1), // POI home-return cyan
      jogActive: palette(0xFF03A9F4), // Material lightBlue 500
      machineIdle: palette(0xFF4CAF50), // Material green 500
      machineRunning: palette(0xFF2196F3), // Material blue 500
      machineDoor: palette(0xFFFFEB3B), // Material yellow 500
      machineSleep: palette(0xFF9E9E9E), // Material grey 500
      machineHoming: palette(0xFF9C27B0), // Material purple 500
      machineToolChange: palette(0xFF9C27B0), // Material purple 500
      machineCheck: palette(0xFF00BCD4), // Material cyan 500
      // Axes — XYZ red/green/blue convention.
      axisX: palette(0xFFF44336), // red
      axisY: palette(0xFF4CAF50), // green
      axisZ: palette(0xFF2196F3), // blue
      // Grayscale axis variants — chroma 0.
      axisXGrayscale: grey(),
      axisYGrayscale: grey(),
      axisZGrayscale: grey(),
      // G-code path categories — match classic visualizer values.
      pathRapid: palette(0xFF21D4F3), // cyan-ish
      pathLinear: palette(0xFF4CAF50), // green
      pathArcCw: palette(0xFFF44336), // red
      pathArcCcw: palette(0xFFFF9800), // orange
      // Envelopes.
      envelopeWork: palette(0xFFF44336), // red
      envelopeClearance: palette(0xFF2196F3), // blue
      envelopeJob: palette(0xFFD4AA00), // amber/gold
      // Line weights — copy of classic visualizer values via
      // CncLayoutConstants. We keep the constants out of this layer
      // and let the host wire them in via `withLineWeights` if needed.
      // The values below are the classic baseline; tests can override.
      rapidMoveThickness: 1.0,
      cuttingMoveThickness: 1.0,
      arcMoveThickness: 1.0,
      axisLineThickness: 0.5,
      gridLineThickness: 0.5,
      boundaryLineThickness: 1.0,
      workAreaBoundaryThickness: 1.5,
      safetyZoneBoundaryThickness: 2.0,
      objectEdgeThickness: 1.0,
      wireframeThickness: 0.8,
      uiElementThickness: 1.0,
      focusIndicatorThickness: 2.0,
      // Label styles — match visualizer defaults. Color is
      // intentionally white because labels render against a dark 3D
      // canvas and the visualizer scene builder still owns label
      // contrast separately.
      axisLabelStyle: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: Colors.white,
      ),
      envelopeLabelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
      worldAlignedLabelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
      calloutLabelStyle: const TextStyle(
        fontFamily: 'Inconsolata',
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: Color.fromARGB(255, 210, 210, 210),
      ),
      destinationLabelStyle: const TextStyle(
        fontFamily: 'Inconsolata',
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: Color.fromARGB(255, 179, 179, 179),
      ),
      poiLabelStyle: const TextStyle(
        fontFamily: 'Inconsolata',
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    );
  }

  @override
  RoveDomainTheme copyWith({
    TonalPalette? alarm,
    TonalPalette? feedHold,
    TonalPalette? probe,
    TonalPalette? jogActive,
    TonalPalette? machineIdle,
    TonalPalette? machineRunning,
    TonalPalette? machineDoor,
    TonalPalette? machineSleep,
    TonalPalette? machineHoming,
    TonalPalette? machineToolChange,
    TonalPalette? machineCheck,
    TonalPalette? axisX,
    TonalPalette? axisY,
    TonalPalette? axisZ,
    TonalPalette? axisXGrayscale,
    TonalPalette? axisYGrayscale,
    TonalPalette? axisZGrayscale,
    TonalPalette? pathRapid,
    TonalPalette? pathLinear,
    TonalPalette? pathArcCw,
    TonalPalette? pathArcCcw,
    TonalPalette? envelopeWork,
    TonalPalette? envelopeClearance,
    TonalPalette? envelopeJob,
    double? rapidMoveThickness,
    double? cuttingMoveThickness,
    double? arcMoveThickness,
    double? axisLineThickness,
    double? gridLineThickness,
    double? boundaryLineThickness,
    double? workAreaBoundaryThickness,
    double? safetyZoneBoundaryThickness,
    double? objectEdgeThickness,
    double? wireframeThickness,
    double? uiElementThickness,
    double? focusIndicatorThickness,
    TextStyle? axisLabelStyle,
    TextStyle? envelopeLabelStyle,
    TextStyle? worldAlignedLabelStyle,
    TextStyle? calloutLabelStyle,
    TextStyle? destinationLabelStyle,
    TextStyle? poiLabelStyle,
  }) {
    return RoveDomainTheme(
      alarm: alarm ?? this.alarm,
      feedHold: feedHold ?? this.feedHold,
      probe: probe ?? this.probe,
      jogActive: jogActive ?? this.jogActive,
      machineIdle: machineIdle ?? this.machineIdle,
      machineRunning: machineRunning ?? this.machineRunning,
      machineDoor: machineDoor ?? this.machineDoor,
      machineSleep: machineSleep ?? this.machineSleep,
      machineHoming: machineHoming ?? this.machineHoming,
      machineToolChange: machineToolChange ?? this.machineToolChange,
      machineCheck: machineCheck ?? this.machineCheck,
      axisX: axisX ?? this.axisX,
      axisY: axisY ?? this.axisY,
      axisZ: axisZ ?? this.axisZ,
      axisXGrayscale: axisXGrayscale ?? this.axisXGrayscale,
      axisYGrayscale: axisYGrayscale ?? this.axisYGrayscale,
      axisZGrayscale: axisZGrayscale ?? this.axisZGrayscale,
      pathRapid: pathRapid ?? this.pathRapid,
      pathLinear: pathLinear ?? this.pathLinear,
      pathArcCw: pathArcCw ?? this.pathArcCw,
      pathArcCcw: pathArcCcw ?? this.pathArcCcw,
      envelopeWork: envelopeWork ?? this.envelopeWork,
      envelopeClearance: envelopeClearance ?? this.envelopeClearance,
      envelopeJob: envelopeJob ?? this.envelopeJob,
      rapidMoveThickness: rapidMoveThickness ?? this.rapidMoveThickness,
      cuttingMoveThickness: cuttingMoveThickness ?? this.cuttingMoveThickness,
      arcMoveThickness: arcMoveThickness ?? this.arcMoveThickness,
      axisLineThickness: axisLineThickness ?? this.axisLineThickness,
      gridLineThickness: gridLineThickness ?? this.gridLineThickness,
      boundaryLineThickness:
          boundaryLineThickness ?? this.boundaryLineThickness,
      workAreaBoundaryThickness:
          workAreaBoundaryThickness ?? this.workAreaBoundaryThickness,
      safetyZoneBoundaryThickness:
          safetyZoneBoundaryThickness ?? this.safetyZoneBoundaryThickness,
      objectEdgeThickness: objectEdgeThickness ?? this.objectEdgeThickness,
      wireframeThickness: wireframeThickness ?? this.wireframeThickness,
      uiElementThickness: uiElementThickness ?? this.uiElementThickness,
      focusIndicatorThickness:
          focusIndicatorThickness ?? this.focusIndicatorThickness,
      axisLabelStyle: axisLabelStyle ?? this.axisLabelStyle,
      envelopeLabelStyle: envelopeLabelStyle ?? this.envelopeLabelStyle,
      worldAlignedLabelStyle:
          worldAlignedLabelStyle ?? this.worldAlignedLabelStyle,
      calloutLabelStyle: calloutLabelStyle ?? this.calloutLabelStyle,
      destinationLabelStyle:
          destinationLabelStyle ?? this.destinationLabelStyle,
      poiLabelStyle: poiLabelStyle ?? this.poiLabelStyle,
    );
  }

  @override
  RoveDomainTheme lerp(covariant RoveDomainTheme? other, double t) {
    // Tonal palettes are not lerpable in a meaningful way (they fix
    // hue/chroma, not a gradient). Snap at the midpoint, matching how
    // WorkbenchTheme handles its TokenTheme.
    if (other == null) return this;
    final pickOther = t >= 0.5;
    TonalPalette p(TonalPalette a, TonalPalette b) => pickOther ? b : a;
    double d(double a, double b) => a + (b - a) * t;
    TextStyle ts(TextStyle a, TextStyle b) => TextStyle.lerp(a, b, t)!;
    return RoveDomainTheme(
      alarm: p(alarm, other.alarm),
      feedHold: p(feedHold, other.feedHold),
      probe: p(probe, other.probe),
      jogActive: p(jogActive, other.jogActive),
      machineIdle: p(machineIdle, other.machineIdle),
      machineRunning: p(machineRunning, other.machineRunning),
      machineDoor: p(machineDoor, other.machineDoor),
      machineSleep: p(machineSleep, other.machineSleep),
      machineHoming: p(machineHoming, other.machineHoming),
      machineToolChange: p(machineToolChange, other.machineToolChange),
      machineCheck: p(machineCheck, other.machineCheck),
      axisX: p(axisX, other.axisX),
      axisY: p(axisY, other.axisY),
      axisZ: p(axisZ, other.axisZ),
      axisXGrayscale: p(axisXGrayscale, other.axisXGrayscale),
      axisYGrayscale: p(axisYGrayscale, other.axisYGrayscale),
      axisZGrayscale: p(axisZGrayscale, other.axisZGrayscale),
      pathRapid: p(pathRapid, other.pathRapid),
      pathLinear: p(pathLinear, other.pathLinear),
      pathArcCw: p(pathArcCw, other.pathArcCw),
      pathArcCcw: p(pathArcCcw, other.pathArcCcw),
      envelopeWork: p(envelopeWork, other.envelopeWork),
      envelopeClearance: p(envelopeClearance, other.envelopeClearance),
      envelopeJob: p(envelopeJob, other.envelopeJob),
      rapidMoveThickness: d(rapidMoveThickness, other.rapidMoveThickness),
      cuttingMoveThickness: d(cuttingMoveThickness, other.cuttingMoveThickness),
      arcMoveThickness: d(arcMoveThickness, other.arcMoveThickness),
      axisLineThickness: d(axisLineThickness, other.axisLineThickness),
      gridLineThickness: d(gridLineThickness, other.gridLineThickness),
      boundaryLineThickness: d(
        boundaryLineThickness,
        other.boundaryLineThickness,
      ),
      workAreaBoundaryThickness: d(
        workAreaBoundaryThickness,
        other.workAreaBoundaryThickness,
      ),
      safetyZoneBoundaryThickness: d(
        safetyZoneBoundaryThickness,
        other.safetyZoneBoundaryThickness,
      ),
      objectEdgeThickness: d(objectEdgeThickness, other.objectEdgeThickness),
      wireframeThickness: d(wireframeThickness, other.wireframeThickness),
      uiElementThickness: d(uiElementThickness, other.uiElementThickness),
      focusIndicatorThickness: d(
        focusIndicatorThickness,
        other.focusIndicatorThickness,
      ),
      axisLabelStyle: ts(axisLabelStyle, other.axisLabelStyle),
      envelopeLabelStyle: ts(envelopeLabelStyle, other.envelopeLabelStyle),
      worldAlignedLabelStyle: ts(
        worldAlignedLabelStyle,
        other.worldAlignedLabelStyle,
      ),
      calloutLabelStyle: ts(calloutLabelStyle, other.calloutLabelStyle),
      destinationLabelStyle: ts(
        destinationLabelStyle,
        other.destinationLabelStyle,
      ),
      poiLabelStyle: ts(poiLabelStyle, other.poiLabelStyle),
    );
  }
}

/// Visual prominence target for a domain semantic.
///
/// Selects the tone offset used by [RoveDomainTheme.toneForRole]. The
/// three levels match the spec'd contrast targets in §spec:workbench-theme-ownership:
/// - [high]: alarms, errors — must be impossible to miss.
/// - [medium]: status indicators, jog highlights, probe markers.
/// - [low]: passive markers (axis legends, idle states).
enum ContrastRole { high, medium, low }

/// Convenience accessor for [RoveDomainTheme] from [BuildContext].
extension RoveDomainThemeExtension on BuildContext {
  /// The [RoveDomainTheme] from the nearest [Theme] ancestor.
  RoveDomainTheme get roveDomain =>
      Theme.of(this).extension<RoveDomainTheme>()!;
}
