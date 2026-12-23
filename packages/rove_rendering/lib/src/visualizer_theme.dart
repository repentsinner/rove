import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show ThermionObjectConverter;

/// Centralized theme system for 3D visualization colors and settings.
///
/// Acts as the semantic-to-visual resolver: maps domain [LineCategory] and
/// [LabelType] enums to Flutter [Color] and [TextStyle] values. Lives in
/// the infrastructure layer so the domain layer stays Flutter-free.
class VisualizerTheme {
  // ==================== G-CODE PATH COLORS ====================

  /// Colors for different G-code move types
  static const Color rapidMoveColor = Color.fromARGB(
    255,
    33,
    212,
    243,
  ); // G0 rapid positioning
  static const Color linearMoveColor = Colors.green; // G1 linear cutting moves
  static const Color clockwiseArcColor = Colors.red; // G2 clockwise arcs
  static const Color counterClockwiseArcColor =
      Colors.orange; // G3 counter-clockwise arcs

  /// Alternative high-contrast color scheme
  static const Color rapidMoveColorHighContrast = Color(
    0xFF_00_BF_FF,
  ); // Deep sky blue
  static const Color linearMoveColorHighContrast = Color(
    0xFF_00_FF_7F,
  ); // Spring green
  static const Color clockwiseArcColorHighContrast = Color(
    0xFF_FF_45_00,
  ); // Orange red
  static const Color counterClockwiseArcColorHighContrast = Color(
    0xFF_FF_D7_00,
  ); // Gold

  /// Colorblind-safe color scheme (protanopia/deuteranopia friendly)
  static const Color rapidMoveColorColorblind = Color(0xFF_00_77_BE); // Blue
  static const Color linearMoveColorColorblind = Color(0xFF_FF_A5_00); // Orange
  static const Color clockwiseArcColorColorblind = Color(
    0xFF_8E_44_AD,
  ); // Purple
  static const Color counterClockwiseArcColorColorblind = Color(
    0xFF_E7_4C_3C,
  ); // Red-orange

  // ==================== COORDINATE SYSTEM COLORS ====================

  /// Standard CNC coordinate axis colors
  static const Color xAxisColor = Colors.red; // X-axis (right)
  static const Color yAxisColor = Colors.green; // Y-axis (away from operator)
  static const Color zAxisColor = Colors.blue; // Z-axis (up)

  /// Grayscale coordinate axis colors
  static const Color xAxisColorGrayscale = Color(0xFF_99_99_99); // Light gray
  static const Color yAxisColorGrayscale = Color(0xFF_66_66_66); // Medium gray
  static const Color zAxisColorGrayscale = Color(0xFF_33_33_33); // Dark gray

  // ==================== WORK AREA & BOUNDARIES ====================

  /// work envelope (work volume — speed-capped zone)
  static const Color workEnvelopeFillColor = Colors.red;
  static const double workEnvelopeOpacity =
      CncLayoutConstants.workEnvelopeOpacity;
  static const double workEnvelopeEdgeAlpha = 0.8;
  static const double workEnvelopeEdgeWidth =
      CncLayoutConstants.workEnvelopeEdgeWidth;

  /// Clearance volume (safe full-speed zone at top of envelope)
  static const Color clearanceVolumeFillColor = Colors.blue;
  static const double clearanceVolumeOpacity =
      CncLayoutConstants.clearanceVolumeOpacity;
  static const double clearanceVolumeEdgeAlpha = 0.8;
  static const double clearanceVolumeEdgeWidth =
      CncLayoutConstants.clearanceVolumeEdgeWidth;

  /// Job envelope colors - muted yellow when WPos is not set
  static const Color jobEnvelopeFillColor = Color(0xFF_D4_AA_00);
  static const double jobEnvelopeOpacity =
      CncLayoutConstants.jobEnvelopeOpacity;
  static const double jobEnvelopeEdgeWidth =
      CncLayoutConstants.jobEnvelopeEdgeWidth;

  /// Job envelope color when WPos is active (work coordinate system set)
  static const Color jobEnvelopeActiveColor = Color(0xFF_4C_AF_50);

  /// Origin indicator colors
  static const Color originIndicatorColor = Colors.green;

  // ==================== 3D OBJECT COLORS ====================

  /// Machine position debug cube colors (high visibility)
  static const Color machinePositionCubeXYFaceColor = Colors.orange;
  static const Color machinePositionCubeXZFaceColor = Colors.deepOrange;
  static const Color machinePositionCubeYZFaceColor = Colors.red;
  static const double machinePositionCubeOpacity =
      0.8; // High opacity for debugging
  static const double machinePositionCubeEdgeWidth =
      2.0; // Thicker edges for visibility

  // ==================== POINT-OF-INTEREST COLORS ====================

  /// M6 tool change — purple, matching FAB cycle start and status bar.
  static const Color poiToolChangeColor = Colors.purple;

