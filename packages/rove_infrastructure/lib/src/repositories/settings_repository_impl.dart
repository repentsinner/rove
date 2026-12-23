import 'dart:async';
import 'dart:collection';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('SettingsRepositoryImpl');

/// Holds the settings metadata and groups the controller reports.
///
/// The controller writes a table's lines and then the answer to the
/// query, so that answer delimits the table: the lines gathered up to it
/// replace the table whole, and it is delivered once.
///
/// The tables are the controller's on one link, so they are held in one
/// record under the link generation and compared at read. A closed link
/// and the next link read empty tables (§spec:derived-state).
class SettingsRepositoryImpl implements SettingsRepository {
  final CommunicationRepository _communicationRepository;
  final MessageDistributor _messageDistributor;

  /// What the open link's controller has reported.
  final LinkHeld<_SettingsTables> _held;

  /// The tables the open link holds, null when it holds none.
  _SettingsTables? get _tables => _held.open;

  // Stream controllers for reactive updates
  final _metadataController =
      StreamController<Map<int, SettingMetadata>>.broadcast();
  final _groupsController =
      StreamController<Map<int, SettingGroup>>.broadcast();

  // Stream subscriptions for message processing
  StreamSubscription<dynamic>? _metadataSubscription;
  StreamSubscription<dynamic>? _groupsSubscription;
  StreamSubscription<QueryAnsweredUpdate>? _answersSubscription;

  /// [link] owns the generation the tables are held under.
  SettingsRepositoryImpl(
    this._communicationRepository,
    this._messageDistributor, {
    required ConnectionStateProvider link,
  }) : _held = LinkHeld(link) {
    _setupMessageDistributorSubscriptions();
  }

  /// Set up subscriptions to MachineMessageDistributor streams
  void _setupMessageDistributorSubscriptions() {
    // Listen to setting metadata updates
    _metadataSubscription = _messageDistributor.settingMetadataUpdates.listen(
      (result) => _held
          .openOr(_SettingsTables.new)
          ?.arrivingMetadata
          .add(result.settingMetadata),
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
        _tables?.errorMessage = 'Metadata stream error: $error';
      },
    );

    // Listen to setting group updates
    _groupsSubscription = _messageDistributor.settingGroupUpdates.listen(
      (result) => _held
          .openOr(_SettingsTables.new)
          ?.arrivingGroups
          .add(result.settingGroup),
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
        _tables?.errorMessage = 'Groups stream error: $error';
      },
    );

    _answersSubscription = _messageDistributor.queryAnsweredUpdates.listen(
      _onQueryAnswered,
    );
  }

  /// Takes the lines gathered as the table whose query [update] names.
  void _onQueryAnswered(QueryAnsweredUpdate update) {
    final tables = _held.openOr(_SettingsTables.new);
    if (tables == null) return;
    switch (update.query) {
      case ControllerQuery.settingsMetadata:
        tables
          ..metadata = {
            for (final line in tables.arrivingMetadata) line.settingId: line,
          }
          ..arrivingMetadata = []
          ..metadataLoaded = true
          ..errorMessage = null;
        _metadataController.add(metadata);
      case ControllerQuery.settingsGroups:
        tables
          ..groups = {for (final line in tables.arrivingGroups) line.id: line}
          ..arrivingGroups = []
          ..groupsLoaded = true
          ..errorMessage = null;
        _groupsController.add(groups);
      case ControllerQuery.offsets:
        break;
    }
  }

  @override
  Future<Result<void, String>> requestMetadata() async {
    try {
      await _communicationRepository.sendCommand(
        const ExtensionSettingsRequestCommand(ExtensionCode.settingsMetadata),
      );

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('SettingsRepository: Failed to request metadata', e);
      _tables?.errorMessage = 'Failed to request metadata: $e';

      return Result.failure(e.toString());
    }
  }

  @override
  Future<Result<void, String>> requestGroups() async {
    try {
      await _communicationRepository.sendCommand(
        const ExtensionSettingsRequestCommand(ExtensionCode.settingsGroups),
      );

      return const Result.success(null);
    } on Exception catch (e) {
      _log.severe('SettingsRepository: Failed to request groups', e);
      _tables?.errorMessage = 'Failed to request groups: $e';

      return Result.failure(e.toString());
    }
  }

  @override
  Map<int, SettingMetadata> get metadata =>
      UnmodifiableMapView(_tables?.metadata ?? const <int, SettingMetadata>{});

  @override
  Map<int, SettingGroup> get groups =>
      UnmodifiableMapView(_tables?.groups ?? const <int, SettingGroup>{});

  @override
  Stream<Map<int, SettingMetadata>> get metadataStream =>
      _metadataController.stream;

  @override
  Stream<Map<int, SettingGroup>> get groupsStream => _groupsController.stream;

  @override
  bool get isMetadataLoaded => _tables?.metadataLoaded ?? false;

  @override
  bool get isGroupsLoaded => _tables?.groupsLoaded ?? false;

  @override
  String? get errorMessage => _tables?.errorMessage;

  /// Clean up resources
  Future<void> dispose() async {
    // Cancel message stream subscriptions
    await _metadataSubscription?.cancel();
    await _groupsSubscription?.cancel();
    await _answersSubscription?.cancel();

    // Close stream controllers
    await _metadataController.close();
    await _groupsController.close();
  }
}

/// The settings tables one link's controller has reported.
class _SettingsTables {
  Map<int, SettingMetadata> metadata = const {};
  Map<int, SettingGroup> groups = const {};

  /// The lines of each table still arriving.
  List<SettingMetadata> arrivingMetadata = [];
  List<SettingGroup> arrivingGroups = [];
  bool metadataLoaded = false;
  bool groupsLoaded = false;
  String? errorMessage;
}
