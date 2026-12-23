import 'dart:async';

import 'package:rove_domain/rove_domain.dart';

/// Whether a jog is active, the one fact the jog and start rules read
/// (§spec:jogging).
///
/// A jog is active from the moment the jogging bloc decides to send it
/// until the controller shows the machine at rest after it. The bloc holds
/// a claim from its decision until the send completes, so a start decided
/// in between sees the jog. The link's record ([LinkMotionRecord]) owns the
/// rest: the jog line on the wire, its reply, and the report of rest after
/// it, from any sender, the console included.
///
/// One instance serves the whole app, registered in the package's DI
/// module, so every composition root shares it.
class JogActivity {
  JogActivity(this._record) {
    // Lives as long as the app: one instance, never closed.
    _record.jogInMotionChanges.listen((_) => _changes.add(null));
  }

  final LinkMotionRecord _record;

  int _claims = 0;

  final StreamController<void> _changes = StreamController<void>.broadcast(
    sync: true,
  );

  /// Whether a jog is active.
  bool get active => _claims > 0 || _record.jogInMotion;

  /// Lines of the run being fed that the controller has not answered, read
  /// from the record that owns them.
  int get unansweredRunLines => _record.unansweredRunLines;

  /// Emits each time [unansweredRunLines] falls to zero.
  Stream<void> get runLinesAnswered => _record.runLinesAnswered;

  /// Emits each time [active] may have changed.
  Stream<void> get changes => _changes.stream;

  /// Holds a claim while [send] runs: the jog the caller decided on is
  /// active before its line reaches the record.
  Future<T> whileSending<T>(Future<T> Function() send) async {
    _claims++;
    _changes.add(null);
    try {
      return await send();
    } finally {
      _claims--;
      _changes.add(null);
    }
  }
}
