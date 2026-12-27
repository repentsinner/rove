import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart'
    show
        CommandRejection,
        ConnectionStateProvider,
        EventKind,
        EventSubject,
        OperatorEvent,
        ProtocolFailure,
        TransportFailure;

import '../../use_cases/manage_alarm_error_metadata_use_case.dart';
import '../event_journal/event_journal.dart';
import '../link_keyed.dart';
import 'alarm_error_metadata_state.dart';

/// Cubit for managing alarm/error metadata from grblHAL
///
/// Simplified from BLoC to Cubit as events were just method triggers.
/// This Cubit handles the metadata for alarm and error codes, providing
/// rich information about each condition type. This is separate from
/// runtime alarm handling, which MachineStateCubit does.
///
/// The tables are a fact of the link they were reported on
/// ([LinkKeyed]): the cubit reads [AlarmErrorMetadataInitial] while the
/// link is closed and on the next link until its controller reports.
final _log = Logger('AlarmErrorMetadataCubit');

class AlarmErrorMetadataCubit extends Cubit<AlarmErrorMetadataState>
    with LinkKeyed<AlarmErrorMetadataState> {
  final ManageAlarmErrorMetadataUseCase _useCase;
  final EventJournal _journal;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  // Stream subscriptions for reactive updates
  StreamSubscription<dynamic>? _alarmMetadataSubscription;
  StreamSubscription<dynamic>? _errorMetadataSubscription;

  AlarmErrorMetadataCubit(
    this._useCase, {
    required ConnectionStateProvider link,
    required EventJournal eventJournal,
  }) : _link = link,
       _journal = eventJournal,
       super(const AlarmErrorMetadataInitial()) {
    followLink();
    _setupStreamSubscriptions();
  }

  /// Holds the code tables unavailable, and publishes which request failed
  /// and why for History (§spec:event-journal).
  void _unavailable(String operation, String reason) {
    _journal.publish(
      OperatorEvent(
        subject: const EventSubject(EventKind.codeTables),
        source: .machineInitialization,
        summary: '$operation failed: $reason',
      ),
    );
    emit(const AlarmErrorMetadataError());
  }

  /// Set up reactive stream subscriptions to repository updates
  void _setupStreamSubscriptions() {
    _alarmMetadataSubscription = _useCase.alarmMetadataStream.listen(
      (alarmMetadata) => _updateFromStream(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Alarm metadata transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Alarm metadata protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Alarm metadata command rejected: ${error.message}');
          default:
            _log.severe('Alarm metadata stream error', error);
        }
      },
    );

    _errorMetadataSubscription = _useCase.errorMetadataStream.listen(
      (errorMetadata) => _updateFromStream(),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Error metadata transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Error metadata protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Error metadata command rejected: ${error.message}');
          default:
            _log.severe('Error metadata stream error', error);
        }
      },
    );
  }

  /// Update state from stream changes
  void _updateFromStream() {
    emit(
      AlarmErrorMetadataLoaded(
        alarmMetadata: _useCase.alarmMetadata,
        errorMetadata: _useCase.errorMetadata,
        alarmMetadataLoaded: _useCase.isAlarmMetadataLoaded,
        errorMetadataLoaded: _useCase.isErrorMetadataLoaded,
      ),
    );
  }

  /// Initialize the cubit with current repository state
  void initialize() => _updateFromStream();

  /// Request all metadata
  Future<void> requestAllMetadata() async {
    try {
      emit(const AlarmErrorMetadataLoading('Requesting all metadata'));

      final result = await _useCase.requestAllMetadata();
      if (result.isFailure) {
        _log.warning(
          'AlarmErrorMetadataCubit: Failed to request all metadata: ${result.error}',
        );
        _unavailable('Request All Metadata', result.error);
      }
      // Success handled by stream updates
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'AlarmErrorMetadataCubit.requestAllMetadata: Unexpected error',
        e,
        stackTrace,
      );
      _unavailable('Request All Metadata', 'Failed to request all metadata');
    }
  }

  /// Request alarm metadata only
  Future<void> requestAlarmMetadata() async {
    try {
      emit(const AlarmErrorMetadataLoading('Requesting alarm metadata'));

      final result = await _useCase.requestAlarmMetadata();
      if (result.isFailure) {
        _log.warning(
          'AlarmErrorMetadataCubit: Failed to request alarm metadata: ${result.error}',
        );
        _unavailable('Request Alarm Metadata', result.error);
      }
      // Success handled by stream updates
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'AlarmErrorMetadataCubit.requestAlarmMetadata: Unexpected error',
        e,
        stackTrace,
      );
      _unavailable(
        'Request Alarm Metadata',
        'Failed to request alarm metadata',
      );
    }
  }

  /// Request error metadata only
  Future<void> requestErrorMetadata() async {
    try {
      emit(const AlarmErrorMetadataLoading('Requesting error metadata'));

      final result = await _useCase.requestErrorMetadata();
      if (result.isFailure) {
        _log.warning(
          'AlarmErrorMetadataCubit: Failed to request error metadata: ${result.error}',
        );
        _unavailable('Request Error Metadata', result.error);
      }
      // Success handled by stream updates
    } on Exception catch (e, stackTrace) {
      _log.severe(
        'AlarmErrorMetadataCubit.requestErrorMetadata: Unexpected error',
        e,
        stackTrace,
      );
      _unavailable(
        'Request Error Metadata',
        'Failed to request error metadata',
      );
    }
  }

  @override
  Future<void> close() async {
    // Cancel stream subscriptions
    await _alarmMetadataSubscription?.cancel();
    await _errorMetadataSubscription?.cancel();

    return super.close();
  }
}
