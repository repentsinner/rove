import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Represents metadata for a grblHAL setting from $ES command
/// Contains display information but not the actual setting value
@immutable
class SettingMetadata extends Equatable {
  final int settingId;
  final int? groupId;
  final String? name;
  final String? unit;
  final SettingDataType dataType;
  final String? format;
  final double? minValue;
  final double? maxValue;
  final bool allowsNegative;

  const SettingMetadata({
    required this.settingId,
    this.groupId,
    this.name,
    this.unit,
    this.dataType = .unknown,
    this.format,
    this.minValue,
    this.maxValue,
    this.allowsNegative = true,
  });

  @override
  List<Object?> get props => [
    settingId,
    groupId,
    name,
    unit,
    dataType,
    format,
    minValue,
    maxValue,
    allowsNegative,
  ];

  SettingMetadata copyWith({
    int? settingId,
    int? groupId,
    String? name,
    String? unit,
    SettingDataType? dataType,
    String? format,
    double? minValue,
    double? maxValue,
    bool? allowsNegative,
  }) {
    return SettingMetadata(
      settingId: settingId ?? this.settingId,
      groupId: groupId ?? this.groupId,
      name: name ?? this.name,
      unit: unit ?? this.unit,
      dataType: dataType ?? this.dataType,
      format: format ?? this.format,
      minValue: minValue ?? this.minValue,
      maxValue: maxValue ?? this.maxValue,
      allowsNegative: allowsNegative ?? this.allowsNegative,
    );
  }

  /// Parse metadata from grblHAL $ES command format
  /// Format: `[SETTING:<id>|<group_id>|<name>|<unit>|<datatype>|<format>|<min>|<max>|<allow_negative>]`
  static SettingMetadata? parseFromExtendedLine(String line) {
    // Pattern: [SETTING:<id>|<group_id>|<name>|<unit>|<datatype>|<format>|<min>|<max>|<allow_negative>]
    final settingPattern = RegExp(r'^\[SETTING:(\d+)\|(.+)\]$');
    final match = settingPattern.firstMatch(line);

    if (match == null) return null;

    final idStr = match.group(1);
    if (idStr == null) return null;
    final settingId = int.tryParse(idStr);
    if (settingId == null) return null;

    final extendedInfo = match.group(2);
    if (extendedInfo == null) return null;

    // Parse pipe-separated extended information
    final parts = extendedInfo.split('|');

    int? groupId;
    String? name;
    String? unit;
    SettingDataType dataType = .unknown;
    String? format;
    double? minValue;
    double? maxValue;
    bool allowsNegative = true;

    // Parse each component (be flexible about missing fields)
    if (parts.isNotEmpty && parts[0].isNotEmpty) {
      groupId = int.tryParse(parts[0]);
    }
    if (parts.length > 1 && parts[1].isNotEmpty) {
      name = parts[1];
    }
    if (parts.length > 2 && parts[2].isNotEmpty) {
      unit = parts[2];
    }
    if (parts.length > 3 && parts[3].isNotEmpty) {
      dataType = _parseDataType(parts[3]);
    }
    if (parts.length > 4 && parts[4].isNotEmpty) {
      format = parts[4];
    }
    if (parts.length > 5 && parts[5].isNotEmpty) {
      minValue = double.tryParse(parts[5]);
    }
    if (parts.length > 6 && parts[6].isNotEmpty) {
      maxValue = double.tryParse(parts[6]);
    }
    if (parts.length > 7 && parts[7].isNotEmpty) {
      allowsNegative = parts[7] == '1' || parts[7].toLowerCase() == 'true';
    }

    return SettingMetadata(
      settingId: settingId,
      groupId: groupId,
      name: name,
      unit: unit,
      dataType: dataType,
      format: format,
      minValue: minValue,
      maxValue: maxValue,
      allowsNegative: allowsNegative,
    );
  }

  /// Parse data type from grblHAL extended format
  static SettingDataType _parseDataType(String typeStr) {
    // grblHAL sends numeric data type values, not strings
    final typeValue = int.tryParse(typeStr);
    if (typeValue == null) {
      return .unknown;
    }

    return .fromValue(typeValue);
  }
}

/// Data types for grblHAL settings metadata (based on official grblHAL specification)
/// Reference: https://github.com/grblHAL/core/wiki/Report-extensions#realtime-report
enum SettingDataType {
  boolean(0, 'Boolean'),
  bitfield(1, 'Bitfield'),
  exclusiveBitfield(2, 'Exclusive Bitfield'),
  radioButtons(3, 'Radio Buttons'),
  axisMask(4, 'Axis Mask'),
  integer(5, 'Integer'),
  decimal(6, 'Decimal'),
  string(7, 'String'),
  password(8, 'Password'),
  ipv4(9, 'IPv4 Address'),
  unknown(-1, 'Unknown');

