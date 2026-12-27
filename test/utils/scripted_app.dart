import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart' show Point;
import 'package:get_it/get_it.dart';
import 'package:rove/di/injection.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart'
    show MachineMessageDistributor, MachineStateCubit;
import 'package:rove_backend_linuxcnc/rove_backend_linuxcnc.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_infrastructure/src/repositories/profile_repository_impl.dart';
import 'package:rove_infrastructure/src/services/communication_coordination_service.dart';
import 'package:rove_infrastructure/src/services/websocket_transport_service.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_mocks.dart';

/// The address the scripted link connects to.
const String scriptedAppUrl = 'ws://controller.test';

/// How long a step waits for the stack to reach the state it names.
const Duration _settleTimeout = Duration(seconds: 5);
const Duration _pollInterval = Duration(milliseconds: 2);

/// Where the time of day starts and ends in an ISO 8601 timestamp.
const int _timeOfDayStart = 11;
const int _timeOfDayEnd = 23;

/// Notes that the replay reached [step], with the UTC time a CI log
/// carries. The notes print only when the running test fails, so a test
/// that times out shows the step it was waiting in and when each step
/// before it ended.
void noteReplayStep(String step) {
  final now = DateTime.now().toUtc().toIso8601String();
  printOnFailure(
    'replay ${now.substring(_timeOfDayStart, _timeOfDayEnd)} $step',
  );
}

/// A destination the operator named in the profile, so a clearance route
/// stands on a controller that reports no home positions.
final NamedDestination _benchDestination = NamedDestination(
  id: 'bench-fixture',
  label: 'Fixture',
  coordinates: Point.xyz(-10, -10, -5),
);

/// The channel `path_provider` asks the platform for directories on.
const MethodChannel _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

/// The controller at the far end of a [ScriptedSocket]. It sees each frame
/// the app writes, and answers through the socket.
abstract class ScriptedPeer {
  /// The socket opened.
  void opened(ScriptedSocket socket) {}

  /// The app wrote the text frame [frame].
  void line(ScriptedSocket socket, String frame);

  /// The app wrote the realtime bytes [bytes].
  void bytes(ScriptedSocket socket, List<int> bytes) {}

  /// The frame that carries [message] on the wire.
  String frame(String message) => message;
}

/// The WebSocket transport with its socket scripted. Everything above the
/// socket is the app's: the probe, the session's framer and handshake,
/// and the connection bloc read and write it as they would a live link.
class ScriptedSocket extends WebSocketTransportService {
  ScriptedSocket(this.peer);

  /// Who answers what the app writes. A test sets another peer while the
  /// socket is closed, to put another controller at the address.
  ScriptedPeer peer;

  /// Whether [peer] answers. A recording that speaks for the controller
  /// silences it.
  bool peerAnswers = true;

  final _inbound = StreamController<String>.broadcast();
  final _state = StreamController<bool>.broadcast();
  bool _open = false;
  String _url = '';

  /// Every frame the app wrote while the socket was open, realtime bytes as
  /// `0xNN`.
  final List<String> written = [];

  /// The controller sends [message], framed as [peer] frames it.
  void say(String message) {
    if (_open) _inbound.add(peer.frame(message));
  }

  /// The socket closes under the app, with no request from it.
  void cut() {
    if (!_open) return;
    noteReplayStep('the socket was cut');
    _open = false;
    _url = '';
    _state.add(false);
  }

  @override
  Stream<String> get messageStream => _inbound.stream;

  @override
  Stream<bool> get connectionStateStream => _state.stream;

  @override
  bool get isConnected => _open;

  @override
  String get currentUrl => _url;

  @override
  Future<void> connect(String url) async {
    _open = true;
    _url = url;
    _state.add(true);
    // A peer that speaks first does so once the socket is up, after the
    // app has begun to listen, as a bridge's hello arrives.
    if (peerAnswers) Timer.run(() => peer.opened(this));
  }

  @override
  Future<void> disconnect() async {
    _open = false;
    _url = '';
    _state.add(false);
  }

  @override
  void sendMessage(String message) {
    if (!_open) return;
    written.add(message);
    if (peerAnswers) peer.line(this, message);
  }

  @override
  void sendRawBytes(List<int> bytes) {
    if (!_open) return;
    written.addAll(bytes.map((b) => '0x${b.toRadixString(16)}'));
    if (peerAnswers) peer.bytes(this, bytes);
  }