  /// M0/M1 program pause — amber/yellow caution tone.
  static const Color poiPauseColor = Color(0xFF_FF_D5_4F); // Amber
  /// G28/G30 home return — teal, distinct from axes and toolpath.
  static const Color poiHomeReturnColor = Color(
    0xFF_00_CE_D1,
  ); // Dark turquoise

  // ==================== THROUGH-CUT HIGHLIGHTING ====================

  /// Through-cut path highlight — magenta, high contrast against
  /// green/cyan toolpath colors for operator confirmation (§spec:through-cut-depth-correction).
  static const Color throughCutColor = Color(0xFF_FF_00_FF); // Magenta

  // ==================== LINE WEIGHT SETTINGS ====================

  /// G-code path line weights (match envelope edge widths for visual consistency)
  static const double cuttingMoveThickness =
      workEnvelopeEdgeWidth; // Base thickness for cutting moves
  static const double rapidMoveThickness =
      workEnvelopeEdgeWidth; // Rapid moves same as cutting
  static const double arcMoveThickness =
      workEnvelopeEdgeWidth; // Arc moves same as cutting

  /// Coordinate axis line weights
  static const double axisLineThickness =
      CncLayoutConstants.defaultAxisLineThickness; // Standard axis thickness
  static const double axisLineThicknessHeavy =
      5.8; // Heavy axes for high contrast
  static const double axisLineThicknessThin =
      2.3; // Thin axes for minimal themes

  /// Structural element line weights
  static const double gridLineThickness = 1.2; // Grid lines
  static const double boundaryLineThickness = 2.3; // General boundaries
  static const double workAreaBoundaryThickness = 3.5; // Work area perimeter
  static const double safetyZoneBoundaryThickness =
      4.7; // Safety zone boundaries

  /// Object edge line weights
  static const double objectEdgeThickness = 2.3; // Standard object edges
  static const double highlightedEdgeThickness =
      4.7; // Selected/highlighted edges
  static const double wireframeThickness = 1.9; // Wireframe rendering

  /// UI element line weights
  static const double uiElementThickness = 2.3; // Standard UI elements
  static const double focusIndicatorThickness =
      4.7; // Focus/selection indicators

  // ==================== RENDERING SETTINGS ====================
  // Layout constants are canonical in SceneLayoutConstants (domain layer).
  // These aliases keep existing infrastructure callers working.

  /// Axis rendering settings
  static const double axisLength = SceneLayoutConstants.axisLength;
  static const double axisLabelSize = SceneLayoutConstants.defaultAxisLabelSize;

  /// Screen-space offset in pixels from axis endpoint to label center
  static const double axisLabelOffsetPixels =
      SceneLayoutConstants.axisLabelOffsetPixels;

  /// Text styling for axis labels
  static const TextStyle axisLabelStyle = TextStyle(
    fontSize: 18,
    fontWeight: .bold,
    color: Colors.white,
  );

  // ==================== ENVELOPE LABEL SETTINGS ====================

  /// Text styling for envelope labels (machine name, job filename)
  static const TextStyle envelopeLabelStyle = TextStyle(
    fontSize: 14,
    fontWeight: .w600,
    color: Colors.white,
  );

  // ==================== MODEL LABEL SETTINGS ====================

  /// Text styling for the filename label on a loaded model's bounds
  static const TextStyle modelLabelStyle = TextStyle(
    fontSize: 14,
    fontWeight: .w600,
    color: Colors.white,
  );

  // ==================== MEASUREMENT SETTINGS ====================

  /// Minor ground grid line of [GroundPalette.fallback].
  static const Color groundMinorColor = Color(0xFF_3A_3F_47);

  /// Major ground grid line of [GroundPalette.fallback].
  static const Color groundMajorColor = Color(0xFF_5C_63_6E);

  /// Ground grid coordinate label text of [GroundPalette.fallback].
  static const Color groundLabelColor = Color(0xFF_8C_93_9E);

  /// Dimension lines and value text: the light neutral of drafting, near
  /// the callout chrome, distinct from every envelope and toolpath hue.
  static const Color dimensionColor = Color(0xFF_E0_E0_E0);