  const SettingDataType(this.value, this.displayName);

  final int value;
  final String displayName;

  /// Create SettingDataType from grblHAL numeric value
  static SettingDataType fromValue(int value) {
    return values.firstWhere(
      (type) => type.value == value,
      orElse: () => .unknown,
    );
  }
}

/// Represents a grblHAL setting group for hierarchical organization from $EG command
@immutable
class SettingGroup extends Equatable {
  final int id;
  final int parentId;
  final String name;

  const SettingGroup({
    required this.id,
    required this.parentId,
    required this.name,
  });

  @override
  List<Object?> get props => [id, parentId, name];

  SettingGroup copyWith({int? id, int? parentId, String? name}) {
    return SettingGroup(
      id: id ?? this.id,
      parentId: parentId ?? this.parentId,
      name: name ?? this.name,
    );
  }

  /// Parse setting group from grblHAL $EG command format
  /// Format: `[SETTINGGROUP:<id>|<parent id>|<name>]`
  static SettingGroup? parseFromGroupLine(String line) {
    // Pattern: [SETTINGGROUP:<id>|<parent_id>|<name>]
    final groupPattern = RegExp(r'^\[SETTINGGROUP:(\d+)\|(\d+)\|(.+)\]$');
    final match = groupPattern.firstMatch(line);

    if (match == null) return null;

    final idStr = match.group(1);
    if (idStr == null) return null;
    final id = int.tryParse(idStr);
    if (id == null) return null;

    final parentIdStr = match.group(2);
    if (parentIdStr == null) return null;
    final parentId = int.tryParse(parentIdStr);
    if (parentId == null) return null;

    final name = match.group(3);
    if (name == null) return null;

    return SettingGroup(id: id, parentId: parentId, name: name);
  }
}

/// Enriched setting that combines current value with metadata for UI display
@immutable
class EnrichedSetting extends Equatable {
  final int settingId;
  final String currentValue;
  final SettingMetadata? metadata;

  const EnrichedSetting({
    required this.settingId,
    required this.currentValue,
    this.metadata,
  });

  @override
  List<Object?> get props => [settingId, currentValue, metadata];

  /// Get display-friendly setting name
  String get displayName {
    final name = metadata?.name;
    if (name != null && name.isNotEmpty) {
      return name;
    }

    return 'Setting $settingId';
  }

  /// Get formatted value with units and type information
  String get formattedValue {
    final parts = <String>[currentValue];

    // Add data type indicator for non-unknown types
    if (metadata?.dataType != null && metadata!.dataType != .unknown) {
      parts.add(_formatDataType(metadata!.dataType));
    }

    // Add unit if available
    if (metadata?.unit != null && metadata!.unit!.isNotEmpty) {
      parts.add(metadata!.unit!);
    }

    // Add range information if available
    if (metadata?.minValue != null || metadata?.maxValue != null) {
      final rangeStr = _formatRange(metadata!.minValue, metadata!.maxValue);
      if (rangeStr.isNotEmpty) {
        parts.add('range: $rangeStr');
      }
    }

    // Join parts appropriately
    if (parts.length == 1) {
      return parts[0];
    } else {
      final value = parts[0];
      final info = parts.skip(1).join(', ');

      return '$value ($info)';
    }
  }

  /// Format data type for display
  String _formatDataType(SettingDataType dataType) {
    switch (dataType) {
      case .boolean:
        return 'bool';
      case .bitfield:
        return 'bitfield';
      case .exclusiveBitfield:
        return 'exclusive bitfield';
      case .radioButtons:
        return 'radio';
      case .axisMask:
        return 'axis mask';
      case .integer:
        return 'int';
      case .decimal:
        return 'decimal';
      case .string:
        return 'string';
      case .password:
        return 'password';
      case .ipv4:
        return 'IPv4';
      case .unknown:
        return '';
    }
  }

  /// Format min/max range for display
  String _formatRange(double? minValue, double? maxValue) {
    if (minValue != null && maxValue != null) {
      return '${minValue.toStringAsFixed(minValue == minValue.toInt() ? 0 : 1)}-${maxValue.toStringAsFixed(maxValue == maxValue.toInt() ? 0 : 1)}';
    } else if (minValue != null) {
      return '≥${minValue.toStringAsFixed(minValue == minValue.toInt() ? 0 : 1)}';
    } else if (maxValue != null) {
      return '≤${maxValue.toStringAsFixed(maxValue == maxValue.toInt() ? 0 : 1)}';
    }

    return '';
  }
}
