import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart' hide MachineStatus;
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/outbound_line_record.dart';
import 'package:test/test.dart';

/// @spec §spec:grblhal-message-routing — origin attribution by order over
/// grblHAL's single channel.
/// Bytes of a line whose size the test does not depend on.
const int _bytes = 4;

/// Records what the router tells one run.
class _Run implements LineRunListener {
  final List<String> replies = [];
  int roomFreed = 0;

  @override
  void onLineAnswered(String reply) => replies.add(reply);

  @override
  void onRoomFreed() => roomFreed++;

  @override
  void onLineLost() => lost++;

  int lost = 0;
}

void main() {
  late FakeConnectionStateProvider link;
  late GrblOriginRouter router;

  setUp(() {
    link = FakeConnectionStateProvider.opened();
    router = GrblOriginRouter(
      openLinkGeneration: () => link.openLinkGeneration,
    );
  });

  GrblStringMessage inbound(String content) => GrblStringMessage(
    content: content,
    type: GrblStringMessage.classify(content),
  );

  /// @spec §spec:jogging — the record owns whether a jog is in motion and
  /// how many lines of the run are unanswered
  group('motion record', () {
    void sendJog() => router.admitLine(
      MessageOrigin.system,
      bytes: _bytes,
      send: () {},
      isJog: true,
    );
    void report({required bool jogging, bool idle = false}) => router
        .recordStatus(idle: idle, jogging: jogging, rxBytesAvailable: 128);

    test('a jog is in motion from its line through its reply until a later '
        'report shows the controller not jogging', () {
      final changes = <bool>[];
      router.jogInMotionChanges.listen(changes.add);
      expect(router.jogInMotion, isFalse);

      sendJog();
      expect(router.jogInMotion, isTrue);

      // Written before the controller read the line: it shows nothing.
      report(jogging: false, idle: true);
      expect(router.jogInMotion, isTrue);

      router.shouldEcho(inbound('ok'));
      report(jogging: true);
      expect(router.jogInMotion, isTrue);

      report(jogging: false, idle: true);
      expect(router.jogInMotion, isFalse);
      expect(changes, [true, false]);
    });

    test('a jog stays in motion while reports stop, and ends at the first '
        'resting report after they resume', () {
      sendJog();
      router.shouldEcho(inbound('ok'));
      report(jogging: true);
      // No report arrives for as long as the link stays quiet; nothing but
      // a report ends the jog.
      expect(router.jogInMotion, isTrue);

      report(jogging: false, idle: true);
      expect(router.jogInMotion, isFalse);
    });

    test('a jog line whose reply was lost is in motion until a report shows '
        'rest', () {
      sendJog();
      router.admitLine(
        MessageOrigin.system,
        bytes: _bytes,
        send: () {},
        reportsParserState: true,
      );
      // The parser-state query is answered; the jog line's reply never came.
      router
        ..shouldEcho(inbound('[GC:G0 G54]'))
        ..shouldEcho(inbound('ok'));
      expect(router.jogInMotion, isTrue);

      report(jogging: false, idle: true);
      expect(router.jogInMotion, isFalse);
    });

    test('a jog the controller refuses is not in motion', () {
      sendJog();
      router.shouldEcho(inbound('error:15'));

      expect(router.jogInMotion, isFalse);
    });

    test('a restart or a closed link ends the jog', () {
      sendJog();
      router.recordControllerStart();
      expect(router.jogInMotion, isFalse);

      sendJog();
      router.reset();
      expect(router.jogInMotion, isFalse);
    });

    test('counts the run\'s unanswered lines and no other', () {
      router
        ..recordLine(MessageOrigin.system, bytes: _bytes)
        ..beginRun(_Run())
        ..recordLine(MessageOrigin.program, bytes: _bytes)
        ..recordLine(MessageOrigin.program, bytes: _bytes);
      expect(router.unansweredRunLines, 2);

      router.shouldEcho(inbound('ok'));
      expect(router.unansweredRunLines, 2);

      router.shouldEcho(inbound('ok'));
      expect(router.unansweredRunLines, 1);
    });
  });

  /// @spec §spec:program-execution — a run completes on rest the
  /// controller reported after it answered the run's last line
  group('rest confirmed', () {
    /// Free planner blocks of a controller with nothing planned.
    const plannerCapacity = 35;

    void sendRunLine() =>
        router.recordLine(MessageOrigin.program, bytes: _bytes);
    void answer([String reply = 'ok']) => router.shouldEcho(inbound(reply));

    /// A status report. [planned] is the motion blocks the planner holds,
    /// null for a report that does not carry the planner's count.
    void report({required bool idle, int? planned = 0}) => router.recordStatus(
      idle: idle,
      jogging: false,
      rxBytesAvailable: 128,
      plannerBlocksAvailable: planned == null
          ? null
          : plannerCapacity - planned,
    );

    setUp(() {
      router.beginRun(_Run());
      // The controller has shown its planner empty on this link.
      report(idle: true);
    });

    test('rest is confirmed by the second idle report written after the '
        'last line was answered', () {
      var confirmations = 0;
      router.restConfirmations.listen((_) => confirmations++);

      sendRunLine();
      expect(router.restConfirmed, isFalse);

      // Written before the controller answered the line.
      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isFalse);

      answer();
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isFalse);
      expect(confirmations, 0);

      report(idle: true);
      expect(router.restConfirmed, isTrue);
      expect(confirmations, 1);
    });

    // The controller starts the motion it has planned once it has no
    // more input to read, and it writes a status report it owes in that
    // same pass, before the start. So one idle report after the last
    // reply can come from a machine about to move.
    test('one idle report after the last answer confirms no rest: the '
        'motion the line planned may not have begun', () {
      sendRunLine();
      answer();

      report(idle: true);

      expect(router.restConfirmed, isFalse);
    });

    test('an idle report after the last answer, then motion, then rest: '
        'confirmed only by the second report of the rest', () {
      sendRunLine();
      answer();

      report(idle: true, planned: 1);
      report(idle: false, planned: 1);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isTrue);
    });

    test('idle reports that show motion planned confirm no rest, however '
        'many arrive', () {
      sendRunLine();
      answer();

      report(idle: true, planned: 1);
      report(idle: true, planned: 1);
      report(idle: true, planned: 1);

      expect(router.restConfirmed, isFalse);
    });

    test('an idle report that shows motion planned starts the count '
        'again', () {
      sendRunLine();
      answer();

      report(idle: true);
      report(idle: true, planned: 1);
      report(idle: true);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isTrue);
    });

    test('reports that carry no planner count confirm rest by their number '
        'alone', () {
      sendRunLine();
      answer();

      report(idle: true, planned: null);
      expect(router.restConfirmed, isFalse);

      report(idle: true, planned: null);
      expect(router.restConfirmed, isTrue);
    });

    test('a planner capacity one link reported does not judge the '
        'next', () {
      link
        ..emit(const CncDisconnected())
        ..emit(
          const CncConnected(
            url: FakeConnectionStateProvider.openedUrl,
            machineStatus: MachineStatus.idle,
            backend: ControllerBackend.grblHal,
          ),
        );
      router
        ..reset()
        ..beginRun(_Run());
      sendRunLine();
      answer();

      // Fewer free blocks than the last link's controller had: this
      // controller's planner may be the smaller one.
      report(idle: true, planned: 5);
      report(idle: true, planned: 5);

      expect(router.restConfirmed, isTrue);
    });

    test('the last line refused after motion was planned: one idle report '
        'confirms no rest', () {
      sendRunLine();
      sendRunLine();
      answer();
      answer('error:20');

      report(idle: true, planned: 1);
      expect(router.restConfirmed, isFalse);

      report(idle: false, planned: 1);
      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isTrue);
    });

    test('a last line whose reply was lost: rest is confirmed once the '
        'loss is proved', () {
      sendRunLine();
      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isFalse);

      router.admitLine(
        MessageOrigin.system,
        bytes: _bytes,
        send: () {},
        reportsParserState: true,
      );
      // The parser-state query is answered; the run line's reply never
      // came.
      router
        ..shouldEcho(inbound('[GC:G0 G54]'))
        ..shouldEcho(inbound('ok'));
      expect(router.unansweredRunLines, 0);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isTrue);
    });

    test('a report of motion after the last answer confirms no rest', () {
      sendRunLine();
      answer();

      report(idle: false);
      report(idle: false);

      expect(router.restConfirmed, isFalse);
    });

    test('a report of motion ends a rest confirmed before it, and the rest '
        'after it is confirmed anew', () {
      var confirmations = 0;
      router.restConfirmations.listen((_) => confirmations++);
      sendRunLine();
      answer();
      report(idle: true);
      report(idle: true);

      report(idle: false);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isTrue);
      expect(confirmations, 2);
    });

    test('a line sent ends a rest confirmed before it', () {
      sendRunLine();
      answer();
      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isTrue);

      sendRunLine();

      expect(router.restConfirmed, isFalse);
    });

    test('a line sent between two idle reports starts the count again', () {
      sendRunLine();
      answer();
      report(idle: true);

      sendRunLine();
      answer();
      report(idle: true);

      expect(router.restConfirmed, isFalse);
    });

    // The controller writes a report as it reads a line, before it runs
    // the lines already planned, so a line of any sender still unanswered
    // leaves the report unable to show the machine done.
    test('idle reports with another sender\'s line unanswered confirm no '
        'rest', () {
      sendRunLine();
      answer();
      router.recordLine(MessageOrigin.system, bytes: _bytes);

      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isFalse);

      answer();
      report(idle: true);
      report(idle: true);
      expect(router.restConfirmed, isTrue);
    });

    test('a rest that stays confirmed is announced once', () {
      var confirmations = 0;
      router.restConfirmations.listen((_) => confirmations++);
      sendRunLine();
      answer();

      report(idle: true);
      report(idle: true);
      report(idle: true);

      expect(confirmations, 1);
    });

    test('a restart or a closed link ends a confirmed rest', () {
      sendRunLine();
      answer();
      report(idle: true);
      report(idle: true);
      router.recordControllerStart();
      expect(router.restConfirmed, isFalse);

      report(idle: true);
      expect(router.restConfirmed, isFalse);
      report(idle: true);
      expect(router.restConfirmed, isTrue);
      router.reset();
      expect(router.restConfirmed, isFalse);
    });
  });

  /// @spec §spec:program-execution — an `ok` frees receive-buffer space for
  /// the run only when the run sent the line it answers
  group('reply ownership by order', () {
    test('hands each reply to the run that sent the line, and tells the '
        'current run of room another line freed', () {
      final run = _Run();
      router
        ..recordLine(MessageOrigin.system, bytes: 4)
        ..beginRun(run)
        ..recordLine(MessageOrigin.program, bytes: 8)
        ..recordLine(MessageOrigin.operator, bytes: 4);

      router.shouldEcho(inbound('ok'));
      expect(run.replies, isEmpty);
      expect(run.roomFreed, 1);

      router.shouldEcho(inbound('error:20'));
      expect(run.replies, ['error:20']);
      expect(run.roomFreed, 1);

      router.shouldEcho(inbound('ok'));
      expect(run.replies, ['error:20']);
      expect(run.roomFreed, 2);
    });

    test('a reply to a line of an earlier run goes to that run alone', () {
      final earlier = _Run();
      final later = _Run();
      router
        ..beginRun(earlier)
        ..recordLine(MessageOrigin.program, bytes: 8)
        ..beginRun(later)
        ..recordLine(MessageOrigin.program, bytes: 8);

      router.shouldEcho(inbound('ok'));
      expect(earlier.replies, ['ok']);
      expect(later.replies, isEmpty);
      expect(later.roomFreed, 1);

      router.shouldEcho(inbound('ok'));
      expect(later.replies, ['ok']);
      expect(earlier.replies, ['ok']);
    });

    test('a reply with no line in flight answers no one', () {
      final run = _Run();
      router.beginRun(run);

      router.shouldEcho(inbound('ok'));

      expect(run.replies, isEmpty);
      expect(run.roomFreed, 0);
    });

    test('a status report or a push report answers no line', () {
      final run = _Run();
      router
        ..beginRun(run)
        ..recordLine(MessageOrigin.program, bytes: 8);

      router
        ..shouldEcho(inbound('<Run|MPos:0,0,0>'))
        ..shouldEcho(inbound('[GC:G0 G54]'));
      expect(run.replies, isEmpty);

      router.shouldEcho(inbound('ok'));
      expect(run.replies, ['ok']);
    });

    test('a program line is silent on the console', () {
      router.recordLine(MessageOrigin.program, bytes: 8);

      expect(router.shouldEcho(inbound('ok')), isFalse);
    });

    test('counts the bytes of every unanswered line, whoever sent it, '
        'against what a run may feed', () {
      const capacity = GrblOriginRouter.assumedRxCapacity;
      expect(router.mayFeed(capacity), isTrue);

      router.recordLine(MessageOrigin.system, bytes: 4);
      router.recordLine(MessageOrigin.program, bytes: 8);
      expect(router.mayFeed(capacity - 12), isTrue);
      expect(router.mayFeed(capacity - 11), isFalse);

      router.shouldEcho(inbound('ok'));
      expect(router.mayFeed(capacity - 8), isTrue);
      expect(router.mayFeed(capacity - 7), isFalse);

      router.shouldEcho(inbound('<Idle|MPos:0,0,0>'));
      expect(router.mayFeed(capacity - 7), isFalse);

      router.shouldEcho(inbound('error:1'));
      expect(router.mayFeed(capacity), isTrue);
    });

    /// @spec §spec:grblhal-message-routing — a line longer than the
    /// capacity shall be sent when no line is unanswered
    test('lets a run feed a line longer than the capacity only when no '
        'line is unanswered', () {
      const oversize = GrblOriginRouter.assumedRxCapacity + 1;
      expect(router.mayFeed(oversize), isTrue);

      router.recordLine(MessageOrigin.system, bytes: 4);
      expect(router.mayFeed(oversize), isFalse);

      router.shouldEcho(inbound('ok'));
      expect(router.mayFeed(oversize), isTrue);
    });
  });

  /// @spec §spec:program-execution — a controller that restarted no longer
  /// holds what a run fed it
  // grblHAL stops reading the sender's stream while a pendant holds its
  // input, and resets that stream's read buffer when the pendant lets go
  // (`stream.c`, `stream_mpg_enable`): the unanswered lines are never
  // answered.
  group('the pendant handover', () {
    test('refuses every line while a pendant holds the input', () async {
      router.recordPendantMode(true);

      expect(router.pendantHoldsInput, isTrue);
      var sent = false;
      expect(
        await router.admitLine(
          MessageOrigin.system,
          bytes: _bytes,
          send: () => sent = true,
        ),
        isFalse,
      );
      expect(sent, isFalse);

      router.recordPendantMode(false);
      expect(
        await router.admitLine(
          MessageOrigin.system,
          bytes: _bytes,
          send: () {},
        ),
        isTrue,
      );
    });

    test('discards the unanswered lines and starts a new epoch when the '
        'pendant takes the input', () {
      final run = _Run();
      router
        ..recordPendantMode(false)
        ..beginRun(run)
        ..recordLine(MessageOrigin.program, bytes: 8);
      final epoch = router.epoch;

      router.recordPendantMode(true);

      expect(router.epoch, isNot(epoch));
      expect(router.unansweredRunLines, 0);
    });

    test('a first report of no pendant changes nothing', () {
      final epoch = router.epoch;

      router.recordPendantMode(false);

      expect(router.epoch, epoch);
    });

    test('a restart forgets the pendant mode', () {
      router.recordPendantMode(true);
      router.recordControllerStart();
      expect(router.pendantMode, isNull);
    });

    /// @spec §spec:derived-state — the pendant mode is the controller's,
    /// keyed by the link generation
    test('the pendant mode of one link is unknown on the next', () {
      router.recordPendantMode(true);
      link.emit(const CncDisconnected());
      expect(router.pendantMode, isNull);
      expect(router.pendantHoldsInput, isFalse);

      link.emit(_reconnected);
      expect(router.pendantMode, isNull);
    });
  });

  /// @spec §spec:derived-state — the capacity is the controller's, keyed
  /// by the link generation
  group('receive capacity', () {
    const reported = GrblOriginRouter.assumedRxCapacity * 8;
    const longLine = GrblOriginRouter.assumedRxCapacity + 1;

    void report() => router.recordStatus(
      idle: true,
      jogging: false,
      rxBytesAvailable: reported,
    );

    /// Whether a line longer than the assumed capacity fits behind an
    /// unanswered line, which only a larger reported capacity allows.
    bool longLineFits() {
      router.recordLine(MessageOrigin.system, bytes: _bytes);
      final fits = router.mayFeed(longLine);
      router.shouldEcho(inbound('ok'));

      return fits;
    }

    test('is the largest the open link has reported', () {
      expect(longLineFits(), isFalse);

      report();
      expect(longLineFits(), isTrue);
    });

    test('of one link is unknown on the next', () {
      report();
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);

      expect(longLineFits(), isFalse);
    });

    test('is not taken from a report that arrives on a closed link', () {
      link.emit(const CncDisconnected());
      report();
      link.emit(_reconnected);

      expect(longLineFits(), isFalse);
    });
  });

  group('epoch', () {
    test('a reset forgets the lines in flight and starts a new epoch', () {
      final run = _Run();
      router
        ..beginRun(run)
        ..recordLine(MessageOrigin.program, bytes: 8);
      final epoch = router.epoch;

      router.reset();

      expect(router.mayFeed(GrblOriginRouter.assumedRxCapacity), isTrue);
      expect(router.epoch, isNot(epoch));
      // The discarded line's reply never arrives; a later one is no one's.
      router.shouldEcho(inbound('ok'));
      expect(run.replies, isEmpty);
    });

    test('a controller start starts a new epoch', () {
      final epoch = router.epoch;

      router.recordControllerStart();

      expect(router.epoch, isNot(epoch));
    });
  });

  group('FIFO ok/error attribution by order', () {
    test('operator line ok echoes; system line ok is silent', () {
      router.recordLine(MessageOrigin.operator, bytes: _bytes);
      router.recordLine(MessageOrigin.system, bytes: _bytes);

      // grblHAL acks in send order: operator first, then system.
      expect(router.shouldEcho(inbound('ok')), isTrue);
      expect(router.shouldEcho(inbound('ok')), isFalse);
    });

    test('error retires the queue head like ok', () {
      router.recordLine(MessageOrigin.system, bytes: _bytes);
      router.recordLine(MessageOrigin.operator, bytes: _bytes);

      expect(router.shouldEcho(inbound('error:20')), isFalse);
      expect(router.shouldEcho(inbound('error:1')), isTrue);
    });

    test('ack with an empty queue is treated as system (silent)', () {
      expect(router.shouldEcho(inbound('ok')), isFalse);
    });

    test('real-time status query does NOT consume a queue slot', () {
      router.recordLine(MessageOrigin.operator, bytes: _bytes);

      // A background `?` arrives interleaved — real-time, unacknowledged.
      // It must not retire the operator command's pending ack.
      expect(router.shouldEcho(inbound('<Run|MPos:0,0,0>')), isFalse);

      // The operator command's ok still maps to the operator.
      expect(router.shouldEcho(inbound('ok')), isTrue);
    });
  });

  group('dual-routing of push reports by in-flight origin', () {
    test('operator \$pinstate: PINSTATE pushes + ok echo', () {
      router.recordLine(MessageOrigin.operator, bytes: _bytes);

      expect(router.shouldEcho(inbound('[PINSTATE:0,0,0]')), isTrue);
      expect(router.shouldEcho(inbound('[PINSTATE:1,0,0]')), isTrue);
      expect(router.shouldEcho(inbound('ok')), isTrue);
    });

    test('system \$pinstate poll: identical bytes update model silently', () {
      router.recordLine(MessageOrigin.system, bytes: _bytes);

      expect(router.shouldEcho(inbound('[PINSTATE:0,0,0]')), isFalse);
      expect(router.shouldEcho(inbound('[PINSTATE:1,0,0]')), isFalse);
      expect(router.shouldEcho(inbound('ok')), isFalse);
    });

    test('unsolicited push (empty queue) echoes to the operator', () {
      expect(router.shouldEcho(inbound('[MSG:Pgm End]')), isTrue);
    });
  });

  group('status reports', () {
    test('background status reports never echo without a one-shot arm', () {
      expect(router.shouldEcho(inbound('<Idle|MPos:0,0,0>')), isFalse);
      expect(router.shouldEcho(inbound('<Run|MPos:0,0,0>')), isFalse);
    });

    test('operator ? echoes exactly the next status report once', () {
      router.recordOperatorStatusQuery();

      expect(router.shouldEcho(inbound('<Idle|MPos:0,0,0>')), isTrue);
      // One-shot: the following report is silent again.
      expect(router.shouldEcho(inbound('<Idle|MPos:0,0,0>')), isFalse);
    });
  });

  group('connect/init query attribution (§spec:grblhal-message-routing)', () {
    test('system-origin \$I: VER/OPT/NEWOPT reply and ok stay silent', () {
      // The connect-time handshake tags its $I probe system-origin.
      router.recordLine(MessageOrigin.system, bytes: _bytes);

      expect(router.shouldEcho(inbound('[VER:3.0.0.fw_HAL]')), isFalse);
      expect(router.shouldEcho(inbound('[OPT:VNMSL,35,1024,3,0]')), isFalse);
      expect(router.shouldEcho(inbound('[NEWOPT:ENUMS,RT+,HOME]')), isFalse);
      expect(router.shouldEcho(inbound('ok')), isFalse);
    });

    test('unsolicited startup pushes still surface (no in-flight command)', () {
      // grblHAL emits these spontaneously on reset — no query attributes them,
      // so they fall through to the console as device info.
      expect(
        router.shouldEcho(inbound("GrblHAL 1.1f ['\$' for help]")),
        isTrue,
      );
      expect(
        router.shouldEcho(inbound('[PLUGIN:0x01 Networking v1.0]')),
        isTrue,
      );
      expect(router.shouldEcho(inbound('[SIGNALS:RST,FH,CYC]')), isTrue);
      expect(router.shouldEcho(inbound('[BOARD:BTT SKR]')), isTrue);
    });

    test('FIFO attribution holds with init queries interleaved', () {
      // Init burst: $$ then $I (system), then an operator-typed line.
      router
        ..recordLine(MessageOrigin.system, bytes: _bytes) // $$
        ..recordLine(MessageOrigin.system, bytes: _bytes) // $I
        ..recordLine(MessageOrigin.operator, bytes: _bytes); // operator command

      // $$ settings dump → silent; its ok retires the head.
      expect(router.shouldEcho(inbound(r'$0=10')), isFalse);
      expect(router.shouldEcho(inbound('ok')), isFalse);
      // $I build-info → silent; its ok retires the head.
      expect(router.shouldEcho(inbound('[VER:3.0.0]')), isFalse);
      expect(router.shouldEcho(inbound('ok')), isFalse);
      // Operator command is now the head → its ok echoes.
      expect(router.shouldEcho(inbound('ok')), isTrue);
    });
  });

  group('reset', () {
    test('clears in-flight attribution and the one-shot flag', () {
      router
        ..recordLine(MessageOrigin.operator, bytes: _bytes)
        ..recordOperatorStatusQuery()
        ..reset();

      // Pending operator ack discarded → next ack is system (silent).
      expect(router.shouldEcho(inbound('ok')), isFalse);
      // One-shot flag cleared → status silent.
      expect(router.shouldEcho(inbound('<Idle|MPos:0,0,0>')), isFalse);
    });
  });
}

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);
