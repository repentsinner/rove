import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rove_ui/src/theming/rove_domain_theme.dart';

void main() {
  group('RoveDomainTheme.toneForRole', () {
    test('dark chrome (surfaceTone < 50) returns higher tones', () {
      expect(RoveDomainTheme.toneForRole(15, ContrastRole.high), equals(80));
      expect(RoveDomainTheme.toneForRole(15, ContrastRole.medium), equals(70));
      expect(RoveDomainTheme.toneForRole(15, ContrastRole.low), equals(60));
    });

    test('light chrome (surfaceTone >= 50) returns lower tones', () {
      expect(RoveDomainTheme.toneForRole(95, ContrastRole.high), equals(20));
      expect(RoveDomainTheme.toneForRole(95, ContrastRole.medium), equals(30));
      expect(RoveDomainTheme.toneForRole(95, ContrastRole.low), equals(40));
    });

    test('boundary at tone 50 selects light branch', () {
      // Spec rule: dark when surfaceTone < 50.
      expect(RoveDomainTheme.toneForRole(50, ContrastRole.high), equals(20));
    });
  });

  group('RoveDomainTheme.resolve', () {
    test('returns a Color from the palette at the role tone', () {
      final palette = TonalPalette.of(25, 84); // Reddish.
      final color = RoveDomainTheme.resolve(
        palette,
        15,
        role: ContrastRole.high,
      );
      // Should match palette.get(80) for dark chrome at high contrast.
      expect(color.toARGB32(), equals(palette.get(80)));
    });
  });

  group('RoveDomainTheme.defaults', () {
    final theme = RoveDomainTheme.defaults();

    test('exposes a non-null tonal palette per semantic role', () {
      expect(theme.alarm, isA<TonalPalette>());
      expect(theme.feedHold, isA<TonalPalette>());
      expect(theme.probe, isA<TonalPalette>());
      expect(theme.jogActive, isA<TonalPalette>());
      expect(theme.machineIdle, isA<TonalPalette>());
      expect(theme.axisX, isA<TonalPalette>());
      expect(theme.axisY, isA<TonalPalette>());
      expect(theme.axisZ, isA<TonalPalette>());
      expect(theme.pathRapid, isA<TonalPalette>());
      expect(theme.envelopeWork, isA<TonalPalette>());
    });

    test('alarm palette stays red-identified across chrome themes', () {
      // Sample tones at the dark and light contrast targets.
      final darkAlarm = theme.alarmColor(15);
      final lightAlarm = theme.alarmColor(95);

      // The two should be visibly different (different tones).
      expect(darkAlarm.toARGB32(), isNot(equals(lightAlarm.toARGB32())));

      // Both should land in the red region of HCT space (hue ~25 ±15).
      final darkHue = Hct.fromInt(darkAlarm.toARGB32()).hue;
      final lightHue = Hct.fromInt(lightAlarm.toARGB32()).hue;
      expect(darkHue, greaterThan(10));
      expect(darkHue, lessThan(50));
      expect(lightHue, greaterThan(10));
      expect(lightHue, lessThan(50));
    });

    test('alarm tone shifts brighter for dark chrome', () {
      // High-contrast dark = tone 80; high-contrast light = tone 20.
      // Tone is luminance-like so dark→bigger, light→smaller.
      final darkTone = Hct.fromInt(theme.alarmColor(15).toARGB32()).tone;
      final lightTone = Hct.fromInt(theme.alarmColor(95).toARGB32()).tone;
      expect(darkTone, greaterThan(lightTone));
      expect(darkTone, closeTo(80, 2));
      expect(lightTone, closeTo(20, 2));
    });

    test('grayscale axis variants are near-neutral', () {
      // TonalPalette with chroma 0 still produces tiny non-zero chroma
      // values (~1.8) due to gamut clamping inside material_color_utilities.
      // The test only needs to catch a regression where the grayscale
      // palettes accidentally pick up chroma from a real hue.
      final color = theme.axisXGrayscale.get(50);
      final hct = Hct.fromInt(color);
      expect(hct.chroma, lessThan(5.0));
    });

    test('line weights and label styles are populated', () {
      expect(theme.rapidMoveThickness, greaterThan(0));
      expect(theme.cuttingMoveThickness, greaterThan(0));
      expect(theme.axisLabelStyle.fontSize, isNotNull);
      expect(theme.envelopeLabelStyle.fontSize, isNotNull);
    });
  });

  group('RoveDomainTheme as ThemeExtension', () {
    testWidgets('reachable via Theme.of(context).extension', (tester) async {
      final domainTheme = RoveDomainTheme.defaults();
      late RoveDomainTheme? resolved;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: <ThemeExtension>[domainTheme]),
          home: Builder(
            builder: (context) {
              resolved = Theme.of(context).extension<RoveDomainTheme>();
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(resolved, isNotNull);
      expect(identical(resolved, domainTheme), isTrue);
    });

    testWidgets('context.roveDomain extension returns the installed theme', (
      tester,
    ) async {
      final domainTheme = RoveDomainTheme.defaults();
      late RoveDomainTheme resolved;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: <ThemeExtension>[domainTheme]),
          home: Builder(
            builder: (context) {
              resolved = context.roveDomain;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(identical(resolved, domainTheme), isTrue);
    });
  });

  group('copyWith / lerp', () {
    test('copyWith preserves unspecified fields', () {
      final original = RoveDomainTheme.defaults();
      final modified = original.copyWith(rapidMoveThickness: 99.9);
      expect(modified.rapidMoveThickness, equals(99.9));
      expect(
        modified.cuttingMoveThickness,
        equals(original.cuttingMoveThickness),
      );
      expect(identical(modified.alarm, original.alarm), isTrue);
    });

    test('lerp returns this when other is null', () {
      final theme = RoveDomainTheme.defaults();
      expect(identical(theme.lerp(null, 0.5), theme), isTrue);
    });

    test('lerp interpolates double fields linearly', () {
      final a = RoveDomainTheme.defaults().copyWith(rapidMoveThickness: 0.0);
      final b = RoveDomainTheme.defaults().copyWith(rapidMoveThickness: 10.0);
      final mid = a.lerp(b, 0.5);
      expect(mid.rapidMoveThickness, closeTo(5.0, 1e-9));
    });
  });
}
