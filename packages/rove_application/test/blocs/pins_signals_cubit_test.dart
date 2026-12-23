import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_application/src/blocs/event_journal/event_journal.dart';
import 'package:rove_application/src/blocs/pins_signals_cubit.dart';
import 'package:test/test.dart';

class _FakeIntrospection implements HalIntrospectionService {
  _FakeIntrospection(this.nodes);
  List<IntrospectionNode> nodes;
  int calls = 0;
  Exception? error;

  /// When set, an enumeration finishes when the test completes it.
  Completer<List<IntrospectionNode>>? pending;

  @override
  bool canEnumerate = true;

  @override
  Future<List<IntrospectionNode>> enumerate() async {
    calls++;
    if (error != null) throw error!;
    final pending = this.pending;
    if (pending != null) return pending.future;
    return nodes;
  }
}

CncConnected _connected(ControllerBackend backend) => CncConnected(
  url: 'ws://x',
  machineStatus: MachineStatus.idle,
  backend: backend,
);

void main() {
  group('PinsSignalsCubit', () {
    late _FakeIntrospection introspection;
    late FakeConnectionStateProvider connection;

    final sampleNodes = [
      const IntrospectionNode(
        name: 'joint.0.pos-fb',
        kind: IntrospectionKind.pin,
        type: IntrospectionType.float,
        direction: IntrospectionDirection.out,
        value: '12.5',
      ),
    ];

    late EventJournal journal;

    setUp(() {
      introspection = _FakeIntrospection([]);
      journal = EventJournal();
      addTearDown(journal.close);
      connection = FakeConnectionStateProvider();
    });

    tearDown(() => connection.close());

    PinsSignalsCubit build() => PinsSignalsCubit(
      introspectionService: introspection,
      connectionProvider: connection,
      eventJournal: journal,
      pollInterval: const Duration(milliseconds: 20),
    );

    test('does not poll while hidden', () async {
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(introspection.calls, 0);
      await cubit.close();
    });

    test(
      'polls and emits nodes when visible and the service can enumerate',
      () async {
        introspection.nodes = sampleNodes;
        final cubit = build();
        connection.emit(_connected(ControllerBackend.linuxCnc));
        cubit.setVisible(true);

        await Future<void>.delayed(const Duration(milliseconds: 60));

        expect(introspection.calls, greaterThan(0));
        expect(cubit.state, isA<PinsSignalsLoaded>());
        expect((cubit.state as PinsSignalsLoaded).nodes, sampleNodes);
        await cubit.close();
      },
    );

    test('polls on grblHAL when the service can enumerate', () async {
      introspection.nodes = sampleNodes;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.grblHal));
      cubit.setVisible(true);

      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(introspection.calls, greaterThan(0));
      await cubit.close();
    });

    test('does not poll when the service cannot enumerate', () async {
      introspection
        ..nodes = sampleNodes
        ..canEnumerate = false;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.grblHal));
      cubit.setVisible(true);

      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(introspection.calls, 0);
      await cubit.close();
    });

    test('stops polling when hidden again', () async {
      introspection.nodes = sampleNodes;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final countAtHide = introspection.calls;

      cubit.setVisible(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // No more than one in-flight poll may complete after hiding.
      expect(introspection.calls - countAtHide, lessThanOrEqualTo(1));
      await cubit.close();
    });

    test('stops polling when the source goes away on disconnect', () async {
      introspection.nodes = sampleNodes;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final countAtDisconnect = introspection.calls;

      // The routing service drops the source on disconnect; model that by
      // flipping the capability before emitting the connection change.
      introspection.canEnumerate = false;
      connection.emit(const CncDisconnected());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(introspection.calls - countAtDisconnect, lessThanOrEqualTo(1));
      await cubit.close();
    });

    test('discards the loaded pins when the link closes', () async {
      introspection.nodes = sampleNodes;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(cubit.state, isA<PinsSignalsLoaded>());

      introspection.canEnumerate = false;
      connection.emit(const CncDisconnected());
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(cubit.state, isA<PinsSignalsInitial>());
      await cubit.close();
    });

    /// @spec §spec:memoized-derivations — a long-running derivation's
    /// result carries the key it started with
    test('discards an enumeration that finishes on another link than the '
        'one it started on', () async {
      final pending = introspection.pending = Completer();
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);
      await Future<void>.delayed(Duration.zero);
      expect(introspection.calls, 1);

      connection
        ..emit(const CncDisconnected())
        ..emit(_connected(ControllerBackend.linuxCnc));
      pending.complete(sampleNodes);
      await Future<void>.delayed(Duration.zero);

      expect(cubit.state, isA<PinsSignalsInitial>());
      await cubit.close();
    });

    test('keeps the loaded pins while hidden on an open link', () async {
      introspection.nodes = sampleNodes;
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      cubit.setVisible(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(cubit.state, isA<PinsSignalsLoaded>());
      await cubit.close();
    });

    test('surfaces an error without crashing the poll loop', () async {
      introspection.error = const HalIntrospectionException('boom');
      final cubit = build();
      connection.emit(_connected(ControllerBackend.linuxCnc));
      cubit.setVisible(true);

      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(cubit.state, isA<PinsSignalsError>());
      await cubit.close();
    });

    test(
      'reports the failure once, to the journal, not in its state',
      () async {
        introspection.error = const HalIntrospectionException('boom');
        final cubit = build();
        connection.emit(_connected(ControllerBackend.linuxCnc));
        cubit.setVisible(true);

        // Several polls fail while the section stays visible.
        await Future<void>.delayed(const Duration(milliseconds: 100));

        final failures = journal.state.entries.map((entry) => entry.event);
        expect(failures, hasLength(1));
        expect(failures.single.summary, contains('boom'));
        expect(cubit.state, const PinsSignalsError());
        await cubit.close();
      },
    );
  });
}
