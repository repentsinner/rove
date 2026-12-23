import 'package:equatable/equatable.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

/// State for alarm/error metadata management
@immutable
sealed class AlarmErrorMetadataState extends Equatable {
  const AlarmErrorMetadataState();

  @override
  List<Object?> get props => [];
}

/// Initial state
final class AlarmErrorMetadataInitial extends AlarmErrorMetadataState {
  const AlarmErrorMetadataInitial();
}

/// Loading state for any metadata request
final class AlarmErrorMetadataLoading extends AlarmErrorMetadataState {
  final String operation;

  const AlarmErrorMetadataLoading(this.operation);

  @override
  List<Object?> get props => [operation];
}

/// Success state with current metadata
final class AlarmErrorMetadataLoaded extends AlarmErrorMetadataState {
  final Map<int, MachineAlarm> alarmMetadata;
  final Map<int, MachineError> errorMetadata;
  final bool alarmMetadataLoaded;
  final bool errorMetadataLoaded;

  const AlarmErrorMetadataLoaded({
    this.alarmMetadata = const {},
    this.errorMetadata = const {},
    this.alarmMetadataLoaded = false,
    this.errorMetadataLoaded = false,
  });

  @override
  List<Object?> get props => [
    alarmMetadata,
    errorMetadata,
    alarmMetadataLoaded,
    errorMetadataLoaded,
  ];

  /// Whether all core metadata (alarms and errors) is loaded
  bool get isFullyLoaded => alarmMetadataLoaded && errorMetadataLoaded;

  /// Get counts for UI display
  int get alarmMetadataCount => alarmMetadata.length;
  int get errorMetadataCount => errorMetadata.length;

  AlarmErrorMetadataLoaded copyWith({
    Map<int, MachineAlarm>? alarmMetadata,
    Map<int, MachineError>? errorMetadata,
    bool? alarmMetadataLoaded,
    bool? errorMetadataLoaded,
  }) {
    return AlarmErrorMetadataLoaded(
      alarmMetadata: alarmMetadata ?? this.alarmMetadata,
      errorMetadata: errorMetadata ?? this.errorMetadata,
      alarmMetadataLoaded: alarmMetadataLoaded ?? this.alarmMetadataLoaded,
      errorMetadataLoaded: errorMetadataLoaded ?? this.errorMetadataLoaded,
    );
  }
}

/// The code tables are unavailable: the last request for them failed. Which
/// request and why is an event the journal holds (§spec:derived-state).
final class AlarmErrorMetadataError extends AlarmErrorMetadataState {
  const AlarmErrorMetadataError();
}
