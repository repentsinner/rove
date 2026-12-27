import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../../services/jog_activity.dart';
import '../../use_cases/continuous_jog_use_case.dart';
import '../../use_cases/discrete_jog_use_case.dart';
import '../../use_cases/hold_jog_use_case.dart';
import '../event_journal/event_journal.dart';
import '../machine_configuration_cubit.dart';
import '../machine_coordinates_cubit.dart';
import '../program_run/program_run_bloc.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';

part 'jogging_event.dart';
part 'jogging_state.dart';

final _log = Logger('JoggingBloc');

/// Holds the jogging state and runs the jog effects (§spec:jogging).
///
/// The decisions are functions: `JogPolicy` says what becomes of a jog
/// request, and `ProgramExecutionPolicy.mayJog` whether a run excludes
/// one. This bloc reads the facts, calls them, and acts on the verdict
/// through the jog use cases and the event journal.
class JoggingBloc extends Bloc<JoggingEvent, JoggingState> {
  final DiscreteJogUseCase _discreteJogUseCase;
  final ContinuousJogUseCase _continuousJogUseCase;
  final HoldJogUseCase _holdJogUseCase;
  final SystemLifecycleCubit _systemLifecycleCubit;
  final MachineConfigurationCubit _configurationCubit;
  final MachineCoordinatesCubit _machineCoordinatesCubit;
  final EventJournal _journal;
  final ProgramRunBloc _programRunBloc;

  /// Whether a jog is active. This bloc claims it from the decision to
  /// send a jog until the send completes; the link's record owns the rest.
  final JogActivity _jogActivity;

  JoggingBloc({
    required DiscreteJogUseCase discreteJogUseCase,
    required ContinuousJogUseCase continuousJogUseCase,
    required HoldJogUseCase holdJogUseCase,
    required SystemLifecycleCubit systemLifecycleCubit,
    required MachineConfigurationCubit configurationCubit,
    required MachineCoordinatesCubit machineCoordinatesCubit,
    required EventJournal eventJournal,
    required ProgramRunBloc programRunBloc,
    required JogActivity jogActivity,
  }) : _discreteJogUseCase = discreteJogUseCase,
       _jogActivity = jogActivity,
       _continuousJogUseCase = continuousJogUseCase,
       _holdJogUseCase = holdJogUseCase,
       _systemLifecycleCubit = systemLifecycleCubit,
       _configurationCubit = configurationCubit,
       _machineCoordinatesCubit = machineCoordinatesCubit,
       _journal = eventJournal,
       _programRunBloc = programRunBloc,
       super(
         JoggingState.forFacts(
           systemLifecycleCubit.state.lifecycle,
           jogActive: jogActivity.active,
           settings: JogSettings.defaultSettings,
         ),
       ) {
    on<JoggingSettingsUpdated>(_onSettingsUpdated);
    on<JoggingDiscreteRequested>(_onDiscreteRequested);
    on<JoggingContinuousStarted>(_onContinuousStarted);
    on<HoldJogStarted>(_onHoldJogStarted);
    on<JoggingStopRequested>(_onStopRequested);
    on<_JogFactsChanged>(
      (_, emit) => emit(
        JoggingState.forFacts(
          _systemLifecycleCubit.state.lifecycle,
          jogActive: _jogActivity.active,
          settings: state.settings,
        ),
      ),
    );

    // The state and the jog availability follow every fact they read: the
    // machine state, the run's phase, and the jog activity (§spec:jogging).
    _factSources = [
      _systemLifecycleCubit.stream.listen((_) => _onFactChanged()),
      _programRunBloc.stream.listen((_) => _onFactChanged()),
      // The run phase includes a start past the gate, which no execution
      // state shows. Its start verdict changes with it both ways.
      _programRunBloc.startRefusalChanges.listen((_) => _onFactChanged()),
      _jogActivity.changes.listen((_) => _onFactChanged()),
    ];
    _lastAvailability = _canJog();
  }

