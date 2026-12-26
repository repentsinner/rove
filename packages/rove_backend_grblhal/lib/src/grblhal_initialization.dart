import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    hide
        Result,
        MachineStatus,
        MachineStatusCommandAccess,
        MachineConfiguration,
        SettingMetadata,
        SettingGroup,
        SettingDataType,
        SpindleState,
        FeedState,
        ActiveCodes,
        ConfigurationSetting,
        SettingMetadataResult,
        SettingGroupMetadataResult;
import 'package:logging/logging.dart';

import 'grblhal_initialization_tasks.dart';
import 'grblhal_state_adapter.dart';

/// The grblHAL initialization sequence for one connection
/// (§spec:backend-seam, §spec:system-lifecycle).
///
/// The sequence asks the controller for its setting and alarm metadata,
/// sets the status report mask, and asks for its settings and its build
/// info. It lives in the grblHAL backend because every step is grblHAL
/// wire behaviour. The metadata requests go before the settings request
/// so the settings arrive with their descriptions known.
///
/// **When the controller answers.** grblHAL's `system.c` refuses the
/// settings dump (`$$`) with error 8 while a cycle runs or holds, and a
/// setting write (`$10=`) in every state but Idle, Alarm, E-stop, and
/// Check. It answers the metadata and build info queries in every state,
/// a critical alarm included. Its `protocol.c` stops reading lines while
/// a hold, an open door, a tool change, or a homing cycle suspends the
/// main loop, and runs the lines it was sent when that state ends. So the
/// queries are sent while the last reported status accepts them
/// ([_acceptsQueries]): Idle, Check, and Alarm, the emergency stop
/// included, which grblHAL reports as an alarm.
///
/// **The facts.** The configuration is owed until the sequence is
/// answered. The queries are *in flight* from the moment they are sent
/// until one of four things ends that:
///
/// - The answers complete the sequence.
/// - The controller refused: the answer to the last query arrived with
///   no setting before it. The status that prompted the send was out of
///   date, so the queries wait for a newer report.
/// - The controller restarted and printed its banner, which empties its
///   line buffer.
/// - The answer timeout ran out while the controller reported a status
///   that accepts the queries.
///
/// A status that refuses the queries does not end it. The controller
/// handles lines in the order it received them, so queries sent at rest
/// are answered ahead of the motion that follows, and queries it left
/// unread are answered when it reads them.
///
/// **The derivation.** [_evaluate] sends the queries when they are owed,
/// none are in flight, the status accepts them, and the attempts are not
/// used up. It runs on every status report and whenever a fact above
/// changes, so no transition has to be caught as it happens
/// (§spec:derived-state). It also hands over the condition tasks as one
/// set, derived from the facts and the time the clock reads, so each task
/// stands only while its condition holds. A wake-up timer runs it when a
/// deadline passes. Status polling does not wait for any of it; the
/// application starts polling when the link opens.
///
/// **Completion.** The controller answers lines in order and the build
/// info query is the last of the sequence, so its answer (`[VER:`)
/// arriving while the queries are in flight, after at least one setting,
/// means the sequence was answered. Completion does not depend on which
/// settings the answers held.
///
/// **For the session.** The initialization listens for as long as the
/// link is open. The configuration is owed while the status report mask
/// is not confirmed to hold every field Rove requires: a mask read that
/// lacks one is written again, and a restart leaves the mask unconfirmed
/// until it is read again. A restart does not reload the `$` settings
/// (`grbllib.c` calls `settings_init` once, before its reset loop), so
/// the settings are not asked for again (§spec:derived-state).
final _log = Logger('GrblHalInitialization');

class GrblHalInitialization implements ControllerInitialization {
  /// grblHAL setting `$10`: the status report mask.
  static const int _statusReportMaskSetting = 10;

  /// grblHAL setting `$307`: the WebSocket port.
  static const int _webSocketPortSetting = 307;

  /// Status report mask bits 0 to 8: positions, buffer state, line
  /// numbers, feed and speed, pin state, work offset, overrides, probe
  /// coordinates, and sync on a work offset change.
  static const int _coreStatusReportFields = 0x1FF;

