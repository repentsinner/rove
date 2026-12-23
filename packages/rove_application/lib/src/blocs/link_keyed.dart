import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show
        CncConnectionState,
        ConnectionStateProvider,
        LinkFact,
        OpenLinkGeneration;
import 'package:meta/meta.dart';

/// Keys a cubit's state by the link it was received on
/// (§spec:derived-state, §spec:memoized-derivations).
///
/// The controller owns the facts such a cubit holds, and they describe
/// the controller on one link. The cubit holds each emitted state in a
/// [LinkFact] under the generation of the link open at the emit. [state]
/// returns it while that link is open and [unknown] otherwise, so a closed
/// link and the next link both read as holding nothing. [emit] holds
/// nothing while the link is closed.
///
/// The cubit also follows the link's changes, and emits [unknown] when
/// the key stops matching, so a stream listener sees what a reader of
/// [state] sees.
///
/// A cubit that mixes this in names the link's owner by implementing
/// [link], and calls [followLink] in its constructor.
mixin LinkKeyed<State extends Object> on BlocBase<State> {
  /// The owner of the link.
  @protected
  ConnectionStateProvider get link;

  StreamSubscription<CncConnectionState>? _linkSubscription;

  /// The state last emitted on an open link.
  final LinkFact<State> _held = LinkFact<State>();

  State? _initialState;

  /// The state that holds no fact of any link: the state the cubit was
  /// constructed with, unless the cubit derives it from something else.
  @protected
  State get unknown => _initialState ??= super.state;

  /// Starts following the link. Call once, from the constructor.
  @protected
  void followLink() {
    _linkSubscription = link.connectionStateStream.listen(_onLinkState);
  }

  /// Runs after each connection state the link reports, once the held
  /// state has been checked against it.
  @protected
  void onLinkChanged(CncConnectionState connectionState) {}

  /// The generation of the open link, or null while the link is closed.
  @protected
  int? get openLinkGeneration => link.openLinkGeneration;

  @override
  State get state => _held.read(openLinkGeneration) ?? unknown;

  @protected
  @visibleForTesting
  @override
  void emit(State state) {
    assert(
      _linkSubscription != null,
      '$runtimeType emits before followLink: its listeners would not hear '
      'the link close',
    );
    // Read before the first emit, which is when the default is taken.
    final unknown = this.unknown;
    final generation = openLinkGeneration;
    if (generation == null) {
      _held.forget();
      _showUnknown(unknown);
      return;
    }
    // An equal state keeps the held instance, as Cubit.emit keeps its own:
    // a memo keyed by the identity of a fact would otherwise miss on every
    // snapshot that reports the fact again.
    if (_held.read(generation) == state) return;
    _held.hold(state, generation);
    super.emit(state);
  }

  void _onLinkState(CncConnectionState connectionState) {
    if (isClosed) return;
    final unknown = this.unknown;
    if (_held.read(openLinkGeneration) == null) _showUnknown(unknown);
    onLinkChanged(connectionState);
  }

  /// Emits [unknown] unless the stream's listeners saw it last.
  void _showUnknown(State unknown) {
    if (super.state != unknown) super.emit(unknown);
  }

  /// The cancel is not awaited: its future completes outside a widget
  /// test's fake clock, and a close awaited there would never return.
  @override
  Future<void> close() {
    unawaited(_linkSubscription?.cancel());
    return super.close();
  }
}
