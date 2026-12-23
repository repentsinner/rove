@Tags(['hardware'])
library;

import 'dart:async';
import 'dart:io';

import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblStringMessage, GrblStringMessageType;
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show GCodeProcessor;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/rove_infrastructure.dart';
import 'package:rove_infrastructure/src/backends/session_message_plane.dart';
import 'package:rove_infrastructure/src/backends/session_optional_members.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:rove_backend_grblhal/src/check_mode_streaming_service.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:test/test.dart';

import '../utils/test_mocks.dart';
import 'controller_test_fixture.dart';
import 'live_app_stack.dart';
import '../utils/test_backends.dart';

/// The grblHAL error for a feed move with no feed rate set.
const int _undefinedFeedRate = 22;

/// The grblHAL error for a word repeated in one line.
const int _repeatedWord = 25;

/// A program with two lines the controller refuses for different reasons,
/// each followed by one it accepts. Without the held error cleared, every
/// line after the first refusal would repeat its code.
const List<String> _program = [
  'G21',
  'G90',
  'G1 X-2',
  'G0 X-1',
  'G0 X-1 X-2',
  'G0 X-2',
];

/// The grblHAL error for an arc whose radius cannot reach its end point.
const int _arcRadiusInvalid = 34;

/// A program, moving nothing, with two lines the controller refuses for
/// different reasons: a repeated word on file line 3 and an arc too small
/// for its end point on file line 5. Each is followed by a line it accepts.
/// Every refusal blocks a start, whatever its code.
const String _appProgram =
    'G21\nG90\nS1000 S2000\nG91 G0 X0\nG2 X10 Y0 R1 F100\nG90 G4 P0\n';

/// The 0-based file lines of the refused lines, and their codes.
const List<(int, int)> _appFindings = [
  (2, _repeatedWord),
  (4, _arcRadiusInvalid),
];

/// A program the controller accepts, moving nothing. It names its own
/// units, millimetres, and sets no work coordinate system.
const String _passingProgram = 'G21\nG90\nG91 G0 X0\nG90 G4 P0\n';

/// The modal state the operator left the controller in, none of it the
/// controller's default: a work coordinate system, units, distance mode,
/// plane, feed mode and retract mode. [_defaultModes] puts the defaults
/// back for the next test.
const List<String> _operatorModeWords = [
  'G55',
  'G20',
  'G91',
  'G18',
  'G93',
  'G99',
];
const String _operatorModes = 'G55 G20 G91 G18 G93 G99';
const String _defaultModes = 'G54 G21 G90 G17 G94 G98';

/// How long the validation of the program may take, check-mode entry and
/// the reset on exit included.
const Duration _verdictTimeout = Duration(seconds: 30);

/// How long the controller is watched after the verdict for a validation
/// that starts again.
const Duration _settledFor = Duration(seconds: 3);

/// Lines in a program long enough that a reset lands while check mode
/// still streams it.
const int _longProgramLines = 20000;

/// How long the controller may take to report itself idle.
const Duration _idleTimeout = Duration(seconds: 10);

/// How long a validation may take to end after the controller restarts.
const Duration _abandonTimeout = Duration(seconds: 3);

/// How long a reset may take to reach the controller. A board reads it at
/// once. The sim reads it only after the lines queued ahead of it, at the
/// rate its main loop takes input (sim/grblhal/README.md), so a slow host
/// delays it by seconds.
const Duration _restartTimeout = Duration(seconds: 15);

/// Whether [message] is a status report.
bool _isStatusReport(String message) =>
    GrblStringMessage.classify(message) == GrblStringMessageType.status;