  /// Status report mask bit 10: the alarm code in the state field
  /// (`Alarm:N`), the source the app reads it from (§spec:alarm-context).
  static const int _alarmSubstateField = 1 << 10;

  /// The status report mask the connect sequence writes, and the one a
  /// read shall show for the configuration to hold.
  static const int statusReportMask =
      _coreStatusReportFields | _alarmSubstateField;

  /// The status report mask the controller last reported since it
  /// started, null when it has not reported one. The sequence's settings
  /// dump reports it at connect.
  int? _reportedMask;

  /// Whether a read of the mask, or a rewrite and its read-back, is on its
  /// way and not yet answered.
  bool _maskRequestInFlight = false;

  /// Reads and rewrites of the mask since it last held or the controller
  /// restarted.
  int _maskAttempts = 0;

  /// Ends a mask request the controller does not answer.
  Timer? _maskAnswerTimeout;

  /// Whether the controller restarted since the mask was last read. The
  /// sequence writes the mask at connect, and its answers stand for it
  /// whichever settings they held. After a restart only a read confirms
  /// it.
  bool _maskReadOwed = false;

  /// Whether the mask is taken to hold every field Rove requires.
  bool get _statusMaskHolds {
    final mask = _reportedMask;
    if (mask == null) return !_maskReadOwed;
    return (mask & statusReportMask) == statusReportMask;
  }

  /// The completion last passed on through [_onProgress].
  bool _reportedComplete = false;

  final UserTasksRepository _userTasksRepository;
  final CommunicationRepository _communicationRepository;
  final SettingsRepository _settingsRepository;
  final AlarmErrorMetadataRepository _alarmErrorRepository;
  final GrblMessageParser _messageParser;

  /// How long the controller has to show it runs grblHAL, by its banner
  /// or a status report, before the "not a grblHAL system" task holds.
  static const Duration detectionTimeout = Duration(seconds: 5);

  /// How long a start-up banner may go without a status report after it
  /// before the "firmware unresponsive" task holds.
  static const Duration firmwareResponseTimeout = Duration(seconds: 10);

  /// Reads the time the condition tasks are derived at. It defaults to a
  /// monotonic clock ([_monotonicClock]).
  final DateTime Function() _clock;

  // State tracking
  /// Wakes [_evaluate] when detection becomes overdue. It decides nothing.
  Timer? _detectionWakeUp;
  Timer? _initializationTimeout;

  /// Wakes [_evaluate] when a banner's status report becomes overdue. It
  /// decides nothing.
  Timer? _firmwareResponseWakeUp;

  // Message stream subscription
  StreamSubscription<dynamic>? _messageSubscription;

  // Initialization state
  bool _grblHalDetected = false;

  /// How long the controller has to answer the queries while it reports
  /// a status that accepts them.
  static const Duration answerTimeout = Duration(seconds: 15);

  /// How many times the queries are sent to a controller that reports an
  /// accepting status and does not answer them. A status that refuses
  /// them, or a controller restart, begins the count again.
  static const int _maxAttempts = 3;

  /// The status the controller last reported, seeded by the connection
  /// handshake.
  MachineStatus _status = MachineStatus.unknown;

  /// Whether the queries are in flight: sent, and neither answered,
  /// refused, lost to a restart, nor timed out.
  bool _queriesInFlight = false;

  /// How many times the queries were sent since the controller last
  /// reported a refusing status or restarted.
  int _attempts = 0;

  /// Whether a setting arrived while the queries were in flight.
  bool _settingsAnswered = false;

  /// Whether the controller refused queries sent on [_status], which
  /// shows that report was out of date. The next report ends it.
  bool _statusOutOfDate = false;

  /// Whether the answer to the last query of the sequence arrived while
  /// the queries were in flight, after a setting.
  bool _sequenceAnswered = false;

  /// Runs from the sending of the queries, for the log line that records
  /// how long the controller took to answer them.
  final Stopwatch _sinceQueriesSent = Stopwatch();

  /// Told when [isComplete] or [isCommandGated] changes
  /// ([ControllerInitializer.start]).
  final void Function()? _onProgress;

