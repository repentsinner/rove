import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'gcode_command.dart';
import 'inlay_hint_formatter.dart';

/// Annotation style for inlay hints.
enum AnnotationStyle {
  /// Compact functional notation: `linear(X=10, Y=20) [F=1200]`
  pseudocode,

  /// Full English descriptions: `linear feed to X=10 Y=20 at F=1200`
  naturalLanguage;

  /// Display name for settings UI.
  String get displayName => switch (this) {
    pseudocode => 'Pseudocode',
    naturalLanguage => 'Natural Language',
  };
}

/// Visibility threshold for inlay hint annotations.
///
/// Controls which commands receive annotations based on familiarity tier.
enum VisibilityThreshold {
  /// Annotate all executable commands.
  all,

  /// Annotate moderate and rare commands only.
  moderateAndAbove,

  /// Annotate rare commands only.
  rareOnly,

  /// No annotations.
  off;

  /// Display name for settings UI.
  String get displayName => switch (this) {
    all => 'All',
    moderateAndAbove => 'Moderate+',
    rareOnly => 'Rare Only',
    off => 'Off',
  };

  /// The minimum familiarity tier that receives annotations,
  /// or null for "off."
  FamiliarityTier? get minimumTier => switch (this) {
    all => FamiliarityTier.common,
    moderateAndAbove => FamiliarityTier.moderate,
    rareOnly => FamiliarityTier.rare,
    off => null,
  };
}

/// Immutable inlay hint preference settings.
@immutable
class InlayHintSettings extends Equatable {
  final AnnotationStyle annotationStyle;
  final VisibilityThreshold visibilityThreshold;

  const InlayHintSettings({
    this.annotationStyle = AnnotationStyle.pseudocode,
    this.visibilityThreshold = VisibilityThreshold.all,
  });

  /// Default settings — novice-friendly: pseudocode, all annotations.
  static const defaults = InlayHintSettings();

  InlayHintSettings copyWith({
    AnnotationStyle? annotationStyle,
    VisibilityThreshold? visibilityThreshold,
  }) {
    return InlayHintSettings(
      annotationStyle: annotationStyle ?? this.annotationStyle,
      visibilityThreshold: visibilityThreshold ?? this.visibilityThreshold,
    );
  }

  /// Create the formatter matching the current annotation style.
  InlayHintFormatter createFormatter() => switch (annotationStyle) {
    AnnotationStyle.pseudocode => const PseudocodeAnnotationFormatter(),
    AnnotationStyle.naturalLanguage =>
      const NaturalLanguageAnnotationFormatter(),
  };

  /// Whether a command type should be annotated at the current threshold.
  bool shouldAnnotate(GCodeCommandType commandType) {
    final tier = commandType.familiarityTier;
    if (tier == null) return false; // comments, empty lines

    final minTier = visibilityThreshold.minimumTier;
    if (minTier == null) return false; // "off"

    return tier.meetsThreshold(minTier);
  }

  @override
  List<Object?> get props => [annotationStyle, visibilityThreshold];
}
