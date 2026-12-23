import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:rove_domain/rove_domain.dart';

import '../event_journal/event_journal.dart';

final _log = Logger('ConnectionBloc');

// ── Events ──────────────────────────────────────────────────────────

@immutable
sealed class ConnectionEvent extends Equatable {
  const ConnectionEvent();

  @override
  List<Object?> get props => [];
}

final class ConnectRequested extends ConnectionEvent {
  const ConnectRequested(this.url);

  final String url;

  @override
  List<Object?> get props => [url];
}

final class DisconnectRequested extends ConnectionEvent {
  const DisconnectRequested();
}

/// Internal event: device info arrived while connected.
final class _DeviceInfoReceived extends ConnectionEvent {
  const _DeviceInfoReceived(this.deviceInfo);

  final String deviceInfo;

  @override
  List<Object?> get props => [deviceInfo];
}

/// Internal event: the transport closed while connected, with no
/// disconnect request behind it.
final class _TransportClosed extends ConnectionEvent {
  const _TransportClosed();
}

// ── Bloc ─────────────────────────────────────────────────────────────

/// Drives the connection handshake FSM.
///
/// Emits [CncConnectionState] (domain sealed type) directly as Bloc state.
/// Phases: TcpConnecting → Probing → VerifyingAccess → Connected.
///
/// During Probing the link has two stages (§spec:backend-detection): a
/// probe owns it until a backend identifies the peer, and that backend's
/// session completes the handshake. The bloc drives both through
/// [LinkSessions] and names no backend. Silence is a single connection
/// timeout, with no per-backend retry chain. The session is the record of
/// which backend holds the link, so the bloc keeps no copy of it: a
/// connected state carries the backend its link opened with.
///
/// The transport owns whether the link is open (§spec:derived-state), so
/// the bloc follows it from the moment the socket opens. A transport that
/// closes during the handshake ends the attempt as a transport failure,
/// and one that closes while connected ends the connection, whether or
/// not a disconnect was requested.
///
/// The event handlers run concurrently, so a connect attempt can be
/// suspended while a disconnect and a later attempt run. Each attempt
/// carries an identity and compares it after every await
/// (§spec:memoized-derivations, long-running derivations). An attempt that
/// finds another identity returns without emitting, reporting, or
/// releasing anything, because the listeners and the socket then belong
/// to whoever replaced it.
class ConnectionBloc extends Bloc<ConnectionEvent, CncConnectionState>
    implements ConnectionStateProvider {
  /// The journal subject of every connection event: a later one
  /// supersedes an earlier one.
  static const connectionSubject = EventSubject(EventKind.connection);

  final TransportService _transportService;
  final LinkSessions _links;
  final EventJournal _journal;
  final Duration _handshakeTimeout;

  @override
  Stream<CncConnectionState> get connectionStateStream => stream;

  @override
  CncConnectionState get connectionState => state;

  @override
  int get linkGeneration => _linkGeneration;

  /// Counts the sockets opened.
  int _linkGeneration = 0;

  /// Reason carried by [CncDisconnected] when the transport closed
  /// without a disconnect request. The status bar shows it.
  static const String linkLostReason = 'Connection lost';

  /// What the operator is told ended the connection.
  static const String _linkLostCause = 'the controller stopped responding';

  StreamSubscription<String>? _deviceInfoSub;
  StreamSubscription<bool>? _transportStateSub;

  /// Completes when the transport closes during the handshake in
  /// progress. Null outside a handshake.
  Completer<void>? _handshakeLinkLost;

  /// Identity of the connect attempt that owns the link, from its request
  /// until the link is torn down. Null while no attempt owns it.
  Object? _attempt;

  /// Whether [next] is a valid transition from [current].
  ///
  /// Exhaustive switch on sealed [CncConnectionState] — adding a new
  /// subtype without updating this function is a compile error.
  @visibleForTesting
  static bool isValidTransition(
    CncConnectionState current,
    CncConnectionState next,
  ) => switch (current) {
    CncDisconnected() => next is CncTcpConnecting,
    CncTcpConnecting() =>
      next is CncProbing ||
          next is CncConnectionError ||
          next is CncDisconnected,
    CncProbing() =>
      next is CncVerifyingAccess ||
          next is CncConnected ||
          next is CncConnectionError ||
          next is CncDisconnected,
    CncVerifyingAccess() =>
      next is CncConnected ||
          next is CncConnectionError ||
          next is CncDisconnected,
    CncConnected() => next is CncDisconnected,
    CncConnectionError() => next is CncTcpConnecting || next is CncDisconnected,
  };

  ConnectionBloc({
    required TransportService transportService,
    required LinkSessions linkSessions,
    required EventJournal eventJournal,
    Duration handshakeTimeout = const Duration(seconds: 3),
  }) : _transportService = transportService,
       _links = linkSessions,
       _journal = eventJournal,
       _handshakeTimeout = handshakeTimeout,
       super(const CncDisconnected()) {
    on<ConnectRequested>(_onConnectRequested);
    on<DisconnectRequested>(_onDisconnectRequested);
    on<_DeviceInfoReceived>(_onDeviceInfoReceived);
    on<_TransportClosed>(_onTransportClosed);
  }

  void _emitValidated(
    Emitter<CncConnectionState> emit,
    CncConnectionState next,
  ) {
    if (isValidTransition(state, next)) {
      emit(next);
      return;
    }
    assert(
      false,
      'Invalid ConnectionBloc transition: '
      '${state.runtimeType} → ${next.runtimeType}',
    );
    _log.warning(
      'Invalid ConnectionBloc transition: '
      '${state.runtimeType} → ${next.runtimeType}',
    );
  }

  Future<void> _onConnectRequested(
    ConnectRequested event,
    Emitter<CncConnectionState> emit,
  ) async {
    // A link is opened only from a state that holds none. A request in
    // any other state would replace the identity of the attempt that
    // owns the link, which then leaves its listeners and its socket
    // behind, and would count a link that never opened. A request that
    // arrives during a teardown is dropped too: the teardown ends in a
    // state a later request connects from.
    if (state is! CncDisconnected && state is! CncConnectionError) {
      _log.warning('Connect request ignored: the link is ${state.runtimeType}');
      return;
    }

    // Normalize scheme only — don't override the port.
    // RFC 6455: ws:// defaults to port 80 when no port is specified,
    // which matches grblHAL boards without an HTTP server.
    // Boards with the HTTP server enabled use port 81 ($3x7),
    // and the profile stores the explicit port in that case.
    var url = event.url;
    if (!url.contains('://')) {
      url = 'ws://$url';
    }

    final attempt = Object();
    _attempt = attempt;
    bool superseded() => !identical(_attempt, attempt);

    // Phase 1: TCP connect
    _log.info('Connecting to URL: "$url"');
    _emitValidated(emit, CncTcpConnecting(url: url));

    try {
      await _transportService.connect(url);
    } on Exception catch (e) {
      if (superseded()) return;
      _log.severe('Transport connect failed', e);
      _attempt = null;
      _emitValidated(emit, const CncConnectionError(reason: .transportFailed));
      _reportConnectionError(.transportFailed);
      return;
    }
    if (superseded()) {
      // A teardown cannot cancel a connect in flight, so the socket opens
      // after it. With no attempt left to own the socket, it is closed
      // here. A later attempt owns the transport and is left to it.
      if (_attempt == null) await _closeTransport();
      return;
    }

    // The socket is open and its messages are about to flow, so the link
    // takes its generation before the state that reads as open.
    _linkGeneration++;
    _emitValidated(emit, CncProbing(url: url));

    final linkLost = Completer<void>();
    _handshakeLinkLost = linkLost;
    _startTransportStateListener();

    // The link's two stages (§spec:backend-detection): the probe prompts
    // the peer and reads until a backend identifies it, and that
    // backend's session completes the handshake.
    final opening = await _unlessLinkLost(
      _links.open(timeout: _handshakeTimeout),
      linkLost,
    );
    if (superseded()) return;
    _endHandshakeWait();

    // The level is read as well as the event: a socket can close after
    // the handshake's last message and before its close is delivered.
    if (opening == null || !_transportService.isConnected) {
      _log.warning('Handshake: transport closed before it finished');
      await _failHandshake(emit, .transportFailed, url);
      return;
    }

    switch (opening) {
      case LinkOpened(
        :final backend,
        :final machineStatus,
        :final commandAccessVerified,
        :final deviceInfo,
      ):
        if (commandAccessVerified) {
          _log.info('Handshake: command access confirmed');
          _emitValidated(emit, CncVerifyingAccess(url: url));
        } else {
          _log.info('Handshake: $machineStatus — skipping command verify');
        }
        _emitValidated(
          emit,
          CncConnected(
            url: url,
            machineStatus: machineStatus,
            backend: backend,
            deviceInfo: deviceInfo,
          ),
        );
        _publishConnection('Connected to the controller');
        _startDeviceInfoListener();

      case LinkOpenFailed(:final reason):
        _log.warning('Handshake: the link did not open (${reason.name})');
        await _failHandshake(emit, reason, url);
    }
  }

  /// Completes with [future]'s value, or with null as soon as the
  /// transport closes or the attempt is torn down, so neither a dead
  /// socket nor an ended attempt is waited out to a timeout.
  static Future<T?> _unlessLinkLost<T extends Object>(
    Future<T> future,
    Completer<void> linkLost,
  ) => Future.any<T?>([future, linkLost.future.then((_) => null)]);

  /// Completes the handshake's link-lost signal, which ends the wait of
  /// an attempt suspended on it.
  void _endHandshakeWait() {
    final linkLost = _handshakeLinkLost;
    if (linkLost != null && !linkLost.isCompleted) linkLost.complete();
    _handshakeLinkLost = null;
  }

  Future<void> _failHandshake(
    Emitter<CncConnectionState> emit,
    ConnectionErrorReason reason,
    String url,
  ) async {
    await _tearDownLink();
    // A later attempt or a disconnect request handled during the teardown
    // owns the state.
    if (_attempt != null || state is CncDisconnected) return;
    _emitValidated(emit, CncConnectionError(reason: reason, url: url));
    _reportConnectionError(reason);
  }

  Future<void> _onDisconnectRequested(
    DisconnectRequested event,
    Emitter<CncConnectionState> emit,
  ) async {
    await _tearDownLink();
    // A connect requested during the teardown owns the state.
    if (_attempt != null) return;
    emit(const CncDisconnected());
    _publishConnection("Disconnected at the operator's request");
  }

  Future<void> _onTransportClosed(
    _TransportClosed event,
    Emitter<CncConnectionState> emit,
  ) async {
    if (state is! CncConnected) return;
    _log.warning('Transport closed while connected');
    await _tearDownLink();
    // A disconnect request handled during the teardown has already left
    // the connected state.
    if (state is! CncConnected) return;
    _emitValidated(emit, const CncDisconnected(reason: linkLostReason));
    _journal.publish(
      OperatorEvent(
        subject: connectionSubject,
        source: .cncConnection,
        summary: 'Connection lost: $_linkLostCause',
        attention: UserTaskFactory.communicationDisconnected(
          reason: _linkLostCause,
        ),
      ),
    );
  }

  /// Release everything a connection holds: the handshake and connected
  /// listeners, the link's probe or session, and the socket.
  ///
  /// The transport listener is cancelled before the socket closes, so the
  /// close this method causes is not taken for a link loss.
  ///
  /// The attempt that owned the link ends before the first await, so its
  /// suspended continuation finds itself superseded.
  Future<void> _tearDownLink() async {
    _attempt = null;
    _endHandshakeWait();
    await _deviceInfoSub?.cancel();
    _deviceInfoSub = null;
    await _transportStateSub?.cancel();
    _transportStateSub = null;

    // The session is disposed with the link it held, so the next link
    // reads nothing of it (§spec:backend-detection).
    _links.close();

    await _closeTransport();
  }

  Future<void> _closeTransport() async {
    try {
      await _transportService.disconnect();
    } on Exception catch (e) {
      _log.severe('Disconnect failed', e);
    }
  }

  void _onDeviceInfoReceived(
    _DeviceInfoReceived event,
    Emitter<CncConnectionState> emit,
  ) {
    if (state case final CncConnected connected) {
      emit(connected.copyWith(deviceInfo: event.deviceInfo));
    }
  }

  /// Follow the identity the connected controller reports of itself.
  ///
  /// The link's session reads it off the wire, so the bloc carries no
  /// protocol-specific parsing.
  void _startDeviceInfoListener() {
    _deviceInfoSub?.cancel();
    _deviceInfoSub = _links.deviceInfo.listen(
      (info) => add(_DeviceInfoReceived(info)),
    );
  }

  /// Follow the transport from the open socket on. It reports `false`
  /// when the peer closes the socket, when the socket fails, and when a
  /// send finds it broken.
  void _startTransportStateListener() {
    _transportStateSub?.cancel();
    _transportStateSub = _transportService.connectionStateStream.listen((
      isOpen,
    ) {
      if (isOpen) return;
      final handshakeLinkLost = _handshakeLinkLost;
      if (handshakeLinkLost == null) {
        add(const _TransportClosed());
      } else if (!handshakeLinkLost.isCompleted) {
        handshakeLinkLost.complete();
      }
    });
  }

  void _reportConnectionError(ConnectionErrorReason reason) {
    final message = switch (reason) {
      .transportFailed => 'Transport connection failed',
      .noResponse =>
        'No controller response — verify controller address and power',
      .anotherSender =>
        'Controller detected — another sender has exclusive control',
      .protocolMismatch =>
        'Bridge protocol version mismatch — update Rove or the '
            'LinuxCNC bridge so both speak a common version',
      .ambiguousController =>
        'Controller not identified — it answers as more than one kind of '
            'controller',
    };

    _journal.publish(
      OperatorEvent(
        subject: connectionSubject,
        source: .cncConnection,
        summary: 'Connection failed: $message',
        attention: UserTaskFactory.communicationConnectionError(message),
      ),
    );
  }

  /// Publishes an event on the connection that asks nothing of the
  /// operator. As the newest event of its subject, it supersedes an
  /// earlier failure, so that failure's task no longer shows.
  void _publishConnection(String summary) {
    _journal.publish(
      OperatorEvent(
        subject: connectionSubject,
        source: .cncConnection,
        summary: summary,
      ),
    );
  }

  @override
  Future<void> close() async {
    _endHandshakeWait();
    await _deviceInfoSub?.cancel();
    await _transportStateSub?.cancel();
    return super.close();
  }
}