  /// The gate value last passed on through [_onProgress].
  bool _reportedCommandGated = false;

  /// When this initialization started, null before it has.
  DateTime? _startedAt;

  /// When the controller last printed its start-up banner, while no
  /// status report has followed it.
  DateTime? _bannerUnansweredSince;

  /// Whether a status report arrived during this initialization.
  bool _statusReported = false;
  int _configMessagesReceived = 0;
  bool _initializationComplete = false;

  /// grblHAL $307 (WebSocket port) value, as the controller last reported
  /// it. Null when $307 was not received (older firmware without
  /// networking).
  int? _configuredWebSocketPort;

  /// The port the link is open on, null until the configuration is loaded
  /// and the connection has reported its address.
  int? _linkPort;

  /// The settings received when the queries last went unanswered, while
  /// neither an answered sequence nor a restart has followed. Null when no
  /// flight timed out.
  int? _timedOutWithSettings;

  /// Whether the link's address was asked for since the start.
  bool _linkPortRead = false;

  /// Counts the starts, so an address read for one start is not taken by
  /// the next.
  int _starts = 0;

  GrblHalInitialization(
    this._userTasksRepository,
    this._communicationRepository,
    this._settingsRepository,
    this._alarmErrorRepository,
    this._messageParser, {
    void Function()? onProgress,
    DateTime Function()? clock,
  }) : _onProgress = onProgress,
       _clock = clock ?? _monotonicClock();

  /// Starts the initialization on a controller the connection handshake
  /// saw in [initialStatus].
  ///
  /// The queries go out at once when the controller accepts them, and
  /// otherwise when a later status report shows that it does.
  void startInitializationProcess({required MachineStatus initialStatus}) {
    _resetInitializationState();
    _starts++;

    // Subscribe to messages directly
    _subscribeToMessages();
    final startedAt = _startedAt = _clock();
    // Detection cancels the wake-up, so one that comes due found none.
    _wakeAt(
      startedAt.add(detectionTimeout),
      (timer) => _detectionWakeUp = timer,
      () {
        _log.severe('grblHAL not detected within timeout');
        _evaluate();
      },
    );

    _status = initialStatus;
    _reportedCommandGated = isCommandGated;
    // One complete report gives every field at once, the alarm code
    // included; a poll report gives only what the report mask allows.
    _send(const CompleteReportCommand());
    _evaluate();
  }

  /// Whether the controller answers the initialization queries in
  /// [status]. A status the app cannot name is asked, because nothing
  /// says it refuses. An alarm is asked: grblHAL answers every query of
  /// the sequence in alarm, so a machine that connects in alarm loads its
  /// settings at once.
  static bool _acceptsQueries(MachineStatus status) => switch (status) {
    .idle || .check || .unknown || .alarm || .error => true,
    .running ||
    .jogging ||
    .homing ||
    .hold ||
    .paused ||
    .door ||
    .sleep ||
    .tool => false,
  };

  /// Brings the queries, the answer timeout, and the deferral task in
  /// line with the facts.
  void _evaluate() {
    if (!_initializationComplete) {
      final accepting = _acceptsQueries(_status);

      // A refusing status accounts for whatever failed before it, so
      // the next accepting status begins with every attempt.
      if (!accepting && !_queriesInFlight) _attempts = 0;

      if (accepting &&
          !_queriesInFlight &&
          !_statusOutOfDate &&
          _attempts < _maxAttempts) {
        _attempts++;
        _queriesInFlight = true;
        _settingsAnswered = false;
        _sequenceAnswered = false;
        _sinceQueriesSent
          ..reset()
          ..start();
        _log.info(
          'Sending initialization queries '
          '(status: $_status, attempt: $_attempts)',
        );
        executeInitializationSequence();
      }
    }
    // The timeout measures a controller that could answer. Queries a
    // refusing state leaves unread are answered when it ends, and an
    // answered sequence leaves none in flight.
    if (_queriesInFlight && _acceptsQueries(_status)) {
      _initializationTimeout ??= Timer(answerTimeout, _onAnswerTimeout);
    } else {
      _cancelInitializationTimeout();
    }
    if (_initializationComplete &&
        !_statusMaskHolds &&
        !_maskRequestInFlight &&
        _acceptsQueries(_status) &&
        _maskAttempts < _maxAttempts) {
      _requestStatusMask();
    }
    final now = _clock();
    _userTasksRepository.replaceConditionTasks(.machineInitialization, [
      ?_deferralTask(),
      ?_statusMaskTask(),
      ?_notGrblHalTask(now),
      ?_firmwareUnresponsiveTask(now),
      ?_timeoutTask(),
      ?_portAdvisoryTask(),
    ]);

    final gated = isCommandGated;
    final complete = isComplete;
    if (gated != _reportedCommandGated || complete != _reportedComplete) {
      _reportedCommandGated = gated;
      _reportedComplete = complete;
      _onProgress?.call();
    }
  }

