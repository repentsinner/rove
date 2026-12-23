import 'dart:async';

import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

import '../blocs/performance_monitoring/performance_monitoring_bloc.dart';

/// Application service that distributes parsed machine messages.
///
/// Subscribes to the communication repository message stream, hands
/// each message to the registered [BackendMessageParser] (§spec:backend-seam seam),
/// and routes the resulting typed domain updates to focused streams.
///
/// Architecture:
/// CommunicationStream → BackendMessageParser → MachineMessageDistributor
/// → Multiple focused consumers
///
/// All public streams emit domain types (from `cnc_machine_domain`).
/// Protocol-to-domain mapping happens inside the backend parser — the
/// distributor is backend-neutral.
final _log = Logger('MachineMessageDistributor');

class MachineMessageDistributor implements MessageDistributor {
  final BackendMessageParser _backendParser;
  final CommunicationRepository _communicationRepository;
  final PerformanceMonitoringBloc _performanceBloc;
  final StreamController<LineNumberUpdate> _lineNumberController;
  final StreamController<int?> _interpreterReadLineController;
  final StreamController<LoadedProgramUpdate> _loadedProgramController;
  final StreamController<MachineUnitsUpdate> _machineUnitsController;
  final StreamController<Map<String, String>> _pinnedSampleController;

  // Domain-typed stream controllers for all event types.
  final StreamController<CoordinateUpdate> _coordinateController;
  final StreamController<StatusUpdate> _statusController;
  final StreamController<FeedUpdate> _feedController;
  final StreamController<SpindleUpdate> _spindleController;
  final StreamController<BufferStatusUpdate> _bufferStatusController;
  final StreamController<OverrideUpdate> _overrideController;
  final StreamController<SafetyProjectionUpdate> _safetyProjectionController;
  final StreamController<AlarmUpdate> _alarmController;
  final StreamController<ErrorUpdate> _errorController;
  final StreamController<ConfigurationUpdate> _configurationController;
  final StreamController<ConfigurationSettingUpdate>
  _configurationSettingController;
  final StreamController<SystemInfoUpdate> _systemInfoController;
  final StreamController<FirmwareWelcomeUpdate> _firmwareWelcomeController;
  final StreamController<PluginsDetectedUpdate> _pluginsDetectedController;
  final StreamController<FixtureOffsetUpdate> _fixtureOffsetController;
  final StreamController<TloOffsetUpdate> _tloOffsetController;
  final StreamController<CodesUpdate> _codesController;
  final StreamController<FactsStaleUpdate> _factsStaleController =
      StreamController<FactsStaleUpdate>.broadcast();
  final StreamController<QueryAnsweredUpdate> _queryAnsweredController =
      StreamController<QueryAnsweredUpdate>.broadcast();
  final StreamController<HomeCommandAnswered> _homeAnswerController =
      StreamController<HomeCommandAnswered>.broadcast();
  final StreamController<ToolUpdate> _toolController =
      StreamController<ToolUpdate>.broadcast();
  final StreamController<SettingMetadataUpdate> _settingMetadataController;
  final StreamController<SettingGroupUpdate> _settingGroupController;

  StreamSubscription<ControllerMessage>? _messageStreamSubscription;

  MachineMessageDistributor(
    this._backendParser,
    this._communicationRepository,
    this._performanceBloc,
  ) : _lineNumberController = StreamController<LineNumberUpdate>.broadcast(),
      _interpreterReadLineController = StreamController<int?>.broadcast(),
      _loadedProgramController =
          StreamController<LoadedProgramUpdate>.broadcast(),
      _machineUnitsController =
          StreamController<MachineUnitsUpdate>.broadcast(),
      _pinnedSampleController =
          StreamController<Map<String, String>>.broadcast(),
      _coordinateController = StreamController<CoordinateUpdate>.broadcast(),
      _statusController = StreamController<StatusUpdate>.broadcast(),
      _feedController = StreamController<FeedUpdate>.broadcast(),
      _spindleController = StreamController<SpindleUpdate>.broadcast(),
      _bufferStatusController =
          StreamController<BufferStatusUpdate>.broadcast(),
      _overrideController = StreamController<OverrideUpdate>.broadcast(),
      _safetyProjectionController =
          StreamController<SafetyProjectionUpdate>.broadcast(),
      _alarmController = StreamController<AlarmUpdate>.broadcast(),
      _errorController = StreamController<ErrorUpdate>.broadcast(),
      _configurationController =
          StreamController<ConfigurationUpdate>.broadcast(),
      _configurationSettingController =
          StreamController<ConfigurationSettingUpdate>.broadcast(),
      _systemInfoController = StreamController<SystemInfoUpdate>.broadcast(),
      _firmwareWelcomeController =
          StreamController<FirmwareWelcomeUpdate>.broadcast(),
      _pluginsDetectedController =
          StreamController<PluginsDetectedUpdate>.broadcast(),
      _fixtureOffsetController =
          StreamController<FixtureOffsetUpdate>.broadcast(),
      _tloOffsetController = StreamController<TloOffsetUpdate>.broadcast(),
      _codesController = StreamController<CodesUpdate>.broadcast(),
      _settingMetadataController =
          StreamController<SettingMetadataUpdate>.broadcast(),
      _settingGroupController =
          StreamController<SettingGroupUpdate>.broadcast() {
    _initializeMessageStream();
    _initializePerformanceMonitoring();
  }

