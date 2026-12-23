import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' show GrblMessageParser;

import 'grblhal_initialization.dart';

/// Starts the grblHAL initialization sequence for each grblHAL
/// connection (§spec:backend-seam).
class GrblHalInitializer implements ControllerInitializer {
  final UserTasksRepository _userTasksRepository;
  final CommunicationRepository _communicationRepository;
  final SettingsRepository _settingsRepository;
  final AlarmErrorMetadataRepository _alarmErrorRepository;
  final GrblMessageParser _messageParser;

  const GrblHalInitializer({
    required UserTasksRepository userTasksRepository,
    required CommunicationRepository communicationRepository,
    required SettingsRepository settingsRepository,
    required AlarmErrorMetadataRepository alarmErrorRepository,
    required GrblMessageParser messageParser,
  }) : _userTasksRepository = userTasksRepository,
       _communicationRepository = communicationRepository,
       _settingsRepository = settingsRepository,
       _alarmErrorRepository = alarmErrorRepository,
       _messageParser = messageParser;

  @override
  ControllerBackend get backend => ControllerBackend.grblHal;

  @override
  ControllerInitialization start({
    required MachineStatus initialStatus,
    required void Function() onProgress,
  }) => GrblHalInitialization(
    _userTasksRepository,
    _communicationRepository,
    _settingsRepository,
    _alarmErrorRepository,
    _messageParser,
    onProgress: onProgress,
  )..startInitializationProcess(initialStatus: initialStatus);
}
