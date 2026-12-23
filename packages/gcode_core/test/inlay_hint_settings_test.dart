import 'package:gcode_core/gcode_core.dart';
import 'package:test/test.dart';

void main() {
  group('InlayHintSettings', () {
    test('defaults are pseudocode + all', () {
      const settings = InlayHintSettings();
      expect(settings.annotationStyle, AnnotationStyle.pseudocode);
      expect(settings.visibilityThreshold, VisibilityThreshold.all);
    });

    test('defaults constant matches constructor', () {
      expect(InlayHintSettings.defaults, const InlayHintSettings());
    });

    test('copyWith creates modified copy', () {
      const settings = InlayHintSettings();
      final modified = settings.copyWith(
        annotationStyle: AnnotationStyle.naturalLanguage,
      );
      expect(modified.annotationStyle, AnnotationStyle.naturalLanguage);
      expect(modified.visibilityThreshold, VisibilityThreshold.all);
    });

    test('value equality', () {
      const a = InlayHintSettings();
      const b = InlayHintSettings();
      expect(a, equals(b));

      final c = a.copyWith(visibilityThreshold: VisibilityThreshold.rareOnly);
      expect(a, isNot(equals(c)));
    });

    test('createFormatter returns pseudocode formatter', () {
      const settings = InlayHintSettings();
      expect(settings.createFormatter(), isA<PseudocodeAnnotationFormatter>());
    });

    test('createFormatter returns natural language formatter', () {
      const settings = InlayHintSettings(
        annotationStyle: AnnotationStyle.naturalLanguage,
      );
      expect(
        settings.createFormatter(),
        isA<NaturalLanguageAnnotationFormatter>(),
      );
    });
  });

  group('shouldAnnotate', () {
    test('threshold=all annotates all executable types', () {
      const settings = InlayHintSettings();
      expect(settings.shouldAnnotate(GCodeCommandType.rapid), isTrue);
      expect(settings.shouldAnnotate(GCodeCommandType.linear), isTrue);
      expect(settings.shouldAnnotate(GCodeCommandType.arcClockwise), isTrue);
      expect(
        settings.shouldAnnotate(GCodeCommandType.absoluteDistance),
        isTrue,
      );
      expect(settings.shouldAnnotate(GCodeCommandType.planeXY), isTrue);
      expect(settings.shouldAnnotate(GCodeCommandType.homeReturn), isTrue);
    });

    test('threshold=moderate+ skips common', () {
      const settings = InlayHintSettings(
        visibilityThreshold: VisibilityThreshold.moderateAndAbove,
      );
      expect(settings.shouldAnnotate(GCodeCommandType.rapid), isFalse);
      expect(settings.shouldAnnotate(GCodeCommandType.linear), isFalse);
      expect(settings.shouldAnnotate(GCodeCommandType.mCode), isFalse);
      // Moderate
      expect(settings.shouldAnnotate(GCodeCommandType.arcClockwise), isTrue);
      expect(
        settings.shouldAnnotate(GCodeCommandType.absoluteDistance),
        isTrue,
      );
      // Rare
      expect(settings.shouldAnnotate(GCodeCommandType.planeXY), isTrue);
      expect(settings.shouldAnnotate(GCodeCommandType.homeReturn), isTrue);
    });

    test('threshold=rareOnly skips common and moderate', () {
      const settings = InlayHintSettings(
        visibilityThreshold: VisibilityThreshold.rareOnly,
      );
      expect(settings.shouldAnnotate(GCodeCommandType.rapid), isFalse);
      expect(settings.shouldAnnotate(GCodeCommandType.arcClockwise), isFalse);
      expect(
        settings.shouldAnnotate(GCodeCommandType.absoluteDistance),
        isFalse,
      );
      // Rare
      expect(settings.shouldAnnotate(GCodeCommandType.planeXY), isTrue);
      expect(settings.shouldAnnotate(GCodeCommandType.homeReturn), isTrue);
    });

    test('threshold=off annotates nothing', () {
      const settings = InlayHintSettings(
        visibilityThreshold: VisibilityThreshold.off,
      );
      for (final type in GCodeCommandType.values) {
        expect(settings.shouldAnnotate(type), isFalse);
      }
    });

    test('comment and empty are never annotated', () {
      const settings = InlayHintSettings();
      expect(settings.shouldAnnotate(GCodeCommandType.comment), isFalse);
      expect(settings.shouldAnnotate(GCodeCommandType.empty), isFalse);
    });
  });

  group('AnnotationStyle', () {
    test('display names', () {
      expect(AnnotationStyle.pseudocode.displayName, 'Pseudocode');
      expect(AnnotationStyle.naturalLanguage.displayName, 'Natural Language');
    });
  });

  group('VisibilityThreshold', () {
    test('display names', () {
      expect(VisibilityThreshold.all.displayName, 'All');
      expect(VisibilityThreshold.moderateAndAbove.displayName, 'Moderate+');
      expect(VisibilityThreshold.rareOnly.displayName, 'Rare Only');
      expect(VisibilityThreshold.off.displayName, 'Off');
    });

    test('minimumTier values', () {
      expect(VisibilityThreshold.all.minimumTier, FamiliarityTier.common);
      expect(
        VisibilityThreshold.moderateAndAbove.minimumTier,
        FamiliarityTier.moderate,
      );
      expect(VisibilityThreshold.rareOnly.minimumTier, FamiliarityTier.rare);
      expect(VisibilityThreshold.off.minimumTier, isNull);
    });
  });
}