  // ── Domain-typed public streams (MessageDistributor interface) ─────

  @override
  Stream<CoordinateUpdate> get coordinateUpdates =>
      _coordinateController.stream;

  @override
  Stream<StatusUpdate> get statusUpdates => _statusController.stream;

  @override
  Stream<FeedUpdate> get feedUpdates => _feedController.stream;

  @override
  Stream<SpindleUpdate> get spindleUpdates => _spindleController.stream;

  @override
  Stream<BufferStatusUpdate> get bufferStatusUpdates =>
      _bufferStatusController.stream;

  @override
  Stream<OverrideUpdate> get overrideUpdates => _overrideController.stream;

  @override
  Stream<SafetyProjectionUpdate> get safetyProjectionUpdates =>
      _safetyProjectionController.stream;

  @override
  Stream<LineNumberUpdate> get lineNumberUpdates =>
      _lineNumberController.stream;

  @override
  Stream<int?> get interpreterReadLineUpdates =>
      _interpreterReadLineController.stream;

  @override
  Stream<LoadedProgramUpdate> get loadedProgramUpdates =>
      _loadedProgramController.stream;

  @override
  Stream<MachineUnitsUpdate> get machineUnitsUpdates =>
      _machineUnitsController.stream;

  @override
  Stream<Map<String, String>> get pinnedSampleUpdates =>
      _pinnedSampleController.stream;

  @override
  Stream<AlarmUpdate> get alarmUpdates => _alarmController.stream;

  @override
  Stream<ErrorUpdate> get errorUpdates => _errorController.stream;

  @override
  Stream<ConfigurationUpdate> get configurationUpdates =>
      _configurationController.stream;

  @override
  Stream<ConfigurationSettingUpdate> get configurationSettingUpdates =>
      _configurationSettingController.stream;

  @override
  Stream<SystemInfoUpdate> get systemInfoUpdates =>
      _systemInfoController.stream;

  @override
  Stream<FirmwareWelcomeUpdate> get firmwareWelcomeUpdates =>
      _firmwareWelcomeController.stream;

  @override
  Stream<PluginsDetectedUpdate> get pluginsDetectedUpdates =>
      _pluginsDetectedController.stream;

  @override
  Stream<FixtureOffsetUpdate> get fixtureOffsetUpdates =>
      _fixtureOffsetController.stream;

  @override
  Stream<TloOffsetUpdate> get tloOffsetUpdates => _tloOffsetController.stream;

  @override
  Stream<CodesUpdate> get codesUpdates => _codesController.stream;

  @override
  Stream<FactsStaleUpdate> get factsStaleUpdates =>
      _factsStaleController.stream;

  /// Each answer arrives after every update the message that carried it
  /// set (§spec:derived-state).
  @override
  Stream<QueryAnsweredUpdate> get queryAnsweredUpdates =>
      _queryAnsweredController.stream;

  @override
  Stream<HomeCommandAnswered> get homeCommandAnswers =>
      _homeAnswerController.stream;

  @override
  Stream<ToolUpdate> get toolUpdates => _toolController.stream;

  @override
  Stream<SettingMetadataUpdate> get settingMetadataUpdates =>
      _settingMetadataController.stream;

  @override
  Stream<SettingGroupUpdate> get settingGroupUpdates =>
      _settingGroupController.stream;

  /// Initialize direct subscription to communication repository message stream
  void _initializeMessageStream() {
    _messageStreamSubscription = _communicationRepository.messageStream.listen(
      (message) {
        processRawMessage(message);
      },
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Message stream transport failure: ${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Message stream protocol failure: ${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe('Message stream command rejected: ${error.message}');
          default:
            _log.severe('Message stream error: $error');
        }
      },
    );
  }