  /// Text styling for ground grid coordinate labels.
  static const TextStyle groundLabelStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 12,
    fontWeight: .w500,
    color: groundLabelColor,
  );

  /// Text styling for dimension values — the DRO's typeface.
  static const TextStyle dimensionLabelStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 14,
    fontWeight: .w600,
    color: dimensionColor,
  );

  // ==================== CALLOUT BILLBOARD SETTINGS ====================

  /// Gap between anchor point and start of angled leader line segment (px).
  static const double calloutGapPixels = SceneLayoutConstants.calloutGapPixels;

  /// Length of the angled leader line segment (px).
  static const double calloutAngledLengthPixels =
      SceneLayoutConstants.calloutAngledLengthPixels;

  /// Length of the horizontal leader line segment (px).
  static const double calloutHorizontalLengthPixels =
      SceneLayoutConstants.calloutHorizontalLengthPixels;

  /// Angle of the angled leader line segment from horizontal (degrees).
  static const double calloutAngleDegrees =
      SceneLayoutConstants.calloutAngleDegrees;

  /// Line width for the callout leader line (px).
  static const double calloutLeaderLineWidth =
      CncLayoutConstants.calloutLeaderLineWidth;

  /// Line width for the callout border (px).
  static const double calloutBorderLineWidth =
      CncLayoutConstants.calloutBorderLineWidth;

  /// Line width for route path segments (px).
  static const double routeLineWidth = CncLayoutConstants.routeLineWidth;

  /// Color for route path line segments.
  static const Color routeLineColor = Color(0xFF_00_FF_00);

  /// Chrome color for machine-position callouts: text, leaders, and borders.
  /// 3.8:1 contrast against [calloutLabelBackgroundColor] (WCAG AA large text).
  static const Color mPosCalloutColor = Color.fromARGB(255, 210, 210, 210);

  /// Chrome color for destination callouts: text, leaders, and borders.
  static const Color destinationCalloutColor = Color.fromARGB(
    255,
    179,
    179,
    179,
  );

  /// Callout fill — neutral grey, provides readable contrast against
  /// [mPosCalloutColor] and [destinationCalloutColor].
  static const Color calloutLabelBackgroundColor = Color.fromARGB(
    230,
    80,
    80,
    80,
  );

  /// Text styling for callout labels — matches DRO primary style (Inconsolata).
  static const TextStyle calloutLabelStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 14,
    fontWeight: .w500,
    color: mPosCalloutColor,
  );

  /// Text styling for destination name callout labels — matches DRO primary.
  static const TextStyle destinationLabelStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 14,
    fontWeight: .w500,
    color: destinationCalloutColor,
  );

  /// Text styling for point-of-interest callout labels.
  static const TextStyle poiLabelStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 12,
    fontWeight: .w600,
    color: Colors.white,
  );

  /// Destination callout fill — matches [calloutLabelBackgroundColor].
  static const Color destinationLabelBackgroundColor =
      calloutLabelBackgroundColor;

  // ==================== THEME VARIANTS ====================

  /// Get G-code colors for specified theme variant
  static Map<String, Color> getGCodeColors(VisualizerThemeVariant variant) {
    switch (variant) {
      case .classic:
        return {
          'rapid': rapidMoveColor,
          'linear': linearMoveColor,
          'clockwise': clockwiseArcColor,
          'counterclockwise': counterClockwiseArcColor,
        };

      case .highContrast:
        return {
          'rapid': rapidMoveColorHighContrast,
          'linear': linearMoveColorHighContrast,
          'clockwise': clockwiseArcColorHighContrast,
          'counterclockwise': counterClockwiseArcColorHighContrast,
        };

      case .colorblindSafe:
        return {
          'rapid': rapidMoveColorColorblind,
          'linear': linearMoveColorColorblind,
          'clockwise': clockwiseArcColorColorblind,
          'counterclockwise': counterClockwiseArcColorColorblind,
        };
    }
  }

  /// Get line weights for specified theme variant
  static Map<String, double> getLineWeights(VisualizerThemeVariant variant) {
    switch (variant) {
      case .classic:
        return {
          'rapid': rapidMoveThickness,
          'cutting': cuttingMoveThickness,
          'arc': arcMoveThickness,
          'axis': axisLineThickness,
          'grid': gridLineThickness,
          'boundary': boundaryLineThickness,
          'workArea': workAreaBoundaryThickness,
          'safetyZone': safetyZoneBoundaryThickness,
          'objectEdge': objectEdgeThickness,
          'wireframe': wireframeThickness,
          'uiElement': uiElementThickness,
          'focusIndicator': focusIndicatorThickness,
        };

      case .highContrast:
        return {
          'rapid': (cuttingMoveThickness * 1.5) * 0.75, // Maintain 75% ratio
          'cutting': cuttingMoveThickness * 1.5,
          'arc': arcMoveThickness * 1.5,
          'axis': axisLineThicknessHeavy,
          'grid': gridLineThickness * 1.2,
          'boundary': boundaryLineThickness * 1.5,
          'workArea': workAreaBoundaryThickness * 1.5,
          'safetyZone': safetyZoneBoundaryThickness * 1.3,
          'objectEdge': objectEdgeThickness * 1.5,
          'wireframe': wireframeThickness * 1.3,
          'uiElement': uiElementThickness * 1.5,
          'focusIndicator': focusIndicatorThickness * 1.3,
        };

      case .colorblindSafe:
        return {
          'rapid': (cuttingMoveThickness * 1.2) * 0.75, // Maintain 75% ratio
          'cutting': cuttingMoveThickness * 1.2,
          'arc': arcMoveThickness * 1.2,
          'axis': axisLineThickness * 1.1,
          'grid': gridLineThickness,
          'boundary': boundaryLineThickness * 1.1,
          'workArea': workAreaBoundaryThickness * 1.1,
          'safetyZone': safetyZoneBoundaryThickness,
          'objectEdge': objectEdgeThickness * 1.1,
          'wireframe': wireframeThickness,
          'uiElement': uiElementThickness,
          'focusIndicator': focusIndicatorThickness,
        };
    }
  }

  /// Get axis colors for specified color mode
  static Map<String, Color> getAxisColors(AxisColorMode colorMode) {
    switch (colorMode) {
      case .fullColor:
        return {'x': xAxisColor, 'y': yAxisColor, 'z': zAxisColor};

      case .grayscale:
        return {
          'x': xAxisColorGrayscale,
          'y': yAxisColorGrayscale,
          'z': zAxisColorGrayscale,
        };
    }
  }

  // ==================== SEMANTIC TYPE RESOLVERS ====================

  /// Resolve a [LineCategory] to a Flutter [Color] for the classic theme.
  static Color resolveLineColorFlutter(LineCategory category) {
    return switch (category) {
      .rapidMove => rapidMoveColor,
      .linearMove => linearMoveColor,
      .clockwiseArc => clockwiseArcColor,
      .counterClockwiseArc => counterClockwiseArcColor,
      .xAxis => xAxisColor,
      .yAxis => yAxisColor,
      .zAxis => zAxisColor,
      .workEnvelope => workEnvelopeFillColor,
      .clearanceVolume => clearanceVolumeFillColor,
      .jobEnvelope => jobEnvelopeFillColor,
      .jobEnvelopeActive => jobEnvelopeActiveColor,
      .jobEnvelopeWarning => const Color(0xFF_FF_CC_00),
      .jobEnvelopeViolation => const Color(0xFF_FF_33_33),
      .routePath => const Color(0xFF_00_FF_00),
      .routeSegment => routeLineColor,
      .machinePosition => Colors.red,
      .machinePositionCallout => mPosCalloutColor,
      .destinationCallout => destinationCalloutColor,
      .destinationFavorite => Colors.yellow,
      .destinationStandard => Colors.blue,
      .workOriginActive => const Color(0xFF_00_E6_76),
      .workOriginInactive => const Color(0xFF_60_7D_8B),
      .poiToolChange => poiToolChangeColor,
      .poiPause => poiPauseColor,
      .poiHomeReturn => poiHomeReturnColor,
      .spindleNose => const Color(0xFF_9E_9E_9E),
      .toolHolder => const Color(0xFF_B0_BE_C5),
      .throughCut => throughCutColor,
      .effectiveEnvelope => const Color(0xFF_00_BF_A5),
      .groundMinor ||
      .groundMajor ||
      .groundLabel ||
      .groundFill ||
      .overlay ||
      .overlayLabel ||
      .overlayFill ||
      .lookaheadGlow ||
      .spindleArc => GroundPalette.fallback.resolve(category)!,
      .dimension => dimensionColor,
      .generic => Colors.white,
    };
  }

  /// Resolve a [LineCategory] to a fill [Color] for filled rectangles.
  ///
  /// Returns the base color for the category. Callers apply opacity separately.
  static Color resolveFillColor(LineCategory category) =>
      resolveLineColorFlutter(category);

  /// Resolve a [LineCategory] to an edge [Color] for filled rectangles.
  ///
  /// Returns the base line color with full opacity for edge outlines.
  static Color resolveEdgeColor(LineCategory category) =>
      resolveLineColorFlutter(category);

  /// Resolve a [LineCategory] to edge [Color] with specific alpha.
  static Color resolveEdgeColorWithAlpha(LineCategory category, double alpha) =>
      resolveLineColorFlutter(category).withAlpha((alpha * 255).round());

  /// Resolve a text background [Color] for labels attached to an envelope.
  ///
  /// Returns the envelope's line color at full opacity, suitable for use
  /// as a text background. Contrast text color is computed by the caller.
  static Color resolveBackgroundColor(LineCategory category) =>
      resolveLineColorFlutter(category);

  /// Compute a contrasting text [Color] (black or white) for the given
  /// background [LineCategory].
  ///
  /// Uses W3C relative luminance with a threshold tuned for CNC envelope
  /// colors (0.4 — keeps white text on red/green, black on yellow).
  static Color contrastTextColor(LineCategory category) {
    final bg = resolveLineColorFlutter(category);
    final luminance = bg.computeLuminance();

    return luminance > 0.4 ? Colors.black : Colors.white;
  }

  /// Resolve a [LabelType] to a Flutter [TextStyle].
  static TextStyle resolveLabelStyle(LabelType labelType) {
    return switch (labelType) {
      .axisLabel => axisLabelStyle,
      .envelopeLabel => envelopeLabelStyle,
      .modelLabel => modelLabelStyle,
      .calloutLabel => calloutLabelStyle,
      .destinationLabel => destinationLabelStyle,
      .poiLabel => poiLabelStyle,
      .groundLabel => groundLabelStyle,
      .dimensionLabel => dimensionLabelStyle,
      .workpieceAxisLabel => axisLabelStyle.copyWith(
        fontSize: 16,
        fontWeight: .normal,
        color: Colors.white70,
      ),
    };
  }

  /// Create a theme configuration for the specified variant.
  ///
  /// Populates all fields — colors, line weights, label styles, and callout
  /// chrome — from the static defaults, and the ground grid and navigation
  /// cube from [ground]. Used as the default theme when no
  /// `VisualizerThemeData` is available from DI/Provider.
  ///
  /// The variant leaves [ground] as given: it recolors toolpaths and line
  /// weights, and the ground follows the surface behind the 3D view.
  static VisualizerThemeData createTheme(
    VisualizerThemeVariant variant, {
    GroundPalette ground = GroundPalette.fallback,
  }) {
    final gcodeColors = getGCodeColors(variant);
    final lineWeights = getLineWeights(variant);

    return VisualizerThemeData(
      rapidMoveColor: gcodeColors['rapid']!,
      linearMoveColor: gcodeColors['linear']!,
      clockwiseArcColor: gcodeColors['clockwise']!,
      counterClockwiseArcColor: gcodeColors['counterclockwise']!,
      xAxisColor: xAxisColor,
      yAxisColor: yAxisColor,
      zAxisColor: zAxisColor,
      workEnvelopeFillColor: workEnvelopeFillColor,
      clearanceVolumeFillColor: clearanceVolumeFillColor,
      jobEnvelopeFillColor: jobEnvelopeFillColor,
      jobEnvelopeActiveColor: jobEnvelopeActiveColor,
      poiToolChangeColor: poiToolChangeColor,
      poiPauseColor: poiPauseColor,
      poiHomeReturnColor: poiHomeReturnColor,
      mPosCalloutColor: mPosCalloutColor,
      destinationCalloutColor: destinationCalloutColor,
      calloutLabelBackgroundColor: calloutLabelBackgroundColor,
      destinationLabelBackgroundColor: destinationLabelBackgroundColor,
      routeLineColor: routeLineColor,
      axisLabelStyle: axisLabelStyle,
      envelopeLabelStyle: envelopeLabelStyle,
      modelLabelStyle: modelLabelStyle,
      calloutLabelStyle: calloutLabelStyle,
      destinationLabelStyle: destinationLabelStyle,
      poiLabelStyle: poiLabelStyle,
      rapidMoveThickness: lineWeights['rapid']!,
      cuttingMoveThickness: lineWeights['cutting']!,
      arcMoveThickness: lineWeights['arc']!,
      axisLineThickness: lineWeights['axis']!,
      gridLineThickness: lineWeights['grid']!,
      boundaryLineThickness: lineWeights['boundary']!,
      workAreaBoundaryThickness: lineWeights['workArea']!,
      safetyZoneBoundaryThickness: lineWeights['safetyZone']!,
      objectEdgeThickness: lineWeights['objectEdge']!,
      wireframeThickness: lineWeights['wireframe']!,
      uiElementThickness: lineWeights['uiElement']!,
      focusIndicatorThickness: lineWeights['focusIndicator']!,
      calloutLeaderLineWidth: calloutLeaderLineWidth,
      routeLineWidth: routeLineWidth,
      ground: ground,
      variant: variant,
    );
  }
}