  /// Reads the status report mask, writing it first when the last read
  /// lacked a field. A mask not read since the controller started is only
  /// read: a restart leaves the settings as they were.
  void _requestStatusMask() {
    _maskAttempts++;
    _maskRequestInFlight = true;
    _maskAnswerTimeout?.cancel();
    _maskAnswerTimeout = Timer(answerTimeout, _onMaskAnswerTimeout);
    if (_reportedMask != null) {
      _log.warning(
        'Status report mask rewritten (attempt: $_maskAttempts, '
        'reported: $_reportedMask, required: $statusReportMask)',
      );
      _send(
        const SettingUpdateCommand(
          settingNumber: _statusReportMaskSetting,
          value: '$statusReportMask',
        ),
      );
    } else {
      _log.info('Status report mask read (attempt: $_maskAttempts)');
    }
    _send(const SettingQueryCommand(_statusReportMaskSetting));
  }

  void _onMaskAnswerTimeout() {
    _maskAnswerTimeout = null;
    _maskRequestInFlight = false;
    _log.warning('Status report mask unanswered (attempt: $_maskAttempts)');
    _evaluate();
  }

  /// Takes the status report mask the controller reported. A mask that
  /// lacks a field Rove requires withholds the features that read it, by
  /// owing the configuration until a read shows the mask holds.
  void _onStatusMaskReported(String value) {
    _maskRequestInFlight = false;
    _maskAnswerTimeout?.cancel();
    _maskAnswerTimeout = null;
    final held = _statusMaskHolds;
    // A value that is not a number holds no field.
    _reportedMask = int.tryParse(value) ?? 0;
    _maskReadOwed = false;
    final holds = _statusMaskHolds;
    if (holds != held || !holds) {
      _log.warning(
        holds
            ? 'Status report mask holds (reported: $value)'
            : 'Status report mask lacks fields (reported: $value, '
                  'required: $statusReportMask)',
      );
    }
    if (holds) _maskAttempts = 0;
    _evaluate();
  }

  /// Returns the task that says why jogging and programs wait on the
  /// mask, once the attempts to confirm it are used up. Its action
  /// restarts the controller, which restores the attempts.
  UserTask? _statusMaskTask() {
    if (!_initializationComplete ||
        _statusMaskHolds ||
        _maskRequestInFlight ||
        _maskAttempts < _maxAttempts) {
      return null;
    }
    return GrblHalInitializationTasks.statusReportMaskUnconfirmed(
      reportedMask: _reportedMask,
      requiredMask: statusReportMask,
    );
  }

  /// Returns the task that says the controller left the queries
  /// unanswered, from the timeout until the sequence is answered or the
  /// controller restarts.
  UserTask? _timeoutTask() {
    final settings = _timedOutWithSettings;
    if (settings == null) return null;
    return GrblHalInitializationTasks.machineInitializationTimeout(
      configMessagesReceived: settings,
      timeout: answerTimeout,
    );
  }

  /// Returns the advisory that the link is open on another port than the
  /// controller's `$307` names, once the configuration is loaded.
  UserTask? _portAdvisoryTask() {
    final configuredPort = _configuredWebSocketPort;
    final linkPort = _linkPort;
    if (!_initializationComplete ||
        configuredPort == null ||
        linkPort == null ||
        linkPort == configuredPort) {
      return null;
    }
    return GrblHalInitializationTasks.nonstandardPortAdvisory(
      connectedPort: linkPort,
      configuredPort: configuredPort,
    );
  }