  /// Process raw CNC message and distribute parsed results.
  void processRawMessage(ControllerMessage message) {
    // Parse via the registered backend parser (§spec:backend-seam seam) and route
    // each typed update to its stream.
    final updates = _backendParser.parse(message);

    // Track status-bearing messages for performance monitoring.
    // Derived from the parsed updates, not the raw message type —
    // LinuxCNC snapshots arrive as untyped JSON frames.
    if (updates.any((update) => update is StatusUpdate)) {
      _trackStatusMessage();
    }

    for (final update in updates) {
      _distribute(update);
    }
  }

  /// Route a domain update to its typed stream.
  void _distribute(MachineUpdate update) {
    switch (update) {
      case CoordinateUpdate():
        _coordinateController.add(update);
      case StatusUpdate():
        _statusController.add(update);
      case FeedUpdate():
        _feedController.add(update);
      case SpindleUpdate():
        _spindleController.add(update);
      case BufferStatusUpdate():
        _bufferStatusController.add(update);
      case OverrideUpdate():
        _overrideController.add(update);
      case SafetyProjectionUpdate():
        _safetyProjectionController.add(update);
      case LineNumberUpdate():
        _lineNumberController.add(update);
      case InterpreterReadLineUpdate():
        _interpreterReadLineController.add(update.readLine);
      case LoadedProgramUpdate():
        _loadedProgramController.add(update);
      case MachineUnitsUpdate():
        _machineUnitsController.add(update);
      case PinnedSampleUpdate():
        _pinnedSampleController.add(update.values);
      case AlarmUpdate():
        _alarmController.add(update);
      case ErrorUpdate():
        _errorController.add(update);
      case ConfigurationUpdate():
        _configurationController.add(update);
      case ConfigurationSettingUpdate():
        _configurationSettingController.add(update);
      case SystemInfoUpdate():
        _systemInfoController.add(update);
      case FirmwareWelcomeUpdate():
        _firmwareWelcomeController.add(update);
      case PluginsDetectedUpdate():
        _pluginsDetectedController.add(update);
      case FixtureOffsetUpdate():
        _fixtureOffsetController.add(update);
      case TloOffsetUpdate():
        _tloOffsetController.add(update);
      case CodesUpdate():
        _codesController.add(update);
      case FactsStaleUpdate():
        _factsStaleController.add(update);
      case QueryAnsweredUpdate():
        // An answer says every line of it has arrived, and a listener reads
        // the facts those lines set. Each stream delivers its events in
        // turn with the others', so an answer added now would reach its
        // listeners after the first of the offsets its message carried
        // and before the rest. A timer runs once every one has.
        Timer.run(() {
          if (!_queryAnsweredController.isClosed) {
            _queryAnsweredController.add(update);
          }
        });
      case HomeCommandAnswered():
        _homeAnswerController.add(update);
      case ToolUpdate():
        _toolController.add(update);
      case SettingMetadataUpdate():
        _settingMetadataController.add(update);
      case SettingGroupUpdate():
        _settingGroupController.add(update);
      // Recorded at fine level: a parser reports every line it has no
      // mapping for, and some of those are routine traffic that other
      // services read from the raw stream.
      case UnrecognizedMessageUpdate(:final content):
        _log.fine(() => 'Unrecognized controller message: $content');
      default:
        _log.warning('No stream for update type ${update.runtimeType}');
    }
  }

  // ── Performance monitoring ────────────────────────────────────────

  /// Initialize performance monitoring
  void _initializePerformanceMonitoring() {
    try {
      _performanceBloc.registerSource(const CommunicationSource());
    } on Exception catch (e) {
      _log.severe(
        'Failed to register communication performance source in distributor',
        e,
      );
    }
  }

  /// Track received status message for performance monitoring
  void _trackStatusMessage() {
    try {
      _performanceBloc.recordEvent(const CommunicationSource());
    } on Exception catch (e) {
      _log.severe(
        'Failed to record communication performance event in distributor',
        e,
      );
    }
  }

  /// Close the distributor and clean up resources
  void dispose() {
    _messageStreamSubscription?.cancel();
    _messageStreamSubscription = null;
    _lineNumberController.close();
    _interpreterReadLineController.close();
    _loadedProgramController.close();
    _machineUnitsController.close();
    _pinnedSampleController.close();
    _coordinateController.close();
    _statusController.close();
    _feedController.close();
    _spindleController.close();
    _bufferStatusController.close();
    _overrideController.close();
    _safetyProjectionController.close();
    _alarmController.close();
    _errorController.close();
    _configurationController.close();
    _configurationSettingController.close();
    _systemInfoController.close();
    _firmwareWelcomeController.close();
    _pluginsDetectedController.close();
    _fixtureOffsetController.close();
    _tloOffsetController.close();
    _codesController.close();
    _factsStaleController.close();
    _queryAnsweredController.close();
    _homeAnswerController.close();
    _toolController.close();
    _settingMetadataController.close();
    _settingGroupController.close();
  }
}
