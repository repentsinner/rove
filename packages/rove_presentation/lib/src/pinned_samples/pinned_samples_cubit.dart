import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show ConnectionStateProvider, MessageDistributor;
import 'package:equatable/equatable.dart';
import 'package:injectable/injectable.dart';
import 'package:rove_application/rove_application.dart';

/// Latest display-rate samples of the operator's pinned HAL nodes
/// (SPEC §spec:live-introspection, Full-rate value sampling): each pinned
/// HAL node name mapped to its value this frame.
class PinnedSamplesState extends Equatable {
  /// HAL node name → sampled value. Empty before the first sample.
  final Map<String, String> values;

  const PinnedSamplesState({this.values = const {}});

  @override
  List<Object?> get props => [values];
}

/// Holds the LinuxCNC bridge's display-rate samples of pinned HAL nodes so
/// the Status panel's pinned region refreshes the operator's watched values
/// at display rate (SPEC §spec:live-introspection, §spec:pinned-status-items).
///
/// The bridge samples the pinned set by name each status frame and returns
/// the `(name, value)` pairs on the status stream; this cubit carries the
/// latest pairs, keyed by HAL node name, and the pinned region looks up its
/// rows by name. Equatable state suppresses a rebuild when a frame's samples
/// are unchanged. grblHAL never emits samples, so on that backend the state
/// stays empty and the pinned rows fall back to their slow tree value.
///
/// The samples are facts of the link they arrived on ([LinkKeyed]), so
/// the state is empty while the link is closed and on the next link until
/// its own first sample.
@lazySingleton
class PinnedSamplesCubit extends Cubit<PinnedSamplesState>
    with LinkKeyed<PinnedSamplesState> {
  final MessageDistributor _messageDistributor;

  final ConnectionStateProvider _link;

  @override
  ConnectionStateProvider get link => _link;

  StreamSubscription<Map<String, String>>? _subscription;

  PinnedSamplesCubit(this._messageDistributor, ConnectionStateProvider link)
    : _link = link,
      super(const PinnedSamplesState()) {
    followLink();
    _subscription = _messageDistributor.pinnedSampleUpdates.listen((values) {
      if (!isClosed) emit(PinnedSamplesState(values: values));
    });
  }

  @override
  Future<void> close() {
    _subscription?.cancel();
    return super.close();
  }
}