/// Available theme variants for the visualizer
enum VisualizerThemeVariant {
  /// Classic color scheme (current default)
  classic,

  /// High contrast colors for better visibility
  highContrast,

  /// Colorblind-safe color palette
  colorblindSafe,
}

/// Axis color modes (moved from axes_factory for consistency)
enum AxisColorMode {
  /// Full color: X=red, Y=green, Z=blue
  fullColor,

  /// Grayscale: Different shades of gray
  grayscale,
}

/// Complete theme data for visualization.
///
/// Implements [CncSceneTheme] so application services can depend on the
/// domain interface while receiving this concrete type via DI.
///
/// Carries all colors, line weights, label styles, and callout chrome needed
/// by the rendering pipeline. Injected into `ThermionBackend` as its style
/// resolver, so the infrastructure layer stays BuildContext-free.
class VisualizerThemeData implements CncSceneTheme {
  // G-code path colors
  final Color rapidMoveColor;
  final Color linearMoveColor;
  final Color clockwiseArcColor;
  final Color counterClockwiseArcColor;

  // Coordinate axis colors
  final Color xAxisColor;
  final Color yAxisColor;
  final Color zAxisColor;

  // Envelope colors
  final Color workEnvelopeFillColor;
  final Color clearanceVolumeFillColor;
  final Color jobEnvelopeFillColor;
  final Color jobEnvelopeActiveColor;

