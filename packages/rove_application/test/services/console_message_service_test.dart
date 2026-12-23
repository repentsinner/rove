import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class _MockCommunicationService extends Mock implements CommunicationService {}

class _MockJoggingBloc extends Mock implements JoggingBloc {}

class _MockSystemLifecycleCubit extends Mock implements SystemLifecycleCubit {}

final _acceptsInput = SystemLifecycleState(
  SystemLifecycle.operational(capabilities: const {MachineCapability.canMdi}),
);

final _refusesInput = SystemLifecycleState(SystemLifecycle.operational());

/// @spec §spec:mdi-console — the console consumes a backend-neutral
/// [ConsoleMessage] stream. It appends and coalesces messages without
/// depending on any backend's message types.
void main() {
  group('ConsoleMessageService neutral stream consumption', () {
    late ConsoleMessageService service;
    late _MockCommunicationService comm;
    late _MockJoggingBloc jogging;
    late StreamController<ConsoleMessage> messages;
    late _MockSystemLifecycleCubit lifecycle;
    late SystemLifecycleState lifecycleState;

    setUpAll(() => registerFallbackValue(() async => false));

    setUp(() {
      comm = _MockCommunicationService();
      messages = StreamController<ConsoleMessage>.broadcast();
      lifecycle = _MockSystemLifecycleCubit();
      lifecycleState = SystemLifecycleState(SystemLifecycle.disconnected());
      when(() => lifecycle.state).thenAnswer((_) => lifecycleState);

      when(() => comm.consoleMessages).thenAnswer((_) => messages.stream);

      jogging = _MockJoggingBloc();
      when(() => comm.commandsJog(any())).thenReturn(false);

      service = ConsoleMessageService(comm, jogging, lifecycle);
    });

    tearDown(() async {
      service.dispose();
      await messages.close();
    });

    /// @spec §spec:grblhal-message-routing — a line the link refused or
    /// dropped is shown as not sent
    group('a typed line', () {
      Future<void> connect() async => lifecycleState = _acceptsInput;

      /// @spec §spec:mdi-console — the lifecycle's capabilities gate input
      test('typed while the controller does not accept input is not '
          'sent', () async {
        when(() => comm.sendCommand(any())).thenAnswer((_) async => true);
        lifecycleState = _refusesInput;

        await service.sendCommand('G0 X1');

        verifyNever(() => comm.sendCommand(any()));
        expect(service.canAcceptInput, isFalse);
      });

      test('typed on a closed link is not sent', () async {
        when(() => comm.sendCommand(any())).thenAnswer((_) async => true);

        await service.sendCommand('G0 X1');

        verifyNever(() => comm.sendCommand(any()));
      });

      /// @spec §spec:jogging — a typed jog obeys the jog rule
      test('that jogs while the rule refuses a jog is not sent', () async {
        when(() => comm.commandsJog(any())).thenReturn(true);
        when(() => jogging.sendTypedJog(any())).thenAnswer((_) async => false);
        await connect();

        await service.sendCommand(r'$J=G91 X1 F100');

        verifyNever(() => comm.sendCommand(any()));
        expect(
          service.messages.last.value,
          startsWith(r'Not sent: $J=G91 X1 F100'),
        );
      });

      test('that jogs is sent through the jog rule', () async {
        when(() => comm.commandsJog(any())).thenReturn(true);
        when(() => comm.sendCommand(any())).thenAnswer((_) async => true);
        when(() => jogging.sendTypedJog(any())).thenAnswer(
          (invocation) =>
              (invocation.positionalArguments.first
                  as Future<bool> Function())(),
        );
        await connect();

        await service.sendCommand(r'$J=G91 X1 F100');

        verify(() => comm.sendCommand(r'$J=G91 X1 F100')).called(1);
        expect(service.messages.map((m) => m.value), [r'$J=G91 X1 F100']);
      });

      test('that was sent is shown alone', () async {
        when(() => comm.sendCommand(any())).thenAnswer((_) async => true);
        await connect();

        await service.sendCommand('G0 X1');

        expect(service.messages.map((m) => m.value), ['G0 X1']);
      });

      test('that the link did not send is shown as not sent', () async {
        when(() => comm.sendCommand(any())).thenAnswer((_) async => false);
        await connect();

        await service.sendCommand('G0 X1');

        expect(service.messages.map((m) => m.value), [
          'G0 X1',
          'Not sent: G0 X1. Send it again.',
        ]);
      });
    });

    /// Changes the stream carried, in order.
    Future<List<ConsoleHistoryChange>> collect(void Function() act) async {
      final changes = <ConsoleHistoryChange>[];
      final sub = service.changes.listen(changes.add);
      act();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      return changes;
    }

    test('appends a neutral console message to history', () async {
      final message = ConsoleMessage.error('error:20: bad gcode');
      final changes = await collect(() => messages.add(message));

      expect(service.messages, hasLength(1));
      expect(service.messages.single.value, 'error:20: bad gcode');
      // The stream carries the one new message, not a copy of the history.
      expect(changes, hasLength(1));
      final appended = changes.single as ConsoleMessageAppended;
      expect(appended.message, same(message));
      expect(appended.evicted, 0);
    });

    test('coalesces repeated messages with the same key', () async {
      final changes = await collect(
        () => messages
          ..add(ConsoleMessage.fromMachine('ok'))
          ..add(ConsoleMessage.fromMachine('ok')),
      );

      // Two acks collapse into one line (count incremented).
      expect(service.messages, hasLength(1));
      expect(service.messages.single.count, 2);
      expect(changes, hasLength(2));
      final coalesced = changes.last as ConsoleMessageCoalesced;
      expect(coalesced.index, 0);
      expect(coalesced.message.count, 2);
    });

    test('evicts the oldest message past the retained limit', () async {
      const limit = ConsoleMessageService.maxConsoleMessages;
      final changes = await collect(() {
        for (var i = 0; i <= limit; i++) {
          messages.add(ConsoleMessage.fromMachine('line $i'));
        }
      });

      expect(service.messages, hasLength(limit));
      expect(service.messages.first.value, 'line 1');
      final last = changes.last as ConsoleMessageAppended;
      expect(last.message.value, 'line $limit');
      expect(last.evicted, 1);
    });

    test('clearing the history emits one clear', () async {
      messages.add(ConsoleMessage.fromMachine('ok'));
      await Future<void>.delayed(Duration.zero);

      final changes = await collect(service.clearHistory);

      expect(service.messages, isEmpty);
      expect(changes.single, isA<ConsoleHistoryCleared>());
    });
  });
}
