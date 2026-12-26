import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/backends/session_protocol_service.dart';
import 'package:rove_backend_linuxcnc/src/http_program_upload_client.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:test/test.dart';

import '../utils/test_mocks.dart';

/// The port the dev-mode sim serves on (`tools/linuxcnc-sim.sh [port]`).
/// `--dart-define=LINUXCNC_SIM_PORT=5711` selects a sim started on
/// another port, for a host where the default is taken.
const int linuxCncSimPort = int.fromEnvironment(
  'LINUXCNC_SIM_PORT',
  defaultValue: 5710,
);

/// The address of a LinuxCNC machine running the bridge, with its scheme
/// (`ws://host:port`), from `LINUXCNC_URL` (§spec:hardware-testing). Empty
/// when the run targets the sim.
const String _linuxCncMachineUrl = String.fromEnvironment('LINUXCNC_URL');

/// Whether the LinuxCNC target is a machine, not the dev-mode sim.
const bool linuxCncIsMachine = _linuxCncMachineUrl != '';

/// Address of the LinuxCNC target: the machine at `LINUXCNC_URL`, or the
/// dev-mode sim (`tools/linuxcnc-sim.sh`) when the key is absent.
const String linuxCncSimUrl = linuxCncIsMachine
    ? _linuxCncMachineUrl
    : 'ws://localhost:$linuxCncSimPort';

/// Address of the target's HTTP file data-plane, served on the same port.
final String linuxCncSimFilesUrl = () {
  final control = Uri.parse(linuxCncSimUrl);
  return control
      .replace(scheme: control.scheme == 'wss' ? 'https' : 'http')
      .resolve('/files')
      .toString();
}();

/// The real Dart stack connected to the LinuxCNC sim: transport, routing
/// protocol service, connection bloc, and backend parser.
///
/// Every message the sim sends is parsed into [updates]. Call [setUp] and
/// [tearDown] from the suite's own hooks.
class LinuxCncSimFixture {
  static const Duration _replyTimeout = Duration(seconds: 10);
  static const Duration _handshakeTimeout = Duration(seconds: 10);
  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _disconnectTimeout = Duration(seconds: 5);
  static const Duration _defaultPollInterval = Duration(milliseconds: 50);
  static const Duration _defaultPollTimeout = Duration(seconds: 10);

  late RealConnectionStack _stack;
  late WebSocketTransportService transport;
  late SessionProtocolService protocol;
  late ConnectionBloc bloc;
  late LinuxCncBackendParser parser;
  late List<MachineUpdate> updates;

  /// Every error the controller has reported since [setUp]. A status poll
  /// clears [updates] and leaves these.
  late List<ErrorUpdate> errors;
  late StreamSubscription<String> _messageSub;

  /// The HAL pins every status request asks the bridge to sample, whose
  /// values [lastSnapshot] carries.
  List<String> pinnedNames = const [];

  /// The status snapshot the bridge sent last, as it sent it: the stat
  /// block with what the bridge reports beside it, such as a pending tool
  /// change.
  lcnc.StatusSnapshot? lastSnapshot;

  /// The command and the status request awaiting the bridge's reply.
  Completer<Object>? _awaitingReply;
  Completer<lcnc.LinuxCncStat>? _awaitingStat;
  Completer<lcnc.HalIntrospectReply>? _awaitingHal;
  Completer<lcnc.ParametersReply>? _awaitingParameters;

  /// The folder under the sim's program directory the bridge keeps an
  /// upload in, where Rove's own uploads for a run land too.
  static const String uploadFolder = 'rove';

  /// Uploads [program] as [name] over the HTTP data plane, and returns the
  /// path the controller holds it at. The program directory lists it as
  /// [uploadFolder]/[name].
  static Future<String> upload(String name, String program) async {
    final reply = await ioHttpPut(
      Uri.parse('$linuxCncSimFilesUrl/$name'),
      utf8.encode(program),
    );
    expect(reply.statusCode, HttpStatus.ok, reason: reply.body);
    return (jsonDecode(reply.body) as Map<String, Object?>)['path']! as String;
  }

  /// Register the mocktail fallbacks the fixture's mocks need.
  static void registerFallbacks() => RealConnectionStack.registerFallbacks();

  void setUp() {
    _stack = RealConnectionStack(handshakeTimeout: _handshakeTimeout);
    transport = _stack.transport;
    protocol = _stack.protocol;
    bloc = _stack.bloc;
    parser = LinuxCncBackendParser(link: bloc);
    updates = [];
    errors = [];
    _messageSub = protocol.messageStream.listen((message) {
      final parsed = parser.parse(
        ControllerMessage(content: message, type: ControllerMessageType.other),
      );
      updates.addAll(parsed);
      errors.addAll(parsed.whereType<ErrorUpdate>());
      _answer(lcnc.LinuxCncMessageParser.parse(message));
    });
  }

  /// Hands a reply to whoever awaits it.
  void _answer(Object? frame) {
    switch (frame) {
      case lcnc.StatusSnapshot(:final stat):
        lastSnapshot = frame;
        _awaitingStat?.complete(stat);
        _awaitingStat = null;
      case lcnc.HalIntrospectReply():
        _awaitingHal?.complete(frame);
        _awaitingHal = null;
      case lcnc.ParametersReply():
        _awaitingParameters?.complete(frame);
        _awaitingParameters = null;
      case lcnc.CommandAck() || lcnc.BridgeError():
        _awaitingReply?.complete(frame!);
        _awaitingReply = null;
    }
  }