  @override
  void dispose() {
    unawaited(_inbound.close());
    unawaited(_state.close());
    super.dispose();
  }
}

/// The program store on the controller's HTTP data plane: what the app
/// uploads, and what it lists and fetches back.
class ScriptedDataPlane {
  /// Programs by path relative to [root].
  final Map<String, List<int>> _files = {};

  /// Puts [content] at [relative], under the program directory.
  void store(String relative, String content) =>
      _files[relative] = utf8.encode(content);

  Future<HttpPutResponse> put(Uri url, List<int> body) async {
    final relative = url.pathSegments.skip(1).join('/');
    _files[relative] = body;
    return HttpPutResponse(
      statusCode: HttpStatus.ok,
      body: jsonEncode({
        'type': 'file_upload_result',
        'path': '$root/$relative',
        'sha256': sha256.convert(body).toString(),
        'size': body.length,
      }),
    );
  }

  Future<HttpGetResponse> get(Uri url) async {
    final relative = url.pathSegments.skip(1).join('/');
    if (relative.isEmpty) {
      final listing = jsonEncode({
        'type': 'file_listing',
        'root': root,
        'entries': [
          for (final MapEntry(:key, :value) in _files.entries)
            {'path': key, 'size': value.length},
        ],
      });
      return HttpGetResponse(
        statusCode: HttpStatus.ok,
        headers: const {},
        body: utf8.encode(listing),
      );
    }
    final bytes = _files[relative];
    if (bytes == null) {
      return const HttpGetResponse(
        statusCode: HttpStatus.notFound,
        headers: {},
        body: [],
      );
    }
    return HttpGetResponse(
      statusCode: HttpStatus.ok,
      headers: {_checksumHeader: sha256.convert(bytes).toString()},
      body: bytes,
    );
  }

  /// The controller's program directory.
  static const String root = '/home/cnc/nc_files';

  /// The header the bridge carries a fetched file's digest in.
  static const String _checksumHeader = 'x-rove-sha256';
}

/// The whole application, composed as the app composes it
/// ([configureOpenDependencies]), over a scripted socket and HTTP data
/// plane.
///
/// Every component above the socket is the app's own: the probe, the
/// session with its framer and handshake, the connection bloc, the
/// message plane and its line record,
/// the backend parsers, the distributor, the initializer and status
/// poller, the lifecycle, the fact refresh and cache, the task repository
/// and every reporter, the execution bloc and its runners, jog, homing,
/// file selection and pre-run validation, and route management.
class ScriptedApp {
  ScriptedApp._(this.socket, this.dataPlane);

  /// The app the service locator holds. The locator is one per process, so
  /// an app whose test has ended would reach the next test's app through
  /// it.
  static ScriptedApp? _composed;

  /// Composes the app over [peer], with a profile whose program directory
  /// is [programDirectory].
  ///
  /// The profile store answers after [profileStoreLatency], as a disk
  /// under load answers later than the scripted controller does.
  static Future<ScriptedApp> start(
    ScriptedPeer peer, {
    required Directory documents,
    String? programDirectory,
    Duration profileStoreLatency = Duration.zero,
  }) async {
    final app = ScriptedApp._(ScriptedSocket(peer), ScriptedDataPlane());
    _composed = app;
    // Registered before anything is built, so a start that fails or
    // outlives its test's timeout is torn down with the test.
    addTearDown(app.dispose);

    await _resetGetIt();
    app._checkComposed();
    noteReplayStep('the service locator was reset');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, (_) async {
          if (profileStoreLatency > Duration.zero) {
            await Future<void>.delayed(profileStoreLatency);
          }
          return documents.path;
        });
    await seedBenchProfile(
      controllerAddress: scriptedAppUrl,
      programDirectory: programDirectory,
    );
    app._checkComposed();
    noteReplayStep('the profile was seeded');

