import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';

/// A link record whose facts a test sets: whether a jog is in motion, how
/// many lines of the run are unanswered, and whether rest is confirmed.
class FakeLinkMotionRecord implements LinkMotionRecord {
  FakeLinkMotionRecord({bool jogInMotion = false, this.unansweredRunLines = 0})
    : _jogInMotion = jogInMotion;

  final StreamController<bool> _changes = StreamController<bool>.broadcast(
    sync: true,
  );

  bool _jogInMotion;

  @override
  bool get jogInMotion => _jogInMotion;

  set jogInMotion(bool value) {
    if (value == _jogInMotion) return;
    _jogInMotion = value;
    _changes.add(value);
  }

  @override
  Stream<bool> get jogInMotionChanges => _changes.stream;

  @override
  int unansweredRunLines;

  @override
  Stream<void> get runLinesAnswered => const Stream.empty();

  final StreamController<void> _restConfirmations =
      StreamController<void>.broadcast(sync: true);

  bool _restConfirmed = false;

  @override
  bool get restConfirmed => _restConfirmed;

  set restConfirmed(bool value) {
    if (value == _restConfirmed) return;
    _restConfirmed = value;
    if (value) _restConfirmations.add(null);
  }

  @override
  Stream<void> get restConfirmations => _restConfirmations.stream;

  /// Whether a listener follows [restConfirmations].
  bool get restConfirmationsFollowed => _restConfirmations.hasListener;
}
