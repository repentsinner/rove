import 'dart:async';

import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:logging/logging.dart';
import 'package:rove_domain/rove_domain.dart';

final _log = Logger('HeldModelBounds');

/// Holds the one model bounds result the scene composes from, keyed by the
/// model file and its placement (§spec:model-bounds).
///
/// A result settles for the key it was read for. The scene asks for the
/// key of the model it composes, so a result for any other key gives no
/// bounds, and a read that a newer request replaced is discarded
/// (§spec:memoized-derivations).
final class HeldModelBounds {
  /// Creates a holder that reads through [_reader] and calls [onSettled]
  /// once the read of the latest requested key settles.
  HeldModelBounds(this._reader, {required this.onSettled});

  final ModelBoundsReader _reader;

  /// Called when the read of the latest requested key settles, with or
  /// without bounds.
  final void Function() onSettled;

  ({ModelBoundsKey key, BoundingBox? bounds})? _held;
  ModelBoundsKey? _reading;
  int _version = 0;

  /// A count that moves each time a result settles, so a memo that read
  /// the held result keys on it (§spec:memoized-derivations).
  int get version => _version;

  /// Returns the settled result for [key], whose bounds are null when the
  /// model is unreadable. Returns null while the result is pending, and
  /// starts its read when it is neither held nor being read.
  ({BoundingBox? bounds})? request(ModelBoundsKey key) {
    final held = _held;
    if (held != null && held.key == key) return (bounds: held.bounds);
    if (key != _reading) unawaited(_read(key));

    return null;
  }

  /// Returns the settled bounds for [key], or null while none have settled
  /// for it or its model is unreadable. Starts no read.
  BoundingBox? settledBounds(ModelBoundsKey key) {
    final held = _held;

    return held != null && held.key == key ? held.bounds : null;
  }

  Future<void> _read(ModelBoundsKey key) async {
    _reading = key;
    BoundingBox? bounds;
    try {
      bounds = await _reader.read(key);
    } on Exception catch (e) {
      _log.warning('model bounds unreadable: $e');
    }
    // A newer request replaced this one, so its model is no longer the one
    // the scene composes.
    if (key != _reading) return;
    _reading = null;
    _held = (key: key, bounds: bounds);
    _version++;
    onSettled();
  }
}
