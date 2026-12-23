import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/machine_message_distributor.dart';
import 'package:test/test.dart';

class MockMachineMessageDistributor extends Mock
    implements MachineMessageDistributor {}

void main() {
  // @spec §spec:machine-definition-status-split — jog resolves its per-axis feed rate from the neutral
  // MachineDefinition. grbl streams `$`-settings one line at a time
  // (`$$`) with no batched "full configuration" event, so the definition
  // is re-derived from the accumulated `$`-register values on every
  // setting echo. A test that constructs a MachineDefinition directly
  // never exercises that path — which is how #623 shipped a null grbl
  // definition that silently refused every jog. These feed the
  // per-setting stream the way the runtime does.
  group('MachineConfigurationCubit definition derivation', () {
    late MachineConfigurationCubit cubit;
    late MockMachineMessageDistributor mockDistributor;
    late FakeConnectionStateProvider link;

    setUp(() {
      mockDistributor = MockMachineMessageDistributor();
      when(
        () => mockDistributor.configurationUpdates,
      ).thenAnswer((_) => const Stream.empty());
      when(
        () => mockDistributor.configurationSettingUpdates,
      ).thenAnswer((_) => const Stream.empty());
      link = FakeConnectionStateProvider.opened();
      cubit = MachineConfigurationCubit(mockDistributor, link: link);
    });

    tearDown(() async {
      await cubit.close();
      await link.close();
    });

    /// @spec §spec:derived-state — the configuration is a fact of the
    /// link it was reported on.
    test('a closed link reads no configuration and takes no setting, and '
        'the next link does not merge into the last', () {
      cubit.updateSetting(110, '5000.000');
      expect(cubit.currentConfiguration, isNotNull);

      link.emit(const CncDisconnected());
      expect(cubit.currentConfiguration, isNull);

      cubit.updateSetting(111, '4000.000');
      expect(cubit.currentConfiguration, isNull);

      link.emit(
        const CncConnected(
          url: 'ws://next.test',
          machineStatus: .idle,
          backend: ControllerBackend.grblHal,
        ),
      );
      cubit.updateSetting(112, '800.000');
      expect(cubit.currentConfiguration!.settings.keys, [112]);
    });

    MachineDefinition definitionOf() =>
        (cubit.state as MachineConfigurationUpdated).definition!;

    test('derives per-axis max rate from per-setting updates (jog '
        'dependency)', () {
      // Simulate grbl streaming $110/$111/$112 one line at a time.
      cubit.updateSetting(110, '5000.000');
      cubit.updateSetting(111, '4000.000');
      cubit.updateSetting(112, '800.000');

      final definition = definitionOf();
      expect(definition.axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
      expect(definition.axisMaxRate(Axis.y), FeedRate.mmPerMin(4000.0));
      expect(definition.axisMaxRate(Axis.z), FeedRate.mmPerMin(800.0));
    });

    test('derives travel and acceleration from per-setting updates', () {
      cubit.updateSetting(130, '1200.000');
      cubit.updateSetting(120, '500.000');

      final definition = definitionOf();
      expect(definition.axisMaxTravel(Axis.x), 1200.0);
      expect(definition.axisAcceleration(Axis.x), 500.0);
    });

    test('rebuilds the definition as each setting accumulates', () {
      cubit.updateSetting(110, '5000.000');
      expect(definitionOf().axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
      expect(definitionOf().axisMaxRate(Axis.y), isNull);

      cubit.updateSetting(111, '4000.000');
      expect(definitionOf().axisMaxRate(Axis.y), FeedRate.mmPerMin(4000.0));
      // X is preserved across the accumulation.
      expect(definitionOf().axisMaxRate(Axis.x), FeedRate.mmPerMin(5000.0));
    });

    test('a backend-supplied definition (LinuxCNC) is preferred over '
        'derivation', () {
      cubit.updateConfiguration(
        MachineConfiguration(),
        definition: MachineDefinition(axisMaxRates: {Axis.x: 1234.0}),
      );

      expect(definitionOf().axisMaxRate(Axis.x), FeedRate.mmPerMin(1234.0));
    });
  });
}