  // Point-of-interest colors
  final Color poiToolChangeColor;
  final Color poiPauseColor;
  final Color poiHomeReturnColor;

  // Callout chrome colors
  final Color mPosCalloutColor;
  final Color destinationCalloutColor;
  final Color calloutLabelBackgroundColor;
  final Color destinationLabelBackgroundColor;
  final Color routeLineColor;

  // Label styles
  final TextStyle axisLabelStyle;
  final TextStyle envelopeLabelStyle;
  final TextStyle modelLabelStyle;
  final TextStyle calloutLabelStyle;
  final TextStyle destinationLabelStyle;
  final TextStyle poiLabelStyle;

  // Line weights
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
  final double calloutLeaderLineWidth;
  final double routeLineWidth;

  /// Colors of the ground grid and the navigation cube.
  final GroundPalette ground;

  // Other properties
  final VisualizerThemeVariant variant;

  const VisualizerThemeData({
    required this.rapidMoveColor,
    required this.linearMoveColor,
    required this.clockwiseArcColor,
    required this.counterClockwiseArcColor,
    required this.xAxisColor,
    required this.yAxisColor,
    required this.zAxisColor,
    required this.workEnvelopeFillColor,
    required this.clearanceVolumeFillColor,
    required this.jobEnvelopeFillColor,
    required this.jobEnvelopeActiveColor,
    required this.poiToolChangeColor,
    required this.poiPauseColor,
    required this.poiHomeReturnColor,
    required this.mPosCalloutColor,
    required this.destinationCalloutColor,
    required this.calloutLabelBackgroundColor,
    required this.destinationLabelBackgroundColor,
    required this.routeLineColor,
    required this.axisLabelStyle,
    required this.envelopeLabelStyle,
    required this.modelLabelStyle,
    required this.calloutLabelStyle,
    required this.destinationLabelStyle,
    required this.poiLabelStyle,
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
    required this.calloutLeaderLineWidth,
    required this.routeLineWidth,
    this.ground = GroundPalette.fallback,
    required this.variant,
  });