  List<StreamSubscription<Object?>> _factSources = const [];

  void _onFactChanged() {
    _publishAvailability();
    add(const _JogFactsChanged());
  }

  final StreamController<bool> _availabilityChanges =
      StreamController<bool>.broadcast(sync: true);
  bool _lastAvailability = false;

  void _publishAvailability() {
    final available = _canJog();
    if (available == _lastAvailability) return;
    _lastAvailability = available;
    _availabilityChanges.add(available);
  }

  /// Emits [jogAvailable] each time it changes, so the jog controls
  /// rebuild on a run's end, a jog's rest, and the machine state alike.
  // ignore: avoid_public_bloc_methods
  Stream<bool> get jogAvailableChanges => _availabilityChanges.stream;

  /// Whether a jog may start now (§spec:jogging): the jog controls are
  /// enabled exactly when this holds, and a request refused by it reports
  /// a task.
  // ignore: avoid_public_bloc_methods
  bool get jogAvailable => _canJog();

  /// Runs [send], a jog the operator typed in the console, under the rule
  /// and the claim the jog controls use (§spec:jogging). Completes false
  /// without sending when the rule refuses a jog.
  // ignore: avoid_public_bloc_methods
  Future<bool> sendTypedJog(Future<bool> Function() send) async {
    if (!_canJog()) {
      _log.warning('Typed jog refused: the machine or a run excludes it');
      return false;
    }
    return _jogActivity.whileSending(send);
  }

  void _onSettingsUpdated(
    JoggingSettingsUpdated event,
    Emitter<JoggingState> emit,
  ) {
    // The settings change the next jog. A jog in motion stays active, so
    // its release still stops it.
    emit(
      JoggingState.forFacts(
        _systemLifecycleCubit.state.lifecycle,
        jogActive: _jogActivity.active,
        settings: state.settings.copyWith(
          selectedDistance: event.selectedDistance,
          selectedZDistance: event.selectedZDistance,
          selectedRatePercent: event.selectedRatePercent,
          mode: event.mode,
        ),
      ),
    );
  }

  /// The machine position the controller last reported, or null before it
  /// reports one.
  Point? get _machinePosition => switch (_machineCoordinatesCubit.state) {
    MachineCoordinatesUpdated(:final machinePosition) => machinePosition,
    MachineCoordinatesInitial() => null,
  };

  /// The machine definition, or null before the controller reports its
  /// configuration.
  MachineDefinition? get _definition => switch (_configurationCubit.state) {
    MachineConfigurationUpdated(:final definition) => definition,
    MachineConfigurationInitial() => null,
  };

  /// Whether a jog may start (§spec:jogging): the machine reports `canJog`,
  /// and no run excludes it, from the moment its start passed the gate.
  bool _canJog() => ProgramExecutionPolicy.mayJog(
    machineCanJog: _systemLifecycleCubit.state.lifecycle.capabilities.contains(
      MachineCapability.canJog,
    ),
    runExcludesJog: _programRunBloc.runExcludesJog,
    unansweredRunLines: _jogActivity.unansweredRunLines,
  );

  /// Reports a jog request the rule refused, so the operator learns why
  /// nothing moved.
  void _reportJogRefused() {
    _log.warning('Jog refused: the machine or a run excludes it');
    _publishFailure(
      UserTaskFactory.joggingDiscreteOperationFailed(
        'Jogging is unavailable while a program runs or the machine is busy.',
      ),
    );
  }

  /// Get the work envelope from machine configuration, or null if unavailable.
  WorkEnvelope? get _workEnvelope {
    final configState = _configurationCubit.state;
    return switch (configState) {
      MachineConfigurationUpdated(:final configuration) =>
        WorkEnvelope.fromConfiguration(configuration),
      MachineConfigurationInitial() => null,
    };
  }

