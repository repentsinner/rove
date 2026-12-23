import 'package:rove_domain/rove_domain.dart';

/// Use case for managing grblHAL alarm and error metadata
class ManageAlarmErrorMetadataUseCase {
  final AlarmErrorMetadataRepository _repository;

  const ManageAlarmErrorMetadataUseCase(this._repository);

  /// Request the alarm and error code tables from grblHAL
  Future<Result<void, String>> requestAllMetadata() async {
    final alarmMetadataResult = await _repository.requestAlarmMetadata();
    if (alarmMetadataResult.isFailure) {
      return alarmMetadataResult;
    }

    return _repository.requestErrorMetadata();
  }

  /// Request only alarm metadata
  Future<Result<void, String>> requestAlarmMetadata() {
    return _repository.requestAlarmMetadata();
  }

  /// Request only error metadata
  Future<Result<void, String>> requestErrorMetadata() {
    return _repository.requestErrorMetadata();
  }

  /// Check if alarm metadata is loaded
  bool get isAlarmMetadataLoaded => _repository.isAlarmMetadataLoaded;

  /// Check if error metadata is loaded
  bool get isErrorMetadataLoaded => _repository.isErrorMetadataLoaded;

  /// Get all alarm metadata
  Map<int, MachineAlarm> get alarmMetadata => _repository.alarmMetadata;

  /// Get all error metadata
  Map<int, MachineError> get errorMetadata => _repository.errorMetadata;

  /// Stream of alarm metadata changes
  Stream<Map<int, MachineAlarm>> get alarmMetadataStream =>
      _repository.alarmMetadataStream;

  /// Stream of error metadata changes
  Stream<Map<int, MachineError>> get errorMetadataStream =>
      _repository.errorMetadataStream;
}