  // ==================== SEMANTIC RESOLVERS ====================

  /// Returns the color of [key]'s line category ([lineCategoryOf]): a
  /// toolpath key's move category, a [LineCategory] key itself, or
  /// [LineCategory.generic].
  @override
  SceneColor colorOf(Object? key) {
    final c = resolveLineColorFlutter(lineCategoryOf(key));
    return SceneColor(c.r, c.g, c.b, c.a);
  }

  /// Returns the line style of [key]'s line category ([lineCategoryOf]).
  ///
  /// Moves, axes and route segments take their own widths. Every other
  /// category takes [boundaryLineThickness].
  ///
  /// The spindle arcs draw at the translucent tool assembly's priority.
  /// Among renderables of one priority Filament sorts by distance, so an
  /// arc in front of the holder draws over it and one behind draws under
  /// it and is dimmed (§spec:tool-activity-glyphs). Every other line takes
  /// the renderer's default.
  @override
  SceneLineStyle lineStyleOf(Object? key) {
    final category = lineCategoryOf(key);
    return SceneLineStyle(
      widthPixels: switch (category) {
        .rapidMove => rapidMoveThickness,
        .linearMove => cuttingMoveThickness,
        .clockwiseArc || .counterClockwiseArc => arcMoveThickness,
        .xAxis || .yAxis || .zAxis => axisLineThickness,
        .routeSegment => routeLineWidth,
        _ => boundaryLineThickness,
      },
      priority: category == .spindleArc
          ? ThermionObjectConverter.translucentMeshPriority
          : null,
    );
  }

  /// Resolve a [LineCategory] to a Flutter [Color].
  ///
  /// Infrastructure-only — use [colorOf] in domain/application code where
  /// Flutter types are unavailable.
  Color resolveLineColorFlutter(LineCategory category) {
    return switch (category) {
      .rapidMove => rapidMoveColor,
      .linearMove => linearMoveColor,
      .clockwiseArc => clockwiseArcColor,
      .counterClockwiseArc => counterClockwiseArcColor,
      .xAxis => xAxisColor,
      .yAxis => yAxisColor,
      .zAxis => zAxisColor,
      .workEnvelope => workEnvelopeFillColor,
      .clearanceVolume => clearanceVolumeFillColor,
      .jobEnvelope => jobEnvelopeFillColor,
      .jobEnvelopeActive => jobEnvelopeActiveColor,
      .jobEnvelopeWarning => const Color(0xFF_FF_CC_00),
      .jobEnvelopeViolation => const Color(0xFF_FF_33_33),
      .routePath => const Color(0xFF_00_FF_00),
      .routeSegment => routeLineColor,
      .machinePosition => Colors.red,
      .machinePositionCallout => mPosCalloutColor,
      .destinationCallout => destinationCalloutColor,
      .destinationFavorite => Colors.yellow,
      .destinationStandard => Colors.blue,
      .workOriginActive => const Color(0xFF_00_E6_76),
      .workOriginInactive => const Color(0xFF_60_7D_8B),
      .poiToolChange => poiToolChangeColor,
      .poiPause => poiPauseColor,
      .poiHomeReturn => poiHomeReturnColor,
      .spindleNose => const Color(0xFF_9E_9E_9E),
      .toolHolder => const Color(0xFF_B0_BE_C5),
      .throughCut => VisualizerTheme.throughCutColor,
      .effectiveEnvelope => const Color(0xFF_00_BF_A5),
      .groundMinor ||
      .groundMajor ||
      .groundLabel ||
      .groundFill ||
      .overlay ||
      .overlayLabel ||
      .overlayFill ||
      .lookaheadGlow ||
      .spindleArc => ground.resolve(category)!,
      .dimension => VisualizerTheme.dimensionColor,
      .generic => Colors.white,
    };
  }