  Future<void> _onDiscreteRequested(
    JoggingDiscreteRequested event,
    Emitter<JoggingState> emit,
  ) async {
    if (!_canJog()) {
      _reportJogRefused();
      return;
    }

    // The decision is JogPolicy.step: the step runs whole at the axis
    // maximum rate, or it is refused (§spec:jogging,
    // §spec:machine-definition-status-split).
    final verdict = JogPolicy.step(
      axis: event.axis,
      distance: event.distance.mm,
      definition: _definition,
      isHomed: _systemLifecycleCubit.state.isHomed,
      envelope: _workEnvelope,
      machinePosition: _machinePosition,
    );
    switch (verdict) {
      case StepJogRefused(:final reason):
        _log.warning('Discrete jog refused: ${reason.name}');
        _publishFailure(
          UserTaskFactory.joggingDiscreteOperationFailed(
            _stepRefusalMessage(reason),
          ),
        );
      case StepJogPastEnvelope(:final room):
        final at = JogPolicy.droPosition(
          axis: event.axis,
          workPosition: _workPosition,
          machinePosition: _machinePosition,
        );
        _publishRefusal(
          at == null
              ? _atLimitMessage
              : SafetyValidator.stepJogRefusal(
                  axis: event.axis.name,
                  distance: event.distance.mm,
                  position: at,
                  limit: at + room,
                ),
        );
      case StepJogSend(:final feedRate):
        final result = await _jogActivity.whileSending(
          () => _discreteJogUseCase.execute(
            DiscreteJogRequest(
              axis: event.axis,
              distance: event.distance.mm,
              feedRate: feedRate,
            ),
          ),
        );
        if (result.isFailure) {
          _publishFailure(
            UserTaskFactory.joggingDiscreteOperationFailed(
              result.error.message,
            ),
          );
        }
    }
  }

  Future<void> _onContinuousStarted(
    JoggingContinuousStarted event,
    Emitter<JoggingState> emit,
  ) async {
    if (!_canJog()) {
      _reportJogRefused();
      return;
    }

    final input = JogPolicy.continuousInput(
      axis: event.axis,
      direction: event.direction,
    );

    final result = await _jogActivity.whileSending(
      () => _continuousJogUseCase.startContinuousJog(
        ContinuousJogRequest(
          xInput: input.x,
          yInput: input.y,
          zInput: input.z,
          feedRate: event.feedRate,
          baseDistance: 1.0, // Default base distance
        ),
      ),
    );

    if (result.isFailure) {
      final error = result.error;
      _publishFailure(
        UserTaskFactory.joggingContinuousOperationFailed(error.message),
      );
    }
  }

  Future<void> _onHoldJogStarted(
    HoldJogStarted event,
    Emitter<JoggingState> emit,
  ) async {
    if (!_canJog()) {
      _reportJogRefused();
      return;
    }

    // The decision is JogPolicy.hold: one jog to the envelope edge, so
    // the firmware bounds the motion and not the operator's release
    // (§spec:jogging).
    final verdict = JogPolicy.hold(
      axis: event.axis,
      direction: event.direction,
      percent: event.percent,
      isHomed: _systemLifecycleCubit.state.isHomed,
      definition: _definition,
      envelope: _workEnvelope,
      machinePosition: _machinePosition,
    );
    switch (verdict) {
      case HoldJogRefused(:final reason):
        _log.warning('Hold-jog refused: ${reason.name}');
        final message = _holdRefusalMessage(reason);
        if (message != null) {
          _publishFailure(
            UserTaskFactory.joggingContinuousOperationFailed(message),
          );
        }
      case HoldJogAtLimit():
        _publishRefusal(_atLimitMessage);
      case HoldJogSend(:final distance, :final feedRate):
        final result = await _jogActivity.whileSending(
          () => _holdJogUseCase.startHold(event.axis, distance, feedRate),
        );
        if (result.isFailure) {
          _publishFailure(
            UserTaskFactory.joggingContinuousOperationFailed(
              result.error.message,
            ),
          );
        }
    }
  }

