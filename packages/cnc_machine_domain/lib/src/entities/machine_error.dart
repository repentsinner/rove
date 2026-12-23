import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Machine error entity representing error conditions
@immutable
class MachineError extends Equatable {
  final int code;
  final String? name;
  final String? description;
  final int? groupId;
  final DateTime detectedAt;
  final bool isResolved;
  final DateTime? resolvedAt;

  const MachineError({
    required this.code,
    this.name,
    this.description,
    this.groupId,
    required this.detectedAt,
    this.isResolved = false,
    this.resolvedAt,
  });

  /// Create MachineError with validation
  factory MachineError.create({
    required int code,
    String? name,
    String? description,
    int? groupId,
    required DateTime detectedAt,
    bool isResolved = false,
    DateTime? resolvedAt,
  }) {
    // Validate error code is non-negative
    if (code < 0) {
      throw ArgumentError('Error code must be non-negative');
    }

    // Validate resolved time is after detected time
    if (resolvedAt != null && resolvedAt.isBefore(detectedAt)) {
      throw ArgumentError('Resolved time must be after detected time');
    }

    // Validate resolved errors have resolved time
    if (isResolved && resolvedAt == null) {
      throw ArgumentError('Resolved errors must have a resolved time');
    }

    return MachineError(
      code: code,
      name: name,
      description: description,
      groupId: groupId,
      detectedAt: detectedAt,
      isResolved: isResolved,
      resolvedAt: resolvedAt,
    );
  }

  @override
  List<Object?> get props => [
    code,
    name,
    description,
    groupId,
    detectedAt,
    isResolved,
    resolvedAt,
  ];

  MachineError copyWith({
    int? code,
    String? name,
    String? description,
    int? groupId,
    DateTime? detectedAt,
    bool? isResolved,
    DateTime? resolvedAt,
  }) {
    return MachineError(
      code: code ?? this.code,
      name: name ?? this.name,
      description: description ?? this.description,
      groupId: groupId ?? this.groupId,
      detectedAt: detectedAt ?? this.detectedAt,
      isResolved: isResolved ?? this.isResolved,
      resolvedAt: resolvedAt ?? this.resolvedAt,
    );
  }

  /// Determine severity based on error code
  ErrorSeverity get severity {
    switch (code) {
      case 1: // Expected command letter
      case 2: // Bad number format
      case 3: // Invalid statement
        return .error;
      case 20: // Unsupported command
      case 21: // Modal group violation
        return .warning;
      default:
        return .error;
    }
  }

  /// Calculate duration for resolved errors
  Duration? get duration {
    if (!isResolved || resolvedAt == null) {
      return null;
    }

    return resolvedAt!.difference(detectedAt);
  }

  /// Get display name with fallback
  String get displayName {
    return name ?? 'Error $code';
  }

  /// Get display description with fallback
  String get displayDescription {
    return description ?? 'Error code $code occurred';
  }

  /// Check if this is a critical error
  bool get isCritical {
    return severity == .error || severity == .critical;
  }

  /// Resolve the error
  MachineError resolve(DateTime resolveTime) {
    if (isResolved) {
      throw StateError('Cannot resolve an already resolved error');
    }

    return copyWith(isResolved: true, resolvedAt: resolveTime);
  }

  @override
  String toString() {
    final status = isResolved ? 'resolved' : 'active';

    return 'Error $code: $displayName ($status)';
  }
}

/// Severity levels for machine errors
enum ErrorSeverity {
  info,
  warning,
  error,
  critical;

  /// Display name for UI
  String get displayName {
    switch (this) {
      case .info:
        return 'Info';
      case .warning:
        return 'Warning';
      case .error:
        return 'Error';
      case .critical:
        return 'Critical';
    }
  }

  /// Icon for UI display
  String get icon {
    switch (this) {
      case .info:
        return 'ℹ️';
      case .warning:
        return '⚠️';
      case .error:
        return '❌';
      case .critical:
        return '🚨';
    }
  }
}