    await configureOpenDependencies(
      bindLinks: (getIt) {
        app._bindLinks(getIt);
        _bindStillWatchdog(getIt);
        _bindUnrecordedCheckMode(getIt);
      },
    );
    startAsTheShellDoes(app.getIt);
    await app.settle();
    noteReplayStep('the app was composed');
    // The operator connects from the profile the app shows and picks a
    // program its folder lists. The app reads the profile from disk, which
    // can answer after a scripted opening has finished.
    await app.waitFor(
      (app) => app.getIt<ProfileRepository>().activeProfile != null,
      'the profile to load',
    );
    noteReplayStep('the app showed its profile');
    return app;
  }

  static Future<void> _resetGetIt() async {
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.allowReassignment = false;
  }

  final ScriptedSocket socket;
  final ScriptedDataPlane dataPlane;

  void _bindLinks(GetIt getIt) {
    getIt
      ..unregister<WebSocketTransportService>()
      ..registerSingleton<WebSocketTransportService>(socket)
      // The LinuxCNC driver reaches the scripted data plane, so its
      // sessions list, fetch and upload there. The rest of its wiring is
      // the composition root's.
      ..unregister<LinuxCncDriver>()
      ..registerLazySingleton<LinuxCncDriver>(
        () => LinuxCncDriver(
          transport: getIt<TransportService>(),
          link: () => getIt<ConnectionStateProvider>(),
          communication: () => getIt<CommunicationRepository>(),
          sendFrame: (frame) =>
              getIt<CommunicationCoordinationService>().sendCommand(frame),
          incomingFrames: () =>
              getIt<CommunicationCoordinationService>().messageStream,
          httpGet: dataPlane.get,
          httpPut: dataPlane.put,
        ),
      );
  }

  /// Builds the machine state's status report watchdog on a still clock.
  ///
  /// The scripted peer answers at once and a recording holds no timing, so
  /// the link carries no time for the watchdog to measure. On the wall
  /// clock, a machine that runs the replay slowly leaves a quiet spell
  /// between status reports that the recording does not hold, and the
  /// transport reads stale.
  static void _bindStillWatchdog(GetIt getIt) {
    getIt
      ..unregister<MachineStateCubit>()
      ..registerLazySingleton<MachineStateCubit>(() {
        final link = getIt<ConnectionStateProvider>();
        return MachineStateCubit(
          getIt<MachineMessageDistributor>(),
          link: link,
          watchdog: stillWatchdog(link),
        );
      });
  }

  /// Binds a check-mode validation that cannot be carried out.
  ///
  /// The recordings hold no check-mode exchange, because each was made
  /// before grblHAL programs were validated in check mode. A validation
  /// the replay started would wait on replies the recording never gives
  /// and hold the start until it ended, so it ends at once, as one that
  /// cannot be carried out, and the program is checked offline.
  static void _bindUnrecordedCheckMode(GetIt getIt) {
    getIt
      ..unregister<CheckModeValidationService>()
      ..registerLazySingleton<CheckModeValidationService>(
        _UnrecordedCheckMode.new,
      );
  }

  /// Stops a step of an app that was torn down. Its test has ended, by
  /// failing or timing out, and whatever the locator holds belongs to
  /// another test.
  void _checkComposed() {
    if (identical(_composed, this)) return;
    throw StateError(
      'This scripted app was torn down, so its test has ended. The step '
      'that reached it ran after the test.',
    );
  }

  GetIt get getIt {
    _checkComposed();
    return GetIt.instance;
  }

  SystemLifecycleCubit get lifecycle => getIt<SystemLifecycleCubit>();
  ConnectionBloc get connection => getIt<ConnectionBloc>();
  JoggingBloc get jogging => getIt<JoggingBloc>();
  ProgramRunBloc get execution => getIt<ProgramRunBloc>();
  FileManagementBloc get files => getIt<FileManagementBloc>();
  UserTasksRepository get tasks => getIt<UserTasksRepository>();

  /// The operator connects to the scripted controller, and the step waits
  /// until the app reaches [until].
  Future<void> connect({required bool Function(ScriptedApp app) until}) async {
    connection.add(const ConnectRequested(scriptedAppUrl));
    noteReplayStep('the operator asked to connect');
    await waitFor(until, 'the connection to open');
    noteReplayStep('the connection opened');
  }

  /// The controller's [message] reaches the app with the link closed. The
  /// framer hands it up as it does a frame from the socket, which is how a
  /// frame in flight when the link dropped arrives.
  void deliverLate(String message) =>
      getIt<ProtocolService>().processRawMessage(socket.peer.frame(message));

  /// The operator selects the program at [path] in the program directory.
  Future<void> selectProgram(String path) async {
    files.add(
      FileManagementSelectEntry(ProgramDirectoryEntry(path: path, size: 0)),
    );
    await waitFor(
      (app) => app.files.state.selectedFile != null,
      'the program to be selected',
    );
    noteReplayStep('the program was selected');
  }

  /// The operator starts the selected program.
  Future<void> startProgram() async {
    execution.add(const ProgramRunStartRequested());
    await settle();
    noteReplayStep('the operator started the program');
  }

  /// Lets every reaction to the last step run. A program is parsed on
  /// another isolate, whose end no count of event queue turns covers, so
  /// this waits for a parse in flight. An app being torn down has given up
  /// the locator, and waits for none.
  Future<void> settle() async {
    await pumpEventQueue();
    await Future<void>.delayed(_pollInterval);
    await pumpEventQueue();
    if (!identical(_composed, this)) return;
    final processing = getIt<GCodeProcessingService>();
    final deadline = DateTime.now().add(_settleTimeout);
    while (processing.isProcessing) {
      if (DateTime.now().isAfter(deadline)) fail('Timed out parsing.');
      await Future<void>.delayed(_pollInterval);
      await pumpEventQueue();
    }
  }

  /// Waits until [condition] holds, failing with [what] after the settle
  /// timeout.
  Future<void> waitFor(
    bool Function(ScriptedApp app) condition,
    String what,
  ) async {
    final deadline = DateTime.now().add(_settleTimeout);
    while (!condition(this)) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'Timed out waiting for $what. Connection: ${connection.state}; '
          'lifecycle: ${lifecycle.state.lifecycle}; '
          'written: ${socket.written}',
        );
      }
      await Future<void>.delayed(_pollInterval);
    }
    await settle();
  }

  /// Tears the app down. A second call, or a call on an app another has
  /// replaced, does nothing: the locator is no longer this app's to reset.
  Future<void> dispose() async {
    if (!identical(_composed, this)) return;
    _composed = null;
    socket.cut();
    await settle();
    await _resetGetIt();
    noteReplayStep('the app was torn down');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
  }
}

