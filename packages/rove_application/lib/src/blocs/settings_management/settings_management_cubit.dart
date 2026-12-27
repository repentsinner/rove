import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart'
    show
        CommandRejection,
        ConnectionStateProvider,
        EventKind,
        EventSubject,
        OperatorEvent,
        ProtocolFailure,
        TransportFailure;

import '../../use_cases/manage_settings_use_case.dart';
import '../event_journal/event_journal.dart';
import '../link_keyed.dart';
import 'settings_management_state.dart';

/// Cubit for managing grblHAL settings metadata using DDD pattern
///
/// The tables are a fact of the link they were reported on
/// ([LinkKeyed]): the cubit reads [SettingsManagementInitial] while the
/// link is closed and on the next link until its controller reports.
final _log = Logger('SettingsManagementCubit');

class SettingsManagementCubit extends Cubit<SettingsManagementState>
    with LinkKeyed<SettingsManagementState> {
  final ManageSettingsUseCase _manageSettingsUseCase;
  final EventJournal _journal;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  // Stream subscriptions for reactive updates
  StreamSubscription<dynamic>? _metadataSubscription;
  StreamSubscription<dynamic>? _groupsSubscription;

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [SettingsManagementState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    SettingsManagementState current,
    SettingsManagementState next,
  ) => switch (current) {
    SettingsManagementInitial() =>
      next is SettingsManagementLoaded || next is SettingsManagementError,
    SettingsManagementLoaded() =>
      next is SettingsManagementLoaded || next is SettingsManagementError,
    SettingsManagementError() =>
      next is SettingsManagementLoaded || next is SettingsManagementError,
  };

  void _emitValidated(SettingsManagementState nextState) {
    if (isValidTransition(state, nextState)) {
      emit(nextState);
      return;
    }
    assert(
      false,
      'Invalid SettingsManagementCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
    _log.warning(
      'Invalid SettingsManagementCubit transition: '
      '${state.runtimeType} → ${nextState.runtimeType}',
    );
  }

  SettingsManagementCubit(
    this._manageSettingsUseCase, {
    required ConnectionStateProvider link,
    required EventJournal eventJournal,
  }) : _link = link,
       _journal = eventJournal,
       super(const SettingsManagementInitial()) {
    followLink();
    // Initialize in the next tick
    Future.delayed(Duration.zero, () {
      if (!isClosed) {
        initialize();
      }
    });
  }

  /// Initialize the cubit
  void initialize() {
    try {
      // Set up reactive streams for repository updates
      _setupReactiveStreams();

      // Create initial loaded state with current repository data
      final initialState = SettingsManagementLoaded(
        metadata: _manageSettingsUseCase.metadata,
        groups: _manageSettingsUseCase.groups,
        metadataLoaded: _manageSettingsUseCase.isMetadataLoaded,
        groupsLoaded: _manageSettingsUseCase.isGroupsLoaded,
      );

      _emitValidated(initialState);
    } on Exception catch (e) {
      _log.severe('SettingsManagementCubit: Initialization failed', e);
      _reportRequestFailure('Settings failed to initialize: $e');
    }
  }

  /// Set up reactive streams to listen for repository changes
  void _setupReactiveStreams() {
    _metadataSubscription?.cancel();
    _groupsSubscription?.cancel();

    _metadataSubscription = _manageSettingsUseCase.metadataStream.listen(
      (_) => _onMetadataUpdated(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Settings metadata transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Settings metadata protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Settings metadata command rejected: ${error.message}');
          default:
            _log.severe('Settings metadata stream error', error);
        }
      },
    );

    _groupsSubscription = _manageSettingsUseCase.groupsStream.listen(
      (_) => _onGroupsUpdated(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Settings groups transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Settings groups protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Settings groups command rejected: ${error.message}');
          default:
            _log.severe('Settings groups stream error', error);
        }
      },
    );
  }

  /// Publishes a failed metadata request for History (§spec:event-journal),
  /// and holds the settings unavailable while none have loaded. A loaded
  /// state keeps what the controller reported; the failure is an event, so
  /// no state holds it.
  void _reportRequestFailure(String summary) {
    _journal.publish(
      OperatorEvent(
        subject: const EventSubject(EventKind.settingsMetadata),
        source: .machineInitialization,
        summary: summary,
      ),
    );
    if (state is! SettingsManagementLoaded) {
      _emitValidated(const SettingsManagementError());
    }
  }

  /// Request all metadata
  Future<void> requestAllMetadata() async {
    try {
      final result = await _manageSettingsUseCase.requestAllMetadata();

      if (result.isFailure) {
        _log.severe(
          'SettingsManagementCubit: Failed to request all metadata',
          result.error,
        );
        _reportRequestFailure('Failed to request metadata: ${result.error}');
      }
      // Success case will be handled by reactive stream updates
    } on Exception catch (e) {
      _log.severe(
        'SettingsManagementCubit: Exception requesting all metadata',
        e,
      );
      _reportRequestFailure('Exception requesting metadata: $e');
    }
  }

  /// Request metadata only
  Future<void> requestMetadata() async {
    try {
      final result = await _manageSettingsUseCase.requestMetadata();

      if (result.isFailure) {
        _log.severe(
          'SettingsManagementCubit: Failed to request metadata',
          result.error,
        );
        _reportRequestFailure('Failed to request metadata: ${result.error}');
      }
      // Success case will be handled by reactive stream updates
    } on Exception catch (e) {
      _log.severe('SettingsManagementCubit: Exception requesting metadata', e);
      _reportRequestFailure('Exception requesting metadata: $e');
    }
  }

  /// Request groups only
  Future<void> requestGroups() async {
    try {
      final result = await _manageSettingsUseCase.requestGroups();

      if (result.isFailure) {
        _log.severe(
          'SettingsManagementCubit: Failed to request groups',
          result.error,
        );
        _reportRequestFailure('Failed to request groups: ${result.error}');
      }
      // Success case will be handled by reactive stream updates
    } on Exception catch (e) {
      _log.severe('SettingsManagementCubit: Exception requesting groups', e);
      _reportRequestFailure('Exception requesting groups: $e');
    }
  }

  /// Handle metadata updates from repository
  void _onMetadataUpdated() {
    if (state case final SettingsManagementLoaded currentState) {
      _emitValidated(
        currentState.copyWith(
          metadata: _manageSettingsUseCase.metadata,
          metadataLoaded: _manageSettingsUseCase.isMetadataLoaded,
        ),
      );
    } else {
      // Create new loaded state
      _emitValidated(
        SettingsManagementLoaded(
          metadata: _manageSettingsUseCase.metadata,
          groups: _manageSettingsUseCase.groups,
          metadataLoaded: _manageSettingsUseCase.isMetadataLoaded,
          groupsLoaded: _manageSettingsUseCase.isGroupsLoaded,
        ),
      );
    }
  }

  /// Handle groups updates from repository
  void _onGroupsUpdated() {
    if (state case final SettingsManagementLoaded currentState) {
      _emitValidated(
        currentState.copyWith(
          groups: _manageSettingsUseCase.groups,
          groupsLoaded: _manageSettingsUseCase.isGroupsLoaded,
        ),
      );
    } else {
      // Create new loaded state
      _emitValidated(
        SettingsManagementLoaded(
          metadata: _manageSettingsUseCase.metadata,
          groups: _manageSettingsUseCase.groups,
          metadataLoaded: _manageSettingsUseCase.isMetadataLoaded,
          groupsLoaded: _manageSettingsUseCase.isGroupsLoaded,
        ),
      );
    }
  }

  @override
  void onChange(Change<SettingsManagementState> change) {
    super.onChange(change);
    // Log state changes if needed
  }

  @override
  void onError(Object error, StackTrace stackTrace) {
    super.onError(error, stackTrace);
    _log.severe('SettingsManagementCubit error', error, stackTrace);
  }

  @override
  Future<void> close() async {
    // Cancel stream subscriptions
    await _metadataSubscription?.cancel();
    await _groupsSubscription?.cancel();

    return super.close();
  }
}
