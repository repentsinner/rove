import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

import 'machine_configuration_cubit.dart';
import 'machine_coordinates_cubit.dart';
import 'state_changes.dart';
import 'system_lifecycle/system_lifecycle_cubit.dart';
import 'system_lifecycle/system_lifecycle_state.dart';

final _log = Logger('ZReferenceChainCubit');

/// Application-layer cubit that tracks the Z reference chain validity
/// and derives the effective envelope.
///
/// Consumes:
/// - [MachineCoordinatesCubit] for the work offset
/// - [MachineConfigurationCubit] for the machine Z range (`$132` and the
///   homing settings, [WorkEnvelope.axisRange])
/// - [SystemLifecycleCubit] for tool change detection (M6 → [ActivityToolChanging])
///   and the controller's homed state
///
/// The chain is validity history the cubit owns. The effective envelope
/// is derived from the coordinates' and the configuration's current
/// states each time either changes (§spec:derived-state), so it holds no
/// copy of either. [SceneManager] subscribes and pushes the envelope into
/// [SceneConfiguration].
class ZReferenceChainCubit extends Cubit<ZReferenceChainState> {
  final MachineCoordinatesCubit _coordinatesCubit;
  final MachineConfigurationCubit _configurationCubit;
  final SystemLifecycleCubit _systemLifecycleCubit;

  StreamSubscription<MachineCoordinatesState>? _coordinatesSubscription;
  StreamSubscription<MachineConfigurationState>? _configurationSubscription;
  StreamSubscription<Change<SystemLifecycleState>>? _lifecycleSubscription;

  /// The work offset Z that last validated the WCS Z origin on this link.
  /// A different offset is a touch-off, so the decision takes the previous
  /// one as its input.
  double? _validatedWcoZ;

  ZReferenceChainCubit({
    required MachineCoordinatesCubit coordinatesCubit,
    required MachineConfigurationCubit configurationCubit,
    required SystemLifecycleCubit systemLifecycleCubit,
  }) : _coordinatesCubit = coordinatesCubit,
       _configurationCubit = configurationCubit,
       _systemLifecycleCubit = systemLifecycleCubit,
       super(const ZReferenceChainState()) {
    _subscribe();
  }

  void _subscribe() {
    _coordinatesSubscription = _coordinatesCubit.stream.listen(
      _onCoordinatesChanged,
    );
    _configurationSubscription = _configurationCubit.stream.listen(
      (_) => _emitChain(state.chain),
    );
    _lifecycleSubscription = _systemLifecycleCubit.changes.listen(
      (change) =>
          _onLifecycleChanged(change.nextState, from: change.currentState),
    );

    // Process current state of each dependency.
    _onCoordinatesChanged(_coordinatesCubit.state);
    _onLifecycleChanged(_systemLifecycleCubit.state);
  }

  void _onCoordinatesChanged(MachineCoordinatesState coordState) {
    switch (coordState) {
      case MachineCoordinatesInitial():
        // The coordinates are link-keyed, so they hold nothing while the
        // link is closed, and the chain's history was of that link.
        // owns: the work offset the chain was validated against, its own record
        _validatedWcoZ = null;
        _emitChain(const ZReferenceChain());
      case MachineCoordinatesUpdated(:final workCoordinateOffsets):
        final wcoZ = workCoordinateOffsets?.z;
        // A status report that leaves the work offset as it was changes
        // nothing the chain or the envelope reads.
        if (wcoZ == _validatedWcoZ) return;
        if (wcoZ == null) {
          _emitChain(state.chain);
          return;
        }
        // owns: the work offset the chain was validated against, its own record
        _validatedWcoZ = wcoZ;
        _emitChain(state.chain.withWcsZOriginValid(DateTime.now()));
    }
  }

  /// Whether [lifecycleState] has the machine changing tools. A closed link
  /// reports no tool change, so each connection shows its own entry.
  static bool _changingTools(SystemLifecycleState lifecycleState) =>
      lifecycleState.lifecycle.isLinkOpen &&
      lifecycleState.lastKnownActivityState is ActivityToolChanging;

  /// Follows [lifecycleState], which replaced [from]. The lifecycle owns the
  /// activity, so the entry into a tool change is read from the pair, and
  /// the state found on subscribing has no state before it.
  void _onLifecycleChanged(
    SystemLifecycleState lifecycleState, {
    SystemLifecycleState? from,
  }) {
    var chain = state.chain;
    if (_changingTools(lifecycleState) &&
        !(from != null && _changingTools(from))) {
      _log.info('Tool change detected — invalidating TLO and WCS Z');
      chain = chain.withToolChangeInvalidation();
    }

    // The controller's homed report makes machine home valid. An idle
    // machine is not a homed one: grblHAL starts idle and unhomed when
    // homing is not required at start-up.
    final homeValidity = chain.machineHome.validity;
    if (lifecycleState.isHomed ?? false) {
      if (homeValidity != ZReferenceValidity.valid) {
        chain = chain.withMachineHomeValid(DateTime.now());
      }
    } else if (homeValidity == ZReferenceValidity.valid) {
      // Unhomed (a reset during motion) or unknown (a restart): the
      // position the chain rests on is gone.
      chain = chain.withMachineHomeInvalidated();
    }
    _emitChain(chain);
  }

  /// Emits [chain] with the effective envelope derived from the
  /// coordinates' and the configuration's current states.
  void _emitChain(ZReferenceChain chain) {
    final wcoZ = switch (_coordinatesCubit.state) {
      MachineCoordinatesUpdated(:final workCoordinateOffsets) =>
        workCoordinateOffsets?.z,
      MachineCoordinatesInitial() => null,
    };
    final configuration = switch (_configurationCubit.state) {
      MachineConfigurationUpdated(:final configuration) => configuration,
      MachineConfigurationInitial() => null,
    };
    emit(
      ZReferenceChainState(
        chain: chain,
        effectiveEnvelope: EffectiveEnvelope.derive(
          wcoZ: wcoZ,
          configuration: configuration,
        ),
      ),
    );
  }

  @override
  Future<void> close() {
    _coordinatesSubscription?.cancel();
    _configurationSubscription?.cancel();
    _lifecycleSubscription?.cancel();
    return super.close();
  }
}

/// State emitted by [ZReferenceChainCubit].
@immutable
class ZReferenceChainState extends Equatable {
  /// Current Z reference chain with per-node validity.
  final ZReferenceChain chain;

  /// Derived effective envelope (null when WCO or the Z range unknown).
  final EffectiveEnvelope? effectiveEnvelope;

  const ZReferenceChainState({
    this.chain = const ZReferenceChain(),
    this.effectiveEnvelope,
  });

  /// Whether the effective envelope is available.
  bool get hasEffectiveEnvelope => effectiveEnvelope != null;

  @override
  List<Object?> get props => [chain, effectiveEnvelope];
}