/// One active profile that connects to [controllerAddress], as an operator
/// who has set the app up holds, with one named destination to route to.
Future<void> seedBenchProfile({
  required String controllerAddress,
  String? programDirectory,
}) async {
  final profiles = ProfileRepositoryImpl();
  if (await profiles.hasProfiles()) return;
  final profile = await profiles.createProfile(
    name: 'Bench',
    controllerAddress: controllerAddress,
  );
  await profiles.updateProfile(
    profile.id,
    (profile) => profile.copyWith(
      programDirectory: programDirectory,
      namedDestinations: [_benchDestination],
    ),
  );
  await profiles.setActiveProfile(profile.id);
}

/// What the shell does once the app is composed (`AppIntegrationLayer`):
/// it starts the initialization lifecycle and the alarm metadata cubit, and
/// the widget tree creates the components it provides.
void startAsTheShellDoes(GetIt getIt) {
  getIt<SystemLifecycleCubit>().startInitServiceLifecycle();
  getIt<AlarmErrorMetadataCubit>().initialize();
  for (final create in <Object Function()>[
    () => getIt<FileManagementBloc>(),
    () => getIt<UserTasksCubit>(),
    () => getIt<RouteManagementCubit>(),
    () => getIt<SettingsManagementCubit>(),
    () => getIt<GuidanceCubit>(),
    () => getIt<PreRunValidationCubit>(),
    () => getIt<RunJobViewCubit>(),
    () => getIt<StatusBarViewCubit>(),
    () => getIt<DROViewCubit>(),
    () => getIt<HomingBloc>(),
    () => getIt<MachineSafetyCubit>(),
    () => getIt<MachineConfigurationCubit>(),
    () => getIt<FixtureTableCubit>(),
    () => getIt<MachineSystemInfoCubit>(),
    () => getIt<GCodeOverlayViewCubit>(),
    () => getIt<SceneManager>(),
  ]) {
    create();
  }
}

/// A check-mode validation the recordings hold no exchange for
/// ([ScriptedApp._bindUnrecordedCheckMode]).
class _UnrecordedCheckMode implements CheckModeValidationService {
  @override
  Future<CheckModeReport> validate(List<String> commands) =>
      Future.error(const _NotRecorded());

  @override
  Future<void> cancel() async {}
}

/// The recording holds no check-mode exchange to replay.
class _NotRecorded implements Exception {
  const _NotRecorded();

  @override
  String toString() => 'the recording holds no check-mode exchange';
}
