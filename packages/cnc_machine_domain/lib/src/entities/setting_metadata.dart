import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

import 'machine_update.dart';

/// Metadata for a machine setting (display name, type, range).
///
/// Does not carry the current value — that lives in the configuration.
/// Parsed from controller extension commands (e.g. grblHAL `$ES`).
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

  /// The controller's own name for the setting, as its operator knows it
  /// (grblHAL `$110`). Supplied by the backend; null when the backend has
  /// no such name.
  final String? token;

  /// Whether writing the setting is safe only while the machine is idle.
  /// Supplied by the backend, which knows which of its settings affect
  /// motion or safety.
  final bool requiresIdle;

  const SettingMetadata({
    required this.settingId,
    this.groupId,
    this.name,
    this.unit,
    this.dataType = SettingDataType.unknown,
    this.format,
    this.minValue,
    this.maxValue,
    this.allowsNegative = true,
    this.token,
    this.requiresIdle = false,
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
    token,
    requiresIdle,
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
    String? token,
    bool? requiresIdle,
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
      token: token ?? this.token,
      requiresIdle: requiresIdle ?? this.requiresIdle,
    );
  }
}

/// Data types for machine settings.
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

  /// Create from numeric value.
  static SettingDataType fromValue(int value) {
    return values.firstWhere(
      (type) => type.value == value,
      orElse: () => SettingDataType.unknown,
    );
  }
}

/// Hierarchical grouping of machine settings.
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
}

/// Wrapper carrying a [SettingMetadata] with the raw message it was
/// parsed from. Used in message distribution streams.
@immutable
class SettingMetadataUpdate extends Equatable implements MachineUpdate {
  final String rawMessage;
  final SettingMetadata settingMetadata;

  const SettingMetadataUpdate({
    required this.rawMessage,
    required this.settingMetadata,
  });

  @override
  List<Object?> get props => [rawMessage, settingMetadata];
}

/// Wrapper carrying a [SettingGroup] with the raw message it was
/// parsed from. Used in message distribution streams.
@immutable
class SettingGroupUpdate extends Equatable implements MachineUpdate {
  final String rawMessage;
  final SettingGroup settingGroup;

  const SettingGroupUpdate({
    required this.rawMessage,
    required this.settingGroup,
  });

  @override
  List<Object?> get props => [rawMessage, settingGroup];
}