  Future<void> tearDown() async {
    await _messageSub.cancel();
    bloc.add(const DisconnectRequested());
    await bloc.stream
        .firstWhere((s) => s is! CncConnected)
        .timeout(_disconnectTimeout);
    await _stack.dispose();
  }

  /// Connect to the sim and return the connected state.
  Future<CncConnected> connect() async {
    bloc.add(const ConnectRequested(linuxCncSimUrl));
    return await bloc.stream
            .firstWhere((s) => s is CncConnected)
            .timeout(_connectTimeout)
        as CncConnected;
  }

  /// Sends a bridge command and returns once the controller has taken it:
  /// the bridge acknowledged it and a status snapshot echoes its serial.
  /// Fails when the bridge refuses the command. A command the controller
  /// takes and then refuses shows on its error channel ([errors]).
  Future<void> sendCommand(String name, {Map<String, Object?>? args}) async {
    final reply = Completer<Object>();
    _awaitingReply = reply;
    transport.sendMessage(lcnc.BridgeRequests.command(name, args: args));
    final frame = await reply.future.timeout(
      _replyTimeout,
      onTimeout: () => fail('The bridge did not answer the command $name'),
    );
    if (frame is! lcnc.CommandAck) {
      final refusal = frame as lcnc.BridgeError;
      fail('The bridge refused $name: ${refusal.error} ${refusal.detail}');
    }
    final deadline = DateTime.now().add(_replyTimeout);
    while ((await pollStat()).echoSerialNumber < frame.serial) {
      if (DateTime.now().isAfter(deadline)) {
        fail('The controller did not take $name within $_replyTimeout');
      }
    }
  }

  /// Asks the bridge for the controller's HAL graph, and returns the name
  /// of every pin, signal and parameter in it, as the bridge sent them.
  Future<Set<String>> halNames() async {
    final reply = Completer<lcnc.HalIntrospectReply>();
    _awaitingHal = reply;
    transport.sendMessage(lcnc.BridgeRequests.halIntrospect());
    final graph = await reply.future.timeout(
      _replyTimeout,
      onTimeout: () => fail('The bridge did not answer a HAL listing'),
    );
    return {for (final node in graph.nodes) node.name};
  }

  /// Asks the bridge for the interpreter's stored parameters, every work
  /// offset and the stored G28 and G30 positions, and returns them as the
  /// bridge sent them, in machine units.
  Future<lcnc.ParametersReply> parameters() {
    final reply = Completer<lcnc.ParametersReply>();
    _awaitingParameters = reply;
    transport.sendMessage(lcnc.BridgeRequests.parameters());
    return reply.future.timeout(
      _replyTimeout,
      onTimeout: () => fail('The bridge did not answer a parameters request'),
    );
  }

  /// Requests one status snapshot and returns the controller's own stat
  /// block from it, as the bridge sent it. What the snapshot held is in
  /// [updates] too, parsed as the app parses it.
  Future<lcnc.LinuxCncStat> pollStat() async {
    updates.clear();
    final snapshot = Completer<lcnc.LinuxCncStat>();
    _awaitingStat = snapshot;
    transport.sendMessage(lcnc.BridgeRequests.status(pinnedNames: pinnedNames));
    return snapshot.future.timeout(
      _replyTimeout,
      onTimeout: () => fail('The bridge did not answer a status request'),
    );
  }

  /// Requests one status snapshot and leaves what the sim sent in
  /// [updates].
  Future<void> pollStatus() => pollStat();

  /// Poll status until an update of type [T] satisfies [predicate],
  /// [interval] apart.
  Future<T> pollUntil<T extends MachineUpdate>(
    bool Function(T) predicate, {
    Duration interval = _defaultPollInterval,
    Duration timeout = _defaultPollTimeout,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await pollStatus();
      for (final update in updates.whereType<T>()) {
        if (predicate(update)) return update;
      }
      await Future<void>.delayed(interval);
    }
    fail('No $T matching predicate within $timeout');
  }

  /// Polls the controller's stat block, [interval] apart, until [reached]
  /// holds, and returns it. Fails, naming [what], with the stat block the
  /// controller last sent.
  Future<lcnc.LinuxCncStat> pollStatUntil(
    bool Function(lcnc.LinuxCncStat stat) reached,
    String what, {
    Duration interval = _defaultPollInterval,
    Duration timeout = _defaultPollTimeout,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final stat = await pollStat();
      if (reached(stat)) return stat;
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'The controller did not $what within $timeout. task_state: '
          '${stat.taskState}, task_mode: ${stat.taskMode}, interp_state: '
          '${stat.interpState}, exec_state: ${stat.execState}, paused: '
          '${stat.paused}, estop: ${stat.estop}, enabled: ${stat.enabled}, '
          'state: ${stat.state}, echo_serial_number: '
          '${stat.echoSerialNumber}, motion_mode: ${stat.motionMode}, queue: '
          '${stat.queue}, feedrate: ${stat.feedrate}, limit: ${stat.limit}, '
          'actual_position: ${stat.actualPosition}, '
          'homed: ${stat.homed}, errors: '
          '${errors.map((error) => error.description).toList()}',
        );
      }
      await Future<void>.delayed(interval);
    }
  }
}
