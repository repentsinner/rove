import 'package:cnc_scene_description/cnc_scene_description.dart'
    show LineCategory, ToolpathSegmentKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_rendering/rove_rendering.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart'
    show ThermionObjectConverter;

void main() {
  group('VisualizerTheme destination label support', () {
    test(
      'resolveLabelStyle returns destinationLabelStyle for destinationLabel',
      () {
        final style = VisualizerTheme.resolveLabelStyle(.destinationLabel);

        expect(style, VisualizerTheme.destinationLabelStyle);
        expect(style.fontSize, 14);
        expect(style.fontWeight, FontWeight.w500);
      },
    );

    test(
      'destinationLabelBackgroundColor is semi-transparent neutral grey',
      () {
        const color = VisualizerTheme.destinationLabelBackgroundColor;

        // Semi-transparent
        expect(color.a, lessThan(1.0));
        expect(color.a, greaterThan(0.0));

        // Neutral grey (equal RGB channels)
        expect(color.r, closeTo(color.g, 0.01));
        expect(color.g, closeTo(color.b, 0.01));
      },
    );

    test('callout and destination labels share font size and weight', () {
      final destStyle = VisualizerTheme.resolveLabelStyle(.destinationLabel);
      final calloutStyle = VisualizerTheme.resolveLabelStyle(.calloutLabel);

      expect(destStyle.fontSize, equals(calloutStyle.fontSize));
      expect(destStyle.fontWeight, equals(calloutStyle.fontWeight));
    });
  });

  /// @spec §spec:billboard-labels — mPos and destination callouts have independent chrome colors
  group('VisualizerTheme callout chrome colors', () {
    test('mPosCalloutColor is opaque', () {
      const color = VisualizerTheme.mPosCalloutColor;
      expect(color.a, 1.0, reason: 'mPosCalloutColor should be fully opaque');
    });

    test('destinationCalloutColor is opaque', () {
      const color = VisualizerTheme.destinationCalloutColor;
      expect(
        color.a,
        1.0,
        reason: 'destinationCalloutColor should be fully opaque',
      );
    });

    test('calloutLabelBackgroundColor is semi-transparent', () {
      const bg = VisualizerTheme.calloutLabelBackgroundColor;
      expect(bg.a, lessThan(1.0));
      expect(bg.a, greaterThan(0.0));
    });

    test('calloutLabelStyle uses mPosCalloutColor', () {
      expect(
        VisualizerTheme.calloutLabelStyle.color,
        VisualizerTheme.mPosCalloutColor,
      );
    });

    test('the resolver gives each callout chrome key its chrome color', () {
      final theme = VisualizerTheme.createTheme(.classic);
      SceneColor sceneColorOf(Color c) => SceneColor(c.r, c.g, c.b, c.a);

      expect(
        theme.colorOf(LineCategory.machinePositionCallout),
        sceneColorOf(theme.mPosCalloutColor),
      );
      expect(
        theme.colorOf(LineCategory.destinationCallout),
        sceneColorOf(theme.destinationCalloutColor),
      );
    });

    test('destinationLabelStyle uses destinationCalloutColor', () {
      expect(
        VisualizerTheme.destinationLabelStyle.color,
        VisualizerTheme.destinationCalloutColor,
      );
    });
  });

  /// @spec §spec:theming — VisualizerThemeData instance-based resolvers
  group('VisualizerThemeData instance resolvers', () {
    late VisualizerThemeData theme;

    setUp(() {
      theme = VisualizerTheme.createTheme(.classic);
    });

    test('colorOf returns SceneColor for each category key', () {
      SceneColor sc(Color c) => SceneColor(c.r, c.g, c.b, c.a);
      expect(theme.colorOf(LineCategory.rapidMove), sc(theme.rapidMoveColor));
      expect(theme.colorOf(LineCategory.linearMove), sc(theme.linearMoveColor));
      expect(
        theme.colorOf(LineCategory.clockwiseArc),
        sc(theme.clockwiseArcColor),
      );
      expect(theme.colorOf(LineCategory.xAxis), sc(theme.xAxisColor));
      expect(
        theme.colorOf(LineCategory.workEnvelope),
        sc(theme.workEnvelopeFillColor),
      );
      expect(
        theme.colorOf(LineCategory.poiToolChange),
        sc(theme.poiToolChangeColor),
      );
      expect(
        theme.colorOf(LineCategory.routeSegment),
        sc(theme.routeLineColor),
      );
    });

    test("colorOf resolves a toolpath key to its move category's color, "
        'and any other key to the generic color', () {
      expect(
        theme.colorOf(
          const ToolpathSegmentKey(category: .rapidMove, progressEnd: 0),
        ),
        theme.colorOf(LineCategory.rapidMove),
      );
      expect(theme.colorOf(null), theme.colorOf(LineCategory.generic));
      expect(theme.colorOf('other'), theme.colorOf(LineCategory.generic));
    });

    test("lineStyleOf gives each move, axis and route its theme's "
        'width', () {
      final wide = theme.copyWith(
        rapidMoveThickness: 2,
        cuttingMoveThickness: 3,
        arcMoveThickness: 4,
        axisLineThickness: 5,
        routeLineWidth: 6,
        boundaryLineThickness: 7,
      );
      double widthOf(Object? key) => wide.lineStyleOf(key).widthPixels;

      expect(widthOf(LineCategory.rapidMove), 2);
      expect(widthOf(LineCategory.linearMove), 3);
      expect(widthOf(LineCategory.clockwiseArc), 4);
      expect(widthOf(LineCategory.counterClockwiseArc), 4);
      expect(
        widthOf(
          const ToolpathSegmentKey(category: .linearMove, progressEnd: 0),
        ),
        3,
      );
      expect(widthOf(LineCategory.yAxis), 5);
      expect(widthOf(LineCategory.routeSegment), 6);
      expect(widthOf(LineCategory.workEnvelope), 7);
    });

    test('lineStyleOf draws the spindle arcs with the translucent tool '
        'assembly, and every other line at the default priority', () {
      // At one priority, Filament sorts an arc against the holder by
      // distance, so the near half of the orbit draws over the holder and
      // the far half behind it (§spec:tool-activity-glyphs).
      expect(
        theme.lineStyleOf(LineCategory.spindleArc).priority,
        ThermionObjectConverter.translucentMeshPriority,
      );
      expect(theme.lineStyleOf(LineCategory.linearMove).priority, isNull);
      expect(theme.lineStyleOf(LineCategory.workEnvelope).priority, isNull);
    });

    test('resolveLineColorFlutter returns Flutter Color', () {
      expect(theme.resolveLineColorFlutter(.rapidMove), theme.rapidMoveColor);
      expect(theme.resolveLineColorFlutter(.linearMove), theme.linearMoveColor);
    });

    test('resolveLabelStyle returns correct styles for each label type', () {
      expect(
        theme.resolveLabelStyle(.axisLabel).fontSize,
        theme.axisLabelStyle.fontSize,
      );
      expect(
        theme.resolveLabelStyle(.envelopeLabel).fontSize,
        theme.envelopeLabelStyle.fontSize,
      );
      expect(
        theme.resolveLabelStyle(.calloutLabel).fontSize,
        theme.calloutLabelStyle.fontSize,
      );
      expect(
        theme.resolveLabelStyle(.destinationLabel).fontSize,
        theme.destinationLabelStyle.fontSize,
      );
      expect(
        theme.resolveLabelStyle(.poiLabel).fontSize,
        theme.poiLabelStyle.fontSize,
      );
    });

    test('contrastTextColor returns white for dark backgrounds', () {
      // workEnvelope is red — dark → white text
      final textColor = theme.contrastTextColor(.workEnvelope);
      expect(textColor, Colors.white);
    });

    test('contrastTextColor returns black for bright backgrounds', () {
      // poiPause is amber — bright → black text
      final textColor = theme.contrastTextColor(.poiPause);
      expect(textColor, Colors.black);
    });

    test('createTheme populates all new fields', () {
      expect(theme.mPosCalloutColor, VisualizerTheme.mPosCalloutColor);
      expect(
        theme.destinationCalloutColor,
        VisualizerTheme.destinationCalloutColor,
      );
      expect(
        theme.calloutLabelBackgroundColor,
        VisualizerTheme.calloutLabelBackgroundColor,
      );
      expect(theme.routeLineColor, VisualizerTheme.routeLineColor);
      expect(theme.poiToolChangeColor, VisualizerTheme.poiToolChangeColor);
      expect(
        theme.calloutLeaderLineWidth,
        VisualizerTheme.calloutLeaderLineWidth,
      );
      expect(theme.routeLineWidth, VisualizerTheme.routeLineWidth);
    });

    test('poiToolChangeColor is purple to match FAB and status bar', () {
      expect(VisualizerTheme.poiToolChangeColor, Colors.purple);
      expect(theme.poiToolChangeColor, Colors.purple);
    });

    test('copyWith preserves new fields when not overridden', () {
      final copy = theme.copyWith(rapidMoveColor: Colors.purple);
      expect(copy.rapidMoveColor, Colors.purple);
      expect(copy.mPosCalloutColor, theme.mPosCalloutColor);
      expect(copy.calloutLabelStyle, theme.calloutLabelStyle);
      expect(copy.routeLineWidth, theme.routeLineWidth);
    });
  });

  /// @spec §spec:model-measurements — the ground grid recedes, dimensions read
  group('VisualizerTheme measurement colors', () {
    final theme = VisualizerTheme.createTheme(.classic);
    double luminance(LineCategory c) =>
        theme.resolveLineColorFlutter(c).computeLuminance();

    test('ground lines are dimmer than dimensions, minor dimmest', () {
      expect(luminance(.groundMinor), lessThan(luminance(.groundMajor)));
      expect(luminance(.groundMajor), lessThan(luminance(.dimension)));
    });

    test('ground and dimension labels take their keys\' colors', () {
      expect(
        theme.resolveLabelStyle(.groundLabel).color,
        theme.resolveLineColorFlutter(.groundLabel),
      );
      expect(
        theme.resolveLabelStyle(.dimensionLabel).color,
        theme.resolveLineColorFlutter(.dimension),
      );
    });

    test('the static resolvers agree with the theme instance', () {
      for (final c in [
        LineCategory.groundMinor,
        LineCategory.groundMajor,
        LineCategory.groundLabel,
        LineCategory.dimension,
      ]) {
        expect(
          VisualizerTheme.resolveLineColorFlutter(c),
          theme.resolveLineColorFlutter(c),
        );
      }
    });
  });

  /// @spec §spec:model-measurements — the ground and cube follow the workbench theme
  group('GroundPalette', () {
    const darkBackground = Color(0xFF_1F_1F_1F);
    const darkForeground = Color(0xFF_CC_CC_CC);
    const darkSecondary = Color(0xFF_9D_9D_9D);
    const lightBackground = Color(0xFF_FF_FF_FF);
    const lightForeground = Color(0xFF_3B_3B_3B);
    const lightSecondary = Color(0xFF_71_71_71);

    final dark = GroundPalette.derive(
      background: darkBackground,
      foreground: darkForeground,
      secondaryText: darkSecondary,
    );
    final light = GroundPalette.derive(
      background: lightBackground,
      foreground: lightForeground,
      secondaryText: lightSecondary,
    );

    test('lines step from the background toward the foreground, the major '
        'line further', () {
      expect(
        dark.minor,
        Color.lerp(darkBackground, darkForeground, GroundPalette.minorLineMix),
      );
      expect(
        dark.major,
        Color.lerp(darkBackground, darkForeground, GroundPalette.majorLineMix),
      );
      expect(
        GroundPalette.majorLineMix,
        greaterThan(GroundPalette.minorLineMix),
      );
    });

    test('a dark theme brightens the lines, a light theme darkens them', () {
      double lum(Color c) => c.computeLuminance();
      expect(lum(dark.minor), greaterThan(lum(darkBackground)));
      expect(lum(dark.major), greaterThan(lum(dark.minor)));
      expect(lum(light.minor), lessThan(lum(lightBackground)));
      expect(lum(light.major), lessThan(lum(light.minor)));
    });

    test('the lookahead glow takes the foreground, contrasting with the '
        'background', () {
      expect(dark.glow, darkForeground);
      expect(light.glow, lightForeground);
      final theme = VisualizerTheme.createTheme(.classic, ground: light);

      expect(theme.resolveLineColorFlutter(.lookaheadGlow), lightForeground);
    });

    test('the spindle streaks take the foreground: light on dark, dark on '
        'light (§spec:tool-activity-glyphs)', () {
      for (final (ground, foreground) in [
        (dark, darkForeground),
        (light, lightForeground),
      ]) {
        final theme = VisualizerTheme.createTheme(.classic, ground: ground);
        expect(theme.resolveLineColorFlutter(.spindleArc), foreground);
      }
    });

    test('labels take the secondary text color', () {
      expect(dark.label, darkSecondary);
      expect(light.label, lightSecondary);
    });

    test('the fill tints toward the foreground, fainter than a minor '
        'line', () {
      expect(dark.fill, darkForeground);
      expect(dark.fillOpacity, GroundPalette.groundFillOpacity);
      expect(
        GroundPalette.groundFillOpacity,
        lessThan(GroundPalette.minorLineMix),
      );
      expect(GroundPalette.groundFillOpacity, greaterThan(0));
    });

    test('the ground fill key resolves to the fill at its opacity', () {
      final theme = VisualizerTheme.createTheme(.classic, ground: light);

      expect(
        theme.resolveLineColorFlutter(.groundFill),
        light.fill.withValues(alpha: light.fillOpacity),
      );
      expect(
        VisualizerTheme.resolveLineColorFlutter(.groundFill),
        GroundPalette.fallback.fill.withValues(
          alpha: GroundPalette.fallback.fillOpacity,
        ),
      );
    });

    test('the cube draws in the grid\'s family', () {
      final theme = VisualizerTheme.createTheme(.classic, ground: light);

      expect(theme.resolveLineColorFlutter(.overlay), light.major);
      expect(theme.resolveLineColorFlutter(.overlayLabel), light.label);
      final fill = theme.resolveLineColorFlutter(.overlayFill);
      expect(fill.a, closeTo(GroundPalette.overlayFillAlpha, 1e-3));
      expect(
        fill.withValues(alpha: 1),
        Color.lerp(
          lightBackground,
          lightForeground,
          GroundPalette.groundFillOpacity,
        ),
      );
    });

    test('every variant keeps the palette it is given', () {
      for (final variant in VisualizerThemeVariant.values) {
        final theme = VisualizerTheme.createTheme(variant, ground: light);

        expect(theme.ground, light);
        expect(theme.resolveLineColorFlutter(.groundMinor), light.minor);
        expect(theme.resolveLineColorFlutter(.groundMajor), light.major);
        expect(theme.resolveLineColorFlutter(.groundLabel), light.label);
        expect(theme.resolveLabelStyle(.groundLabel).color, light.label);
      }
    });

    test('a theme without a palette takes the fallback', () {
      expect(
        VisualizerTheme.createTheme(.classic).ground,
        GroundPalette.fallback,
      );
    });
  });
}
