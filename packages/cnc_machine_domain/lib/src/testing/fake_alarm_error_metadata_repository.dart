import '../entities/machine_error.dart';
import '../repositories/alarm_error_metadata_repository.dart';

/// Shared test fake for [AlarmErrorMetadataRepository].
///
/// The grblHAL backend parser reads [errorMetadata] for `$EE`-sourced
/// console enrichment (§spec:mdi-console). Tests that only need an empty
/// repository construct it with no argument; enrichment tests pass a
/// populated map.
class FakeAlarmErrorMetadataRepository implements AlarmErrorMetadataRepository {
  FakeAlarmErrorMetadataRepository([
    this._errorMetadata = const <int, MachineError>{},
  ]);

  final Map<int, MachineError> _errorMetadata;

  @override
  Map<int, MachineError> get errorMetadata => _errorMetadata;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
