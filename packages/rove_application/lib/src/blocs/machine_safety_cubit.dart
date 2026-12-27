import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import '../services/machine_message_distributor.dart';
import 'link_keyed.dart';
import 'machine_configuration_cubit.dart';

final _log = Logger('MachineSafetyCubit');

/// Cubit for machine safety systems (limit switches, probe, doors,
/// accessories), fed by the backend-neutral safety projection
/// (§spec:safety-systems-projection).
///
/// The cubit holds a [SafetyProjectionUpdate] — never protocol types.
/// Both backends contribute the projection through the distributor, so
/// the Status panel renders OK/TRIGGERED/unknown regardless of backend.
///
/// The projection is a fact of the link it was reported on
/// ([LinkKeyed]), so an accessory one controller left running does not
/// read as running on the next.
class MachineSafetyCubit extends Cubit<MachineSafetyState>
    with LinkKeyed<MachineSafetyState> {
  final MachineMessageDistributor _messageDistributor;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  final MachineConfigurationCubit? _configurationCubit;
  StreamSubscription<SafetyProjectionUpdate>? _safetySubscription;

  /// [configurationCubit] supplies the report mask that says whether a
  /// pin a report omits is at rest.
  MachineSafetyCubit(
    this._messageDistributor, {
    required ConnectionStateProvider link,
    MachineConfigurationCubit? configurationCubit,
  }) : _link = link,
       _configurationCubit = configurationCubit,
       super(const MachineSafetyInitial()) {
    followLink();
    _safetySubscription = _messageDistributor.safetyProjectionUpdates.listen(
      (projection) => emit(MachineSafetyUpdated(_merged(projection))),
      onError: (Object error) =>
          _log.severe('Safety projection stream error: $error'),
    );
  }

  /// Returns [projection] with each field it leaves null resolved
  /// (§spec:safety-systems-projection).
  ///
  /// A pin a report omits is at rest while the controller's report mask
  /// includes the pin state, and unknown otherwise: an open door never
  /// reads as closed. An accessory a report leaves null keeps the last
  /// projection's value, since a backend reports it only when it changes.
  SafetyProjectionUpdate _merged(SafetyProjectionUpdate projection) {
    final last = switch (state) {
      MachineSafetyUpdated(:final projection) => projection,
      MachineSafetyInitial() => const SafetyProjectionUpdate(),
    };
    final omittedPin =
        (_configurationCubit?.currentConfiguration?.statusReportsPins ?? false)
        ? false
        : null;
    return SafetyProjectionUpdate(
      limitTriggered: projection.limitTriggered ?? omittedPin,
      probeTriggered: projection.probeTriggered ?? omittedPin,
      doorOpen: projection.doorOpen ?? omittedPin,
      spindleRunning: projection.spindleRunning ?? last.spindleRunning,
      spindleClockwise: projection.spindleClockwise ?? last.spindleClockwise,
      coolantActive: projection.coolantActive ?? last.coolantActive,
      floodActive: projection.floodActive ?? last.floodActive,
      mistActive: projection.mistActive ?? last.mistActive,
    );
  }

  @override
  Future<void> close() {
    _safetySubscription?.cancel();
    return super.close();
  }
}

/// States for machine safety system monitoring.
@immutable
sealed class MachineSafetyState extends Equatable {
  const MachineSafetyState();

  @override
  List<Object?> get props => [];
}

final class MachineSafetyInitial extends MachineSafetyState {
  const MachineSafetyInitial();
}

final class MachineSafetyUpdated extends MachineSafetyState {
  final SafetyProjectionUpdate projection;

  const MachineSafetyUpdated(this.projection);

  @override
  List<Object?> get props => [projection];

  /// Projection accessors. Each is null when the backend does not report
  /// the category — the panel renders that as unknown, never a false OK.
  bool? get limitTriggered => projection.limitTriggered;
  bool? get probeTriggered => projection.probeTriggered;
  bool? get doorOpen => projection.doorOpen;
  bool? get spindleRunning => projection.spindleRunning;
  bool? get spindleClockwise => projection.spindleClockwise;
  bool? get coolantActive => projection.coolantActive;
  bool? get floodActive => projection.floodActive;
  bool? get mistActive => projection.mistActive;
}