  /// Compute a contrasting text [Color] (black or white) for the given
  /// background [LineCategory].
  Color contrastTextColor(LineCategory category) {
    final bg = resolveLineColorFlutter(category);
    return bg.computeLuminance() > 0.4 ? Colors.black : Colors.white;
  }

  /// Resolve a [LabelType] to a [TextStyle].
  TextStyle resolveLabelStyle(LabelType labelType) {
    return switch (labelType) {
      .axisLabel => axisLabelStyle,
      .envelopeLabel => envelopeLabelStyle,
      .modelLabel => modelLabelStyle,
      .calloutLabel => calloutLabelStyle,
      .destinationLabel => destinationLabelStyle,
      .poiLabel => poiLabelStyle,
      .groundLabel => VisualizerTheme.groundLabelStyle.copyWith(
        color: ground.label,
      ),
      .dimensionLabel => VisualizerTheme.dimensionLabelStyle,
      .workpieceAxisLabel => axisLabelStyle.copyWith(
        fontSize: 16,
        fontWeight: .normal,
        color: Colors.white70,
      ),
    };
  }

  /// Create a copy with different values
  VisualizerThemeData copyWith({
    Color? rapidMoveColor,
    Color? linearMoveColor,
    Color? clockwiseArcColor,
    Color? counterClockwiseArcColor,
    Color? xAxisColor,
    Color? yAxisColor,
    Color? zAxisColor,
    Color? workEnvelopeFillColor,
    Color? clearanceVolumeFillColor,
    Color? jobEnvelopeFillColor,
    Color? jobEnvelopeActiveColor,
    Color? poiToolChangeColor,
    Color? poiPauseColor,
    Color? poiHomeReturnColor,
    Color? mPosCalloutColor,
    Color? destinationCalloutColor,
    Color? calloutLabelBackgroundColor,
    Color? destinationLabelBackgroundColor,
    Color? routeLineColor,
    TextStyle? axisLabelStyle,
    TextStyle? envelopeLabelStyle,
    TextStyle? modelLabelStyle,
    TextStyle? calloutLabelStyle,
    TextStyle? destinationLabelStyle,
    TextStyle? poiLabelStyle,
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
    double? calloutLeaderLineWidth,
    double? routeLineWidth,
    GroundPalette? ground,
    VisualizerThemeVariant? variant,
  }) {
    return VisualizerThemeData(
      rapidMoveColor: rapidMoveColor ?? this.rapidMoveColor,
      linearMoveColor: linearMoveColor ?? this.linearMoveColor,
      clockwiseArcColor: clockwiseArcColor ?? this.clockwiseArcColor,
      counterClockwiseArcColor:
          counterClockwiseArcColor ?? this.counterClockwiseArcColor,
      xAxisColor: xAxisColor ?? this.xAxisColor,
      yAxisColor: yAxisColor ?? this.yAxisColor,
      zAxisColor: zAxisColor ?? this.zAxisColor,
      workEnvelopeFillColor:
          workEnvelopeFillColor ?? this.workEnvelopeFillColor,
      clearanceVolumeFillColor:
          clearanceVolumeFillColor ?? this.clearanceVolumeFillColor,
      jobEnvelopeFillColor: jobEnvelopeFillColor ?? this.jobEnvelopeFillColor,
      jobEnvelopeActiveColor:
          jobEnvelopeActiveColor ?? this.jobEnvelopeActiveColor,
      poiToolChangeColor: poiToolChangeColor ?? this.poiToolChangeColor,
      poiPauseColor: poiPauseColor ?? this.poiPauseColor,
      poiHomeReturnColor: poiHomeReturnColor ?? this.poiHomeReturnColor,
      mPosCalloutColor: mPosCalloutColor ?? this.mPosCalloutColor,
      destinationCalloutColor:
          destinationCalloutColor ?? this.destinationCalloutColor,
      calloutLabelBackgroundColor:
          calloutLabelBackgroundColor ?? this.calloutLabelBackgroundColor,
      destinationLabelBackgroundColor:
          destinationLabelBackgroundColor ??
          this.destinationLabelBackgroundColor,
      routeLineColor: routeLineColor ?? this.routeLineColor,
      axisLabelStyle: axisLabelStyle ?? this.axisLabelStyle,
      envelopeLabelStyle: envelopeLabelStyle ?? this.envelopeLabelStyle,
      modelLabelStyle: modelLabelStyle ?? this.modelLabelStyle,
      calloutLabelStyle: calloutLabelStyle ?? this.calloutLabelStyle,
      destinationLabelStyle:
          destinationLabelStyle ?? this.destinationLabelStyle,
      poiLabelStyle: poiLabelStyle ?? this.poiLabelStyle,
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
      calloutLeaderLineWidth:
          calloutLeaderLineWidth ?? this.calloutLeaderLineWidth,
      routeLineWidth: routeLineWidth ?? this.routeLineWidth,
      ground: ground ?? this.ground,
      variant: variant ?? this.variant,
    );
  }
}

