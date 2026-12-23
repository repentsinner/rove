import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_backend_grblhal/src/grblhal_introspection_service.dart';
import 'package:test/test.dart';

ControllerMessage _status(String content) =>
    ControllerMessage(content: content, type: ControllerMessageType.status);

ControllerMessage _line(String content) =>
    ControllerMessage(content: content, type: ControllerMessageType.other);

/// The `ok` that ends the controller's reply to `$pins`.
const _pinsAnswered = ControllerMessage(
  content: 'ok',
  type: ControllerMessageType.acknowledgment,
  answeredLine: r'$pins',
);

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);

/// A fragment of the operator's real `$pins` reply.
const _pinsLines = [
  '[PIN:PB12,Emergency stop]',
  '[PIN:PC4,Probe]',
  '[PIN:PB5,X limit min]',
  '[PIN:PA15,X home]',
  '[PIN:PD12,Aux in 0,P0]',
  '[PIN:PA0,Aux analog in 0,E0]',
];

void main() {
  group('GrblHalIntrospectionService', () {
    late StreamController<ControllerMessage> messages;
    late List<MachineCommand> sent;
    late FakeConnectionStateProvider link;
    late GrblHalIntrospectionService service;

    setUp(() {
      messages = StreamController<ControllerMessage>.broadcast();
      sent = [];
      link = FakeConnectionStateProvider.opened();
      service = GrblHalIntrospectionService(
        link: link,
        messageStream: messages.stream,
        send: (command) async {
          sent.add(command);
          return true;
        },
      );
    });

    tearDown(() async {
      await service.dispose();
      await messages.close();
    });

    Future<void> feed(Iterable<String> lines) async {
      for (final line in lines) {
        messages.add(_line(line));
      }
      await Future<void>.delayed(Duration.zero);
    }

    /// The controller answers `$pins` with [lines] and then its `ok`.
    Future<void> feedPinsReply(Iterable<String> lines) async {
      for (final line in lines) {
        messages.add(_line(line));
      }
      messages.add(_pinsAnswered);
      await Future<void>.delayed(Duration.zero);
    }

    Future<List<String>> rosterNames() async => [
      for (final node in await service.enumerate()) node.name,
    ];

    String? commandString(MachineCommand c) =>
        c is SystemCommand ? c.command : null;

    test('canEnumerate is always true (the status stream is the source)', () {
      expect(service.canEnumerate, isTrue);
    });

    test('first enumerate queries \$pins and \$pinstate', () async {
      await service.enumerate();
      final strings = sent.map(commandString).toList();
      expect(strings, contains(r'$pins'));
      expect(strings, contains(r'$pinstate'));
    });

    test('re-queries \$pinstate but not \$pins on later polls', () async {
      await service.enumerate();
      sent.clear();
      await service.enumerate();
      final strings = sent.map(commandString).toList();
      expect(strings, contains(r'$pinstate'));
      expect(strings, isNot(contains(r'$pins')));
    });

    /// @spec §spec:grblhal-message-routing — a periodic poll does not
    /// stack behind a line the link holds back
    group('while the link holds a query back', () {
      late Completer<bool> held;
      late List<MachineCommand> offered;
      late GrblHalIntrospectionService waiting;

      setUp(() {
        held = Completer<bool>();
        offered = [];
        waiting = GrblHalIntrospectionService(
          link: link,
          messageStream: messages.stream,
          send: (command) {
            offered.add(command);
            return held.future;
          },
        );
      });

      tearDown(() => waiting.dispose());

      test('a poll returns without waiting for the link', () async {
        expect(await waiting.enumerate(), isA<List<IntrospectionNode>>());
        expect(held.isCompleted, isFalse);
      });

      test('a later poll offers no second \$pinstate', () async {
        await waiting.enumerate();
        await waiting.enumerate();

        expect(
          offered.map(commandString).where((c) => c == r'$pinstate'),
          hasLength(1),
        );
      });

      test('the poll after the query is sent offers the next', () async {
        await waiting.enumerate();
        held.complete(true);
        await Future<void>.delayed(Duration.zero);

        await waiting.enumerate();

        expect(
          offered.map(commandString).where((c) => c == r'$pinstate'),
          hasLength(2),
        );
      });

      test('a \$pins query the link dropped is asked again', () async {
        await waiting.enumerate();
        held.complete(false);
        await Future<void>.delayed(Duration.zero);

        await waiting.enumerate();

        expect(
          offered.map(commandString).where((c) => c == r'$pins'),
          hasLength(2),
        );
      });
    });

    test('returns the Pn: vocabulary before any \$pins reply', () async {
      final nodes = await service.enumerate();
      expect(nodes, isNotEmpty);
      expect(nodes.map((n) => n.name), contains('limit.x'));
      expect(nodes.every((n) => n.value == '0'), isTrue);
    });

    test('builds the roster from the \$pins reply', () async {
      await feedPinsReply(_pinsLines);
      final nodes = await service.enumerate();
      final byName = {for (final n in nodes) n.name: n};

      expect(
        byName.keys,
        containsAll(<String>['e-stop', 'home.x', 'aux.in.0']),
      );
      // Identity-only until a live source exists.
      expect(byName['home.x']!.value, isNull);
      expect(byName['aux.in.0']!.value, isNull);
    });

    /// @spec §spec:live-introspection — the roster is one whole reply
    group('the roster', () {
      test('is the Pn: vocabulary until the reply is answered', () async {
        final before = await rosterNames();
        await feed(_pinsLines);

        expect(await rosterNames(), before);
      });

      test('is replaced by a second reply', () async {
        await feedPinsReply(_pinsLines);
        final once = await rosterNames();
        await feedPinsReply(_pinsLines);

        expect(await rosterNames(), once);
      });

      test('keeps the last whole reply when a query is refused', () async {
        await feedPinsReply(_pinsLines);
        final once = await rosterNames();
        messages.add(
          const ControllerMessage(
            content: 'error:8',
            type: ControllerMessageType.error,
            answeredLine: r'$pins',
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(await rosterNames(), once);
      });

      test('takes a reply whose ok was lost', () async {
        await feed(_pinsLines);
        messages.add(
          const ControllerMessage(
            content: '[GC:G0 G54]',
            type: ControllerMessageType.other,
            lostLines: [RecordedLine(r'$pins', MessageOrigin.system)],
          ),
        );
        await Future<void>.delayed(Duration.zero);

        expect(await rosterNames(), contains('aux.in.0'));
      });
    });

    /// @spec §spec:derived-state — the roster is keyed by the link
    /// generation
    group('on the next link', () {
      setUp(() async {
        await service.enumerate();
        await feedPinsReply(_pinsLines);
        messages.add(_status('<Idle|MPos:0.0,0.0,0.0|Pn:XP>'));
        await Future<void>.delayed(Duration.zero);
        link
          ..emit(const CncDisconnected())
          ..emit(_reconnected);
        sent.clear();
      });

      test('the roster holds nothing of the last controller', () async {
        expect(await rosterNames(), isNot(contains('aux.in.0')));
      });

      test(r'asks $pins again', () async {
        await service.enumerate();

        expect(sent.map(commandString), contains(r'$pins'));
      });

      test('shows nothing while the link is closed', () async {
        link.emit(const CncDisconnected());

        expect(await service.enumerate(), isEmpty);
        expect(sent, isEmpty);
      });
    });

    test('overlays the latest Pn: field onto the \$pins roster', () async {
      await feedPinsReply(_pinsLines);
      messages.add(_status('<Idle|MPos:0.0,0.0,0.0|Pn:XP>'));
      await Future<void>.delayed(Duration.zero);

      final nodes = await service.enumerate();
      final byName = {for (final n in nodes) n.name: n.value};
      expect(byName['limit.x'], '1');
      expect(byName['probe'], '1');
      expect(byName['e-stop'], '0');
    });

    test('overlays \$pinstate live values onto the aux rows', () async {
      await feedPinsReply(_pinsLines);
      await feed(['[PINSTATE:DIN|P0|3|N|I|1]']);
      final nodes = await service.enumerate();
      final byName = {for (final n in nodes) n.name: n.value};
      expect(byName['aux.in.0'], '1');
      // No state for E0 → identity-only.
      expect(byName['aux.analog-in.0'], isNull);
    });

    test(
      'an empty \$pinstate reply leaves the aux rows identity-only',
      () async {
        // Operator's reference controller: $pinstate returns just `ok`.
        await feedPinsReply(_pinsLines);
        await feed(['ok']);
        final nodes = await service.enumerate();
        final byName = {for (final n in nodes) n.name: n.value};
        expect(byName['aux.in.0'], isNull);
        expect(byName['aux.analog-in.0'], isNull);
        // The rest of the roster is unaffected.
        expect(byName.containsKey('e-stop'), isTrue);
      },
    );

    test('overlays \$pinstate live values onto non-aux rows by '
        'description', () async {
      // A home pin has no `Pn:` source; its live state arrives only via
      // `$pinstate`, matched by the description grblHAL shares with `$pins`.
      await feedPinsReply(_pinsLines);
      await feed(['[PINSTATE:DIN|X home|12|N|I|1]']);
      final nodes = await service.enumerate();
      final byName = {for (final n in nodes) n.name: n.value};
      expect(byName['home.x'], '1');
    });

    test('pauses the \$pinstate poll while a program is streaming', () async {
      // A queued `$` command must not be injected mid-stream.
      await feedPinsReply(_pinsLines);
      messages.add(_status('<Run|MPos:0.0,0.0,0.0|FS:500,12000>'));
      await Future<void>.delayed(Duration.zero);
      sent.clear();

      await service.enumerate();
      expect(sent.map(commandString), isNot(contains(r'$pinstate')));
      expect(sent.map(commandString), isNot(contains(r'$pins')));
    });

    test('resumes the poll once streaming ends', () async {
      messages.add(_status('<Run|MPos:0.0,0.0,0.0>'));
      await Future<void>.delayed(Duration.zero);
      await service.enumerate(); // paused — nothing sent

      messages.add(_status('<Idle|MPos:0.0,0.0,0.0>'));
      await Future<void>.delayed(Duration.zero);
      sent.clear();

      await service.enumerate();
      expect(sent.map(commandString), contains(r'$pinstate'));
    });

    test('the poll crosses the seam as a system command', () async {
      // The poll is tagged system-origin at the send seam (the repository
      // defaults to MessageOrigin.system), so its replies stay out of the
      // operator console (§spec:grblhal-message-routing). At this seam the
      // command is a SystemCommand.
      await service.enumerate();
      expect(sent.every((c) => c is SystemCommand), isTrue);
    });
  });
}
