import '../common/result.dart';
import '../entities/machine_alarm.dart';
import '../entities/machine_error.dart';

/// The controller's own descriptions of its alarm and error codes.
///
/// A controller that publishes such tables (grblHAL does) fills them on
/// request; one that does not leaves them empty. The tables are the
/// controller's on one link: they read as empty and not loaded on the
/// next link and while the link is closed (§spec:derived-state). The
/// streams deliver a table when the controller reports one, so a listener
/// that holds what a stream delivered keys it by the link itself.
abstract class AlarmErrorMetadataRepository {
  /// Request the alarm code table from the controller.
  Future<Result<void, String>> requestAlarmMetadata();

  /// Request the error code table from the controller.
  Future<Result<void, String>> requestErrorMetadata();

  /// Get current alarm metadata
  Map<int, MachineAlarm> get alarmMetadata;

  /// Get current error metadata
  Map<int, MachineError> get errorMetadata;

  /// Stream of alarm metadata updates
  Stream<Map<int, MachineAlarm>> get alarmMetadataStream;

  /// Stream of error metadata updates
  Stream<Map<int, MachineError>> get errorMetadataStream;

  /// Check if alarm metadata is loaded
  bool get isAlarmMetadataLoaded;

  /// Check if error metadata is loaded
  bool get isErrorMetadataLoaded;

  /// Get any error message
  String? get errorMessage;
}
