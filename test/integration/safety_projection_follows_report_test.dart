import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_domain/rove_domain.dart';

import '../utils/test_mocks.dart';

class _MockAlarmErrorRepository extends Mock
    implements AlarmErrorMetadataRepository {}

/// The safety panel follows every grblHAL report
/// (§spec:safety-systems-projection): a pin that releases and an accessory
/// that stops leave the panel when the controller stops reporting them.
/// The grblHAL backend parser and the safety cubit are the real
/// components; the distributor is a stand-in that carries the parser's
/// projections.
void main() {
  late GrblHalBackendParser parser;
  late StreamController<SafetyProjectionUpdate> projections;
  late MachineSafetyCubit safety;
  late MockMachineConfigurationCubit configuration;

  /// Sets the controller's report mask (`$10`); null is not yet read.
  void reportMask(int? mask) =>
      when(() => configuration.currentConfiguration).thenReturn(
        mask == null
            ? null
            : MachineConfiguration(
                settings: {10: ConfigurationEntry(index: 10, value: '$mask')},
              ),
      );

  setUp(() {
    parser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      _MockAlarmErrorRepository(),
      link: FakeConnectionStateProvider.opened(),
      pendantMode: () => null,
    );
    projections = StreamController.broadcast(sync: true);
    final distributor = MockMachineMessageDistributor();
    when(
      () => distributor.safetyProjectionUpdates,
    ).thenAnswer((_) => projections.stream);
    configuration = MockMachineConfigurationCubit();
    // The mask Rove writes, which includes the pin state.
    reportMask(511);
    safety = MachineSafetyCubit(
      distributor,
      configurationCubit: configuration,
      link: FakeConnectionStateProvider.opened(),
    );
  });

  tearDown(() async {
    await safety.close();
    await projections.close();
    parser.dispose();
  });

  void report(String line) {
    parser
        .parse(
          ControllerMessage(content: line, type: ControllerMessageType.status),
        )
        .whereType<SafetyProjectionUpdate>()
        .forEach(projections.add);
  }

  MachineSafetyUpdated panel() => safety.state as MachineSafetyUpdated;

  test('a released door, limit, or probe leaves the panel', () {
    report('<Door:0|MPos:0,0,0|FS:0,0|Pn:DXP>');
    expect(panel().doorOpen, isTrue);
    expect(panel().limitTriggered, isTrue);
    expect(panel().probeTriggered, isTrue);

    report('<Idle|MPos:0,0,0|FS:0,0>');
    expect(panel().doorOpen, isFalse);
    expect(panel().limitTriggered, isFalse);
    expect(panel().probeTriggered, isFalse);
  });

  // An open door must never read as closed: without the pin state in the
  // report mask, a report without `Pn:` says nothing about the pins.
  for (final mask in const [null, 0]) {
    test('pins a report omits are unknown while the report mask is $mask', () {
      reportMask(mask);
      report('<Door:0|MPos:0,0,0|FS:0,0|Pn:D>');
      expect(panel().doorOpen, isTrue);

      report('<Idle|MPos:0,0,0|FS:0,0>');
      expect(panel().doorOpen, isNull);
      expect(panel().limitTriggered, isNull);
    });
  }

  test('a stopped spindle and coolant leave the panel at the next '
      'overrides refresh, and hold between refreshes', () {
    report('<Idle|MPos:0,0,0|FS:0,0|Ov:100,100,100|A:SF>');
    expect(panel().spindleRunning, isTrue);
    expect(panel().floodActive, isTrue);

    report('<Idle|MPos:0,0,0|FS:0,0>');
    expect(panel().spindleRunning, isTrue);

    report('<Idle|MPos:0,0,0|FS:0,0|Ov:100,100,100>');
    expect(panel().spindleRunning, isFalse);
    expect(panel().floodActive, isFalse);
    expect(panel().coolantActive, isFalse);
  });
}