  /// Returns the task that says the controller does not run grblHAL,
  /// while it has shown neither a grblHAL banner nor a status report
  /// within [detectionTimeout] of the start, at [now].
  UserTask? _notGrblHalTask(DateTime now) {
    final startedAt = _startedAt;
    if (_grblHalDetected || startedAt == null) return null;
    if (now.difference(startedAt) < detectionTimeout) return null;
    return GrblHalInitializationTasks.machineInitializationNotGrblHalSystem(
      timeout: detectionTimeout,
    );
  }

  /// Returns the task that says the firmware is hung, while grblHAL's last
  /// start-up banner has gone [firmwareResponseTimeout] without a status
  /// report after it, at [now]. A controller not yet shown to run grblHAL
  /// has the "not a grblHAL system" task instead.
  UserTask? _firmwareUnresponsiveTask(DateTime now) {
    final bannerAt = _bannerUnansweredSince;
    if (!_grblHalDetected || bannerAt == null) return null;
    if (now.difference(bannerAt) < firmwareResponseTimeout) return null;
    return GrblHalInitializationTasks.machineInitializationFirmwareUnresponsive();
  }

  /// Ends the flight of queries the controller did not answer in time
  /// and reports it. [_evaluate] sends them again while attempts remain.
  void _onAnswerTimeout() {
    _initializationTimeout = null;
    _queriesInFlight = false;
    _log.severe(
      'Initialization queries unanswered '
      '(attempt: $_attempts, configMessages: $_configMessagesReceived)',
    );
    _timedOutWithSettings = _configMessagesReceived;
    _evaluate();
  }

  /// Handles the controller's start-up banner. A restart empties its
  /// line buffer, so queries in flight are lost, and a fresh controller
  /// is asked afresh.
  ///
  /// A restart after completion resets the modal state, the tool, the
  /// tool length offset, and possibly G92. It leaves the settings as they
  /// were, so only the mask is read again, and the configuration is owed
  /// until it is (§spec:derived-state).
  ///
  /// A restart also ends the alarm the backend parser held the code of.
  /// The complete report gives the code of any alarm the controller
  /// starts in, which a poll omits (§spec:alarm-context).
  void _onControllerStarted() {
    _send(const CompleteReportCommand());
    if (_initializationComplete) {
      _log.info('Controller restarted after initialization');
      _maskReadOwed = true;
    }
    _reportedMask = null;
    _maskRequestInFlight = false;
    _maskAttempts = 0;
    _maskAnswerTimeout?.cancel();
    _maskAnswerTimeout = null;
    _queriesInFlight = false;
    _attempts = 0;
    _timedOutWithSettings = null;
    _cancelInitializationTimeout();
    _evaluate();
  }

  /// Sends the queries of the sequence, in the order the controller
  /// answers them. The build info query goes last: its answer marks the
  /// end of the sequence.
  void executeInitializationSequence() {
    // Request all context information through appropriate repositories
    _settingsRepository.requestMetadata();
    _settingsRepository.requestGroups();
    _alarmErrorRepository.requestAlarmMetadata();
    _alarmErrorRepository.requestErrorMetadata();

    // Enable the status report fields the app reads.
    _send(
      const SettingUpdateCommand(
        settingNumber: _statusReportMaskSetting,
        value: '$statusReportMask',
      ),
    );

    // Request current machine configuration
    _send(const SettingsRequestCommand());

    // Request build info and plugins to detect board capabilities
    _send(const BuildInfoRequestCommand());
  }

  /// Send one query of the sequence. A query the connection refuses or
  /// fails to send is logged and the sequence carries on: the completion
  /// predicate and the initialization timeout decide the outcome.
  void _send(MachineCommand command) {
    unawaited(
      _communicationRepository
          .sendCommand(command)
          .then(
            (sent) {
              if (!sent) {
                _log.warning('Initialization query not sent: $command');
              }
            },
            onError: (Object error) {
              _log.severe('Initialization query failed: $command', error);
            },
          ),
    );
  }

