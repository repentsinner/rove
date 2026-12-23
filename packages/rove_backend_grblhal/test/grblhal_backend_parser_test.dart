import 'dart:async';

import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:cnc_machine_domain/testing.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:rove_backend_grblhal/src/grbl_message_plane.dart';
import 'package:rove_backend_grblhal/src/grbl_origin_router.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:test/test.dart';

/// @spec §spec:backend-seam — the grblHAL backend parser maps raw controller messages
/// to typed domain updates without leaking protocol types.
void main() {
  late GrblHalBackendParser parser;

  setUp(() {
    parser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      FakeAlarmErrorMetadataRepository(),
      link: FakeConnectionStateProvider.opened(),
      pendantMode: () => null,
    );
  });

  tearDown(() {
    parser.dispose();
  });

  ControllerMessage msg(String content, ControllerMessageType type) =>
      ControllerMessage(content: content, type: type);

  group('parse', () {
    test('setting metadata carries the grbl token and idle-only policy', () {
      // @spec §spec:residual-grblhal-leakage — the `$<n>` token and the
      // table of settings that need an idle machine are grblHAL knowledge;
      // the backend attaches both so nothing above the seam derives them.
      SettingMetadata metadataOf(String line) => parser
          .parse(msg(line, ControllerMessageType.configuration))
          .whereType<SettingMetadataUpdate>()
          .single
          .settingMetadata;

      final stepPulse = metadataOf(
        '[SETTING:0|1|Step pulse time|microseconds|5|#0|2.0|25.0|0]',
      );
      expect(stepPulse.token, r'$0');
      expect(stepPulse.requiresIdle, isTrue);

      final spindleMax = metadataOf(
        '[SETTING:30|4|Maximum spindle speed|RPM|6|#####0.000|||0]',
      );
      expect(spindleMax.token, r'$30');
      expect(spindleMax.requiresIdle, isFalse);
    });

    test('status report yields StatusUpdate with decomposed state', () {
      final updates = parser.parse(
        msg(
          '<Idle|MPos:1.000,2.000,3.000|FS:0,0>',
          ControllerMessageType.status,
        ),
      );

      final status = updates.whereType<StatusUpdate>().single;
      expect(status.status, MachineStatus.idle);
      expect(status.safetyState, isNotNull);
      expect(status.activityState, isNotNull);
    });

    test('an alarm code outside the known table keeps its number', () {
      // The alarm substate is in every report (§spec:alarm-context), so a
      // newer firmware's code shows as reported rather than as 0.
      final updates = parser.parse(
        msg('<Alarm:99|MPos:0.000,0.000,0.000>', ControllerMessageType.status),
      );

      final status = updates.whereType<StatusUpdate>().single;
      expect(status.safetyState, const SafetyAlarm(code: 99));
    });

    test('a known alarm code keeps its number', () {
      final updates = parser.parse(
        msg('<Alarm:4|MPos:0.000,0.000,0.000>', ControllerMessageType.status),
      );

      final status = updates.whereType<StatusUpdate>().single;
      expect(status.safetyState, const SafetyAlarm(code: 4));
    });

    test('status report yields CoordinateUpdate from realtime report', () {
      final updates = parser.parse(
        msg(
          '<Idle|MPos:1.000,2.000,3.000|FS:0,0>',
          ControllerMessageType.status,
        ),
      );

      final coords = updates.whereType<CoordinateUpdate>().single;
      expect(coords.machinePosition?.x, 1.0);
      expect(coords.machinePosition?.y, 2.0);
      expect(coords.machinePosition?.z, 3.0);
    });

    test('status report carries an extended work coordinate system', () {
      final updates = parser.parse(
        msg('<Idle|MPos:0,0,0|WCS:G59.2>', ControllerMessageType.status),
      );

      final coords = updates.whereType<CoordinateUpdate>().single;
      expect(coords.workCoordinateSystem?.gCodeName, 'G59.2');
    });

    test('status report with Ln field yields LineNumberUpdate', () {
      final updates = parser.parse(
        msg(
          '<Run|MPos:0.000,0.000,0.000|Ln:42|FS:500,8000>',
          ControllerMessageType.status,
        ),
      );

      final line = updates.whereType<LineNumberUpdate>().single;
      expect(line.lineNumber, 42);
    });

    test('error message yields ErrorUpdate', () {
      final updates = parser.parse(
        msg('error:20', ControllerMessageType.error),
      );

      final error = updates.whereType<ErrorUpdate>().single;
      expect(error.errorCode, 20);
    });

    test('the grblHAL start-up banner yields a FirmwareWelcomeUpdate', () {
      // The controller prints this line on power-up and after every reset,
      // so it is how the app learns the controller restarted.
      final updates = parser.parse(
        msg(
          "GrblHAL 1.1f ['\$' or '\$HELP' for help]",
          ControllerMessageType.welcome,
        ),
      );

      expect(
        updates.whereType<FirmwareWelcomeUpdate>().single.firmwareVersion,
        'GrblHAL 1.1f',
      );
    });

    test('a status report that names the tool yields a ToolUpdate', () {
      final updates = parser.parse(
        msg('<Idle|MPos:0,0,0|T:2>', ControllerMessageType.status),
      );

      expect(updates.whereType<ToolUpdate>().single.toolNumber, 2);
    });

    test('G59.3 maps to system 8, not to G59', () {
      final update = parser
          .parse(msg('[G59.3:1.000,2.000,3.000]', ControllerMessageType.other))
          .whereType<FixtureOffsetUpdate>()
          .single;

      expect(update.systemNumber, 8);
      expect(update.subNumber, 3);
      expect(update.isWorkCoordinateSystem, isTrue);
    });

    // TloOffsetUpdate carries the Z offset, as the LinuxCNC backend's
    // does, and the setup tasks read it as one.
    test('a per-axis tool length offset yields its Z offset', () {
      final update = parser
          .parse(msg('[TLO:1.000,2.000,25.400]', ControllerMessageType.other))
          .whereType<TloOffsetUpdate>()
          .single;

      expect(update.offset, closeTo(25.4, 0.001));
    });

    test('acknowledgment yields no updates', () {
      final updates = parser.parse(
        msg('ok', ControllerMessageType.acknowledgment),
      );

      expect(updates, isEmpty);
    });

    test('all emitted updates are domain MachineUpdate types', () {
      final updates = parser.parse(
        msg(
          '<Idle|MPos:1.000,2.000,3.000|FS:0,0>',
          ControllerMessageType.status,
        ),
      );

      expect(updates, everyElement(isA<MachineUpdate>()));
    });
  });

  // The reply to a line names the line it answers, and the backend reads
  // from it which cached controller facts the line may have changed
  // (§spec:derived-state).
  group('the facts an answered line makes stale', () {
    FactsStaleUpdate? staleAfter(String line, {String reply = 'ok'}) => parser
        .parse(
          ControllerMessage(
            content: reply,
            type: reply == 'ok'
                ? ControllerMessageType.acknowledgment
                : ControllerMessageType.error,
            answeredLine: line,
          ),
        )
        .whereType<FactsStaleUpdate>()
        .singleOrNull;

    test('a setting write names its setting, accepted or refused', () {
      expect(staleAfter(r'$10=511'), const FactsStaleUpdate(settings: {10}));
      expect(
        staleAfter(r'$130 = 300', reply: 'error:9'),
        const FactsStaleUpdate(settings: {130}),
      );
    });

    test('a restore of the defaults names every setting', () {
      expect(staleAfter(r'$RST=$'), const FactsStaleUpdate(allSettings: true));
      expect(staleAfter(r'$RST=#'), const FactsStaleUpdate(offsets: true));
      expect(
        staleAfter(r'$RST=*'),
        const FactsStaleUpdate(allSettings: true, offsets: true),
      );
    });

    test('an accepted line that sets an offset names the offsets and the '
        'modal state', () {
      for (final line in [
        'G10 L20 P1 X0',
        'g92 x0',
        'G92.1',
        'G28.1',
        'G30.1',
        'G43.1 Z-5',
        'G49',
      ]) {
        expect(
          staleAfter(line),
          const FactsStaleUpdate(offsets: true, parserState: true),
          reason: line,
        );
      }
    });

    test('an accepted G-code line names the modal state alone', () {
      for (final line in ['G21', 'G28', 'G30 Z0', 'G0 X1', 'G100', 'M3 S100']) {
        expect(
          staleAfter(line),
          const FactsStaleUpdate(parserState: true),
          reason: line,
        );
      }
    });

    test('a refused G-code line changed nothing', () {
      expect(staleAfter('G10 L20 P1 X0', reply: 'error:20'), isNull);
    });

    test('a query, a jog, and a line in a comment change nothing', () {
      for (final line in [r'$G', r'$#', r'$$', r'$10', r'$J=G91 X1 F100']) {
        expect(staleAfter(line), isNull, reason: line);
      }
      expect(
        staleAfter('(G10 L20 P1) G21'),
        const FactsStaleUpdate(parserState: true),
      );
    });

    // Attribution is uncertain after a loss: a lost line's reply may have
    // been taken for another's. Every fact a line could have changed is
    // owed again, with each setting the lost lines wrote.
    test('a loss names what the lost lines changed, the offsets, and the '
        'modal state', () {
      final stale = parser
          .parse(
            const ControllerMessage(
              content: 'ok',
              type: ControllerMessageType.acknowledgment,
              answeredLine: r'$G',
              lostLines: [
                RecordedLine(r'$100=80', MessageOrigin.operator),
                RecordedLine('G1 X1', MessageOrigin.program),
              ],
            ),
          )
          .whereType<FactsStaleUpdate>()
          .single;

      expect(
        stale,
        const FactsStaleUpdate(
          settings: {100},
          offsets: true,
          parserState: true,
        ),
      );
    });

    // Freshness counts the answers to the queries the fact refresh sent,
    // and no other: an offsets query another sender made may predate the
    // change the refresh asks about (§spec:derived-state).
    test('the answer to an offsets query the refresh sent is reported, and '
        'no other', () {
      List<MachineUpdate> after(MessageOrigin origin) => parser.parse(
        ControllerMessage(
          content: 'ok',
          type: ControllerMessageType.acknowledgment,
          answeredLine: r'$#',
          answeredOrigin: origin,
        ),
      );

      expect(
        after(MessageOrigin.refresh).whereType<QueryAnsweredUpdate>().single,
        const QueryAnsweredUpdate(ControllerQuery.offsets),
      );
      for (final origin in [MessageOrigin.system, MessageOrigin.operator]) {
        expect(after(origin).whereType<QueryAnsweredUpdate>(), isEmpty);
      }
    });

    /// @spec §spec:derived-state — the answer to a table query delimits
    /// the table, whoever sent the query
    test('the answer to a settings table query is reported for every '
        'sender, and a refusal is not', () {
      List<QueryAnsweredUpdate> after(
        String query,
        MessageOrigin origin, {
        bool accepted = true,
      }) => parser
          .parse(
            ControllerMessage(
              content: accepted ? 'ok' : 'error:3',
              type: accepted
                  ? ControllerMessageType.acknowledgment
                  : ControllerMessageType.error,
              answeredLine: query,
              answeredOrigin: origin,
            ),
          )
          .whereType<QueryAnsweredUpdate>()
          .toList();

      for (final origin in [MessageOrigin.system, MessageOrigin.operator]) {
        expect(after(r'$ES', origin), const [
          QueryAnsweredUpdate(ControllerQuery.settingsMetadata),
        ]);
        expect(after(r'$EG', origin), const [
          QueryAnsweredUpdate(ControllerQuery.settingsGroups),
        ]);
      }
      expect(after(r'$ES', MessageOrigin.system, accepted: false), isEmpty);
    });

    test('a settings table query whose reply was lost is reported '
        'answered', () {
      final answered = parser
          .parse(
            const ControllerMessage(
              content: '[GC:G0 G54]',
              type: ControllerMessageType.other,
              lostLines: [RecordedLine(r'$ES', MessageOrigin.system)],
            ),
          )
          .whereType<QueryAnsweredUpdate>();

      expect(answered, const [
        QueryAnsweredUpdate(ControllerQuery.settingsMetadata),
      ]);
    });

    test('a lost offsets query the refresh sent is reported answered', () {
      final answered = parser
          .parse(
            const ControllerMessage(
              content: 'ok',
              type: ControllerMessageType.acknowledgment,
              lostLines: [
                RecordedLine(r'$#', MessageOrigin.refresh),
                RecordedLine(r'$#', MessageOrigin.operator),
              ],
            ),
          )
          .whereType<QueryAnsweredUpdate>();

      expect(answered, hasLength(1));
    });

    // grblHAL answers a home command when the cycle ends, and refuses it
    // with an error when homing cannot run (§spec:homing). The answer is
    // reported for the attempt whose command the reply answers.
    group('the answer to a home command', () {
      const attempt = 3;
      const command = HomingCommand(attempt: attempt);

      HomeCommandAnswered? answerTo(
        MachineCommand? sentFor,
        ControllerMessage reply, {
        GrblHalBackendParser? withParser,
        String line = r'$H',
      }) => (withParser ?? parser)
          .parse(
            ControllerMessage(
              content: reply.content,
              type: reply.type,
              answeredLine: line,
              answeredOrigin: MessageOrigin.system,
              answeredCommand: sentFor,
            ),
          )
          .whereType<HomeCommandAnswered>()
          .singleOrNull;

      test('an ok reports it accepted, for its attempt', () {
        expect(
          answerTo(command, msg('ok', ControllerMessageType.acknowledgment)),
          const HomeCommandAnswered(accepted: true, attempt: attempt),
        );
      });

      test('an error reports it refused, with the code and the '
          "controller's description", () {
        final described = GrblHalBackendParser(
          GrblMessageParser(GrblRealtimeReportParser()),
          FakeAlarmErrorMetadataRepository({
            5: MachineError(
              code: 5,
              description: 'Homing cycle failure. Homing is not enabled.',
              detectedAt: DateTime(2026),
            ),
          }),
          link: FakeConnectionStateProvider.opened(),
          pendantMode: () => null,
        );
        addTearDown(described.dispose);

        expect(
          answerTo(
            command,
            msg('error:5', ControllerMessageType.error),
            withParser: described,
          ),
          const HomeCommandAnswered(
            accepted: false,
            code: 5,
            reason: 'Homing cycle failure. Homing is not enabled.',
            attempt: attempt,
          ),
        );
      });

      test('an error with no description reports the code alone', () {
        expect(
          answerTo(command, msg('error:5', ControllerMessageType.error)),
          const HomeCommandAnswered(accepted: false, code: 5, attempt: attempt),
        );
      });

      // No attempt waits on these, so nothing is reported for them.
      test('a home no attempt sent reports none', () {
        final reply = msg('error:5', ControllerMessageType.error);

        expect(answerTo(const SystemCommand(r'$H'), reply), isNull);
        expect(answerTo(const HomingCommand(), reply), isNull);
        expect(answerTo(null, reply), isNull);
      });

      test('the answer to any other command reports none', () {
        expect(
          answerTo(
            const UnlockCommand(),
            msg('ok', ControllerMessageType.acknowledgment),
            line: r'$X',
          ),
          isNull,
        );
      });
    });

    test('a reply that answers no recorded line changes nothing', () {
      expect(
        parser
            .parse(msg('ok', ControllerMessageType.acknowledgment))
            .whereType<FactsStaleUpdate>(),
        isEmpty,
      );
    });
  });

  group('safety projection (§spec:safety-systems-projection)', () {
    SafetyProjectionUpdate? safetyOf(String content) => parser
        .parse(msg(content, ControllerMessageType.status))
        .whereType<SafetyProjectionUpdate>()
        .singleOrNull;

    test('triggered limit, spindle, and flood coolant map to neutral '
        'fields', () {
      // Pn:X = X limit; A:SF = spindle on + flood coolant.
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0|Pn:X|A:SF>');

      expect(safety, isNotNull);
      expect(safety!.limitTriggered, isTrue);
      expect(safety.probeTriggered, isFalse);
      expect(safety.doorOpen, isFalse);
      expect(safety.spindleRunning, isTrue);
      expect(safety.coolantActive, isTrue);
    });

    test('probe and door pins map to neutral fields', () {
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0|Pn:PD>');

      expect(safety, isNotNull);
      expect(safety!.probeTriggered, isTrue);
      expect(safety.doorOpen, isTrue);
      expect(safety.limitTriggered, isFalse);
    });

    // grblHAL writes `Pn:` only while a pin is active and the report mask
    // includes the pin state, and `A:` when an accessory changes and with
    // every `Ov:` refresh while one is on (`report.c`,
    // `report_realtime_status`). The mask is the configuration's to say.
    test('a report without Pn: leaves the pins to the report mask', () {
      final safety = safetyOf('<Idle|MPos:1.000,2.000,3.000|FS:0,0>');

      expect(safety, isNotNull);
      expect(safety!.limitTriggered, isNull);
      expect(safety.probeTriggered, isNull);
      expect(safety.doorOpen, isNull);
    });

    test('a report without A: or Ov: does not say what the accessories '
        'are doing', () {
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0>');

      expect(safety!.spindleRunning, isNull);
      expect(safety.floodActive, isNull);
      expect(safety.mistActive, isNull);
      expect(safety.coolantActive, isNull);
    });

    test('a report with Ov: and without A: has every accessory off', () {
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0|Ov:100,100,100>');

      expect(safety!.spindleRunning, isFalse);
      expect(safety.floodActive, isFalse);
      expect(safety.mistActive, isFalse);
      expect(safety.coolantActive, isFalse);
    });

    test('an empty A: has every accessory off', () {
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0|A:>');

      expect(safety!.spindleRunning, isFalse);
      expect(safety.coolantActive, isFalse);
    });

    test('an accessory-only report leaves the pins to the report mask', () {
      final safety = safetyOf('<Idle|MPos:0,0,0|FS:0,0|A:S>');

      expect(safety, isNotNull);
      expect(safety!.spindleRunning, isTrue);
      expect(safety.coolantActive, isFalse);
      expect(safety.limitTriggered, isNull);
    });

    // grblHAL writes S for a clockwise spindle and C for a counterclockwise
    // one (§spec:tool-activity-glyphs).
    test('A:S reports a clockwise spindle, A:C a counterclockwise one', () {
      expect(
        safetyOf('<Idle|MPos:0,0,0|FS:0,0|A:S>')!.spindleClockwise,
        isTrue,
      );
      expect(
        safetyOf('<Idle|MPos:0,0,0|FS:0,0|A:C>')!.spindleClockwise,
        isFalse,
      );
    });

    test('a stopped spindle reports no direction', () {
      expect(
        safetyOf('<Idle|MPos:0,0,0|FS:0,0|A:F>')!.spindleClockwise,
        isNull,
      );
      expect(safetyOf('<Idle|MPos:0,0,0|FS:0,0>')!.spindleClockwise, isNull);
    });
  });

  group('console message stream', () {
    test('emits neutral console messages for console consumers', () async {
      final emitted = <ConsoleMessage>[];
      final sub = parser.consoleMessages.listen(emitted.add);

      parser.parse(msg('ok', ControllerMessageType.acknowledgment));
      await Future<void>.delayed(Duration.zero);

      expect(emitted, hasLength(1));
      expect(emitted.single.value, 'ok');
      await sub.cancel();
    });

    // @spec §spec:grblhal-message-routing — dual-routing: data feeds the model
    // regardless of origin; the console echo is gated on echoToConsole.
    test('echoToConsole:false suppresses the console echo', () async {
      final emitted = <ConsoleMessage>[];
      final sub = parser.consoleMessages.listen(emitted.add);

      parser.parse(
        const ControllerMessage(
          content: 'ok',
          type: ControllerMessageType.acknowledgment,
          echoToConsole: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(emitted, isEmpty);
      await sub.cancel();
    });

    test('a silent status report still updates the model', () async {
      final emitted = <ConsoleMessage>[];
      final sub = parser.consoleMessages.listen(emitted.add);

      final updates = parser.parse(
        const ControllerMessage(
          content: '<Idle|MPos:1.000,2.000,3.000|FS:0,0>',
          type: ControllerMessageType.status,
          echoToConsole: false,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // No console echo, but the DRO/state still updates.
      expect(emitted, isEmpty);
      expect(updates.whereType<StatusUpdate>(), isNotEmpty);
      expect(updates.whereType<CoordinateUpdate>(), isNotEmpty);
      await sub.cancel();
    });
  });

  /// grblHAL writes the alarm code into the status line only in its
  /// complete report, unless `$10` sets the alarm-substate bit. The parser
  /// holds the last reported code while the controller stays in alarm.
  // grblHAL reports H: and MPG: only when they change, in the complete
  // report, and (for H:) after a `$G` (`report.c`,
  // `report_realtime_status`; `system.c`, `output_parser_state`).
  group('the homed state and the pendant mode', () {
    const idle = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';
    const banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

    // Each line crosses the message plane and its link record before the
    // parser, as on the link: the record holds the pendant mode.
    late GrblOriginRouter router;
    late GrblMessagePlane plane;
    late GrblHalBackendParser piped;

    setUp(() {
      final link = FakeConnectionStateProvider.opened();
      router = GrblOriginRouter(
        openLinkGeneration: () => link.openLinkGeneration,
      );
      plane = GrblMessagePlane(router);
      piped = GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        FakeAlarmErrorMetadataRepository(),
        link: FakeConnectionStateProvider.opened(),
        pendantMode: () => router.pendantMode,
      );
    });

    tearDown(() => piped.dispose());

    List<MachineUpdate> pipe(String content) =>
        piped.parse(plane.inbound(content));

    StatusUpdate statusOf(String content) =>
        pipe(content).whereType<StatusUpdate>().single;

    test('the homed state holds from the report that changed it', () {
      expect(statusOf(idle).isHomed, isNull);
      expect(statusOf(idle.replaceFirst('>', '|H:1>')).isHomed, isTrue);
      expect(statusOf(idle).isHomed, isTrue);
      expect(statusOf(idle.replaceFirst('>', '|H:0>')).isHomed, isFalse);
      expect(statusOf(idle).isHomed, isFalse);
    });

    test('the homed state is unknown after the controller restarts', () {
      statusOf(idle.replaceFirst('>', '|H:1>'));
      pipe(banner);

      expect(statusOf(idle).isHomed, isNull);
    });

    test('a per-axis homed mask after the flag still reads the flag', () {
      expect(statusOf(idle.replaceFirst('>', '|H:1,7>')).isHomed, isTrue);
      expect(statusOf(idle.replaceFirst('>', '|H:0,3>')).isHomed, isFalse);
    });

    test('the pendant mode holds from the report that changed it', () {
      expect(statusOf(idle).mpgMode, isNull);
      expect(statusOf(idle.replaceFirst('>', '|MPG:1>')).mpgMode, isTrue);
      expect(statusOf(idle).mpgMode, isTrue);
      expect(statusOf(idle.replaceFirst('>', '|MPG:0>')).mpgMode, isFalse);
      expect(statusOf(idle).mpgMode, isFalse);
    });

    test('while a pendant holds the input, no capability sends a line', () {
      statusOf(idle.replaceFirst('>', '|MPG:1>'));
      final capabilities = statusOf(idle).capabilities;

      expect(
        capabilities,
        isNot(
          anyOf(
            contains(MachineCapability.canJog),
            contains(MachineCapability.canRunProgram),
            contains(MachineCapability.canHome),
            contains(MachineCapability.canMdi),
            contains(MachineCapability.canSetWorkOffset),
          ),
        ),
      );
      expect(capabilities, contains(MachineCapability.canOverrideFeed));

      statusOf(idle.replaceFirst('>', '|MPG:0>'));
      expect(statusOf(idle).capabilities, contains(MachineCapability.canJog));
    });

    test('the pendant mode clears when the controller restarts', () {
      statusOf(idle.replaceFirst('>', '|MPG:1>'));
      pipe(banner);

      expect(statusOf(idle).mpgMode, isNull);
      expect(statusOf(idle).capabilities, contains(MachineCapability.canJog));
    });

    /// @spec §spec:derived-state — the homed state is keyed by the link
    /// generation, so nothing has to clear it.
    test('the homed state of one link is absent on the next', () {
      final link = FakeConnectionStateProvider.opened();
      final linked = GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        FakeAlarmErrorMetadataRepository(),
        link: link,
        pendantMode: () => null,
      );
      addTearDown(linked.dispose);
      StatusUpdate linkedStatusOf(String content) => linked
          .parse(msg(content, ControllerMessageType.status))
          .whereType<StatusUpdate>()
          .single;

      expect(linkedStatusOf(idle.replaceFirst('>', '|H:1>')).isHomed, isTrue);
      link.emit(const CncDisconnected());
      expect(linkedStatusOf(idle).isHomed, isNull);

      link.emit(_reconnected);
      expect(linkedStatusOf(idle).isHomed, isNull);
    });
  });

  group('the alarm code', () {
    const completeAlarm11 = '<Alarm:11|MPos:0.000,0.000,0.000|FS:0,0>';
    const plainAlarm = '<Alarm|MPos:0.000,0.000,0.000|FS:0,0>';
    const idle = '<Idle|MPos:0.000,0.000,0.000|FS:0,0>';
    const banner = "GrblHAL 1.1f ['\$' or '\$HELP' for help]";

    SafetyState? safetyOf(String content) => parser
        .parse(msg(content, ControllerMessageType.status))
        .whereType<StatusUpdate>()
        .lastOrNull
        ?.safetyState;

    test('holds while the controller stays in alarm, and clears when it '
        'leaves', () {
      expect(safetyOf(completeAlarm11), const SafetyAlarm(code: 11));
      expect(safetyOf(plainAlarm), const SafetyAlarm(code: 11));
      expect(safetyOf(plainAlarm), const SafetyAlarm(code: 11));

      expect(safetyOf(idle), const SafetyOk());
      expect(safetyOf(plainAlarm), const SafetyAlarm());
    });

    test('takes the code of the alarm message', () {
      parser.parse(msg('ALARM:11', ControllerMessageType.other));

      expect(safetyOf(plainAlarm), const SafetyAlarm(code: 11));
    });

    test('an e-stop announced by its alarm message holds as an e-stop', () {
      parser.parse(msg('ALARM:10', ControllerMessageType.other));

      // The poll shows no pin field: the input is at rest.
      const released = SafetyEStop(
        recovery: EStopRecovery.reset,
        inputAsserted: false,
      );
      expect(safetyOf(plainAlarm), released);
      expect(safetyOf(plainAlarm), released);
    });

    // grblHAL prints ALARM:N for a new alarm raised in alarm, but the
    // asserted input decides whatever the parser holds.
    test('an asserted e-stop input is an e-stop whatever code is held, and '
        'stays one after the release until a reset', () {
      expect(safetyOf(completeAlarm11), const SafetyAlarm(code: 11));

      expect(
        safetyOf('<Alarm|MPos:0.000,0.000,0.000|FS:0,0|Pn:E>'),
        const SafetyEStop(recovery: EStopRecovery.reset, inputAsserted: true),
      );
      final capabilities = parser
          .parse(
            msg(
              '<Alarm|MPos:0.000,0.000,0.000|FS:0,0|Pn:E>',
              ControllerMessageType.status,
            ),
          )
          .whereType<StatusUpdate>()
          .single
          .capabilities;
      expect(capabilities, isNot(contains(MachineCapability.canHome)));
      expect(capabilities, isNot(contains(MachineCapability.canClearAlarm)));

      expect(
        safetyOf(plainAlarm),
        const SafetyEStop(recovery: EStopRecovery.reset, inputAsserted: false),
      );
    });

    // A newer firmware can raise a code the table does not know.
    test('keeps the number of an unknown alarm code', () {
      parser.parse(msg('ALARM:99', ControllerMessageType.other));

      expect(safetyOf(plainAlarm), const SafetyAlarm(code: 99));
      expect(
        safetyOf('<Alarm:98|MPos:0.000,0.000,0.000|FS:0,0>'),
        const SafetyAlarm(code: 98),
      );
    });

    test('clears when the controller restarts', () {
      safetyOf(completeAlarm11);
      parser.parse(msg(banner, ControllerMessageType.welcome));

      expect(safetyOf(plainAlarm), const SafetyAlarm());
    });

    /// @spec §spec:derived-state — the code is keyed by the link
    /// generation, so nothing has to clear it.
    test('the code of one link is absent on the next', () {
      final link = FakeConnectionStateProvider.opened();
      final linked = GrblHalBackendParser(
        GrblMessageParser(GrblRealtimeReportParser()),
        FakeAlarmErrorMetadataRepository(),
        link: link,
        pendantMode: () => null,
      );
      addTearDown(linked.dispose);
      SafetyState? linkedSafetyOf(String content) => linked
          .parse(msg(content, ControllerMessageType.status))
          .whereType<StatusUpdate>()
          .last
          .safetyState;

      expect(linkedSafetyOf(completeAlarm11), const SafetyAlarm(code: 11));
      link.emit(const CncDisconnected());
      link.emit(_reconnected);

      expect(linkedSafetyOf(plainAlarm), const SafetyAlarm());
    });
  });
}

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.grblHal,
);
