import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';

final _log = Logger('MachineConfigurationCubit');

/// Cubit for managing machine configuration ($ parameters)
/// Focused single-responsibility component for configuration data
///
/// The configuration is a fact of the link it was reported on
/// ([LinkKeyed]): it reads [MachineConfigurationInitial] while the link
/// is closed, and one controller's settings are not merged into the
/// next's.
class MachineConfigurationCubit extends Cubit<MachineConfigurationState>
    with LinkKeyed<MachineConfigurationState> {
  final MachineMessageDistributor _messageDistributor;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  StreamSubscription<ConfigurationUpdate>? _configurationSubscription;
  StreamSubscription<ConfigurationSettingUpdate>?
  _configurationSettingSubscription;

  MachineConfigurationCubit(
    this._messageDistributor, {
    required ConnectionStateProvider link,
  }) : _link = link,
       super(const MachineConfigurationInitial()) {
    followLink();
    _initializeConfigurationStreams();
  }

  /// Update machine configuration with new data (already domain types).
  ///
  /// [definition] is the backend-neutral semantic view (§spec:machine-definition-status-split). A
  /// backend that reports a batched configuration (LinuxCNC, via the
  /// bridge) supplies it directly; for grbl — which streams settings
  /// one at a time with no batched "full configuration" event — it is
  /// re-derived from the accumulated `$`-register values so jog and the
  /// Configuration panel never wait on an event that does not arrive.
  void updateConfiguration(
    MachineConfiguration configuration, {
    MachineDefinition? definition,
  }) {
    emit(
      MachineConfigurationUpdated(
        configuration: configuration,
        definition: definition ?? _deriveDefinition(configuration),
      ),
    );
  }

  /// Update configuration with single setting
  void updateSetting(int settingNumber, String value, {String? description}) {
    final currentState = state;
    final newConfiguration = switch (currentState) {
      MachineConfigurationUpdated(:final configuration) =>
        configuration.withSetting(
          ConfigurationEntry(index: settingNumber, value: value),
        ),
      MachineConfigurationInitial() => MachineConfiguration(
        settings: {
          settingNumber: ConfigurationEntry(index: settingNumber, value: value),
        },
      ),
    };
    emit(
      MachineConfigurationUpdated(
        configuration: newConfiguration,
        definition: _deriveDefinition(newConfiguration),
      ),
    );
  }

  /// Re-derives the semantic [MachineDefinition] from the accumulated
  /// `$`-register values. grbl reports settings one at a time (`$$`),
  /// so the per-axis max rate jog depends on is rebuilt on every echo
  /// rather than waiting for a batched configuration event that grbl
  /// never emits. Axis fields only — the Configuration panel composes
  /// the rich `$ES` entry tree from setting metadata at its own layer.
  MachineDefinition _deriveDefinition(MachineConfiguration c) {
    final rates = <Axis, double>{};
    final travels = <Axis, double>{};
    final accelerations = <Axis, double>{};
    void add(Axis axis, double? rate, double? travel, double? accel) {
      if (rate != null) rates[axis] = rate;
      if (travel != null) travels[axis] = travel;
      if (accel != null) accelerations[axis] = accel;
    }

    add(Axis.x, c.xMaxRate, c.xMaxTravel, c.xAcceleration);
    add(Axis.y, c.yMaxRate, c.yMaxTravel, c.yAcceleration);
    add(Axis.z, c.zMaxRate, c.zMaxTravel, c.zAcceleration);
    return MachineDefinition(
      axisMaxRates: rates,
      axisMaxTravels: travels,
      axisAccelerations: accelerations,
    );
  }

  /// Initialize subscriptions to configuration streams from message distributor
  void _initializeConfigurationStreams() {
    // Subscribe to full configuration updates
    _configurationSubscription = _messageDistributor.configurationUpdates
        .listen(
          (configUpdate) {
            updateConfiguration(
              configUpdate.configuration,
              definition: configUpdate.definition,
            );
          },
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Config stream transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Config stream protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe('Config stream command rejected: ${error.message}');
              default:
                _log.severe('Config stream error: $error');
            }
          },
        );

    // Subscribe to individual setting updates
    _configurationSettingSubscription = _messageDistributor
        .configurationSettingUpdates
        .listen(
          (settingUpdate) {
            updateSetting(
              settingUpdate.settingNumber,
              settingUpdate.value,
              description: settingUpdate.description,
            );
          },
          onError: (Object error) {
            switch (error) {
              case TransportFailure():
                _log.severe(
                  'Setting stream transport failure: '
                  '${error.message}',
                  error.cause,
                );
              case ProtocolFailure():
                _log.severe(
                  'Setting stream protocol failure: '
                  '${error.message}',
                  error.cause,
                );
              case CommandRejection():
                _log.severe(
                  'Setting stream command rejected: ${error.message}',
                );
              default:
                _log.severe('Setting stream error: $error');
            }
          },
        );
  }

  /// Get current configuration or null if not available
  // ignore: prefer_void_public_cubit_methods
  MachineConfiguration? get currentConfiguration {
    final currentState = state;
    return switch (currentState) {
      MachineConfigurationUpdated(:final configuration) => configuration,
      MachineConfigurationInitial() => null,
    };
  }

  @override
  Future<void> close() {
    _configurationSubscription?.cancel();
    _configurationSettingSubscription?.cancel();

    return super.close();
  }
}

/// States for machine configuration management
@immutable
sealed class MachineConfigurationState extends Equatable {
  const MachineConfigurationState();

  @override
  List<Object?> get props => [];
}

final class MachineConfigurationInitial extends MachineConfigurationState {
  const MachineConfigurationInitial();
}

final class MachineConfigurationUpdated extends MachineConfigurationState {
  final MachineConfiguration configuration;

  /// Backend-neutral semantic definition (§spec:machine-definition-status-split). Re-derived from the
  /// accumulated `$`-register values as settings stream in (grbl) or
  /// supplied directly by the backend (LinuxCNC); jog and the
  /// Configuration panel read it.
  final MachineDefinition? definition;

  const MachineConfigurationUpdated({
    required this.configuration,
    this.definition,
  });

  @override
  List<Object?> get props => [configuration, definition];
}