  /// Notify that grblHAL was detected, by its banner or a status report.
  /// The caller runs [_evaluate] after it, which withdraws the "not a
  /// grblHAL system" task.
  void notifyGrblHalDetected() {
    _grblHalDetected = true;
    _detectionWakeUp?.cancel();
    _detectionWakeUp = null;
  }

  /// Notify that the firmware printed its start-up banner. A status
  /// report is owed after it.
  void notifyFirmwareWelcomeReceived() {
    final bannerAt = _bannerUnansweredSince = _clock();
    _firmwareResponseWakeUp?.cancel();
    // A status report cancels the wake-up, so one that comes due found
    // none.
    _wakeAt(
      bannerAt.add(firmwareResponseTimeout),
      (timer) => _firmwareResponseWakeUp = timer,
      () {
        _log.warning('Firmware unresponsive detected');
        _evaluate();
      },
    );
  }

  /// Runs [onDue] once the clock reaches [deadline], holding each timer
  /// through [hold] so its owner can cancel it. A timer that fires while
  /// the clock reads short of the deadline waits again for the rest.
  void _wakeAt(
    DateTime deadline,
    void Function(Timer timer) hold,
    void Function() onDue,
  ) {
    final remaining = deadline.difference(_clock());
    hold(
      Timer(remaining.isNegative ? Duration.zero : remaining, () {
        if (_clock().isBefore(deadline)) {
          _wakeAt(deadline, hold, onDue);
        } else {
          onDue();
        }
      }),
    );
  }

  /// Returns a clock that reads the time at its creation plus the time a
  /// [Stopwatch] measured since, so a wall clock stepped back or forward
  /// does not move a deadline.
  static DateTime Function() _monotonicClock() {
    final origin = DateTime.now();
    final elapsed = Stopwatch()..start();
    return () => origin.add(elapsed.elapsed);
  }

  /// Notify that a setting arrived. One that arrives while the queries
  /// are in flight shows the settings query was answered, not refused.
  void notifyConfigurationMessageReceived() {
    _configMessagesReceived++;
    if (_queriesInFlight) _settingsAnswered = true;
  }

  /// Notify that the controller answered the build info query, the
  /// last of the sequence.
  ///
  /// An answer that arrives while no queries are in flight belongs to
  /// another sender's query and is ignored. One that arrives with no
  /// setting before it shows the controller refused the settings query:
  /// the status that prompted the send was out of date, so the flight
  /// ends and the queries go again when the status allows.
  void notifyBuildInfoReceived() {
    if (!_queriesInFlight) return;
    if (!_settingsAnswered) {
      _log.info('Initialization queries refused (status: $_status)');
      _queriesInFlight = false;
      _statusOutOfDate = true;
      _evaluate();
      return;
    }
    _sequenceAnswered = true;
    _checkInitializationProgress();
  }

  /// Notify that a status message was received. It answers any banner
  /// before it.
  void notifyStatusMessageReceived() {
    _statusReported = true;
    _bannerUnansweredSince = null;
    _firmwareResponseWakeUp?.cancel();
    _firmwareResponseWakeUp = null;
    _evaluate();
    _checkInitializationProgress();
  }

  /// Returns the one task that tells the operator why the settings are
  /// not loaded, or null when the controller accepts the queries.
  ///
  /// Every status that refuses the queries has a task, so the operator is
  /// never refused without a reason. An alarm accepts them, so its task is
  /// the machine state's alarm task alone (§spec:derived-state).
  UserTask? _deferralTask() {
    if (!isCommandGated) return null;
    return switch (_status) {
      .idle || .check || .unknown || .alarm || .error => null,
      .door => GrblHalInitializationTasks.machineInitializationDoorOpen(),
      .sleep => GrblHalInitializationTasks.machineInitializationSleep(),
      .hold ||
      .paused => GrblHalInitializationTasks.machineInitializationHoldState(),
      .tool => GrblHalInitializationTasks.machineInitializationToolChange(),
      .running ||
      .jogging ||
      .homing => GrblHalInitializationTasks.machineInitializationMoving(),
    };
  }