/// Colors of the ground grid, its fill, and the navigation cube, taken from
/// the surface the 3D view sits on.
///
/// The renderer clears to transparent, so the workbench's editor background
/// shows behind the scene. Each color here steps from that background
/// toward its foreground, so the ground reads as a faint surface in light
/// and dark themes alike, and the cube reads as part of the same family.
@immutable
class GroundPalette {
  const GroundPalette({
    required this.minor,
    required this.major,
    required this.label,
    required this.fill,
    required this.fillOpacity,
    required this.overlayFill,
    required this.glow,
  });

  /// The palette over [background], stepping toward [foreground], its
  /// labels in [secondaryText].
  ///
  /// The steps mix in sRGB, as the eye reads the result against the
  /// background.
  factory GroundPalette.derive({
    required Color background,
    required Color foreground,
    required Color secondaryText,
  }) {
    final surface = Color.lerp(background, foreground, groundFillOpacity)!;
    return GroundPalette(
      minor: Color.lerp(background, foreground, minorLineMix)!,
      major: Color.lerp(background, foreground, majorLineMix)!,
      label: secondaryText,
      fill: foreground,
      fillOpacity: groundFillOpacity,
      overlayFill: surface.withValues(alpha: overlayFillAlpha),
      glow: foreground,
    );
  }

  /// The palette of the default dark workbench, for a renderer or a test
  /// that has no workbench theme.
  static const fallback = GroundPalette(
    minor: VisualizerTheme.groundMinorColor,
    major: VisualizerTheme.groundMajorColor,
    label: VisualizerTheme.groundLabelColor,
    fill: Color(0xFF_CC_CC_CC),
    fillOpacity: groundFillOpacity,
    overlayFill: Color(0xB3_2A_2E_35),
    glow: Color(0xFF_FF_FF_FF),
  );

  /// How far a minor line steps from the background toward the
  /// foreground: enough to read over the fill, little enough to recede
  /// behind the scene's geometry.
  static const double minorLineMix = 0.15;

  /// How far a major line steps toward the foreground: about twice a
  /// minor line's step, so the major lines carry the grid's rhythm.
  static const double majorLineMix = 0.35;

  /// Opacity of the ground fill, which tints the patch toward the
  /// foreground: a few percent, below [minorLineMix], so the fill reads as
  /// a surface without competing with the lines on it.
  static const double groundFillOpacity = 0.06;

  /// Opacity of the navigation cube's faces, so the scene shows through
  /// and the labels stay legible.
  static const double overlayFillAlpha = 0.7;

  /// Minor ground grid lines.
  final Color minor;

  /// Major ground grid lines, and the navigation cube's edges.
  final Color major;

  /// Ground grid coordinate labels, and the navigation cube's labels.
  final Color label;

  /// Color of the ground fill, drawn at [fillOpacity].
  final Color fill;

  /// Opacity of the ground fill.
  final double fillOpacity;

  /// Fill of the navigation cube's faces: the ground's surface tint, made
  /// opaque enough to carry a label.
  final Color overlayFill;

  /// Glow around the toolpath's lookahead window: the foreground, so it
  /// stands out from the background in a light theme as in a dark one.
  /// The spindle.s rotation streaks draw in it too
  /// (§spec:tool-activity-glyphs).
  final Color glow;

  /// The color of [category], or null for a category this palette does
  /// not set.
  Color? resolve(LineCategory category) => switch (category) {
    .groundMinor => minor,
    .groundMajor || .overlay => major,
    .groundLabel || .overlayLabel => label,
    .groundFill => fill.withValues(alpha: fillOpacity),
    .overlayFill => overlayFill,
    .lookaheadGlow || .spindleArc => glow,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is GroundPalette &&
      other.minor == minor &&
      other.major == major &&
      other.label == label &&
      other.fill == fill &&
      other.fillOpacity == fillOpacity &&
      other.overlayFill == overlayFill &&
      other.glow == glow;

  @override
  int get hashCode =>
      Object.hash(minor, major, label, fill, fillOpacity, overlayFill, glow);
}
