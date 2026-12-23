@Tags(['hardware'])
library;

import 'dart:io';

import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/cnc_machine_domain.dart' hide Result;
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart' show Axis, FeedRate;
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show
        ConfigurationSettingResult,
        GCodeStateResult,
        GrblMessageParser,
        GrblMessageResult,
        GrblMessageResultType,
        GrblRealtimeReportParser,
        ParsedPosition,
        StatusUpdateResult;
import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_backend_grblhal/src/grblhal_command_translator.dart';
import 'package:test/test.dart';

import '../utils/empty_alarm_error_metadata.dart';
import 'controller_test_fixture.dart';

/// One inch in millimetres.
const _mmPerInch = 25.4;

/// The jog the app builds, in millimetres.
const _jogMm = -1.0;

/// A modest jog feed, in millimetres per minute.
const _jogFeedMmPerMin = 300.0;

/// The tolerance on a measured move, in millimetres.
const _moveTolerance = 0.01;

/// A jog line as grblHAL read it before the app named its units: in the
/// parser's current units. `F10` keeps the feed modest in inches too.
const _unitlessJog = r'$J=G91X-1.0F10.0';

/// The controller is the source of truth for the facts it owns
/// (§spec:jogging, §spec:machine-state-abstraction). Each test homes
/// first, moves only negative from the pull-off, and restores what it
/// changes.
void main() {
  if (controllerUrl.isEmpty) {
    print('GRBLHAL_URL not set — skipping hardware tests.');
    return;
  }

  late ControllerTestFixture fixture;

  setUp(() async {
    fixture = ControllerTestFixture(controllerUrl);
    try {
      await fixture.setUp();
    } on SocketException {
      markTestSkipped('Controller unreachable at $controllerUrl');
    }
  });

  tearDown(() async => fixture.tearDown());

  bool isOk(GrblMessageResult msg) =>
      msg.type == GrblMessageResultType.acknowledgment;

  Future<void> sendOk(String line) async {
    final reply = await fixture.sendAndWait(
      line,
      (msg) => isOk(msg) || msg.type == GrblMessageResultType.errorAdded,
    );
    expect(isOk(reply), isTrue, reason: '$line was refused: $reply');
  }

  Future<ParsedPosition> machinePosition() async {
    final status = await fixture.sendRealtimeAndWait(
      0x87,
      (msg) => msg is StatusUpdateResult,
    );
    final report = GrblRealtimeReportParser().parseRealtimeReport(
      status.rawString,
    );
    return report!.machinePosition!;
  }

  /// Returns the parser modes `$G` reports. The modes line arrives
  /// before the `ok`, so waiting for the `ok` leaves no reply in flight.
  Future<String> parserModes() async {
    fixture.clearMessages();
    await fixture.sendAndWait(r'$G', isOk);
    return fixture.receivedMessages
        .whereType<GCodeStateResult>()
        .single
        .activeGCodes;
  }

  /// Sets inches, and restores millimetres after the test, reading the
  /// mode back.
  Future<void> leaveInches() async {
    addTearDown(() async {
      fixture.clearMessages();
      await sendOk('G21');
      expect(await parserModes(), contains('G21'));
    });
    await sendOk('G20');
    expect(await parserModes(), contains('G20'));
  }

  Future<double> xTravelOf(String line) async {
    final before = await machinePosition();
    await sendOk(line);
    await fixture.waitUntilIdle();
    final after = await machinePosition();
    return after.x - before.x;
  }

  test('a jog line without units moves in the parser\'s inches', () async {
    await leaveInches();

    expect(
      await xTravelOf(_unitlessJog),
      closeTo(_jogMm * _mmPerInch, _moveTolerance),
    );
  });

  test('the jog the app builds moves its millimetres after a program '
      'leaves inches', () async {
    await leaveInches();
    final wire = const GrblCommandTranslator().translate(
      DiscreteJogCommand(
        axis: Axis.x,
        distance: _jogMm,
        feedRate: FeedRate.mmPerMin(_jogFeedMmPerMin),
      ),
    );
    final line = (wire! as TextWireCommand).text;

    expect(await xTravelOf(line), closeTo(_jogMm, _moveTolerance));
    // The jog leaves the parser's units as they were.
    expect(await parserModes(), contains('G20'));
  });

  /// Returns every setting the controller reports, by number.
  Future<Map<int, String>> settings() async {
    fixture.clearMessages();
    await fixture.sendAndWait(r'$$', isOk);
    return {
      for (final setting
          in fixture.receivedMessages.whereType<ConfigurationSettingResult>())
        setting.settingNumber: setting.value,
    };
  }

  WorkEnvelope envelopeOf(Map<int, String> values) =>
      WorkEnvelope.fromConfiguration(
        MachineConfiguration(
          settings: {
            for (final MapEntry(:key, :value) in values.entries)
              key: ConfigurationEntry(index: key, value: value),
          },
        ),
      )!;

  /// Sets [setting] to [value], and restores the value it had after the
  /// test, reading it back.
  Future<void> change(int setting, String value) async {
    final original = (await settings())[setting]!;
    addTearDown(() async {
      fixture.clearMessages();
      await sendOk('\$$setting=$original');
      expect((await settings())[setting], original);
    });
    await sendOk('\$$setting=$value');
    expect((await settings())[setting], value);
  }

  Future<void> home() async {
    await fixture.sendAndWait(
      r'$H',
      isOk,
      timeout: const Duration(seconds: 60),
    );
    await fixture.waitUntilIdle();
  }

  /// Where homing leaves X, from the envelope derived from [values].
  ///
  /// Homing pulls off the switch and sets MPos there
  /// (`machine_limits.c`, `limits_set_machine_positions`): 0 with
  /// force-origin, which is the envelope's homed end. Without it, MPos is
  /// a pull-off from the switch end, which is the envelope's homed end
  /// while hard limits take the pull-off off the range, and a pull-off
  /// inside it otherwise.
  double homedXOf(Map<int, String> values) {
    final envelope = envelopeOf(values);
    final homesNegative = int.parse(values[23]!) & 1 != 0;
    final forceOrigin = int.parse(values[22]!) & 8 != 0;
    final hardLimits = int.parse(values[21]!) & 1 != 0;
    final inside = forceOrigin || hardLimits ? 0.0 : double.parse(values[27]!);
    return homesNegative
        ? envelope.bounds.minBounds.x + inside
        : envelope.bounds.maxBounds.x - inside;
  }

  test('homing leaves X where the derived envelope places it', () async {
    final values = await settings();

    final position = await machinePosition();

    expect(position.x, closeTo(homedXOf(values), _moveTolerance));
  }, tags: needsHomingSwitches);

  test('with force-origin, homing leaves X where the derived envelope '
      'places it', () async {
    const forceOrigin = 8;
    final homing = int.parse((await settings())[22]!);
    // Re-home after the setting is restored (tear-downs run last first),
    // so the controller is left at the pull-off its settings give.
    addTearDown(home);
    await change(22, '${homing | forceOrigin}');
    await home();
    final values = await settings();

    final position = await machinePosition();

    expect(position.x, closeTo(homedXOf(values), _moveTolerance));
  }, tags: needsHomingSwitches);

  // The configuration's `$13` gates jog and run
  // (test/integration/machine_setup_tasks_test.dart); this checks the
  // fact the gate rests on.
  test('while \$13=1 positions arrive in inches', () async {
    final inMm = await machinePosition();
    await change(13, '1');

    final inInches = await machinePosition();

    expect(inInches.x, closeTo(inMm.x / _mmPerInch, _moveTolerance));
  });

  // The adapter holds the homed state between the reports that carry it,
  // because the controller writes the field only on a change.
  test('the homed flag arrives in the report after a parser state query, '
      'and not in the next, and the adapter holds it', () async {
    final parser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      EmptyAlarmErrorMetadata(),
      link: FakeConnectionStateProvider.opened(),
      pendantMode: () => null,
    );
    addTearDown(parser.dispose);

    Future<(String, bool?)> nextReport() async {
      final status = await fixture.sendRealtimeAndWait(
        '?'.codeUnitAt(0),
        (msg) => msg is StatusUpdateResult,
      );
      final isHomed = parser
          .parse(
            ControllerMessage(
              content: status.rawString,
              type: ControllerMessageType.status,
            ),
          )
          .whereType<StatusUpdate>()
          .single
          .isHomed;
      return (status.rawString, isHomed);
    }

    await parserModes();
    final (first, firstHomed) = await nextReport();
    final (second, secondHomed) = await nextReport();

    expect(first, contains('|H:1'));
    expect(firstHomed, isTrue);
    expect(second, isNot(contains('|H:')));
    expect(secondHomed, isTrue);
  });
}
