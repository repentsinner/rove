import 'package:rove_domain/rove_domain.dart';

/// An alarm and error metadata repository that knows no codes, for tests
/// that build a grblHAL parser without a controller's code tables.
class EmptyAlarmErrorMetadata implements AlarmErrorMetadataRepository {
  @override
  Map<int, MachineError> get errorMetadata => const {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