  @override
  bool get isComplete => _initializationComplete && _statusMaskHolds;

  @override
  bool get isCommandGated => !isComplete && !_acceptsQueries(_status);

  /// Subscribe to communication repository messages for initialization tracking
  void _subscribeToMessages() {
    _unsubscribeFromMessages();

    _messageSubscription = _communicationRepository.messageStream.listen(
      (message) => _processInitializationMessage(message),
      onError: (Object error) {
        switch (error) {
          case TransportFailure():
            _log.severe(
              'Init message stream transport failure: '
              '${error.message}',
              error.cause,
            );
          case ProtocolFailure():
            _log.severe(
              'Init message stream protocol failure: '
              '${error.message}',
              error.cause,
            );
          case CommandRejection():
            _log.severe(
              'Init message stream command rejected: ${error.message}',
            );
          default:
            _log.severe('Init message stream error: $error');
        }
      },
    );
  }

  /// Unsubscribe from message stream
  void _unsubscribeFromMessages() {
    _messageSubscription?.cancel();
    _messageSubscription = null;
  }

  /// Process messages for initialization tracking
  /// Handles only initialization-critical messages
  void _processInitializationMessage(ControllerMessage message) {
    // Parse message using domain parser
    final parseResult = _messageParser.parseMessage(content: message.content);

    if (parseResult.isFailure) {
      return; // Ignore parsing failures
    }

    final grblMessageResult = parseResult.value;

    // Handle ONLY initialization-critical message types
    switch (grblMessageResult.type) {
      case GrblMessageResultType.grblHalDetected:
        notifyGrblHalDetected();
        notifyFirmwareWelcomeReceived();
        _onControllerStarted();
        break;

      case GrblMessageResultType.configurationReceived:
        // Aggregate MachineConfiguration — counts toward init progress
        notifyConfigurationMessageReceived();
        break;

      case GrblMessageResultType.configurationSettingReceived:
        if (grblMessageResult is ConfigurationSettingResult) {
          final setting = grblMessageResult.settingNumber;
          // Capture $307 (WebSocket port) for port advisory check
          if (setting == _webSocketPortSetting) {
            _configuredWebSocketPort = int.tryParse(grblMessageResult.value);
          }
          notifyConfigurationMessageReceived();
          if (setting == _webSocketPortSetting) {
            _readLinkPortWhenCompared();
            _evaluate();
          }
          if (setting == _statusReportMaskSetting) {
            _onStatusMaskReported(grblMessageResult.value);
          }
        }
        break;

      case GrblMessageResultType.firmwareWelcomeReceived:
        notifyFirmwareWelcomeReceived();
        _onControllerStarted();
        break;

      case GrblMessageResultType.statusUpdate:
        // A valid status report proves grblHAL is running — trigger
        // detection even without a welcome banner (e.g. reconnecting
        // to a controller in Hold state that won't re-send the banner).
        if (!_grblHalDetected) {
          notifyGrblHalDetected();
        }
        if (grblMessageResult is StatusUpdateResult) {
          final status = GrblhalStateAdapter.toDomainStatus(
            grblMessageResult.status,
          );
          _status = status;
          _statusOutOfDate = false;
        }
        notifyStatusMessageReceived();
        break;

      // Ignore all other message types - they're handled by focused cubits
      case GrblMessageResultType.coordinatesUpdate:
      case GrblMessageResultType.spindleUpdate:
      case GrblMessageResultType.feedUpdate:
      case GrblMessageResultType.codesUpdate:
      case GrblMessageResultType.alarmAdded:
      case GrblMessageResultType.alarmConditionAdded:
      case GrblMessageResultType.errorAdded:
      case GrblMessageResultType.errorConditionAdded:
      case GrblMessageResultType.infoUpdate:
        if (GrblMessagePrefix.version.matches(grblMessageResult.rawString)) {
          notifyBuildInfoReceived();
        }
        break;

      case GrblMessageResultType.settingMetadata:
      case GrblMessageResultType.settingGroupMetadata:
      case GrblMessageResultType.pluginsDetected:
      case GrblMessageResultType.bufferStatusUpdate:
      case GrblMessageResultType.bufferConfigurationUpdate:
      case GrblMessageResultType.capabilitiesUpdate:
      case GrblMessageResultType.overrideUpdate:
      case GrblMessageResultType.feedbackMessage:
      case GrblMessageResultType.gCodeState:
      case GrblMessageResultType.probeResult:
      case GrblMessageResultType.fixtureOffsetReceived:
      case GrblMessageResultType.tloOffsetReceived:
      case GrblMessageResultType.acknowledgment:
      case GrblMessageResultType.unknown:
        break;
    }
  }

