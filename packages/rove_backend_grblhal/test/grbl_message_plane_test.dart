import 'dart:async';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';
import 'package:rove_backend_grblhal/src/outbound_line_record.dart';
import 'package:test/test.dart';

/// The receive capacity the controller reports in these tests.
const int _capacity = 22;

/// Lines of one size. Two fit in [_capacity] and three do not.
const String _first = 'G1X1000';
const String _second = 'G1X2000';
const String _third = 'G1X3000';
const String _fourth = 'G1X4000';
const String _fifth = 'G1X5000';

/// A line that fits in [_capacity] beside two of the lines above, and the
/// query whose answer is a parser-state report.
const String _short = r'$G';

/// A line short enough to go beside one of the lines above and the room
/// the record keeps for its markers.
const String _spindleStop = 'M5';

/// Lines of a run, each the size of the lines above.
const List<String> _program = ['G1Y1000', 'G1Y2000', 'G1Y3000'];

const String _banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";
const String _parserState = '[GC:G0 G54 G17 G21 G90 G94 M5 M9 T0 F0 S0]';

/// The feed-hold real-time byte.
const List<int> _feedHold = [0x21];

/// The real-time byte that asks for a parser-state report.
const List<int> _realtimeParserState = [0x83];

/// The real-time command codes grblHAL's core defines from 0x80 up
/// (`grbl.h`): reports, cycle start, feed hold, safety door, jog cancel,
/// toggles, the feed, rapid, and spindle overrides, spindle stop, soft
/// e-stop, coolant toggles, tool acknowledgement, and the plugin macros.
final List<int> _realtimeCodes = [
  for (var code = 0x80; code <= 0x8C; code++) code,
  for (var code = 0x90; code <= 0xA4; code++) code,
  for (var code = 0xB0; code <= 0xB7; code++) code,
];

int _bytes(String line) => GrblProtocolService.wireByteCount(line);

