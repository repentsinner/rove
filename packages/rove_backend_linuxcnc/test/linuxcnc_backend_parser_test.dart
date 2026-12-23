import 'dart:convert';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart'
    hide Result, MachineConfiguration;
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate, Point;
import 'package:linuxcnc_protocol/linuxcnc_protocol.dart' as lcnc;
import 'package:linuxcnc_protocol/testing.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_backend_parser.dart';
import 'package:rove_backend_linuxcnc/src/linuxcnc_command_translator.dart';
import 'package:test/test.dart';

/// @spec §spec:backend-seam, §spec:first-vertical-slice — the LinuxCNC backend parser maps bridge status
/// snapshots to typed domain updates: status (with machine-level
/// homed), live coordinates with the active WCS, and the machine
/// envelope from per-axis limits.
void main() {
  late FakeConnectionStateProvider link;
  late LinuxCncBackendParser parser;

  setUp(() {
    link = FakeConnectionStateProvider.opened();
    parser = LinuxCncBackendParser(link: link);
  });

  List<MachineUpdate> parse(lcnc.StatusSnapshot snapshot) =>
      parser.parse(_wireMessage(snapshot));

  group('status snapshot', () {
    test('emits StatusUpdate with decomposed state and homed', () {
      final updates = parse(LinuxCncScenarios.idle());

      final status = updates.whereType<StatusUpdate>().single;
      expect(status.status, MachineStatus.idle);
      expect(status.safetyState, isA<SafetyOk>());
      expect(status.activityState, isA<ActivityIdle>());
      expect(status.isHomed, isTrue);
    });

    test('a jog over the wire reports jogging, then idle when it ends', () {
      final jogging = parse(
        LinuxCncScenarios.jogging(),
      ).whereType<StatusUpdate>().single;
      expect(jogging.status, MachineStatus.jogging);
      expect(jogging.activityState, isA<ActivityJogging>());

      final ended = LinuxCncScenarios.jogging();
      ended.stat.axis[0].velocity = 0.0;
      ended.stat.joint[2].velocity = 0.0;
      final rest = parse(ended).whereType<StatusUpdate>().single;
      expect(rest.status, MachineStatus.idle);
      expect(rest.activityState, isA<ActivityIdle>());
    });

    test('estop snapshot carries SafetyEStop', () {
      final updates = parse(LinuxCncScenarios.estop());

      final status = updates.whereType<StatusUpdate>().single;
      expect(status.safetyState, isA<SafetyEStop>());
    });

    test('unhomed snapshot reports isHomed false', () {
      final updates = parse(LinuxCncScenarios.unhomed());

      expect(updates.whereType<StatusUpdate>().single.isHomed, isFalse);
    });

    test('emits CoordinateUpdate with machine, work, and WCS', () {
      final updates = parse(LinuxCncScenarios.idle());

      final coords = updates.whereType<CoordinateUpdate>().single;
      // Machine position is the actual pose.
      expect(coords.machinePosition?.x, -12.5);
      expect(coords.machinePosition?.y, -3.25);
      expect(coords.machinePosition?.z, -40.0);
      // Work = machine − (g5x + g92 + tool).
      // g5x = (-1100, -1200, -20), g92 = 0, tool z = -42.6.
      expect(coords.workPosition?.x, closeTo(1087.5, 1e-9));
      expect(coords.workPosition?.y, closeTo(1196.75, 1e-9));
      expect(coords.workPosition?.z, closeTo(22.6, 1e-9));
      // g5x_index 1 = G54 → domain systemNumber 0.
      expect(coords.workCoordinateSystem, WorkCoordinateSystem.g54);
    });

    test('emits the G92 and tool length offsets on every snapshot', () {
      // idle() carries a zero G92 offset and a tool offset of Z -42.6. A
      // zero offset still goes out, so a cleared G92 clears its task.
      final updates = parse(LinuxCncScenarios.idle());

      final g92 = updates.whereType<FixtureOffsetUpdate>().single;
      expect(g92.gCodeNumber, 92);
      expect([g92.offset.x, g92.offset.y, g92.offset.z], [0.0, 0.0, 0.0]);
      expect(updates.whereType<TloOffsetUpdate>().single.offset, -42.6);
    });

    test('emits no fixture slot', () {
      // The snapshot carries only the active G5x offset, already in the
      // work offset.
      final updates = parse(LinuxCncScenarios.running());

      expect(
        updates.whereType<FixtureOffsetUpdate>().where(
          (u) => u.isWorkCoordinateSystem,
        ),
        isEmpty,
      );
    });
  });

  group('modal state (§spec:derived-state)', () {
    test('emits the active codes as the modal state grblHAL reports', () {
      // idle() carries the sim's modal state at rest after bring-up. The F
      // and S words join the G words, as they do from grblHAL's `$G`.
      final codes = parse(
        LinuxCncScenarios.idle(),
      ).whereType<CodesUpdate>().single.activeCodes;

      expect(codes.gCodes, [
        'G1',
        'G17',
        'G40',
        'G21',
        'G90',
        'G94',
        'G54',
        'G49',
        'G99',
        'G64',
        'G97',
        'G91.1',
        'G8',
        'G92.2',
        'F800',
        'S0',
      ]);
      expect(codes.mCodes, ['M5', 'M9', 'M48', 'M53']);
    });

    test('follows a units change on the next snapshot', () {
      final snapshot = LinuxCncScenarios.idle();
      // Group slot 5 holds the units: 200 is G20.
      snapshot.stat.gcodes[5] = 200;

      final codes = parse(snapshot).whereType<CodesUpdate>().single.activeCodes;

      expect(codes.hasCode('G20'), isTrue);
      expect(codes.hasCode('G21'), isFalse);
    });

    test('keeps a fractional feed and leaves out unknown settings', () {
      final snapshot = LinuxCncScenarios.idle();
      snapshot.stat.settings
        ..clear()
        ..addAll(const [12.0, 12.5]);

      final codes = parse(snapshot).whereType<CodesUpdate>().single.activeCodes;

      expect(codes.gCodes, contains('F12.5'));
      expect(codes.gCodes.where((code) => code.startsWith('S')), isEmpty);
    });

    test('emits none from a snapshot without active codes', () {
      // A bridge without the field reports no modal state, which stays
      // unknown rather than empty.
      final snapshot = LinuxCncScenarios.idle();
      snapshot.stat.gcodes.clear();

      expect(parse(snapshot).whereType<CodesUpdate>(), isEmpty);
    });

    test(
      'emits OverrideUpdate as percentages (§spec:linuxcnc-display-supplant)',
      () {
        // idle() reports feedrate/rapidrate/spindle override = 1.0 → 100%.
        final idle = parse(
          LinuxCncScenarios.idle(),
        ).whereType<OverrideUpdate>().single;
        expect(idle.feedOverride, 100);
        expect(idle.rapidsOverride, 100);
        expect(idle.spindleOverride, 100);

        // running() reports feedrate 0.85 → 85%.
        final running = parse(
          LinuxCncScenarios.running(),
        ).whereType<OverrideUpdate>().single;
        expect(running.feedOverride, 85);
      },
    );

    test('a non-finite override scale yields no OverrideUpdate', () {
      // @spec §spec:seam-correctness-testing — ProtoJSON carries NaN and
      // Infinity, which have no percentage; the rest of the snapshot still
      // maps.
      // The last is finite itself and overflows as a percentage.
      for (final scale in [double.nan, double.infinity, double.maxFinite]) {
        final updates = parse(LinuxCncScenarios.idle()..stat.feedrate = scale);

        expect(updates.whereType<OverrideUpdate>(), isEmpty, reason: '$scale');
        expect(
          updates.whereType<StatusUpdate>().single.status,
          MachineStatus.idle,
          reason: '$scale',
        );
      }
    });

    test('emits live feed and spindle readout (§spec:digital-readout)', () {
      // running() reports current_vel 34 mm/s → 2040 mm/min, spindle
      // commanded 18000 RPM, CW.
      final running = parse(LinuxCncScenarios.running());
      final feed = running.whereType<FeedUpdate>().single;
      expect(feed.feedState.rate, closeTo(2040.0, 1e-9));
      final spindle = running.whereType<SpindleUpdate>().single;
      expect(spindle.spindleState.targetSpeed, 18000.0);
      expect(spindle.spindleState.isRunning, isTrue);
      expect(spindle.spindleState.isClockwise, isTrue);

      // idle() reports current_vel 0 and a stopped spindle → DRO reads 0.
      final idle = parse(LinuxCncScenarios.idle());
      expect(idle.whereType<FeedUpdate>().single.feedState.rate, 0.0);
      final idleSpindle = idle.whereType<SpindleUpdate>().single;
      expect(idleSpindle.spindleState.targetSpeed, 0.0);
      expect(idleSpindle.spindleState.isRunning, isFalse);
    });

    test('pending tool change → ActivityToolChanging '
        '(§spec:linuxcnc-display-supplant)', () {
      final status = parse(
        LinuxCncScenarios.toolChange(),
      ).whereType<StatusUpdate>().single;
      // A pending M6 supplants the stat-derived activity so the run
      // controls show the Confirm Tool Change affordance, and the status
      // reads Tool, as grblHAL's does at a tool change.
      expect(status.activityState, isA<ActivityToolChanging>());
      expect(status.status, MachineStatus.tool);
    });

    test('no tool change → stat-derived activity stands', () {
      // running() carries no tool_change → normal executing activity.
      final status = parse(
        LinuxCncScenarios.running(),
      ).whereType<StatusUpdate>().single;
      expect(status.activityState, isNot(isA<ActivityToolChanging>()));
    });

    test('emits ConfigurationUpdate with envelope from per-axis limits', () {
      final updates = parse(LinuxCncScenarios.idle());

      final config = updates
          .whereType<ConfigurationUpdate>()
          .single
          .configuration;
      expect(config.hasWorkEnvelope, isTrue);
      expect(config.xMaxTravel, 1235.0);
      expect(config.yMaxTravel, 1235.0);
      expect(config.zMaxTravel, 150.0);
    });

    test('populates per-axis max rate in the neutral definition', () {
      // The definition reports 100 mm/s per axis; the domain max rate is
      // mm/min (§spec:linuxcnc-jog-control, §spec:machine-definition-status-split). A discrete jog resolves its dispatch feed
      // from this, so it must be non-null for a defined machine.
      final updates = parse(LinuxCncScenarios.withErrors());

      final definition = updates
          .whereType<ConfigurationUpdate>()
          .single
          .definition;
      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(6000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(6000.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(6000.0));
    });

    test(
      'falls back to trajectory max rate when a per-axis value is absent',
      () {
        // Definition with one axis velocity and a trajectory fallback: the
        // missing axes resolve to the trajectory limit.
        final snapshot = LinuxCncScenarios.idle()
          ..definition = lcnc.LinuxCncMachineDefinition(
            axisMaxVelocity: const [50.0],
            trajMaxVelocity: 80.0,
          );
        final updates = parse(snapshot);

        final definition = updates
            .whereType<ConfigurationUpdate>()
            .single
            .definition;
        expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(3000.0));
        expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(4800.0));
        expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(4800.0));
      },
    );

    test('omits max rate when the snapshot carries no definition', () {
      // idle() has no definition; only travel is populated.
      final update = parse(
        LinuxCncScenarios.idle(),
      ).whereType<ConfigurationUpdate>().single;
      expect(update.definition.axisMaxRate(Axis.x), isNull);
      expect(update.definition.axisMaxTravel(Axis.x), 1235.0);
      expect(update.configuration.xMaxTravel, 1235.0);
    });

    test('caches the definition forward to later definition-less snapshots', () {
      // The bridge sends the definition only on the first snapshot; a
      // later snapshot without one must still resolve the max rate from
      // the cached definition (§spec:linuxcnc-jog-control, §spec:machine-definition-status-split).
      parse(LinuxCncScenarios.withErrors()); // first frame carries it
      final definition =
          parse(LinuxCncScenarios.idle()) // later frame: none
              .whereType<ConfigurationUpdate>()
              .single
              .definition;
      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(6000.0));
    });

    /// @spec §spec:derived-state — the definition is keyed by the link
    /// generation, so a second controller never reads the first's.
    test('a definition of one link is absent on the next', () {
      parse(LinuxCncScenarios.withErrors()); // carries a definition
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);

      final definition = parse(
        LinuxCncScenarios.idle(), // the second link's snapshot has none
      ).whereType<ConfigurationUpdate>().single.definition;
      expect(definition.axisMaxRate(Axis.x), isNull);
    });

    test('drained error-channel errors become ErrorUpdates', () {
      final updates = parse(LinuxCncScenarios.withErrors());

      final errors = updates.whereType<ErrorUpdate>().toList();
      // Two drained messages: one operator error, one info text.
      // Only the error kind is distributed.
      expect(errors, hasLength(1));
      expect(errors.single.description, contains('limit switch'));
    });
  });

  // §spec:safety-systems-projection — the parser maps the stat snapshot to a
  // backend-neutral safety projection: limit from per-axis masks, spindle
  // from per-spindle state, coolant from flood/mist outputs; probe/door
  // absent on the wire → null.
  // An inch-configured machine ([TRAJ] LINEAR_UNITS = inch) reports every
  // length and rate in inches; the domain is millimetres throughout.
  group('an inch machine (§spec:linuxcnc-backend)', () {
    const mmPerInch = 25.4;

    /// [snapshot] as the same machine configured in inches: every length
    /// the stat carries divided by 25.4, and linear_units 1/25.4.
    lcnc.StatusSnapshot inInches(lcnc.StatusSnapshot snapshot) {
      List<double> toInches(List<double> mm) => [
        for (final v in mm) v / mmPerInch,
      ];
      final stat = snapshot.stat;
      final inches = snapshot.deepCopy()
        ..stat.linearUnits = 1 / mmPerInch
        ..stat.currentVel = stat.currentVel / mmPerInch;
      for (final (field, mm) in [
        (inches.stat.actualPosition, stat.actualPosition),
        (inches.stat.position, stat.position),
        (inches.stat.g5xOffset, stat.g5xOffset),
        (inches.stat.g92Offset, stat.g92Offset),
        (inches.stat.toolOffset, stat.toolOffset),
      ]) {
        field.setAll(0, toInches(mm));
      }
      for (var i = 0; i < stat.axis.length; i++) {
        inches.stat.axis[i]
          ..minPositionLimit = stat.axis[i].minPositionLimit / mmPerInch
          ..maxPositionLimit = stat.axis[i].maxPositionLimit / mmPerInch;
      }
      if (snapshot.hasDefinition()) {
        inches.definition = lcnc.LinuxCncMachineDefinition(
          axisMaxVelocity: toInches(snapshot.definition.axisMaxVelocity),
          trajMaxVelocity: snapshot.definition.trajMaxVelocity / mmPerInch,
        );
      }
      return inches;
    }

    test('reads positions and work offsets in millimetres', () {
      final mm = parse(LinuxCncScenarios.idle());
      final inch = parse(inInches(LinuxCncScenarios.idle()));

      final expected = mm.whereType<CoordinateUpdate>().single;
      final actual = inch.whereType<CoordinateUpdate>().single;
      for (final (a, e) in [
        (actual.machinePosition!, expected.machinePosition!),
        (actual.workPosition!, expected.workPosition!),
        (actual.workCoordinateOffsets!, expected.workCoordinateOffsets!),
      ]) {
        expect(a.x, closeTo(e.x, 1e-9));
        expect(a.y, closeTo(e.y, 1e-9));
        expect(a.z, closeTo(e.z, 1e-9));
      }
    });

    test('reads the G92 and tool length offsets in millimetres', () {
      final snapshot = LinuxCncScenarios.idle()
        ..stat.g92Offset.setAll(0, const [10.0, -5.0, 2.5]);
      final inch = parse(inInches(snapshot));

      final g92 = inch.whereType<FixtureOffsetUpdate>().single;
      expect(g92.gCodeNumber, 92);
      expect(g92.offset.x, closeTo(10.0, 1e-9));
      expect(g92.offset.y, closeTo(-5.0, 1e-9));
      expect(g92.offset.z, closeTo(2.5, 1e-9));
      expect(
        inch.whereType<TloOffsetUpdate>().single.offset,
        closeTo(-42.6, 1e-9),
      );
    });

    test('reads the envelope and max rates in millimetres', () {
      final inch = parse(
        inInches(LinuxCncScenarios.withErrors()),
      ).whereType<ConfigurationUpdate>().single;

      expect(inch.configuration.xMaxTravel, closeTo(1235.0, 1e-9));
      expect(inch.configuration.zMaxTravel, closeTo(150.0, 1e-9));
      expect(inch.definition.axisMaxTravel(Axis.y), closeTo(1235.0, 1e-9));
      expect(
        inch.definition.axisMaxRate(Axis.x)!.mmPerMin,
        closeTo(6000.0, 1e-9),
      );
    });

    test('reads the live feed in millimetres per minute', () {
      final inch = parse(inInches(LinuxCncScenarios.running()));

      expect(
        inch.whereType<FeedUpdate>().single.feedState.rate,
        closeTo(2040.0, 1e-9),
      );
    });
  });

  group('a snapshot with no linear_units (§spec:linuxcnc-backend)', () {
    test('reports the units as unknown and carries no length', () {
      final updates = parse(LinuxCncScenarios.running()..stat.linearUnits = 0);

      expect(updates.whereType<MachineUnitsUpdate>().single.reported, isFalse);
      expect(updates.whereType<CoordinateUpdate>(), isEmpty);
      expect(updates.whereType<ConfigurationUpdate>(), isEmpty);
      expect(updates.whereType<FeedUpdate>(), isEmpty);
      expect(updates.whereType<FixtureOffsetUpdate>(), isEmpty);
      expect(updates.whereType<TloOffsetUpdate>(), isEmpty);
      // Facts that carry no length still go out.
      expect(updates.whereType<StatusUpdate>(), hasLength(1));
      expect(updates.whereType<LineNumberUpdate>(), hasLength(1));
    });

    test('reports the units as known on a whole snapshot', () {
      final updates = parse(LinuxCncScenarios.idle());

      expect(updates.whereType<MachineUnitsUpdate>().single.reported, isTrue);
    });
  });

  group('safety projection', () {
    SafetyProjectionUpdate safetyOf(lcnc.StatusSnapshot snapshot) =>
        parse(snapshot).whereType<SafetyProjectionUpdate>().single;

    test('nonzero limit mask → limitTriggered true', () {
      expect(safetyOf(LinuxCncScenarios.onLimit()).limitTriggered, isTrue);
    });

    test('idle (no limit) → limitTriggered false', () {
      expect(safetyOf(LinuxCncScenarios.idle()).limitTriggered, isFalse);
    });

    test('probe and door are unknown (null) — not carried on the wire', () {
      final safety = safetyOf(LinuxCncScenarios.idle());
      expect(safety.probeTriggered, isNull);
      expect(safety.doorOpen, isNull);
    });

    test('running spindle → spindleRunning true; idle → false', () {
      expect(safetyOf(LinuxCncScenarios.running()).spindleRunning, isTrue);
      expect(safetyOf(LinuxCncScenarios.idle()).spindleRunning, isFalse);
    });

    test('a running spindle reports its direction; a stopped one none '
        '(§spec:tool-activity-glyphs)', () {
      expect(safetyOf(LinuxCncScenarios.running()).spindleClockwise, isTrue);
      final reversed = LinuxCncScenarios.running();
      reversed.stat.spindle[0].direction = -1;
      expect(safetyOf(reversed).spindleClockwise, isFalse);
      expect(safetyOf(LinuxCncScenarios.idle()).spindleClockwise, isNull);
    });

    test(
      'coolant outputs → coolantActive (§spec:linuxcnc-display-supplant)',
      () {
        // idle() reports flood/mist 0 → not active; a flood output → active.
        expect(safetyOf(LinuxCncScenarios.idle()).coolantActive, isFalse);
        final flooding = LinuxCncScenarios.idle()..stat.flood = 1;
        expect(safetyOf(flooding).coolantActive, isTrue);
      },
    );

    test('flood and mist project as independent channels '
        '(§spec:linuxcnc-display-supplant)', () {
      // A flood-only output lights flood, leaves mist clear (and vice
      // versa) so each toggle reflects its own channel.
      final flooding = LinuxCncScenarios.idle()..stat.flood = 1;
      final floodSafety = safetyOf(flooding);
      expect(floodSafety.floodActive, isTrue);
      expect(floodSafety.mistActive, isFalse);

      final misting = LinuxCncScenarios.idle()..stat.mist = 1;
      final mistSafety = safetyOf(misting);
      expect(mistSafety.mistActive, isTrue);
      expect(mistSafety.floodActive, isFalse);
    });
  });

  // §spec:mdi-console — interpreter and operator messages drained from the
  // bridge error channel render as console messages: error kinds as console
  // errors, informational operator text as machine lines. A rejected MDI
  // line shows feedback rather than vanishing.
  group('console messages', () {
    test(
      'error kinds and info text reach the neutral console stream',
      () async {
        final emitted = <ConsoleMessage>[];
        final sub = parser.consoleMessages.listen(emitted.add);

        parse(LinuxCncScenarios.withErrors());
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();

        // Both drained messages surface — neither vanishes. The operator
        // error and the informational text both render as machine-side
        // console lines.
        expect(emitted, hasLength(2));
        expect(
          emitted.map((m) => m.value),
          containsAll(<String>[
            'joint 1 on limit switch error',
            'Probe tripped during non-probe move.',
          ]),
        );
        expect(emitted.every((m) => !m.isOutgoing), isTrue);
      },
    );
  });

  // §spec:linuxcnc-system-info — the bridge hello carries the real
  // LinuxCNC version, the bridge server identity, and its version. The
  // parser maps it to the existing system-info updates so the Status
  // panel renders version/build from state Rove already holds — no new
  // wire surface. Acks still carry nothing.
  group('bridge hello → system info', () {
    const hello =
        '{"type":"hello","server":"linuxcnc-ws","server_version":"0.1.0",'
        '"linuxcnc_version":"2.9.8","protocol_versions":[1]}';

    List<MachineUpdate> parseHello() => parser.parse(
      const ControllerMessage(
        content: hello,
        type: ControllerMessageType.other,
      ),
    );

    test('emits FirmwareWelcomeUpdate carrying the LinuxCNC version', () {
      final welcome = parseHello().whereType<FirmwareWelcomeUpdate>().single;
      expect(welcome.firmwareVersion, '2.9.8');
      expect(welcome.welcomeMessage, contains('LinuxCNC'));
    });

    test('emits SystemInfoUpdate with server and version identity', () {
      final info = parseHello().whereType<SystemInfoUpdate>().single;
      expect(info.systemInfo['LinuxCNC Version'], '2.9.8');
      expect(info.systemInfo['Server'], 'linuxcnc-ws');
      expect(info.systemInfo['Server Version'], '0.1.0');
    });
  });

  group('pinned-value sampling (§spec:live-introspection)', () {
    test('emits a PinnedSampleUpdate carrying the sampled (name, value) '
        'pairs', () {
      final snapshot = LinuxCncScenarios.idle()
        ..sampledValues['joint.0.pos-fb'] = '12.5'
        ..sampledValues['spindle-speed'] = '0.0';

      final sample = parse(snapshot).whereType<PinnedSampleUpdate>().single;
      expect(sample.values, {'joint.0.pos-fb': '12.5', 'spindle-speed': '0.0'});
    });

    test('emits no PinnedSampleUpdate when nothing was sampled', () {
      // Nothing HAL-backed pinned (or grblHAL): the snapshot carries an
      // empty sampled map, so there is nothing to refresh.
      final updates = parse(LinuxCncScenarios.idle());
      expect(updates.whereType<PinnedSampleUpdate>(), isEmpty);
    });
  });

  // Stored parameters (§spec:linuxcnc-backend): the bridge reads every
  // work offset and the stored G28 and G30 from the interpreter, and the
  // parser maps them to the updates grblHAL's `$#` answer produces.
  group('stored parameters (§spec:linuxcnc-backend)', () {
    List<MachineUpdate> parseReply(lcnc.ParametersReply reply) => parser.parse(
      ControllerMessage(
        content: jsonEncode(reply.toProto3Json()),
        type: ControllerMessageType.other,
      ),
    );

    List<double> xyz(Point point) => [point.x, point.y, point.z];

    test('a reply names every work system by its G-code', () {
      final offsets = parseReply(LinuxCncScenarios.parameters())
          .whereType<FixtureOffsetUpdate>()
          .where((update) => update.isWorkCoordinateSystem)
          .toList();

      expect(
        [for (final offset in offsets) offset.systemNumber],
        [0, 1, 2, 3, 4, 5, 6, 7, 8],
      );
      expect(
        [for (final offset in offsets) (offset.gCodeNumber, offset.subNumber)],
        [
          (54, null),
          (55, null),
          (56, null),
          (57, null),
          (58, null),
          (59, null),
          (59, 1),
          (59, 2),
          (59, 3),
        ],
      );
      expect(xyz(offsets[1].offset), [12.5, -3.25, 0.0]);
      expect(xyz(offsets[0].offset), [0.0, 0.0, 0.0]);
    });

    test('a reply carries the stored G28 and G30 positions', () {
      final updates = parseReply(
        LinuxCncScenarios.parameters(
          g28: const [-5.0, -6.0, -7.0, 0, 0, 0, 0, 0, 0],
        ),
      ).whereType<FixtureOffsetUpdate>();

      FixtureOffsetUpdate stored(int code) =>
          updates.singleWhere((update) => update.gCodeNumber == code);
      expect(xyz(stored(28).offset), [-5.0, -6.0, -7.0]);
      expect(xyz(stored(30).offset), [-100.0, -50.0, -10.0]);
      // The snapshot carries the G92 offset on every frame.
      expect(updates.where((update) => update.gCodeNumber == 92), isEmpty);
    });

    test('a reply answers the offsets query, after its offsets', () {
      final updates = parseReply(LinuxCncScenarios.parameters());

      expect(updates.last, const QueryAnsweredUpdate(ControllerQuery.offsets));
      expect(updates.whereType<QueryAnsweredUpdate>(), hasLength(1));
    });

    test('an inch machine reports its parameters in millimetres', () {
      final updates = parseReply(
        LinuxCncScenarios.parameters(linearUnits: 1 / 25.4),
      ).whereType<FixtureOffsetUpdate>();

      final g55 = updates.singleWhere((update) => update.gCodeNumber == 55);
      expect(g55.offset.x, closeTo(12.5 * 25.4, 1e-9));
      final g30 = updates.singleWhere((update) => update.gCodeNumber == 30);
      expect(g30.offset.z, closeTo(-10.0 * 25.4, 1e-9));
    });

    test('a reply in unknown units answers with no offsets', () {
      final updates = parseReply(
        LinuxCncScenarios.parameters(linearUnits: 0.0),
      );

      expect(updates, const [QueryAnsweredUpdate(ControllerQuery.offsets)]);
    });

    test('a reply the bridge could not read answers with no offsets', () {
      final updates = parseReply(lcnc.ParametersReply(type: 'parameters'));

      expect(updates, const [QueryAnsweredUpdate(ControllerQuery.offsets)]);
    });

    test('a short list answers with no offsets from it', () {
      final updates = parseReply(
        LinuxCncScenarios.parameters(
          workOffsets: const [
            [1.0, 2.0],
          ],
          g30: const [1.0],
        ),
      );

      expect(
        updates.whereType<FixtureOffsetUpdate>().map((u) => u.gCodeNumber),
        [28],
      );
      expect(updates.last, const QueryAnsweredUpdate(ControllerQuery.offsets));
    });
  });

  // The snapshot's parameter epoch moves when the controller may have
  // changed a stored parameter, from this app or another client
  // (§spec:derived-state).
  group('parameter epoch (§spec:derived-state)', () {
    lcnc.StatusSnapshot at(int epoch) =>
        LinuxCncScenarios.idle()..parameterEpoch = epoch;

    Iterable<FactsStaleUpdate> stale(lcnc.StatusSnapshot snapshot) =>
        parse(snapshot).whereType<FactsStaleUpdate>();

    test("a link's first snapshot owes nothing", () {
      expect(stale(at(3)), isEmpty);
    });

    test('an unchanged epoch owes nothing', () {
      parse(at(3));

      expect(stale(at(3)), isEmpty);
    });

    test('a moved epoch names the offsets stale', () {
      parse(at(3));

      expect(stale(at(4)), [const FactsStaleUpdate(offsets: true)]);
      expect(stale(at(4)), isEmpty);
    });

    test("the next link's first snapshot owes nothing", () {
      parse(at(3));
      link
        ..emit(const CncDisconnected())
        ..emit(_reconnected);

      expect(stale(at(9)), isEmpty);
    });
  });

  group('non-status frames', () {
    test('command acks carry no distributable state', () {
      const ack = '{"type":"command_ack","command":"home","serial":42}';
      expect(
        parser.parse(
          const ControllerMessage(
            content: ack,
            type: ControllerMessageType.other,
          ),
        ),
        isEmpty,
      );
    });

    // @spec §spec:homing — the bridge answers an attempt's home when the
    // command completes, and the answer carries the attempt back.
    group('the answer to a home', () {
      const attempt = 3;
      final homeKey =
          (jsonDecode(
                    LinuxCncCommandTranslator.toBridgeRequest(
                      const HomingCommand(attempt: attempt),
                      const TranslationContext(),
                    )!,
                  )
                  as Map<String, Object?>)['request_id']!
              as String;

      List<MachineUpdate> parseFrame(Map<String, Object?> frame) =>
          parser.parse(
            ControllerMessage(
              content: jsonEncode(frame),
              type: ControllerMessageType.other,
            ),
          );

      Map<String, Object?> ack({required bool completed, String? key}) => {
        'type': 'command_ack',
        'command': 'home',
        'serial': 42,
        'request_id': key ?? homeKey,
        'completed': completed,
      };

      test('a completion ack accepts the attempt', () {
        expect(parseFrame(ack(completed: true)), const [
          HomeCommandAnswered(accepted: true, attempt: attempt),
        ]);
      });

      test('the dispatch ack answers nothing', () {
        expect(parseFrame(ack(completed: false)), isEmpty);
      });

      test('a refusal fails the attempt with the controller reason', () {
        const reason = 'must be in joint mode to home';
        expect(
          parseFrame({
            'type': 'error',
            'error': 'command_failed',
            'detail': reason,
            'request_id': homeKey,
          }),
          const [
            HomeCommandAnswered(
              accepted: false,
              reason: reason,
              attempt: attempt,
            ),
          ],
        );
      });

      test('an answer to another request answers no attempt', () {
        expect(parseFrame(ack(completed: true, key: '')), isEmpty);
        expect(parseFrame(ack(completed: true, key: '7')), isEmpty);
        expect(
          parseFrame({
            'type': 'error',
            'error': 'invalid_command_args',
            'request_id': '7',
          }),
          isEmpty,
        );
      });
    });

    test('non-bridge chatter is reported as unrecognized', () {
      // @spec §spec:seam-correctness-testing
      const chatter = '<Idle|MPos:0,0,0>';

      expect(
        parser.parse(
          const ControllerMessage(
            content: chatter,
            type: ControllerMessageType.status,
          ),
        ),
        const [UnrecognizedMessageUpdate(content: chatter)],
      );
    });
  });

  // Program cursor (§spec:linuxcnc-program-execution): a running snapshot carries the executing
  // line. motion_line is the line motion is executing — the field that
  // tracks the physically-cutting segment (vs current_line, the
  // interpreter read-ahead). Confirmed by instrumenting the sim is still
  // pending; the parser sources a single field so the choice is one edit.
  group('program line number (§spec:linuxcnc-program-execution)', () {
    test('a running snapshot emits a LineNumberUpdate from motion_line', () {
      final updates = parse(LinuxCncScenarios.running());

      final line = updates.whereType<LineNumberUpdate>().single;
      // running() sets motion_line 124 (current_line 128 is read-ahead).
      expect(line.lineNumber, 124);
    });

    test('an idle snapshot (motion_line 0) emits a line update of none', () {
      // motion_line 0 means no segment is executing. The update still
      // goes out, so a cursor the controller has dropped clears.
      final updates = parse(LinuxCncScenarios.idle());

      expect(updates.whereType<LineNumberUpdate>().single.lineNumber, isNull);
    });

    // Cursor at a program pause: the backend reports a hold with motion
    // drained, and the program counter finds the pause command
    // (§spec:program-execution, held line).
    lcnc.StatusSnapshot holding({
      required lcnc.LinuxCncInterpState interp,
      required int queue,
    }) {
      final snapshot = LinuxCncScenarios.running();
      snapshot.stat
        ..interpState = interp.value
        ..queue = queue;
      return snapshot;
    }

    test('a pause with the motion queue empty reports a held line', () {
      // An M0 after a rapid: the interpreter pauses once the rapid ends.
      final updates = parse(
        holding(interp: lcnc.LinuxCncInterpState.paused, queue: 0),
      );

      final line = updates.whereType<LineNumberUpdate>().single;
      expect(line.lineNumber, 124);
      expect(line.held, isTrue);
    });

    test('a pause mid-move does not report a held line', () {
      final updates = parse(
        holding(interp: lcnc.LinuxCncInterpState.paused, queue: 1),
      );

      expect(updates.whereType<LineNumberUpdate>().single.held, isFalse);
    });

    test('a drained queue while reading does not report a held line', () {
      // An M1 with optional stop off: the interpreter reads on past it.
      final updates = parse(
        holding(interp: lcnc.LinuxCncInterpState.reading, queue: 0),
      );

      expect(updates.whereType<LineNumberUpdate>().single.held, isFalse);
    });

    test('a pending tool change with the motion queue empty reports a held '
        'line', () {
      // An M6 waits on iocontrol with the interpreter waiting, not paused,
      // and motion_line still on the move before it.
      final snapshot = holding(
        interp: lcnc.LinuxCncInterpState.waiting,
        queue: 0,
      )..toolChange = lcnc.ToolChangeRequest(pending: true, toolNumber: 2);

      final line = parse(snapshot).whereType<LineNumberUpdate>().single;
      expect(line.lineNumber, 124);
      expect(line.held, isTrue);
    });

    test('a pending tool change with moves queued does not report a held '
        'line', () {
      final snapshot = holding(
        interp: lcnc.LinuxCncInterpState.waiting,
        queue: 1,
      )..toolChange = lcnc.ToolChangeRequest(pending: true, toolNumber: 2);

      expect(
        parse(snapshot).whereType<LineNumberUpdate>().single.held,
        isFalse,
      );
    });

    test('a hold carries whether optional stop is on', () {
      // An M1 holds only while optional stop is on, so the program counter
      // needs the switch to place the cursor.
      final on = holding(interp: lcnc.LinuxCncInterpState.paused, queue: 0);
      on.stat.optionalStop = true;
      final off = holding(interp: lcnc.LinuxCncInterpState.paused, queue: 0);

      expect(
        parse(on).whereType<LineNumberUpdate>().single.optionalStop,
        isTrue,
      );
      expect(
        parse(off).whereType<LineNumberUpdate>().single.optionalStop,
        isFalse,
      );
    });

    test('a running snapshot emits the interpreter read frontier', () {
      final updates = parse(LinuxCncScenarios.running());

      // running() sets read_line 131 — the interpreter read frontier, which
      // leads motion_line 124. Drives the end-of-file completion test.
      final frontier = updates.whereType<InterpreterReadLineUpdate>().single;
      expect(frontier.readLine, 131);
    });

    test('an idle snapshot (read_line 0) emits a read frontier of none', () {
      final updates = parse(LinuxCncScenarios.idle());

      expect(
        updates.whereType<InterpreterReadLineUpdate>().single.readLine,
        isNull,
      );
    });
  });

  // Loaded program (§spec:linuxcnc-program-execution, §spec:execution-pacing):
  // the controller reports its open-file path in stat.file. Rove projects the
  // loaded program from this field — not from its own selection — so a program
  // opened by the native GUI or pendant, and one re-derived on reconnect, both
  // surface here for the file-management bloc to fetch and render.
  group('loaded program (§spec:linuxcnc-program-execution)', () {
    test('a running snapshot emits LoadedProgramUpdate from stat.file', () {
      final updates = parse(LinuxCncScenarios.running());

      // running() sets file '/home/cnc/nc_files/panel.ngc'.
      final loaded = updates.whereType<LoadedProgramUpdate>().single;
      expect(loaded.path, '/home/cnc/nc_files/panel.ngc');
    });

    // The run is judged on the program report before the caller carries
    // the status to it, so the report carries the snapshot's activity.
    test('the loaded program carries the activity of its snapshot', () {
      final updates = parse(LinuxCncScenarios.running());

      final status = updates.whereType<StatusUpdate>().single;
      final loaded = updates.whereType<LoadedProgramUpdate>().single;
      expect(loaded.activity, status.activityState);
    });

    test('an idle snapshot (empty file) emits an empty loaded program', () {
      // No program open. The empty path still goes out, so a program the
      // native GUI or a pendant closed stops gating the projection.
      final updates = parse(LinuxCncScenarios.idle());

      expect(updates.whereType<LoadedProgramUpdate>().single.path, isEmpty);
    });
  });
}

/// Serializes a snapshot through its ProtoJSON wire form, as the
/// transport delivers it.
ControllerMessage _wireMessage(lcnc.StatusSnapshot snapshot) =>
    ControllerMessage(
      content: jsonEncode(snapshot.toProto3Json()),
      type: ControllerMessageType.other,
    );

/// The state of a second link to the same address.
const _reconnected = CncConnected(
  url: FakeConnectionStateProvider.openedUrl,
  machineStatus: MachineStatus.idle,
  backend: ControllerBackend.linuxCnc,
);