  /// Reset initialization state
  void _resetInitializationState() {
    _grblHalDetected = false;
    _status = MachineStatus.unknown;
    _queriesInFlight = false;
    _attempts = 0;
    _settingsAnswered = false;
    _statusOutOfDate = false;
    _startedAt = null;
    _bannerUnansweredSince = null;
    _statusReported = false;
    _configMessagesReceived = 0;
    _initializationComplete = false;
    _sequenceAnswered = false;
    _reportedCommandGated = false;
    _reportedComplete = false;
    _reportedMask = null;
    _maskReadOwed = false;
    _maskRequestInFlight = false;
    _maskAttempts = 0;
    _configuredWebSocketPort = null;
    _linkPort = null;
    _linkPortRead = false;
    _timedOutWithSettings = null;

    _cancelAllTimers();
    _unsubscribeFromMessages();
  }

  /// Cancel initialization timeout
  void _cancelInitializationTimeout() {
    _initializationTimeout?.cancel();
    _initializationTimeout = null;
  }

  /// Check if initialization progress is sufficient to complete
  void _checkInitializationProgress() {
    if (_initializationComplete) {
      return; // Already complete
    }

    if (_statusReported && _sequenceAnswered) {
      _initializationComplete = true;
      // The answers end the flight, so no answer is waited for.
      _queriesInFlight = false;
      _sinceQueriesSent.stop();
      _log.info(
        'Initialization complete '
        '(elapsedMs: ${_sinceQueriesSent.elapsedMilliseconds}, '
        'configMessages: $_configMessagesReceived)',
      );
      // A timeout on an earlier attempt no longer holds.
      _timedOutWithSettings = null;
      // The initialization keeps listening: a restart or a drifted
      // status report mask owes the configuration again.
      _evaluate();
      _readLinkPortWhenCompared();
    }
  }

  /// Reads the port the link is open on, once, when the port advisory
  /// first compares it: the configuration is loaded and names a `$307`.
  /// The link's address holds for the whole link.
  void _readLinkPortWhenCompared() {
    if (!_initializationComplete ||
        _configuredWebSocketPort == null ||
        _linkPortRead) {
      return;
    }
    _linkPortRead = true;
    final start = _starts;
    unawaited(
      _communicationRepository.getConnectionUrl().then((url) {
        if (start != _starts || _messageSubscription == null) return;
        _linkPort = url == null ? null : _parsePort(url);
        _evaluate();
      }),
    );
  }

  /// Parse the port from a WebSocket URL.
  ///
  /// Returns the explicit port when present, or the protocol default
  /// (443 for wss://, 80 for ws://) when omitted.
  static int? _parsePort(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;

    if (uri.hasPort) return uri.port;

    // Uri.port returns 0 when no port is specified — use protocol default
    return uri.scheme == 'wss' ? 443 : 80;
  }

  /// Cancel all active timers
  void _cancelAllTimers() {
    _maskAnswerTimeout?.cancel();
    _maskAnswerTimeout = null;
    _detectionWakeUp?.cancel();
    _detectionWakeUp = null;
    _cancelInitializationTimeout();
    _firmwareResponseWakeUp?.cancel();
    _firmwareResponseWakeUp = null;
  }

  /// Hands over an empty set, since none of the conditions outlive the
  /// link.
  @override
  void dispose() {
    _cancelAllTimers();
    _unsubscribeFromMessages();
    _userTasksRepository.replaceConditionTasks(
      .machineInitialization,
      const [],
    );
  }
}
