import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Represents a single grblHAL configuration setting (machine state only)
/// Contains only the setting value and basic identification - no UI metadata
@immutable
class ConfigurationSetting extends Equatable {
  final int index;
  final String rawValue;
  final String? description;

  const ConfigurationSetting({
    required this.index,
    required this.rawValue,
    this.description,
  });

  /// Create ConfigurationSetting with validation
  factory ConfigurationSetting.create({
    required int index,
    required String rawValue,
    String? description,
  }) {
    // Validate setting index is positive (grblHAL supports $0, $1, etc.)
    if (index < 0) {
      throw ArgumentError('Setting index must be positive');
    }

    return ConfigurationSetting(
      index: index,
      rawValue: rawValue,
      description: description,
    );
  }

  /// Parse numeric value if possible
  double? get numericValue {
    try {
      return double.parse(rawValue);
    } on FormatException {
      return null;
    }
  }

  /// Parse boolean value (0/1 or true/false)
  bool? get booleanValue {
    final lower = rawValue.toLowerCase().trim();
    if (lower == '1' || lower == 'true') return true;
    if (lower == '0' || lower == 'false') return false;

    return null;
  }

  /// Get string value (trimmed)
  String get stringValue => rawValue.trim();

  /// Check if this is a critical setting for machine operation
  bool get isCritical {
    // Steps per unit settings (100-105)
    if (index >= 100 && index <= 105) return true;
    // Max rate settings (110-115)
    if (index >= 110 && index <= 115) return true;
    // Acceleration settings (120-125)
    if (index >= 120 && index <= 125) return true;
    // Max travel settings (130-135)
    if (index >= 130 && index <= 135) return true;

    return false;
  }

  /// Get the axis this setting applies to (if any)
  String? get axis {
    // Only axis-specific settings (100-135) have axis mapping
    if (index < 100 || index > 135) {
      return null;
    }

    final lastDigit = index % 10;
    switch (lastDigit) {
      case 0:
        return 'X';
      case 1:
        return 'Y';
      case 2:
        return 'Z';
      case 3:
        return 'A';
      case 4:
        return 'B';
      case 5:
        return 'C';
      default:
        return null;
    }
  }

  /// Get the category this setting belongs to
  SettingCategory get category {
    if (index >= 100 && index <= 105) return .steps;
    if (index >= 110 && index <= 115) return .maxRate;
    if (index >= 120 && index <= 125) return .acceleration;
    if (index >= 130 && index <= 135) return .maxTravel;

    return .general;
  }

  @override
  List<Object?> get props => [index, rawValue, description];

  ConfigurationSetting copyWith({
    int? number,
    String? rawValue,
    String? description,
  }) {
    return ConfigurationSetting.create(
      index: number ?? index,
      rawValue: rawValue ?? this.rawValue,
      description: description ?? this.description,
    );
  }

  @override
  String toString() {
    final desc = description != null ? ' ($description)' : '';

    return '\$$index=$rawValue$desc';
  }
}

/// Setting categories for organization
enum SettingCategory {
  steps,
  maxRate,
  acceleration,
  maxTravel,
  general;

  /// Display name for UI
  String get displayName {
    switch (this) {
      case .steps:
        return 'Steps per Unit';
      case .maxRate:
        return 'Maximum Rate';
      case .acceleration:
        return 'Acceleration';
      case .maxTravel:
        return 'Maximum Travel';
      case .general:
        return 'General';
    }
  }
}