/// @spec §spec:backend-seam — a sender-paced controller is streamed the
/// program in check mode: the validation enters check mode on a live
/// grblHAL controller, reports each line's verdict, and leaves the
/// controller idle after the reset that exit performs.
void main() {
  test('validates a program in check mode and leaves it', () async {
    // Reset, unlock, and home through a raw connection, then release the
    // controller's single WebSocket for the real stack.
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
      return;
    }
    await fixture.disconnect();

    final transport = WebSocketTransportService();
    late final ConnectionBloc bloc;
    // The session's sender and check-mode validation are built over the
    // repository, which is built over the session holder.
    late final CommunicationRepositoryImpl repository;
    final backends = TestBackends(
      link: () => bloc,
      transport: transport,
      communication: () => repository,
    );
    final sessions = backends.linkSessions;
    final protocol = SessionProtocolService(
      drivers: backends.drivers,
      sessions: sessions,
    );
    final coordination = CommunicationCoordinationService(
      transportService: transport,
      protocolService: protocol,
    );
    bloc = ConnectionBloc(
      transportService: transport,
      linkSessions: sessions,
      eventJournal: EventJournal(),
      handshakeTimeout: const Duration(seconds: 5),
    );
    repository = CommunicationRepositoryImpl(
      coordinationService: coordination,
      connectionStateProvider: bloc,
      messagePlane: SessionMessagePlane(sessions: sessions),
      sessions: sessions,
    );
    // The validation is the open link's session's, reached as the app
    // reaches it.
    final service = SessionCheckModeValidationService(sessions);

    // Every line the controller writes, but status reports.
    final lines = <String>[];
    final linesSub = protocol.messageStream
        .where((message) => !_isStatusReport(message))
        .listen(lines.add);
    String? lastStatus;
    final statusSub = protocol.messageStream
        .where(_isStatusReport)
        .listen((message) => lastStatus = message);

    // Buffer reports arrive only in status reports, and the feed sizes
    // itself from them.
    Timer? poll;

    try {
      bloc.add(ConnectRequested(controllerUrl));
      await bloc.stream
          .firstWhere((state) => state is CncConnected)
          .timeout(const Duration(seconds: 10));
      poll = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => repository.sendCommand(const StatusRequestCommand()),
      );
      await until(
        () => lastStatus?.startsWith('<Idle') ?? false,
        _idleTimeout,
        'the controller to be idle',
      );
      lines.clear();

      final report = await service.validate(_program);

      expect(report.results.map((result) => result.ok), [
        true,
        true,
        false,
        true,
        false,
        true,
      ]);
      expect(report.errors.map((result) => result.errorCode), [
        _undefinedFeedRate,
        _repeatedWord,
      ]);

      // The controller wrote both feedback messages, and reset on exit.
      expect(lines, contains('[MSG:Enabled]'));
      expect(lines, contains('[MSG:Disabled]'));
      expect(lines.where(GrblStringMessage.isStartupBanner), hasLength(1));

      lastStatus = null;
      await until(
        () => lastStatus?.startsWith('<Idle') ?? false,
        _idleTimeout,
        'the controller to be idle',
      );
    } finally {
      poll?.cancel();
      await linesSub.cancel();
      await statusSub.cancel();
      if (bloc.state is CncConnected) {
        bloc.add(const DisconnectRequested());
        await bloc.stream
            .firstWhere((state) => state is CncDisconnected)
            .timeout(const Duration(seconds: 3));
      }
      await bloc.close();
      protocol.dispose();
      transport.dispose();
    }
  });

  /// @spec §spec:pre-run-validation — selecting a program on grblHAL runs
  /// check-mode validation, whose findings each name their own line and
  /// code and hold the ladder below Ready
  test('a selected program is validated in check mode through the app '
      'stack', () async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
      return;
    }
    await fixture.disconnect();
    RealConnectionStack.registerFallbacks();

    final gate = PreRunValidationGate();
    final live = LiveApp(program: _appProgram, validationGate: gate);
    final processor = GCodeProcessor();
    final validation = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: live.stack.lifecycle,
      machineConfigCubit: live.configuration,
      machineCoordinatesCubit: live.coordinates,
      programExecutionBloc: live.stack.bloc,
      envelopeChecker: EnvelopeViolationChecker(),
      controllerValidators: {
        ProgramPacing.sender: CheckModeProgramValidator(
          live.checkModeValidation,
        ),
      },
      communicationRepository: live.repository,
      userTasksRepository: live.stack.tasks,
      preRunValidationGate: gate,
      jogActivity: live.stack.jogActivity,
    );
    final states = <String>[];
    final stateSub = validation.stream.listen(
      (state) => states.add(state.runtimeType.toString()),
    );

    try {
      await live.connect();
      await live.awaitConnectSequence();
      await live.awaitReady();
      await processor.processFile(live.stack.file);

      List<(int, int)> parserFindings() => switch (validation.state) {
        PreRunValidationCompleted(:final report) =>
          report.errors
              .where((e) => e.stage == ValidationStage.parser)
              .map((e) => (e.lineIndex, e.errorCode))
              .toList(),
        _ => const [],
      };
      await until(
        () => parserFindings().isNotEmpty,
        _verdictTimeout,
        'a check-mode verdict (states: $states, wire: ${live.written})',
      );
      final findings = parserFindings();
      expect(findings, _appFindings);
      expect(gate.validatedProgram, live.stack.file);
      expect(validation.state.startBlocked, isTrue);

      final rung = guidanceRung(
        activeProfile: MachineProfile(
          id: 'sim',
          name: 'Sim',
          controllerAddress: controllerUrl,
        ),
        hasProfiles: true,
        lifecycleState: live.stack.lifecycle.state,
        files: FileManagementState(
          entries: const [ProgramDirectoryEntry(path: 'bench.nc', size: 0)],
          selectedFile: live.stack.file,
        ),
        validation: validation.state,
      );
      expect(rung, const GuidanceBlockedOnValidation());

      // The controller left check mode, and nothing enters it again.
      await live.awaitReady();
      expect(_toggles(live), 2);
      await Future<void>.delayed(_settledFor);
      expect(_toggles(live), 2, reason: 'the verdict stands');
      expect(live.lastStatusReport, startsWith('<Idle'));
      expect(live.lifecycle.activityState, isNot(isA<ActivityChecking>()));
    } finally {
      await stateSub.cancel();
      await validation.close();
      processor.dispose();
      await live.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  /// @spec §spec:backend-seam — leaving check mode resets the
  /// controller's modal state, and the validation leaves it as it found it
  test('an automatic check-mode validation leaves the controller\'s modal '
      'state as it found it', () async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
      return;
    }
    await fixture.command(_operatorModes);
    await fixture.disconnect();
    RealConnectionStack.registerFallbacks();

    final gate = PreRunValidationGate();
    final live = LiveApp(program: _passingProgram, validationGate: gate);
    final processor = GCodeProcessor();
    final validation = PreRunValidationCubit(
      gCodeProcessingService: processor,
      systemLifecycleCubit: live.stack.lifecycle,
      machineConfigCubit: live.configuration,
      machineCoordinatesCubit: live.coordinates,
      programExecutionBloc: live.stack.bloc,
      envelopeChecker: EnvelopeViolationChecker(),
      controllerValidators: {
        ProgramPacing.sender: CheckModeProgramValidator(
          live.checkModeValidation,
        ),
      },
      communicationRepository: live.repository,
      userTasksRepository: live.stack.tasks,
      preRunValidationGate: gate,
      jogActivity: live.stack.jogActivity,
    );

    bool inOperatorModes(CodesUpdate? read) => _operatorModeWords.every(
      (word) => read?.activeCodes.hasCode(word) ?? false,
    );

    // The modal state the app read after the restart that leaving check
    // mode performs. One read before it says nothing of the controller
    // since.
    final restartsBefore = live.restarts;
    CodesUpdate? readAfterRestart;
    final reads = live.distributor.codesUpdates.listen((read) {
      if (live.restarts > restartsBefore) readAfterRestart = read;
    });

    try {
      await live.connect();
      await live.awaitConnectSequence();
      await live.awaitReady();
      expect(
        inOperatorModes(live.activeCodes),
        isTrue,
        reason: '${live.activeCodes}',
      );

      await processor.processFile(live.stack.file);
      await until(
        () => validation.state is PreRunValidationIdle && _toggles(live) == 2,
        _verdictTimeout,
        'a check-mode verdict with no finding',
      );
      expect(live.restarts, greaterThan(restartsBefore));

      // The app reads the modal state again after the restart, and reads
      // it as it stood before the validation. The failure is worded when
      // the wait ends, so it names what the app read by then.
      try {
        await until(
          () => inOperatorModes(readAfterRestart),
          _idleTimeout,
          'the modal state',
        );
      } on TestFailure {
        fail(
          'After the restart the app read $readAfterRestart, not '
          '${_operatorModeWords.join(' ')}. Wire: ${_lines(live)}',
        );
      }
      await live.awaitReady();
      expect(validation.state.startBlocked, isFalse);
    } finally {
      await reads.cancel();
      await validation.close();
      processor.dispose();
      await live.dispose();
    }

    // The controller's own parser state, read apart from the app.
    final after = ControllerTestFixture(controllerUrl);
    await after.connect();
    try {
      final parserState = (await after.command(
        r'$G',
      )).firstWhere((line) => line.startsWith('[GC:'));
      for (final word in _operatorModeWords) {
        expect(parserState.split(RegExp(r'[: \]]')), contains(word));
      }
    } finally {
      await after.command(_defaultModes);
      await after.disconnect();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));

  /// @spec §spec:memoized-derivations — a check-mode validation is keyed
  /// by the link record's epoch
  test('a reset during check mode ends the validation at once, and the '
      'controller stays out of check mode', () async {
    final fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
      return;
    }
    await fixture.disconnect();
    RealConnectionStack.registerFallbacks();

    final live = LiveApp(program: 'G0 X0\n');
    final service = live.checkModeValidation;

    try {
      await live.connect();
      await live.awaitReady();

      final validation = service.validate(
        List.filled(_longProgramLines, 'G4 P0'),
      )..ignore();
      await until(
        () => live.lastStatusReport?.startsWith('<Check') ?? false,
        _verdictTimeout,
        'the controller to be in check mode',
      );
      final restarts = live.restarts;
      await live.repository.sendCommand(const SoftResetCommand());

      // The validation answers the restart, not the send, so the bound on
      // it starts once the controller has restarted.
      await until(
        () => live.restarts > restarts,
        _restartTimeout,
        'the controller to restart',
      );
      await expectLater(
        validation.timeout(_abandonTimeout),
        throwsA(isA<CheckModeValidationAbandoned>()),
      );
      await Future<void>.delayed(_settledFor);
      expect(_toggles(live), 1, reason: 'no toggle follows the reset');
      expect(live.lastStatusReport, isNot(startsWith('<Check')));
    } finally {
      await live.dispose();
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}

/// The lines [live] wrote, without its realtime bytes.
List<String> _lines(LiveApp live) => [
  for (final frame in live.written)
    if (!frame.startsWith('0x')) frame.trim(),
];

/// The check-mode toggles [live] wrote.
int _toggles(LiveApp live) =>
    live.written.where((line) => line.trim() == r'$C').length;
