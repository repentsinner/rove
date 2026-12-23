import 'dart:async';
import 'dart:isolate';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:tech_lines/tech_lines.dart' show PackedLines;

import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import 'line_packing.dart';
import 'thermion_scene_setup.dart' show ProgramLineBuilder;

/// Builds and recolors the line batches of [ProgramLinesElement]s on one
/// long-lived background isolate that keeps each category's program
/// (§spec:off-isolate-geometry).
///
/// A program crosses to the worker once, with the first request that names
/// it, and the worker prepares it there. A program held as source text, for
/// example, prepares by its parse. The text is an immutable string, which
/// crosses without a copy, so the UI isolate never copies the program
/// graph. Later requests for an equal program carry only
/// the element's inputs. A recolor returns only each batch's colors,
/// against the layout the build returned.
///
/// Requests are keyed by scene category. Each key has at most one request
/// in flight, and a newer request replaces one still queued. A request
/// overtaken by a newer one for its key completes with null, whether it
/// was queued or in flight, so its result is never applied
/// (§spec:frame-budget).
///
/// The isolate starts with the first request and stops on [dispose]; a
/// request after that starts a new one.
final class GeometryWorker implements ProgramLineBuilder {
  /// A worker that packs each program's lines with [pack], which runs on
  /// the worker isolate, so it is a top-level or static function.
  GeometryWorker({required LineBatchPacker pack}) : _pack = pack;

  final LineBatchPacker _pack;
  final Map<String, _Channel> _channels = {};

  ReceivePort? _responses;
  SendPort? _requests;
  Isolate? _isolate;
  Completer<void>? _exited;
  int _nextId = 0;
  int _programTransfers = 0;
  int _requestsSent = 0;

  /// Programs sent to the worker so far.
  @visibleForTesting
  int get programTransfers => _programTransfers;

  /// Requests sent to the worker so far, excluding those replaced while
  /// queued.
  @visibleForTesting
  int get requestsSent => _requestsSent;

  /// Whether the worker isolate is starting or running.
  @visibleForTesting
  bool get isRunning => _responses != null;

  /// Build [lines] into line batches for the category [key].
  ///
  /// Completes with null when a newer request for [key] overtakes this one
  /// or the worker is disposed.
  @override
  Future<List<PackedLineBatch>?> build(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  ) => _submit(key, _Kind.build, lines).then(
    (response) => switch (response) {
      _BuildResponse(:final batches) => [
        for (final batch in batches) batch.materialize(),
      ],
      _ => null,
    },
  );

  /// Each line batch's colors for [lines], for the category [key], whose
  /// program was built before.
  ///
  /// The layout is the one a build of [lines] returns. When the inputs
  /// change the layout, the colors no longer fit the built batches; the
  /// caller tells by their vertex counts and mixes, and builds instead.
  /// Completes with null as [build] does.
  @override
  Future<List<LineBatchColors>?> recolor(
    String key,
    ProgramLinesElement<Object?, Object?> lines,
  ) => _submit(key, _Kind.recolor, lines).then(
    (response) => switch (response) {
      _RecolorResponse(:final batches) => [
        for (final batch in batches) batch.materialize(),
      ],
      _ => null,
    },
  );

  /// Forget the program held for the category [key], whose program lines
  /// are gone. Its outstanding requests complete with null.
  @override
  void release(String key) {
    final channel = _channels.remove(key);
    if (channel == null) return;
    channel.inFlight?.complete(null);
    channel.queued?.complete(null);
    if (channel.held != null) _requests?.send(_Release(key));
  }

  /// Stop the worker isolate. Outstanding requests complete with null.
  @override
  Future<void> dispose() async {
    for (final channel in _channels.values) {
      channel.inFlight?.complete(null);
      channel.queued?.complete(null);
    }
    _channels.clear();

    final isolate = _isolate;
    final exited = _exited;
    final responses = _responses;
    _stopped();
    isolate?.kill(priority: Isolate.immediate);
    if (isolate != null) await exited?.future;
    responses?.close();
  }

  Future<_Response?> _submit(
    String key,
    _Kind kind,
    ProgramLinesElement<Object?, Object?> lines,
  ) {
    final job = _Job(kind, lines);
    final channel = _channels.putIfAbsent(key, _Channel.new);
    channel.queued?.complete(null);
    channel.queued = job;
    channel.inFlight?.superseded = true;
    _pump(key, channel);

    return job.result.future;
  }