/// @spec §spec:grblhal-message-routing — a line reaches the wire only when
/// every unanswered line plus that line fits in the receive capacity
void main() {
  late GrblOriginRouter router;
  late GrblMessagePlane plane;
  late FakeConnectionStateProvider link;
  late FakeAsync time;

  /// Everything that reached the wire, in order.
  late List<Object> wire;

  /// Runs [body] under fake time against a fresh plane.
  void testPlane(String description, void Function() body) {
    test(description, () {
      fakeAsync((async) {
        time = async;
        link = FakeConnectionStateProvider.opened();
        router = GrblOriginRouter(
          openLinkGeneration: () => link.openLinkGeneration,
        );
        plane = GrblMessagePlane(router);
        wire = [];
        body();
      });
    });
  }

  /// Offers [line] to the plane and returns a reader of the result: null
  /// while the line waits, then whether it was sent.
  bool? Function() send(
    String line, {
    MessageOrigin origin = MessageOrigin.system,
    LineAdmission admission = LineAdmission.mayWait,
    void Function()? onWire,
  }) {
    bool? result;
    unawaited(
      plane
          .outbound(
            TextWireCommand(line, admission: admission),
            origin,
            send: onWire ?? () => wire.add(line),
          )
          .then((sent) => result = sent),
    );
    time.flushMicrotasks();

    return () {
      time.flushMicrotasks();

      return result;
    };
  }

  /// The controller reports [rxAvailable] free bytes in its receive buffer.
  void reportBuffer({int rxAvailable = _capacity, String state = 'Idle'}) =>
      plane.inbound('<$state|MPos:0,0,0|Bf:35,$rxAvailable>');

  bool ok() => plane.inbound('ok').echoToConsole;

  /// A run that feeds [_program], one line whenever the record lets it.
  _FeedingRun feedingRun() {
    final run = _FeedingRun(router, (line) {
      plane.outbound(
        TextWireCommand(line),
        MessageOrigin.program,
        send: () => wire.add(line),
      );
    });
    router.beginRun(run);

    return run;
  }

  test('the lines are of the sizes the cases below rest on', () {
    expect(2 * _bytes(_first) + _bytes(_short), lessThanOrEqualTo(_capacity));
    expect(3 * _bytes(_first), greaterThan(_capacity));
  });

  /// @spec §spec:jogging — a jog line from any sender counts as a jog
  group('a jog line', () {
    testPlane('typed in the console is in motion until the controller shows '
        'rest after its reply', () {
      send(r'$J=G91 X1 F100', origin: MessageOrigin.operator);
      expect(router.jogInMotion, isTrue);

      ok();
      reportBuffer(state: 'Jog');
      expect(router.jogInMotion, isTrue);

      reportBuffer();
      expect(router.jogInMotion, isFalse);
    });
  });

  /// @spec §spec:grblhal-message-routing — grblHAL reads every byte from
  /// 0x80 up as a real-time command, wherever it falls in a line
  group('a line with a character outside ASCII', () {
    testPlane('is not sent, whoever sends it', () {
      // Each character encodes as 0xC2 and the code itself, so the line
      // would carry that real-time command onto the wire.
      for (final code in _realtimeCodes) {
        for (final origin in MessageOrigin.values) {
          final line = 'G0 X1 (${String.fromCharCode(code)})';
          final sent = send(line, origin: origin);

          expect(
            sent(),
            isFalse,
            reason: '0x${code.toRadixString(16)} from $origin',
          );
        }
      }

      expect(wire, isEmpty);
    });

    testPlane('is not sent when a multi-byte character carries it', () {
      // ° is 0xC2 0xB0 (a plugin macro), Ø is 0xC3 0x98 (rapid override
      // to 25 %), and – is 0xE2 0x80 0x93 (status report, feed override).
      for (final line in ['G1 X1 (25°)', '(Ø6 mm)', 'G0 X1 ; A–B']) {
        for (final origin in MessageOrigin.values) {
          expect(send(line, origin: origin)(), isFalse, reason: line);
        }
      }

      expect(wire, isEmpty);
    });

    testPlane('is not sent when it carries DEL, which grblHAL reads as a '
        'backspace', () {
      for (final origin in MessageOrigin.values) {
        expect(send('G0 X10\x7F', origin: origin)(), isFalse);
      }

      expect(wire, isEmpty);
    });

    testPlane('leaves an ASCII line to admission', () {
      final sent = send('G0 X1 (25 deg)', origin: MessageOrigin.program);

      expect(sent(), isTrue);
      expect(wire, ['G0 X1 (25 deg)']);
    });
  });

  /// @spec §spec:grblhal-message-routing — grblHAL acts on `?`, `!`, `~`,
  /// and control bytes wherever they fall in a line
  group('a line carrying a real-time character', () {
    const soft = '\x18';
    for (final line in [
      'G0 X1 ?',
      'G1 X1 !',
      r'$J=G91 X1~ F100',
      'G0${soft}X1',
    ]) {
      testPlane('"${line.replaceAll(soft, '<0x18>')}" is not sent', () {
        final sent = send(line);

        expect(sent(), isFalse);
        expect(wire, isEmpty);
      });
    }
  });

  group('before the controller reports its receive capacity', () {
    testPlane('sends every line at once', () {
      final results = [send(_first), send(_second), send(_third)];

      expect(wire, [_first, _second, _third]);
      expect(results.map((result) => result()), everyElement(isTrue));
    });
  });

  group('with the receive capacity known', () {
    testPlane('sends a line that fits in the call that offers it', () {
      reportBuffer();
      plane.outbound(
        const TextWireCommand(_first),
        MessageOrigin.system,
        send: () => wire.add(_first),
      );

      expect(wire, [_first]);
    });

    testPlane('holds a line that does not fit until a reply frees room', () {
      reportBuffer();
      send(_first);
      send(_second);
      final third = send(_third);

      expect(wire, [_first, _second]);
      expect(third(), isNull);

      ok();

      expect(wire, [_first, _second, _third]);
      expect(third(), isTrue);
    });

    testPlane('releases waiting lines in the order they were offered', () {
      reportBuffer();
      send(_first);
      send(_second);
      send(_third);
      // Fits beside the two lines in flight, and waits behind the third.
      final short = send(_short);

      expect(wire, [_first, _second]);
      expect(short(), isNull);

      ok();

      expect(wire, [_first, _second, _third, _short]);
    });

    testPlane('attributes the reply to a released line by its origin', () {
      reportBuffer();
      send(_first);
      send(_second);
      send(_third, origin: MessageOrigin.operator);

      expect(ok(), isFalse);
      expect(ok(), isFalse);
      expect(ok(), isTrue);
    });

    testPlane('never holds or counts a real-time byte', () {
      reportBuffer();
      send(_first);
      send(_second);

      plane.outbound(
        const BinaryWireCommand(_feedHold),
        MessageOrigin.system,
        send: () => wire.add(_feedHold),
      );

      expect(wire.last, _feedHold);
      // The room left is what it was.
      expect(send(_short)(), isTrue);
    });

    testPlane('releases a waiting line when a report raises the capacity', () {
      reportBuffer();
      send(_first);
      send(_second);
      send(_third);

      reportBuffer(rxAvailable: _capacity * 2);

      expect(wire, [_first, _second, _third]);
    });

    testPlane('keeps the largest capacity reported', () {
      reportBuffer();
      // A report taken with lines in flight shows less than the capacity.
      reportBuffer(rxAvailable: _capacity ~/ 2);
      send(_first);
      send(_second);

      expect(wire, [_first, _second]);
    });

    testPlane('sends a line longer than the capacity once the link is empty, '
        'because waiting frees no more room', () {
      reportBuffer();
      final oversize = 'G1X'.padRight(_capacity * 2, '0');
      send(_first);
      final result = send(oversize);
      expect(result(), isNull);

      ok();

      expect(wire, [_first, oversize]);
      expect(result(), isTrue);
    });

    testPlane('refuses a line when the waiting set is full', () {
      reportBuffer();
      send(_first);
      send(_second);
      final waiting = [
        for (var i = 0; i < GrblOriginRouter.maxWaitingLines; i++) send(_third),
      ];
      final refused = send(_third);

      expect(refused(), isFalse);
      expect(waiting.map((result) => result()), everyElement(isNull));
    });
  });

  /// @spec §spec:grblhal-message-routing — a waiting line is dropped
  /// unsent at its deadline and when the queue is emptied
  group('a waiting line', () {
    testPlane('is reported unsent at its deadline, and never sent after', () {
      reportBuffer();
      send(_first);
      send(_second);
      final third = send(_third);

      time.elapse(GrblOriginRouter.defaultWaitDeadline);

      expect(third(), isFalse);
      ok();
      expect(wire, [_first, _second]);
    });

    testPlane('that expires lets the line behind it go where it fits', () {
      reportBuffer();
      send(_first);
      send(_second);
      send(_third);
      time.elapse(GrblOriginRouter.defaultWaitDeadline ~/ 2);
      final short = send(_short);

      time.elapse(GrblOriginRouter.defaultWaitDeadline ~/ 2);

      expect(short(), isTrue);
      expect(wire, [_first, _second, _short]);
    });

    testPlane('is dropped when the controller restarts, and reported '
        'unsent', () {
      reportBuffer();
      send(_first);
      send(_second);
      final third = send(_third);

      plane.inbound(_banner);

      expect(third(), isFalse);
      expect(wire, [_first, _second]);
    });

    testPlane('is dropped when the session ends, and reported unsent', () {
      reportBuffer();
      send(_first);
      send(_second);
      final third = send(_third);

      plane.reset();

      expect(third(), isFalse);
      expect(wire, [_first, _second]);
    });

    testPlane('counts each start-up banner, and a session\'s end counts '
        'as none', () {
      expect(plane.controllerStartCount, 0);

      plane.inbound(_banner);
      expect(plane.controllerStartCount, 1);

      plane
        ..inbound('ok')
        ..reset();
      expect(plane.controllerStartCount, 1);

      plane.inbound(_banner);
      expect(plane.controllerStartCount, 2);
    });

    testPlane('finds the capacity kept across a controller restart', () {
      reportBuffer();
      plane.inbound(_banner);
      send(_first);
      send(_second);
      send(_third);

      expect(wire, [_first, _second]);
    });

    /// @spec §spec:derived-state — the capacity is keyed by the link
    /// generation, so the next link reads none until its controller
    /// reports one.
    testPlane('finds the capacity of the last link unknown on the next', () {
      reportBuffer();
      link
        ..emit(const CncDisconnected())
        ..emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
      send(_first);
      send(_second);
      send(_third);

      expect(wire, [_first, _second, _third]);
    });
  });

  /// @spec §spec:grblhal-message-routing — a line that commands motion is
  /// sent at once or refused
  group('a now-or-never line', () {
    testPlane('is refused at once when it does not fit', () {
      reportBuffer();
      send(_first);
      send(_second);

      final jog = send(_third, admission: LineAdmission.nowOrNever);

      expect(jog(), isFalse);
      ok();
      expect(wire, [_first, _second]);
    });

    testPlane('is sent when it fits, whatever waits', () {
      reportBuffer();
      send(_first);
      send(_second);
      send(_third);

      final unlock = send(_short, admission: LineAdmission.nowOrNever);

      expect(unlock(), isTrue);
      expect(wire, [_first, _second, _short]);
    });

    testPlane('is what a line of a run is: refused without room', () {
      reportBuffer();
      send(_first);
      send(_second);

      final line = send(_program.first, origin: MessageOrigin.program);

      expect(line(), isFalse);
    });
  });

  /// @spec §spec:grblhal-message-routing — the record stays consistent
  /// when a send fails
  group('a send that fails', () {
    testPlane('at once reports the line unsent and records nothing', () {
      reportBuffer();
      send(_first);

      final failed = send(_second, onWire: () => throw Exception('closed'));

      expect(failed(), isFalse);
      // The failed line holds no room: another of its size still fits.
      expect(send(_third)(), isTrue);
    });

    testPlane('on release reports the line unsent, and the next goes', () {
      reportBuffer();
      send(_first);
      send(_second);
      final failed = send(_third, onWire: () => throw Exception('closed'));
      final next = send(_fourth);

      ok();

      expect(failed(), isFalse);
      expect(next(), isTrue);
      expect(wire, [_first, _second, _fourth]);
    });

    testPlane('with an error still completes the line, keeps the record, '
        'and tells the run of its reply first', () {
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      send(_second);
      final failed = send(_third, onWire: () => throw StateError('bug'));

      expect(ok, throwsStateError);

      expect(run.replies, ['ok']);
      expect(failed(), isFalse);
      // The failed line holds no room.
      expect(send(_fourth)(), isTrue);
    });

    testPlane('is not what a reply delivered inside the send is: the reply '
        'retires the line being sent', () {
      reportBuffer();
      final sent = send(
        _first,
        origin: MessageOrigin.operator,
        onWire: () => expect(ok(), isTrue),
      );

      expect(sent(), isTrue);
      // The record is empty again: two more lines fit.
      expect(send(_second)(), isTrue);
      expect(send(_third)(), isTrue);
    });
  });

  /// @spec §spec:grblhal-message-routing — waiting lines and a feeding run
  /// take turns at the room replies free
  group('a feeding run and waiting lines', () {
    testPlane('take turns: one waiting line, then one line of the run', () {
      reportBuffer();
      send(_first);
      send(_second);
      feedingRun().feed();
      send(_third);
      send(_fourth);
      send(_fifth);
      expect(wire, [_first, _second]);

      for (var reply = 0; reply < 5; reply++) {
        ok();
      }

      expect(wire.skip(2), [_third, _program[0], _fourth, _program[1], _fifth]);
    });

    testPlane('leave the room to the waiting lines when the run asks for '
        'none', () {
      reportBuffer();
      send(_first);
      send(_second);
      feedingRun().feeding = false;
      send(_third);
      send(_fourth);

      ok();
      ok();

      expect(wire, [_first, _second, _third, _fourth]);
    });

    testPlane('keep the run its turn until its line fits: a shorter '
        'waiting line does not take the room', () {
      reportBuffer();
      send(_first);
      send(_second);
      feedingRun().feed();
      send(_third);
      send(_short);

      // Room for one line: the waiting line's turn. The run's turn is
      // next, and its line does not fit beside what is in flight.
      ok();
      expect(wire, [_first, _second, _third]);

      ok();
      expect(wire, [_first, _second, _third, _program[0], _short]);
    });
  });

  /// @spec §spec:backend-seam — a sender whose line makes the controller
  /// restart closes the link behind it. The restart empties the
  /// controller's receive buffer, so a line that followed would be cut,
  /// and the controller would answer what was left of it as a line.
  group('a link closed until the controller restarts', () {
    const toggle = r'$C';

    testPlane('refuses every text line, whoever sends it', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();

      for (final origin in MessageOrigin.values) {
        expect(send(_short, origin: origin)(), isFalse, reason: origin.name);
      }
      expect(wire, [toggle]);
    });

    testPlane('still refuses once the line that restarts it is '
        'answered', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();

      ok();

      expect(send(_short)(), isFalse);
      expect(wire, [toggle]);
    });

    testPlane('takes lines again from the start-up banner on', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();
      ok();

      plane.inbound(_banner);

      expect(send(_short)(), isTrue);
      expect(wire, [toggle, _short]);
    });

    testPlane('takes lines again when its sender reopens it, for a '
        'restart that did not come', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();

      router.reopen();

      expect(send(_short)(), isTrue);
      expect(wire, [toggle, _short]);
    });

    testPlane('takes lines again when the session ends', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();

      plane.reset();

      expect(send(_short)(), isTrue);
    });

    testPlane('still sends a line that was waiting for room when it '
        'closed', () {
      reportBuffer();
      send(_first);
      send(_second);
      final waiting = send(_third);
      expect(waiting(), isNull);
      router.closeUntilRestart();

      ok();

      expect(waiting(), isTrue);
      expect(wire, [_first, _second, _third]);
    });

    testPlane('passes a real-time byte, which the controller reads '
        'through its restart', () {
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();
      var sent = 0;

      unawaited(
        plane.outbound(
          const BinaryWireCommand(_feedHold),
          MessageOrigin.system,
          send: () => sent++,
        ),
      );

      expect(sent, 1);
    });

    testPlane('draws no marker, though the line that restarts it is '
        'overdue', () {
      const marker = 'marker';
      plane.attachLink((line) => wire.add(line == _short ? marker : line));
      reportBuffer();
      send(toggle);
      router.closeUntilRestart();

      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();

      expect(wire, [toggle]);
    });

    testPlane('reopening a link that is not closed changes nothing', () {
      reportBuffer();

      router.reopen();

      expect(send(_short)(), isTrue);
    });
  });

  /// @spec §spec:grblhal-message-routing — a lost reply is proven by the
  /// answer to a later line, never inferred from a status report
  group('a reply that never arrives', () {
    const marker = 'marker';

    /// Attaches the link, so the record can send its marker.
    void attach() =>
        plane.attachLink((line) => wire.add(line == _short ? marker : line));

    /// The controller reports idle with its receive buffer empty.
    void reportIdleAndEmpty() => reportBuffer();

    testPlane('draws one marker once the controller has been idle and '
        'empty past the bound', () {
      attach();
      reportBuffer();
      send(_first);

      reportIdleAndEmpty();
      expect(wire, [_first], reason: 'the bound has not passed');

      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_first, marker]);

      // A dwell holds the first line's reply, and the marker sits unread
      // behind it.
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer(rxAvailable: _capacity - _bytes(_short));
      expect(wire, [_first, marker], reason: 'one marker is outstanding');
    });

    testPlane('draws another marker when the controller has read the '
        'first and its answer never came, and settles two markers later', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();

      // The first report after the bound retires the marker that was read
      // and not answered, and the next draws another.
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program.first, marker]);
      reportIdleAndEmpty();
      expect(wire, [_program.first, marker, marker]);

      plane.inbound(_parserState);
      ok();

      expect(run.lost, 1);
      // An answer names no marker, so the record took it for the older
      // one's and still holds the later. The next report past the bound
      // retires that one too.
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program.first, marker, marker]);
      // The reply to the next line is taken for the retired marker's, so
      // the line stays in the record until a third marker proves it
      // answered.
      expect(send(_first, origin: MessageOrigin.operator)(), isTrue);
      expect(ok(), isFalse);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program.first, marker, marker, _first, marker]);
      plane.inbound(_parserState);
      expect(plane.inbound('ok').lostLines, [
        const RecordedLine(_first, MessageOrigin.operator),
      ]);
      // Nothing is left in the record: a reply now answers no one.
      expect(ok(), isFalse);
      expect(send(_short, origin: MessageOrigin.operator)(), isTrue);
      plane.inbound(_parserState);
      expect(ok(), isTrue);
    });

    testPlane('settles when a retired marker\'s answer never came: the '
        'next reply is taken for the marker\'s, and a later marker proves '
        'the line it left unanswered', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      // A dwell ends: the line's reply arrives, and the marker's is lost.
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();

      send(_program[1], origin: MessageOrigin.program);
      ok();
      // The reply may be the marker's, so the line is not credited yet.
      expect(run.replies, ['ok']);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program[0], marker, _program[1], marker]);
      plane.inbound(_parserState);
      ok();

      expect(run.lost, 1);
      // Nothing is left in the record: a reply now answers no one.
      expect(ok(), isFalse);
      expect(send(_short, origin: MessageOrigin.operator)(), isTrue);
      plane.inbound(_parserState);
      expect(ok(), isTrue);
    });

    // A status report answers a request the app wrote before the report
    // arrived, so on a slow link it can show the buffer empty while lines
    // sent after that request are still unread. A marker retired on such a
    // report is still answered, late and in its place.
    testPlane('takes a marker\'s late answer for that marker\'s: the lines '
        'sent after it keep their own replies', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program[0], origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program[0], marker]);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      send(_spindleStop, origin: MessageOrigin.operator);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_program[0], marker, _spindleStop, marker]);

      // The controller reads its backlog and answers every line in order.
      final echoes = [
        for (final line in List.of(wire)) ...[
          if (line == marker) plane.inbound(_parserState).echoToConsole,
          ok(),
        ],
      ];

      expect(run.lost, 0);
      expect(run.replies, ['ok']);
      expect(echoes, [false, false, false, true, false, false]);
      // Nothing is left in the record: a reply now answers no one.
      expect(ok(), isFalse);
    });

    testPlane('holds two markers at most: one retired, one unanswered', () {
      attach();
      reportBuffer();
      send(_first);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      reportIdleAndEmpty();
      expect(wire, [_first, marker, marker]);

      // Late reports go on showing the buffer empty, and the record waits
      // for an answer rather than send a third marker.
      for (var report = 0; report < 3; report++) {
        time.elapse(GrblOriginRouter.defaultLostReplyBound);
        reportIdleAndEmpty();
      }
      expect(wire, [_first, marker, marker]);

      ok();
      plane.inbound(_parserState);
      ok();
      plane.inbound(_parserState);
      ok();
      // Nothing is left in the record: a reply now answers no one.
      expect(ok(), isFalse);
    });

    testPlane('draws no marker that does not fit beside the lines the '
        'record holds, and draws it once they are answered', () {
      attach();
      // Before the controller reports its capacity every line goes.
      send(_first);
      send(_second);
      send(_third);
      reportBuffer();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_first, _second, _third]);

      ok();
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire, [_first, _second, _third, marker]);
    });

    testPlane('draws no marker while the controller is busy or holds a '
        'line unread', () {
      attach();
      reportBuffer();
      send(_first);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);

      reportBuffer(state: 'Run');
      reportBuffer(rxAvailable: _capacity - _bytes(_first));

      expect(wire, [_first]);
    });

    testPlane('draws no marker with nothing unanswered', () {
      attach();
      reportBuffer();
      send(_first);
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);

      reportIdleAndEmpty();

      expect(wire, [_first]);
    });

    testPlane('is proven by the marker\'s report and acknowledgement: the '
        'line is retired, its run goes on, and later replies are '
        'attributed aright', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      send(_spindleStop);
      final waiting = send(_third);
      time.elapse(GrblOriginRouter.defaultLostReplyBound ~/ 2);
      // The marker goes though the third line waits: it takes the room the
      // record keeps for its markers.
      time.elapse(GrblOriginRouter.defaultLostReplyBound ~/ 2);
      reportIdleAndEmpty();
      expect(wire.last, marker);

      plane.inbound(_parserState);
      ok();

      expect(run.lost, 1);
      expect(run.replies, isEmpty);
      expect(waiting(), isTrue);
      // The record holds the third line alone: its reply is the next.
      final operator = send(_short, origin: MessageOrigin.operator);
      expect(operator(), isTrue);
      expect(ok(), isFalse);
      plane.inbound(_parserState);
      expect(ok(), isTrue);
    });

    testPlane('is not proven while the line is only slow: a reply withheld '
        'through a dwell arrives before the marker\'s, and nothing is '
        'retired early', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      expect(wire.last, marker);

      // The dwell ends: its reply, then the marker's report and reply.
      ok();
      plane.inbound(_parserState);
      ok();

      expect(run.lost, 0);
      expect(run.replies, ['ok']);
    });

    testPlane('is not proven by a parser-state report that no '
        'acknowledgement follows at once', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();

      // A report the controller sent unasked, then the withheld reply.
      plane.inbound(_parserState);
      reportBuffer(state: 'Run');
      ok();

      expect(run.lost, 0);
      expect(run.replies, ['ok']);
    });

    testPlane('is not proven by the report a real-time request drew', () {
      attach();
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportIdleAndEmpty();
      plane.outbound(
        const BinaryWireCommand(_realtimeParserState),
        MessageOrigin.system,
        send: () {},
      );

      plane.inbound(_parserState);
      ok();

      expect(run.lost, 0);
      expect(run.replies, ['ok']);
    });

    testPlane('is proven by another subsystem\'s parser-state query the '
        'same way, for the lines ahead of that query alone', () {
      reportBuffer();
      final run = feedingRun()..feeding = false;
      send(_program[0], origin: MessageOrigin.program);
      send(_short);
      send(_program[1], origin: MessageOrigin.program);

      plane.inbound(_parserState);
      ok();

      expect(run.lost, 1);
      expect(run.replies, isEmpty);
      ok();
      expect(run.replies, ['ok']);
    });
  });

  /// @spec §spec:grblhal-message-routing — a retired marker keeps its
  /// place and its bytes until its answer arrives, so the record may
  /// underfeed the controller and never overfeeds it
  group('a retired marker', () {
    const marker = 'marker';

    /// Attaches the link, so the record can send its marker.
    void attach() =>
        plane.attachLink((line) => wire.add(line == _short ? marker : line));

    /// Retires a marker with nothing else in flight, as a report that
    /// predates the marker does. The controller may not have read it.
    void retireMarker() {
      attach();
      reportBuffer();
      send(_first, origin: MessageOrigin.operator);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire, [_first, marker]);
    }

    /// Retires a marker, then offers three lines.
    void retireMarkerThenOffer() {
      retireMarker();
      send(_second);
      send(_third);
      send(_fourth);
    }

    /// Bytes on the wire after the marker, all unread while the controller
    /// has answered no more than the marker. They shall fit.
    int unreadAfterMarker() =>
        wire.skip(2).fold(0, (sum, line) => sum + _bytes(line as String));

    testPlane('takes a lone acknowledgement for its own when its report '
        'was lost', () {
      retireMarkerThenOffer();

      ok();

      expect(unreadAfterMarker(), lessThanOrEqualTo(_capacity));
    });

    testPlane('takes a lone acknowledgement for its own when a status '
        'report came between its report and the acknowledgement', () {
      retireMarkerThenOffer();

      plane.inbound(_parserState);
      reportBuffer(rxAvailable: _capacity - _bytes(_second));
      ok();

      expect(unreadAfterMarker(), lessThanOrEqualTo(_capacity));
    });

    testPlane('takes a lone acknowledgement for its own when a real-time '
        'request took its report', () {
      retireMarkerThenOffer();

      plane.outbound(
        const BinaryWireCommand(_realtimeParserState),
        MessageOrigin.operator,
        send: () {},
      );
      plane.inbound(_parserState);
      ok();

      expect(unreadAfterMarker(), lessThanOrEqualTo(_capacity));
    });

    testPlane('takes its report and acknowledgement for its own, and the '
        'lines behind it go as their replies free room', () {
      retireMarkerThenOffer();

      plane.inbound(_parserState);
      ok();
      expect(unreadAfterMarker(), lessThanOrEqualTo(_capacity));

      ok();
      ok();
      ok();
      expect(wire, [_first, marker, _second, _third, _fourth]);
    });

    testPlane('takes its report and the next line\'s acknowledgement for '
        'its own when its acknowledgement was lost, and a later marker '
        'proves the lines behind it answered', () {
      retireMarkerThenOffer();

      plane.inbound(_parserState);
      ok();
      expect(unreadAfterMarker(), lessThanOrEqualTo(_capacity));
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire.last, marker);
      plane.inbound(_parserState);

      // The lines sent behind the first marker went before the second.
      expect(plane.inbound('ok').lostLines, [
        const RecordedLine(_second, MessageOrigin.system),
        const RecordedLine(_third, MessageOrigin.system),
      ]);
    });

    // A parser-state query never draws an error (`system.c`,
    // `output_parser_state` returns `Status_OK`), so an error is a line's.
    testPlane('is not answered by an error, which goes to the line', () {
      retireMarkerThenOffer();

      expect(plane.inbound('error:20').answeredLine, _second);
      // The marker still holds its place: the next acknowledgement is
      // taken for its own.
      expect(plane.inbound('ok').answeredLine, isNull);
    });

    testPlane('gives way to an older parser-state query still in the '
        'record', () {
      attach();
      reportBuffer();
      send(_short);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire, [_short, marker]);

      plane.inbound(_parserState);
      expect(plane.inbound('ok').answeredLine, _short);
      plane.inbound(_parserState);
      expect(plane.inbound('ok').answeredLine, isNull);
      send(_first);
      expect(plane.inbound('ok').answeredLine, _first);
    });

    for (final (name, end) in <(String, void Function())>[
      ('a start-up banner', () => plane.inbound(_banner)),
      (
        'a change of pendant mode',
        () => router
          ..recordPendantMode(true)
          ..recordPendantMode(false),
      ),
      ('a closed link', () => router.reset()),
    ]) {
      testPlane('is forgotten on $name', () {
        retireMarker();
        end();

        send(_second);
        expect(plane.inbound('ok').answeredLine, _second);
      });
    }

    /// The reviewer's order: a dwell withholds the first line's reply while
    /// two reports show the buffer empty. The first draws the marker, which
    /// sits unread behind the dwell; the second retires it; then the dwell
    /// ends. Nothing is in flight, and the marker may still be unread.
    void retireMarkerBehindDwell() {
      attach();
      reportBuffer();
      send(_first, origin: MessageOrigin.operator);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      ok();
      expect(wire, [_first, marker]);
    }

    /// A line the retired marker's bytes leave no room for.
    const long = 'G1X1000Y2000Z3000F1';

    testPlane('holds a line longer than the room its bytes leave, and '
        'sends an empty line whose reply releases the marker in order', () {
      retireMarkerBehindDwell();
      expect(_bytes(long) + _bytes(_short), greaterThan(_capacity));

      final sent = send(long);
      expect(sent(), isNull, reason: 'the marker may be unread');
      reportBuffer();
      expect(wire, [_first, marker, '']);

      // The marker's late answer, then the empty line's reply.
      plane.inbound(_parserState);
      expect(plane.inbound('ok').answeredLine, isNull);
      expect(sent(), isNull, reason: 'the empty line is still unanswered');
      ok();
      expect(sent(), isTrue);
      expect(plane.inbound('ok').answeredLine, long);
    });

    testPlane('settles when the retired marker\'s answer never comes: the '
        'empty line\'s reply is taken for the marker\'s, and the next '
        'marker proves the empty line answered', () {
      retireMarkerBehindDwell();
      final sent = send(long);
      reportBuffer();
      expect(wire.last, '');

      ok();
      expect(sent(), isNull);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire.last, marker);
      plane.inbound(_parserState);
      ok();

      expect(sent(), isTrue);
      expect(plane.inbound('ok').answeredLine, long);
    });

    // Two parser-state queries lose their acknowledgements, so the answers
    // to both markers are taken for those queries'. The record then holds a
    // retired marker and an unanswered one, and no reply is to come.
    testPlane('sends an empty line for each marker it holds when both '
        'markers\' answers went to other queries, and settles', () {
      attach();
      reportBuffer();
      send(_short);
      send(_short);
      send(_short);
      plane.inbound(_parserState);
      plane.inbound(_parserState);
      plane.inbound(_parserState);
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      plane.inbound(_parserState);
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      reportBuffer();
      plane.inbound(_parserState);
      ok();
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire.where((line) => line == marker), hasLength(2));

      final sent = send(long);
      reportBuffer();
      reportBuffer();
      expect(wire.where((line) => line == ''), hasLength(2));

      // The empty lines' replies are taken for the markers'.
      ok();
      ok();
      expect(sent(), isNull);
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire.last, marker);
      plane.inbound(_parserState);
      ok();

      expect(sent(), isTrue);
    });

    // An empty line goes only at the reports that draw a marker, and only
    // for a retired marker: a marker merely late is answered in turn.
    testPlane('sends no empty line for a marker that is only late, nor at a '
        'report of a running controller', () {
      attach();
      reportBuffer();
      send('G4P1');
      time.elapse(GrblOriginRouter.defaultLostReplyBound);
      reportBuffer();
      expect(wire, ['G4P1', marker]);
      ok();
      const waits = 'G1X1000Y2000Z300';
      expect(
        _bytes(waits) + GrblOriginRouter.maxHeldMarkers * _bytes(_short),
        greaterThan(_capacity),
      );
      final sent = send(waits);
      expect(sent(), isNull);

      reportBuffer(state: 'Run');
      reportBuffer();

      expect(wire, ['G4P1', marker]);
      plane.inbound(_parserState);
      ok();
      expect(sent(), isTrue);
    });

    testPlane('sends a line that fits beside the retired marker\'s bytes '
        'alone, with no empty line', () {
      retireMarkerBehindDwell();
      const fits = 'G1X1000Y2000Z30';
      expect(_bytes(fits) + _bytes(_short), lessThanOrEqualTo(_capacity));

      expect(send(fits)(), isTrue);
      reportBuffer();
      expect(wire, [_first, marker, fits]);
    });

    testPlane('draws no marker beside a line that left it no room, so a '
        'lost reply to that line waits for the operator', () {
      attach();
      reportBuffer();
      const long = 'G1X1000Y2000Z3000F1';
      expect(send(long)(), isTrue);

      for (var report = 0; report < 3; report++) {
        time.elapse(GrblOriginRouter.defaultLostReplyBound);
        reportBuffer();
      }

      expect(wire, [long]);
    });
  });

  /// @spec §spec:grblhal-message-routing — grblHAL holds the error of a
  /// rejected line until an empty line or a `$` line, so the record clears
  /// it when nothing else is unanswered and no run holds the link
  group('an error reply', () {
    const typo = 'G99Q';
    const dwell = 'G4P0';

    /// The line feed alone that clears the held error.
    const emptyLine = '';

    /// Attaches the link, which reserves room for the record's markers.
    void attach() => plane.attachLink(wire.add);

    /// Reports [_capacity] free beside the room kept for markers, so the
    /// lines here fit as they would on a link without markers.
    void reportRoom() => reportBuffer(
      rxAvailable: _capacity + GrblOriginRouter.maxHeldMarkers * _bytes(_short),
    );

    testPlane('to an operator\'s line with nothing else unanswered draws '
        'one empty line, so the next line runs', () {
      attach();
      reportRoom();
      send(typo, origin: MessageOrigin.operator);

      final refused = plane.inbound('error:2');

      expect(refused.echoToConsole, isTrue);
      expect(refused.answeredLine, typo);
      expect(wire, [typo, emptyLine]);

      // The empty line's acknowledgement answers no line of the operator's.
      final cleared = plane.inbound('ok');
      expect(cleared.echoToConsole, isFalse);
      expect(cleared.answeredLine, isNull);
      expect(cleared.answeredOrigin, MessageOrigin.system);

      send(dwell, origin: MessageOrigin.operator);
      expect(wire, [typo, emptyLine, dwell]);
      final answered = plane.inbound('ok');
      expect(answered.echoToConsole, isTrue);
      expect(answered.answeredLine, dwell);
      expect(router.mayFeed(_capacity), isTrue, reason: 'nothing is held');
    });

    testPlane('counts its empty line: it holds its byte until its '
        'acknowledgement, which answers it ahead of the next line', () {
      attach();
      reportRoom();
      send(typo, origin: MessageOrigin.operator);
      plane.inbound('error:2');

      expect(
        router.mayFeed(_capacity),
        isFalse,
        reason: 'the empty line holds ${_bytes(emptyLine)} byte',
      );
      send(dwell, origin: MessageOrigin.operator);
      expect(wire, [typo, emptyLine, dwell]);

      expect(plane.inbound('ok').answeredLine, isNull);
      expect(plane.inbound('ok').answeredLine, dwell);
      expect(router.mayFeed(_capacity), isTrue);
    });

    testPlane('is sent ahead of a line that waited for room', () {
      // Fits beside the empty line, and not beside the typo.
      const long = 'G1X1000Y1000Z1000F1';
      expect(_bytes(typo) + _bytes(long), greaterThan(_capacity));
      expect(_bytes(emptyLine) + _bytes(long), lessThanOrEqualTo(_capacity));
      attach();
      reportRoom();
      send(typo, origin: MessageOrigin.operator);
      final waiting = send(long);
      expect(waiting(), isNull);

      plane.inbound('error:2');

      expect(waiting(), isTrue);
      expect(wire, [typo, emptyLine, long]);
    });

    testPlane('with another line unanswered draws none: that line is '
        'answered after the error, and a `\$` line clears it', () {
      attach();
      reportRoom();
      send(typo, origin: MessageOrigin.operator);
      send(_short);

      plane.inbound('error:2');

      expect(wire, [typo, _short]);
    });

    testPlane('to a line of a run draws none, though the run has nothing '
        'else unanswered: a run stops executing at its first rejected '
        'line', () {
      attach();
      reportRoom();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);

      plane.inbound('error:2');

      expect(run.replies, ['error:2']);
      expect(wire, [_program.first]);

      // An operator's line rejected while the run holds the link draws
      // none either.
      send(typo, origin: MessageOrigin.operator);
      plane.inbound('error:2');
      expect(wire, [_program.first, typo]);
    });

    testPlane('left by a run draws one empty line when the run ends, so '
        'the operator\'s next line runs', () {
      attach();
      reportRoom();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      plane.inbound('error:2');
      expect(wire, [_program.first]);

      router.endRun(run);

      expect(wire, [_program.first, emptyLine]);
      expect(plane.inbound('ok').answeredOrigin, MessageOrigin.system);
      send(dwell, origin: MessageOrigin.operator);
      expect(plane.inbound('ok').answeredLine, dwell);
    });

    testPlane('left by a run with a line still unanswered draws its empty '
        'line once that line\'s reply settles it', () {
      attach();
      reportRoom();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      plane.inbound('error:2');
      send(dwell, origin: MessageOrigin.operator);

      router.endRun(run);
      expect(wire, [_program.first, dwell]);

      // The held error refuses the operator's line.
      plane.inbound('error:2');
      expect(wire, [_program.first, dwell, emptyLine]);
    });

    testPlane('draws none when a run ends with no error held', () {
      attach();
      reportRoom();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      plane.inbound('ok');

      router.endRun(run);

      expect(wire, [_program.first]);
    });

    testPlane('draws none when a run ends after the controller restarted', () {
      attach();
      reportRoom();
      final run = feedingRun()..feeding = false;
      send(_program.first, origin: MessageOrigin.program);
      plane.inbound('error:2');
      plane.inbound(_banner);

      router.endRun(run);

      expect(wire, [_program.first]);
    });

    testPlane('that ends a run, with nothing else unanswered, draws one '
        'empty line once the run has ended', () {
      attach();
      reportRoom();
      late final _FeedingRun run;
      run = _FeedingRun(router, (line) {
        plane.outbound(
          TextWireCommand(line),
          MessageOrigin.program,
          send: () => wire.add(line),
        );
      }, onAnswered: () => router.endRun(run));
      router.beginRun(run);
      run.feeding = false;
      send(_program.first, origin: MessageOrigin.program);

      plane.inbound('error:2');

      expect(wire, [_program.first, emptyLine]);
    });

    /// @spec §spec:pre-run-validation — each line of a check-mode
    /// validation gets its own verdict
    testPlane('to a line of a run that asks to go on draws one empty line, '
        'ahead of the run\'s next line', () {
      attach();
      reportRoom();
      final cleared = <bool>[];
      late final _FeedingRun run;
      run = _FeedingRun(
        router,
        (line) => plane.outbound(
          TextWireCommand(line),
          MessageOrigin.program,
          send: () => wire.add(line),
        ),
        // The run asks after its first refusal only: the reply to the
        // line held behind it carries the held error.
        onAnswered: () {
          if (cleared.isEmpty && run.replies.last.startsWith('error')) {
            cleared.add(router.clearHeldError());
          }
        },
      );
      router.beginRun(run);
      // Two of the run's lines fit, so the second is held behind the
      // first when the first is refused.
      run.feed();
      expect(wire, _program.take(2));

      plane.inbound('error:2');

      expect(cleared, [isTrue]);
      expect(wire, [..._program.take(2), emptyLine, _program[2]]);

      // The second line draws the held error, the empty line its `ok`,
      // and the third line is parsed.
      plane.inbound('error:2');
      final emptyLineAnswer = plane.inbound('ok');
      expect(emptyLineAnswer.answeredOrigin, MessageOrigin.system);
      expect(emptyLineAnswer.echoToConsole, isFalse);
      plane.inbound('ok');
      expect(run.replies, ['error:2', 'error:2', 'ok']);
      expect(router.mayFeed(_capacity), isTrue, reason: 'nothing is held');
    });

    testPlane('draws no empty line on request while a pendant holds the '
        'controller input', () {
      attach();
      reportRoom();
      router.recordPendantMode(true);

      expect(router.clearHeldError(), isFalse);
      expect(wire, isEmpty);
    });
  });

  /// @spec §spec:program-execution — a run completes on rest the
  /// controller's reports confirm, read off the reports as written
  group('the rest the reports confirm', () {
    /// A status report in [state] with [planned] motion blocks in a
    /// planner of 35.
    void reports(String state, {int planned = 0}) =>
        plane.inbound('<$state|MPos:0,0,0|Bf:${35 - planned},$_capacity>');

    /// A run line goes out and is answered, on a controller that has
    /// shown its planner empty.
    void runLineAnswered() {
      reports('Idle');
      feedingRun().feed();
      for (final _ in _program) {
        ok();
      }
      expect(router.unansweredRunLines, 0);
    }

    testPlane('two idle reports with the planner empty confirm rest', () {
      runLineAnswered();

      reports('Idle');
      expect(router.restConfirmed, isFalse);

      reports('Idle');
      expect(router.restConfirmed, isTrue);
    });

    testPlane('idle reports with motion planned confirm no rest', () {
      runLineAnswered();

      reports('Idle', planned: 2);
      reports('Idle', planned: 2);

      expect(router.restConfirmed, isFalse);
    });

    testPlane('idle reports with no planner count confirm rest by their '
        'number', () {
      runLineAnswered();

      plane.inbound('<Idle|MPos:0,0,0>');
      expect(router.restConfirmed, isFalse);

      plane.inbound('<Idle|MPos:0,0,0>');
      expect(router.restConfirmed, isTrue);
    });

    for (final state in const [
      'Run',
      'Hold:0',
      'Hold:1',
      'Door:0',
      'Tool',
      'Jog',
      'Home',
      'Alarm',
      'Check',
      'Sleep',
    ]) {
      testPlane('reports of $state confirm no rest', () {
        runLineAnswered();

        reports(state);
        reports(state);

        expect(router.restConfirmed, isFalse);
      });
    }
  });

  /// @spec §spec:grblhal-message-routing — an operator's status request
  /// echoes the next report once it is on the wire
  // A reply names no line, so the record says which line it answered.
  // A consumer reads from it what the line may have changed on the
  // controller (§spec:derived-state).
  group('the line a reply answers', () {
    testPlane('rides on the reply, whatever its outcome', () {
      send(r'$10=511');
      send('G10 L20 P1 X0');

      expect(plane.inbound('ok').answeredLine, r'$10=511');
      expect(plane.inbound('error:3').answeredLine, 'G10 L20 P1 X0');
    });

    // A line whose reply was lost was executed, so what it changed is
    // read off it too (§spec:derived-state).
    testPlane('a line retired without its reply rides on the reply that '
        'proved the loss', () {
      send('G10 L20 P1 X0');
      send(_short);

      expect(plane.inbound(_parserState).lostLines, isEmpty);
      final reply = plane.inbound('ok');

      expect(reply.lostLines, [
        const RecordedLine('G10 L20 P1 X0', MessageOrigin.system),
      ]);
      expect(reply.answeredLine, _short);
      expect(reply.answeredOrigin, MessageOrigin.system);
    });

    // Two lines with one text are told apart by the commands they were
    // sent for, so a sender that waits on one command's answer is not
    // handed another's (§spec:memoized-derivations).
    testPlane('the command each line was sent for rides on its reply', () {
      const first = HomingCommand(attempt: 1);
      const second = HomingCommand(attempt: 2);
      for (final command in [first, second]) {
        plane.outbound(
          const TextWireCommand(r'$H'),
          MessageOrigin.system,
          send: () {},
          command: command,
        );
      }
      send(_short);

      expect(plane.inbound('error:5').answeredCommand, first);
      expect(plane.inbound('ok').answeredCommand, second);
      expect(plane.inbound('ok').answeredCommand, isNull);
      expect(plane.inbound('<Idle|MPos:0,0,0>').answeredCommand, isNull);
    });

    testPlane('is absent on a message that answers no line', () {
      send(_first);

      expect(plane.inbound(_parserState).answeredLine, isNull);
      expect(plane.inbound('<Idle|MPos:0,0,0>').answeredLine, isNull);
      expect(plane.inbound('ok').answeredLine, _first);
      expect(plane.inbound('ok').answeredLine, isNull);
    });
  });

  group('an operator status request', () {
    const statusRequest = [0x80];

    testPlane('arms the echo of the next status report', () {
      plane.outbound(
        const BinaryWireCommand(statusRequest),
        MessageOrigin.operator,
        send: () {},
      );

      expect(plane.inbound('<Idle|MPos:0,0,0>').echoToConsole, isTrue);
      expect(plane.inbound('<Idle|MPos:0,0,0>').echoToConsole, isFalse);
    });

    testPlane('that was not sent arms nothing', () {
      expect(
        () => plane.outbound(
          const BinaryWireCommand(statusRequest),
          MessageOrigin.operator,
          send: () => throw Exception('closed'),
        ),
        throwsException,
      );

      expect(plane.inbound('<Idle|MPos:0,0,0>').echoToConsole, isFalse);
    });
  });
}

/// A run that sends the next of its lines whenever the record tells it of
/// a reply and lets it feed.
class _FeedingRun implements LineRunListener {
  _FeedingRun(this._record, this._sendLine, {this.onAnswered});

  final OutboundLineRecord _record;
  final void Function(String line) _sendLine;
  final Iterator<String> _lines = _program.iterator;
  String? _next;

  /// Whether the run wants to send. A paused run does not ask for room.
  bool feeding = true;

  /// The replies to the run's lines.
  final List<String> replies = [];

  /// Lines of the run retired without a reply.
  int lost = 0;

  /// Sends lines while the record lets the next one go.
  void feed() {
    while (feeding) {
      _next ??= _lines.moveNext() ? _lines.current : null;
      final line = _next;
      if (line == null || !_record.mayFeed(_bytes(line))) return;
      _next = null;
      _sendLine(line);
    }
  }

  @override
  void onLineAnswered(String reply) {
    replies.add(reply);
    onAnswered?.call();
    feed();
  }

  /// Called with each reply, before the run feeds again: a run that ends
  /// on a reply ends inside the call.
  final void Function()? onAnswered;

  @override
  void onRoomFreed() => feed();

  @override
  void onLineLost() {
    lost++;
    feed();
  }
}
