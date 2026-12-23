import 'dart:async';
import 'dart:convert';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart';

/// Sends one bridge control-plane frame (pre-encoded ProtoJSON).
typedef BridgeFrameSender = void Function(String frame);

/// LinuxCNC interpreter validation over the bridge's `validate`
/// control-plane command (§spec:controller-interpreter-validation).
///
/// Each request carries a key the bridge copies into its reply, and the
/// request takes only the reply that carries its key
/// (§spec:memoized-derivations, long-running derivations). The frame
/// stream is shared by every request and outlives a link, so a reply to a
/// request given up earlier arrives while a later one waits, and arrival
/// order says nothing about which program a verdict is for.
///
/// Depends on a narrow sender + frame stream rather than the full
/// coordination service, so it is testable without a live transport.
class BridgeInterpreterValidationService
    implements InterpreterValidationService {
  /// How long a request waits for its reply. The bridge bounds the
  /// interpreter run at 30 s, so a reply still missing after this is lost.
  static const Duration defaultTimeout = Duration(seconds: 35);

  /// The wire name of the field that carries a request's key.
  static const String _requestIdField = 'request_id';

  final BridgeFrameSender _send;
  final Stream<String> _incomingFrames;
  final ConnectionStateProvider _link;
  final Duration _timeout;

  /// Counts the requests sent on the link of [_countedGeneration], so
  /// each request's key is its own there. A link starts its count again:
  /// a reply travels only on the link of its request, and a reconnect then
  /// writes what a first connection writes (§spec:derived-state).
  int _requestsSent = 0;
  int? _countedGeneration;

  /// The requests that wait for a reply. Each one fails when its link
  /// closes, so all of them belong to the open link.
  int _requestsInFlight = 0;

  BridgeInterpreterValidationService({
    required BridgeFrameSender send,
    required Stream<String> incomingFrames,
    required ConnectionStateProvider link,
    Duration timeout = defaultTimeout,
  }) : _send = send,
       _incomingFrames = incomingFrames,
       _link = link,
       _timeout = timeout;

  /// Returns a key no other request of the link of [generation] carries.
  String _nextRequestId(int generation) {
    if (_countedGeneration != generation) {
      _countedGeneration = generation;
      _requestsSent = 0;
    }

    return '${++_requestsSent}';
  }

  @override
  Future<InterpreterValidationResult> validate(
    String controllerPath, {
    required String? contentSha256,
  }) async {
    final generation = _link.openLinkGeneration;
    if (generation == null) {
      throw const InterpreterValidationException('no link is open');
    }

    final requestId = _nextRequestId(generation);
    final reply = Completer<ValidationResult>();
    void fail(InterpreterValidationException failure) {
      if (!reply.isCompleted) reply.completeError(failure);
    }

    void refused(BridgeError error) => fail(
      InterpreterValidationException(
        'the bridge refused the validate request: '
        '${error.hasDetail() ? error.detail : error.error}',
      ),
    );

    // Subscribe before sending so a fast reply cannot race ahead of the
    // listener.
    final frames = _incomingFrames.listen((frame) {
      if (reply.isCompleted) return;
      switch (LinuxCncMessageParser.parse(frame)) {
        case final ValidationResult result when result.requestId == requestId:
          reply.complete(result);
        case final ValidationResult result when result.requestId.isEmpty:
          // A bridge that predates the key. Its reply may answer an
          // earlier request, so it is a verdict on no known program.
          fail(
            const InterpreterValidationOutdatedException(
              'the bridge answered without a request key',
            ),
          );
        case final BridgeError error when error.requestId == requestId:
          refused(error);
        case final BridgeError error
            when _requestsInFlight == 1 && _predatesRequestKey(frame):
          // A bridge that predates the key names no request on an error.
          // With one request waiting, the error is taken as its answer, so
          // the operator reads the bridge's reason in place of a timeout.
          refused(error);
      }
    });
    // The reply travels on the link the request was sent on. Once that
    // link closes, the reply cannot arrive.
    final links = _link.connectionStateStream.listen((_) {
      if (_link.openLinkGeneration != generation) {
        fail(
          const InterpreterValidationException(
            'the link closed before the bridge answered validate',
          ),
        );
      }
    });
    final timer = Timer(
      _timeout,
      () => fail(
        const InterpreterValidationException(
          'bridge did not answer validate within the timeout',
        ),
      ),
    );

    final ValidationResult result;
    _requestsInFlight++;
    try {
      try {
        _send(BridgeRequests.validate(controllerPath, requestId: requestId));
      } on Object catch (error) {
        throw InterpreterValidationException(
          'failed to send validate request: $error',
        );
      }
      result = await reply.future;
    } finally {
      _requestsInFlight--;
      timer.cancel();
      await frames.cancel();
      await links.cancel();
    }

    if (contentSha256 != null &&
        result.sha256.toLowerCase() != contentSha256.toLowerCase()) {
      throw InterpreterValidationException(
        'the program at $controllerPath changed on the controller since it '
        'was fetched',
      );
    }

    return InterpreterValidationResult(
      ok: result.ok,
      errorText: result.errorText,
      lineText: result.lineText,
      lineNumber: result.lineNumber,
    );
  }

  /// Whether the bridge that sent the error [frame] predates the request
  /// key. A bridge that knows the key prints the field on every error,
  /// empty on one that answers another frame, so only the older bridge
  /// leaves the field out.
  static bool _predatesRequestKey(String frame) {
    final decoded = jsonDecode(frame);

    return decoded is Map<String, Object?> &&
        !decoded.containsKey(_requestIdField);
  }
}