  /// Send [channel]'s queued request when none of its requests is in
  /// flight, starting the worker first if it is not running.
  void _pump(String key, _Channel channel) {
    if (channel.inFlight != null) return;
    final job = channel.queued;
    if (job == null) return;
    final requests = _requests;
    if (requests == null) {
      _start();

      return;
    }

    channel
      ..queued = null
      ..inFlight = job;
    final program = job.lines.program;
    final isHeld = channel.held == program;
    if (!isHeld) {
      channel.held = program;
      _programTransfers++;
    }
    job.id = ++_nextId;
    _requestsSent++;
    requests.send(
      _Request(
        key: key,
        id: job.id,
        kind: job.kind,
        loaded: isHeld ? null : program,
        inputs: job.lines.inputs,
      ),
    );
  }

  void _start() {
    if (_responses != null) return;
    final responses = ReceivePort('geometry worker responses');
    final exited = Completer<void>();
    _responses = responses;
    _exited = exited;

    responses.listen((message) {
      final current = identical(_responses, responses);
      switch (message) {
        case null:
          exited.complete();
          responses.close();
          if (current) _lost(StateError('the geometry worker exited'));
        case SendPort() when current:
          _requests = message;
          _channels.forEach(_pump);
        case _Response() when current:
          _receive(message);
      }
    });

    unawaited(
      Isolate.spawn(
            _serve,
            _Startup(responses.sendPort, _pack),
            onExit: responses.sendPort,
            debugName: 'geometry worker',
          )
          .then((isolate) {
            if (identical(_responses, responses)) {
              _isolate = isolate;
            } else {
              // Disposed while starting.
              isolate.kill(priority: Isolate.immediate);
            }
          })
          .catchError((Object error, StackTrace stack) {
            if (!identical(_responses, responses)) return;
            responses.close();
            _lost(error, stack);
          }),
    );
  }

  void _receive(_Response response) {
    final channel = _channels[response.key];
    final job = channel?.inFlight;
    if (channel == null || job == null || job.id != response.id) return;

    channel.inFlight = null;
    if (job.superseded) {
      job.complete(null);
    } else if (response case _ErrorResponse(:final error, :final stackTrace)) {
      job.result.completeError(RemoteError(error, stackTrace));
    } else {
      job.complete(response);
    }
    _pump(response.key, channel);
  }

  /// Fail every outstanding request after the worker stopped unasked, and
  /// forget what it held, so the next request starts a new one.
  void _lost(Object error, [StackTrace? stack]) {
    for (final channel in _channels.values) {
      for (final job in [?channel.inFlight, ?channel.queued]) {
        job.result.completeError(error, stack);
      }
    }
    _channels.clear();
    _stopped();
  }

  void _stopped() {
    _responses = null;
    _requests = null;
    _isolate = null;
    _exited = null;
  }
}

enum _Kind { build, recolor }

/// One caller's request, until the worker answers it.
final class _Job {
  _Job(this.kind, this.lines);

  final _Kind kind;
  final ProgramLinesElement<Object?, Object?> lines;
  final Completer<_Response?> result = Completer();

  /// Set when the request is sent.
  int id = 0;

  /// Whether a newer request for the same key was made while this one was
  /// in flight.
  bool superseded = false;

  void complete(_Response? response) {
    if (!result.isCompleted) result.complete(response);
  }
}

/// The requests of one key.
final class _Channel {
  _Job? inFlight;
  _Job? queued;

  /// The program the worker holds for this key.
  LineProgram<Object?, Object?>? held;
}

// Messages between the UI isolate and the worker. Both isolates belong to
// one isolate group, so the classes cross by value.

final class _Request {
  const _Request({
    required this.key,
    required this.id,
    required this.kind,
    required this.loaded,
    required this.inputs,
  });

  final String key;
  final int id;
  final _Kind kind;

  /// A program the worker does not hold yet, which it prepares, or null
  /// to use the one it holds for [key].
  final LineProgram<Object?, Object?>? loaded;

  /// The element's inputs, which cross by value.
  final Object? inputs;
}

/// Tells the worker to forget the program it holds for [key].
final class _Release {
  const _Release(this.key);

  final String key;
}

sealed class _Response {
  const _Response(this.key, this.id);

  final String key;
  final int id;
}

final class _BuildResponse extends _Response {
  const _BuildResponse(super.key, super.id, this.batches);

  final List<_TransferredBatch> batches;
}

final class _RecolorResponse extends _Response {
  const _RecolorResponse(super.key, super.id, this.batches);

  final List<_TransferredColors> batches;
}