  /// What the operator reads for a step refused for [reason].
  static String _stepRefusalMessage(StepJogRefusal reason) => switch (reason) {
    StepJogRefusal.rateUnknown =>
      'Machine definition not yet reported; '
          'the per-axis max rate is required to dispatch a jog.',
    StepJogRefusal.envelopeUnknown =>
      'The controller has not reported its travel limits, so the jog '
          'cannot be kept inside them.',
  };

  /// What the operator reads for a hold jog refused for [reason], or
  /// null when the refusal says nothing. The jog controls show the homing
  /// reason from the same function.
  String? _holdRefusalMessage(HoldJogRefusal reason) => switch (reason) {
    HoldJogRefusal.notHomed => SafetyValidator.holdJogRefusal(
      homingEnabled: _configurationCubit.currentConfiguration?.homingEnable,
      isHomed: _systemLifecycleCubit.state.isHomed,
    ),
    HoldJogRefusal.edgeUnknown =>
      'The controller has not reported its travel limits or the '
          'machine position, so continuous jog has no edge to stop at.',
    // Logged only: this refusal raises no task.
    HoldJogRefusal.rateUnknown => null,
  };

  /// What the operator reads when a jog has no room in its direction.
  static const _atLimitMessage =
      'Jog not sent: the machine is at the work envelope limit in '
      'that direction';

  Future<void> _onStopRequested(
    JoggingStopRequested event,
    Emitter<JoggingState> emit,
  ) async {
    // The claim and the record say whether a jog moves. A hold jog can
    // rest at the envelope edge while held. A controller-paced backend's
    // record sees no jog line, and its cancel is allowed anyway.
    final jogActive = _jogActivity.active;

    // A jog in motion is always cancelled: stopping the machine outranks
    // the program lines the cancel discards. A run does not start under a
    // jog, so the two meet only if that rule fails. With no jog to stop,
    // the cancel is withheld while the run holds the receive buffer.
    if (!ProgramExecutionPolicy.mayCancelJog(
      jogActive: jogActive,
      unansweredRunLines: _jogActivity.unansweredRunLines,
    )) {
      _log.info('Jog cancel withheld: a run has lines in the receive buffer');
      return;
    }

    // Send `0x85` jog cancel via either use case — they share the
    // underlying real-time command, so calling stopHold covers both
    // the polled (legacy) and button-hold (new) paths.
    final result = await _holdJogUseCase.stopHold();
    if (result.isFailure) {
      _log.warning('Jog stop failed: ${result.error.message}');
    }
  }

  /// The work position the controller last reported, or null when it
  /// reports none.
  Point? get _workPosition => switch (_machineCoordinatesCubit.state) {
    MachineCoordinatesUpdated(:final workPosition) => workPosition,
    MachineCoordinatesInitial() => null,
  };

  /// Publishes a jog the work envelope refused, with [summary] as the
  /// reason. It answers the operator's gesture and asks nothing more, so
  /// a toast delivers it and History keeps it, and it raises no task
  /// (§spec:event-journal).
  void _publishRefusal(String summary) {
    _journal.publish(
      OperatorEvent(
        subject: const EventSubject(EventKind.operation, _atLimitKey),
        source: .jogging,
        summary: summary,
        deliver: true,
        severity: .warning,
      ),
    );
  }

  static const _atLimitKey = 'jog_at_limit';

  /// Publishes a jog that did not run. Its task stays until the operator
  /// acknowledges it, or a later failure of its kind replaces it
  /// (§spec:derived-state).
  void _publishFailure(UserTask task) {
    _journal.publish(
      OperatorEvent(
        subject: EventSubject(EventKind.operation, task.id),
        source: .jogging,
        summary: '${task.title}: ${task.description}',
        attention: task,
      ),
    );
  }

  @override
  Future<void> close() async {
    for (final source in _factSources) {
      await source.cancel();
    }
    await _availabilityChanges.close();

    return super.close();
  }
}
