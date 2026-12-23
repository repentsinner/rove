import 'package:rove_domain/rove_domain.dart';

/// Writes a controller setting from the Configuration panel
/// (§spec:machine-definition-status-split).
///
/// Validates that the entry is writable, that the value is present, and
/// that the machine is in a state where the write is safe, then sends a
/// typed [SettingUpdateCommand]. The connected backend renders the wire
/// form and decides which of its settings need an idle machine
/// ([DefinitionEntry.requiresIdle]); no controller syntax lives here.
class ConfigurationManagementUseCase {
  final CommunicationRepository _communicationRepository;

  /// Reads the system lifecycle from its owner. A write reads it when it
  /// is made, because the edit dialog can stay open across a run start, an
  /// alarm or a reconnect (§spec:derived-state).
  final SystemLifecycle Function() _readLifecycle;

  const ConfigurationManagementUseCase(
    this._communicationRepository, {
    required SystemLifecycle Function() readLifecycle,
  }) : _readLifecycle = readLifecycle;

  /// Why [value] cannot be written to the setting behind [entry], or null
  /// when it can travel on the wire. The connected backend's seam decides
  /// which characters a line may carry; the edit dialog shows this inline.
  String? valueRefusal(DefinitionEntry entry, String value) =>
      _communicationRepository.canCarryText(value)
      ? null
      : "${entry.label} can't contain !, ? or ~, a control character, "
            'or a character outside ASCII. Choose a value without them.';

  /// Writes [value] to the setting behind [entry].
  ///
  /// Refuses the write unless the system is operational when it is made,
  /// and refuses a setting that needs an idle machine unless the machine
  /// is at rest. Returns the outcome for the panel to surface.
  Future<Result<ConfigurationResult, ConfigurationManagementError>>
  updateSetting({required DefinitionEntry entry, required String value}) async {
    final settingId = entry.settingId;
    if (!entry.editable || settingId == null) {
      return Result.failure(
        ConfigurationManagementError(
          type: .invalidConfiguration,
          message: '${entry.label} cannot be edited',
        ),
      );
    }

    if (value.trim().isEmpty) {
      return const Result.failure(
        ConfigurationManagementError(
          type: .invalidConfiguration,
          message: 'Configuration value cannot be empty',
        ),
      );
    }

    final refusal = valueRefusal(entry, value);
    if (refusal != null) {
      return Result.failure(
        ConfigurationManagementError(type: .validationFailed, message: refusal),
      );
    }

    final lifecycle = _readLifecycle();
    if (!lifecycle.isOperational) {
      return Result.failure(
        ConfigurationManagementError(
          type: .machineNotReady,
          message: 'Connect to the controller to change ${entry.label}.',
        ),
      );
    }

    // Rest has one definition for every consumer (§spec:derived-state):
    // idle, and neither behind an open door nor asleep.
    if (entry.requiresIdle && !lifecycle.isAtRest) {
      return Result.failure(
        ConfigurationManagementError(
          type: .validationFailed,
          message:
              '${entry.label} can only be changed when idle. Wait for the '
              'machine to stop, then apply it again.',
        ),
      );
    }

    final sent = await _communicationRepository.sendCommand(
      SettingUpdateCommand(settingNumber: settingId, value: value),
    );
    if (!sent) {
      return Result.failure(
        ConfigurationManagementError(
          type: .communicationFailed,
          message: 'Failed to send the update for ${entry.label}',
        ),
      );
    }

    return Result.success(
      ConfigurationResult(description: 'Update ${entry.path} to "$value"'),
    );
  }
}

/// Error types for configuration management operations
enum ConfigurationManagementErrorType {
  validationFailed,
  communicationFailed,
  invalidConfiguration,
  machineNotReady,
}

/// Error class for configuration management operations
class ConfigurationManagementError {
  final ConfigurationManagementErrorType type;
  final String message;

  const ConfigurationManagementError({
    required this.type,
    required this.message,
  });

  @override
  String toString() => 'ConfigurationManagementError($type): $message';
}

/// Result class for configuration operations
class ConfigurationResult {
  /// What was done, in words the operator can read.
  final String description;

  const ConfigurationResult({required this.description});
}