final class _ErrorResponse extends _Response {
  const _ErrorResponse(super.key, super.id, this.error, this.stackTrace);

  final String error;
  final String stackTrace;
}

/// A packed batch whose buffers cross to the UI isolate without a copy on
/// arrival.
final class _TransferredBatch {
  _TransferredBatch(PackedLineBatch batch)
    : key = batch.key,
      opacity = batch.opacity,
      carriesProgress = batch.carriesProgress,
      fadesWithGround = batch.fadesWithGround,
      hasVertexColors = batch.hasVertexColors,
      positions = TransferableTypedData.fromList([batch.lines.positions]),
      attribute0 = TransferableTypedData.fromList([batch.lines.attribute0]),
      uvs = TransferableTypedData.fromList([batch.lines.uvs]),
      uvs1 = TransferableTypedData.fromList([batch.lines.uvs1]),
      colors = TransferableTypedData.fromList([batch.lines.colors]),
      indices = TransferableTypedData.fromList([batch.lines.indices]);

  /// The batch key, which crosses as a value.
  final Object key;
  final double opacity;
  final bool carriesProgress;
  final bool fadesWithGround;
  final bool hasVertexColors;
  final TransferableTypedData positions;
  final TransferableTypedData attribute0;
  final TransferableTypedData uvs;
  final TransferableTypedData uvs1;
  final TransferableTypedData colors;
  final TransferableTypedData indices;

  PackedLineBatch materialize() => PackedLineBatch(
    key: key,
    opacity: opacity,
    carriesProgress: carriesProgress,
    fadesWithGround: fadesWithGround,
    lines: PackedLines(
      positions: positions.materialize().asFloat32List(),
      attribute0: attribute0.materialize().asFloat32List(),
      uvs: uvs.materialize().asFloat32List(),
      uvs1: uvs1.materialize().asFloat32List(),
      colors: colors.materialize().asFloat32List(),
      indices: indices.materialize().asUint32List(),
      hasVertexColors: hasVertexColors,
    ),
  );
}

/// One batch's colors, crossing as [_TransferredBatch] does.
final class _TransferredColors {
  _TransferredColors(PackedLineBatch batch)
    : hasVertexColors = batch.hasVertexColors,
      colors = TransferableTypedData.fromList([batch.lines.colors]);

  final bool hasVertexColors;
  final TransferableTypedData colors;

  LineBatchColors materialize() => LineBatchColors(
    hasVertexColors: hasVertexColors,
    colors: colors.materialize().asFloat32List(),
  );
}

/// What the worker isolate starts with: where to answer, and how to pack.
final class _Startup {
  const _Startup(this.client, this.pack);

  final SendPort client;
  final LineBatchPacker pack;
}

/// A program the worker holds for a key, and its prepared form once a
/// request prepared it.
final class _Held {
  _Held(this.program);

  final LineProgram<Object?, Object?> program;
  bool isPrepared = false;
  Object? prepared;
}

/// The worker isolate's entry point: answer requests on a port it sends
/// back to the client, holding each key's prepared program between them.
void _serve(_Startup startup) {
  final client = startup.client;
  final requests = ReceivePort('geometry worker requests');
  final held = <String, _Held>{};

  requests.listen((message) {
    if (message is _Release) {
      held.remove(message.key);

      return;
    }
    final request = message as _Request;
    final loaded = request.loaded;
    if (loaded != null) held[request.key] = _Held(loaded);
    final entry = held[request.key];
    if (entry == null) {
      client.send(
        _ErrorResponse(request.key, request.id, 'no program held', ''),
      );

      return;
    }

    try {
      // Prepared on the first request after a load, then kept. A
      // preparation that fails leaves the program unprepared, so the next
      // request tries again.
      if (!entry.isPrepared) {
        entry
          ..prepared = entry.program.prepare()
          ..isPrepared = true;
      }
      final batches = startup.pack(
        entry.program.build(entry.prepared, request.inputs),
      );
      client.send(switch (request.kind) {
        .build => _BuildResponse(request.key, request.id, [
          for (final batch in batches) _TransferredBatch(batch),
        ]),
        .recolor => _RecolorResponse(request.key, request.id, [
          for (final batch in batches) _TransferredColors(batch),
        ]),
      });
      // Any failure, an Error included, belongs to this request alone: the
      // worker and the programs it holds for other requests stay.
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stack) {
      client.send(_ErrorResponse(request.key, request.id, '$error', '$stack'));
    }
  });

  client.send(requests.sendPort);
}
