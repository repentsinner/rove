import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';

/// Grbl error condition value object
///
/// Represents a grbl/grblHAL error condition. Errors are recoverable
/// conditions that indicate issues with commands or machine state but
/// do not require a machine reset to clear.
@immutable
class GrblError extends Equatable {
  /// The numeric error code from grbl/grblHAL
  final int code;

  /// Human-readable description of the error condition
  final String description;

  /// The original raw message that generated this error (optional)
  final String? rawMessage;

  const GrblError({
    required this.code,
    required this.description,
    this.rawMessage,
  });

  /// Creates a GrblError from a simple format like "error:8"
  factory GrblError.fromSimpleFormat(
    String message,
    int code,
    String description,
  ) {
    return GrblError(code: code, description: description, rawMessage: message);
  }

  /// Creates a GrblError from grblHAL format like "[ERRORCODE:8||Invalid G-code command]"
  factory GrblError.fromGrblHalFormat(
    String message,
    int code,
    String description,
  ) {
    return GrblError(code: code, description: description, rawMessage: message);
  }

  @override
  List<Object?> get props => [code, description, rawMessage];

  GrblError copyWith({int? code, String? description, String? rawMessage}) {
    return GrblError(
      code: code ?? this.code,
      description: description ?? this.description,
      rawMessage: rawMessage ?? this.rawMessage,
    );
  }

  @override
  String toString() {
    return 'GrblError(code: $code, description: "$description")';
  }

  /// Returns a short summary suitable for logging
  String toLogString() {
    return 'Error $code: $description';
  }
}
