import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    show CncConnected, CncDisconnected, MachineStatus, MessageDistributor;
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:test/test.dart';

/// A [MessageDistributor] exposing only the pinned-sample stream; the cubit
/// consumes nothing else. The test owns and closes the backing controller.
class _FakeDistributor implements MessageDistributor {
  _FakeDistributor(this._stream);

  final Stream<Map<String, String>> _stream;

  @override
  Stream<Map<String, String>> get pinnedSampleUpdates => _stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PinnedSamplesCubit', () {
    late StreamController<Map<String, String>> controller;
    late PinnedSamplesCubit cubit;
    late FakeConnectionStateProvider link;

    setUp(() {
      controller = StreamController<Map<String, String>>.broadcast();
      link = FakeConnectionStateProvider.opened();
      cubit = PinnedSamplesCubit(_FakeDistributor(controller.stream), link);
    });

    tearDown(() async {
      await cubit.close();
      await controller.close();
      await link.close();
    });

    /// @spec §spec:derived-state — the samples are facts of the link they
    /// arrived on.
    test('is empty once the link closes, and takes no sample from a closed '
        'link', () async {
      controller.add({'joint.0.pos-fb': '12.5'});
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.values, isNotEmpty);

      link.emit(const CncDisconnected());
      expect(cubit.state.values, isEmpty);

      controller.add({'joint.0.pos-fb': '13.0'});
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.values, isEmpty);

      link.emit(
        const CncConnected(
          url: 'ws://next.test',
          machineStatus: MachineStatus.idle,
          backend: .grblHal,
        ),
      );
      expect(cubit.state.values, isEmpty);
    });

    test('starts empty', () {
      expect(cubit.state.values, isEmpty);
    });

    test('carries the latest sampled (name, value) pairs', () async {
      controller.add({'joint.0.pos-fb': '12.5'});
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.values, {'joint.0.pos-fb': '12.5'});

      controller.add({'joint.0.pos-fb': '13.0'});
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state.values, {'joint.0.pos-fb': '13.0'});
    });

    test('does not re-emit when a frame repeats identical samples', () async {
      final emitted = <PinnedSamplesState>[];
      final sub = cubit.stream.listen(emitted.add);

      controller.add({'a': '1'});
      await Future<void>.delayed(Duration.zero);
      controller.add({'a': '1'});
      await Future<void>.delayed(Duration.zero);

      expect(emitted, hasLength(1));
      await sub.cancel();
    });
  });
}
