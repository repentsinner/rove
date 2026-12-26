import 'dart:async';

import 'package:cnc_machine_domain/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grblhal_protocol/grblhal_protocol.dart'
    show GrblMessageParser, GrblRealtimeReportParser;
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/testing.dart' show FakeReportFreshness;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grblhal_backend_parser.dart';
import 'package:rove_presentation/rove_presentation.dart';

import '../utils/test_mocks.dart';

class _MockAlarmErrorRepository extends Mock
    implements AlarmErrorMetadataRepository {}

/// The DRO shows the speed the controller reports the spindle turning
/// at: the measured speed when `FS:` carries a third field, otherwise the
/// commanded speed (§spec:digital-readout). The grblHAL backend parser,
/// the performance cubit, and the DRO cubit are the real components; the
/// distributor is a stand-in that carries the parser's updates.
void main() {
  late GrblHalBackendParser parser;
  late StreamController<SpindleUpdate> spindle;
  late StreamController<FeedUpdate> feed;
  late MachinePerformanceCubit performance;
  late DROViewCubit dro;

  setUp(() {
    parser = GrblHalBackendParser(
      GrblMessageParser(GrblRealtimeReportParser()),
      _MockAlarmErrorRepository(),
      link: FakeConnectionStateProvider.opened(),
      pendantMode: () => null,
    );
    spindle = StreamController.broadcast(sync: true);
    feed = StreamController.broadcast(sync: true);
    final distributor = MockMachineMessageDistributor();
    when(() => distributor.spindleUpdates).thenAnswer((_) => spindle.stream);
    when(() => distributor.feedUpdates).thenAnswer((_) => feed.stream);
    when(
      () => distributor.bufferStatusUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.overrideUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.lineNumberUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.interpreterReadLineUpdates,
    ).thenAnswer((_) => const Stream.empty());
    when(
      () => distributor.firmwareWelcomeUpdates,
    ).thenAnswer((_) => const Stream.empty());
    performance = MachinePerformanceCubit(
      distributor,
      link: FakeConnectionStateProvider.opened(),
    );

    final coordinates = MockMachineCoordinatesCubit();
    when(() => coordinates.state).thenReturn(const MachineCoordinatesInitial());
    when(() => coordinates.stream).thenAnswer((_) => const Stream.empty());
    final lifecycle = MockSystemLifecycleCubit();
    when(
      () => lifecycle.state,
    ).thenReturn(SystemLifecycleState(SystemLifecycle.operational()));
    when(() => lifecycle.stream).thenAnswer((_) => const Stream.empty());
    final fixtures = MockFixtureTableCubit();
    when(() => fixtures.state).thenReturn(FixtureTableState());
    when(() => fixtures.stream).thenAnswer((_) => const Stream.empty());
    dro = DROViewCubit(
      coordinatesCubit: coordinates,
      performanceCubit: performance,
      lifecycleCubit: lifecycle,
      fixtureTableCubit: fixtures,
      freshness: FakeReportFreshness(),
    );
  });

  tearDown(() async {
    await dro.close();
    await performance.close();
    await spindle.close();
    await feed.close();
    parser.dispose();
  });

  Future<void> report(String line) async {
    for (final update in parser.parse(
      ControllerMessage(content: line, type: ControllerMessageType.status),
    )) {
      switch (update) {
        case final SpindleUpdate update:
          spindle.add(update);
        case final FeedUpdate update:
          feed.add(update);
        default:
      }
    }
    await pumpEventQueue();
  }

  test('shows the measured speed when the report carries it', () async {
    await report('<Run|MPos:0,0,0|FS:500,12000,11850>');

    expect(dro.state.spindleRpm, 11850);
  });

  test('shows the commanded speed when the report carries no measured '
      'speed', () async {
    await report('<Run|MPos:0,0,0|FS:500,12000>');

    expect(dro.state.spindleRpm, 12000);
  });
}
