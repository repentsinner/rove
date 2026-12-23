import 'dart:async';

import '../entities/connection_state.dart';
import '../entities/machine_status.dart';
import '../services/connection_state_provider.dart';

/// A link a test opens and closes by hand.
///
/// It counts a generation for each link it opens, as the connection bloc
/// does, and delivers each state to its listeners before [emit] returns.
class FakeConnectionStateProvider implements ConnectionStateProvider {
  FakeConnectionStateProvider();

  /// Starts on an open link to an idle grblHAL controller at [url].
  FakeConnectionStateProvider.opened({String url = openedUrl}) {
    emit(
      CncConnected(
        url: url,
        machineStatus: MachineStatus.idle,
        backend: ControllerBackend.grblHal,
      ),
    );
  }

  /// The address [FakeConnectionStateProvider.opened] connects to.
  static const String openedUrl = 'ws://controller.test';

  final StreamController<CncConnectionState> _states =
      StreamController<CncConnectionState>.broadcast(sync: true);

  CncConnectionState _state = const CncDisconnected();
  int _linkGeneration = 0;

  @override
  Stream<CncConnectionState> get connectionStateStream => _states.stream;

  @override
  CncConnectionState get connectionState => _state;

  @override
  int get linkGeneration => _linkGeneration;

  /// The link moves to [state].
  void emit(CncConnectionState state) {
    if (state.linkOpen && !_state.linkOpen) _linkGeneration++;
    _state = state;
    _states.add(state);
  }

  Future<void> close() => _states.close();
}
