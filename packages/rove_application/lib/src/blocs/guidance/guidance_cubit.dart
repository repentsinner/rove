import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        CommandRejection,
        MachineProfile,
        ProfileRepository,
        ProtocolFailure,
        TransportFailure,
        UserTask,
        UserTaskSource,
        UserTasksRepository;
import 'package:logging/logging.dart';

import '../file_management/file_management_bloc.dart';
import '../file_management/file_management_state.dart';
import '../pre_run_validation/pre_run_validation_cubit.dart';
import '../pre_run_validation/pre_run_validation_state.dart';
import '../system_lifecycle/system_lifecycle_cubit.dart';
import '../system_lifecycle/system_lifecycle_state.dart';
import 'guidance_rung.dart';
import 'guidance_state.dart';

final _log = Logger('GuidanceCubit');

/// Evaluates the session readiness precondition ladder (§spec:guidance).
///
/// Listens to [ProfileRepository], [SystemLifecycleCubit], and
/// [FileManagementBloc]. On any input change, evaluates the ladder
/// top-to-bottom and emits the current rung (or [GuidanceReady]). The
/// profiles are read from the repository, their owner, at each evaluation
/// (§spec:derived-state).
///
/// Reports a single [UserTask] from [UserTaskSource.guidance]
/// for the active rung; clears on rung change.
class GuidanceCubit extends Cubit<GuidanceState> {
  final ProfileRepository _profileRepository;
  final SystemLifecycleCubit _lifecycleCubit;
  final FileManagementBloc _fileBloc;
  final PreRunValidationCubit _validationCubit;
  final UserTasksRepository _userTasksRepository;

  StreamSubscription<List<MachineProfile>>? _profilesSub;
  StreamSubscription<MachineProfile?>? _activeProfileSub;
  StreamSubscription<SystemLifecycleState>? _lifecycleSub;
  StreamSubscription<FileManagementState>? _fileSub;
  StreamSubscription<PreRunValidationState>? _validationSub;

  GuidanceCubit({
    required ProfileRepository profileRepository,
    required SystemLifecycleCubit systemLifecycleCubit,
    required FileManagementBloc fileManagementBloc,
    required PreRunValidationCubit preRunValidationCubit,
    required UserTasksRepository userTasksRepository,
  }) : _profileRepository = profileRepository,
       _lifecycleCubit = systemLifecycleCubit,
       _fileBloc = fileManagementBloc,
       _validationCubit = preRunValidationCubit,
       _userTasksRepository = userTasksRepository,
       super(const GuidanceNeedsProfile()) {
    _profilesSub = _profileRepository.profilesStream.listen(
      (_) => _evaluate(),
      onError: (Object e) => _log.severe('Profiles stream error', e),
    );
    _activeProfileSub = _profileRepository.activeProfileStream.listen(
      (_) => _evaluate(),
      onError: (Object e) {
        switch (e) {
          case TransportFailure():
            _log.severe(
              'Profile stream transport failure: ${e.message}',
              e.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Profile stream protocol failure: ${e.message}',
              e.cause,
            );
          case CommandRejection():
            _log.severe('Profile stream command rejected: ${e.message}');
          default:
            _log.severe('Profile stream error', e);
        }
      },
    );
    _lifecycleSub = _lifecycleCubit.stream.listen(
      (_) => _evaluate(),
      onError: (Object e) {
        switch (e) {
          case TransportFailure():
            _log.severe(
              'Lifecycle stream transport failure: ${e.message}',
              e.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Lifecycle stream protocol failure: ${e.message}',
              e.cause,
            );
          case CommandRejection():
            _log.severe('Lifecycle stream command rejected: ${e.message}');
          default:
            _log.severe('Lifecycle stream error', e);
        }
      },
    );
    _fileSub = _fileBloc.stream.listen(
      (_) => _evaluate(),
      onError: (Object e) {
        switch (e) {
          case TransportFailure():
            _log.severe('File stream transport failure: ${e.message}', e.cause);
          case ProtocolFailure():
            _log.severe('File stream protocol failure: ${e.message}', e.cause);
          case CommandRejection():
            _log.severe('File stream command rejected: ${e.message}');
          default:
            _log.severe('File stream error', e);
        }
      },
    );
    _validationSub = _validationCubit.stream.listen(
      (_) => _evaluate(),
      onError: (Object e) => _log.severe('Validation stream error', e),
    );
    // Evaluate initial state.
    _evaluate();
  }

  /// Evaluate the precondition ladder top-to-bottom.
  void _evaluate() {
    if (isClosed) return;

    final nextState = _computeState();
    if (nextState != state) {
      emit(nextState);
    }
    _reportUserTask(nextState);
  }

  /// Compute the current rung by checking preconditions in order.
  GuidanceState _computeState() => guidanceRung(
    activeProfile: _profileRepository.activeProfile,
    hasProfiles: _profileRepository.profiles.isNotEmpty,
    lifecycleState: _lifecycleCubit.state,
    files: _fileBloc.state,
    validation: _validationCubit.state,
  );

  /// Hands over the guidance task that holds for [rung], if it has one.
  ///
  /// A rung can stand across connections, so the hand-over names the
  /// session: a dismissed task shows again when a later connection
  /// becomes operational (§spec:user-tasks).
  void _reportUserTask(GuidanceState rung) {
    _userTasksRepository.replaceConditionTasks(.guidance, [
      ?guidanceTask(rung),
    ], session: _lifecycleCubit.state.lifecycle.isOperational);
  }

  @override
  Future<void> close() {
    _profilesSub?.cancel();
    _activeProfileSub?.cancel();
    _lifecycleSub?.cancel();
    _fileSub?.cancel();
    _validationSub?.cancel();

    return super.close();
  }
}
