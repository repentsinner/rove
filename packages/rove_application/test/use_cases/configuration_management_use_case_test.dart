import 'package:mocktail/mocktail.dart';
import 'package:rove_application/src/use_cases/configuration_management_use_case.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockCommunicationRepository extends Mock
    implements CommunicationRepository {}

/// @spec §spec:machine-definition-status-split — the Configuration panel's
/// edit affordance writes a setting through one validated path. The use
/// case sends a typed [SettingUpdateCommand]; the backend renders the wire
/// form, so no controller syntax appears here (§spec:residual-grblhal-leakage).
void main() {
  late MockCommunicationRepository communicationRepository;
  late ConfigurationManagementUseCase useCase;

  /// The lifecycle its owner holds, read by the use case at each write.
  late SystemLifecycle lifecycle;

  SystemLifecycle running() => SystemLifecycle.operational(
    activityState: const ActivityExecuting(context: ExecutionContext.program),
  );

  DefinitionEntry entry({
    int? settingId = 30,
    bool editable = true,
    bool requiresIdle = false,
  }) => DefinitionEntry(
    path: 'T30',
    settingId: settingId,
    label: 'Maximum spindle speed',
    value: '10000',
    group: 'Spindle',
    editable: editable,
    requiresIdle: requiresIdle,
  );

  Future<Result<ConfigurationResult, ConfigurationManagementError>> update(
    DefinitionEntry entry, {
    String value = '12000',
  }) => useCase.updateSetting(entry: entry, value: value);

  void verifyNothingSent() =>
      verifyNever(() => communicationRepository.sendCommand(any()));

  setUpAll(() {
    registerFallbackValue(const SettingsRequestCommand());
  });

  setUp(() {
    communicationRepository = MockCommunicationRepository();
    when(
      () => communicationRepository.sendCommand(any()),
    ).thenAnswer((_) async => true);
    when(() => communicationRepository.canCarryText(any())).thenReturn(true);
    lifecycle = SystemLifecycle.operational();
    useCase = ConfigurationManagementUseCase(
      communicationRepository,
      readLifecycle: () => lifecycle,
    );
  });

  group('updateSetting', () {
    /// @spec §spec:grblhal-message-routing — a value the wire cannot carry
    /// is refused before it is sent, with a message that says why
    test('rejects a value the connected backend cannot carry, naming the '
        'characters', () async {
      when(
        () => communicationRepository.canCarryText('pass!word'),
      ).thenReturn(false);

      final result = await update(entry(), value: 'pass!word');

      expect(result.isFailure, isTrue);
      expect(
        result.error.message,
        "Maximum spindle speed can't contain !, ? or ~, a control "
        'character, or a character outside ASCII. Choose a value without '
        'them.',
      );
      verifyNothingSent();
    });

    test('sends a typed setting update for an editable entry', () async {
      final result = await update(entry());

      expect(result.isSuccess, isTrue);
      expect(result.value.description, 'Update T30 to "12000"');
      verify(
        () => communicationRepository.sendCommand(
          const SettingUpdateCommand(settingNumber: 30, value: '12000'),
        ),
      ).called(1);
    });

    test('a setting that requires idle is written when idle', () async {
      final result = await update(entry(requiresIdle: true));

      expect(result.isSuccess, isTrue);
    });

    test('a setting that requires idle is refused while running', () async {
      lifecycle = running();

      final result = await update(entry(requiresIdle: true));

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.validationFailed,
      );
      expect(result.error.message, contains('can only be changed when idle'));
      verifyNothingSent();
    });

    test(
      'a setting that does not require idle is written while running',
      () async {
        lifecycle = running();

        final result = await update(entry());

        expect(result.isSuccess, isTrue);
      },
    );

    test('a setting that requires idle is written in an alarm with the '
        'machine idle', () async {
      lifecycle = SystemLifecycle.operational(
        safetyState: const SafetyAlarm(code: 1),
      );

      final result = await update(entry(requiresIdle: true));

      expect(result.isSuccess, isTrue);
    });

    /// @spec §spec:derived-state — one predicate defines rest for every
    /// consumer
    for (final (condition, safety) in const <(String, SafetyState)>[
      ('behind an open door', SafetyDoor(substate: DoorSubstate.holding)),
      ('asleep', SafetySleep()),
    ]) {
      test('a setting that requires idle is refused with the machine idle '
          '$condition', () async {
        lifecycle = SystemLifecycle.operational(safetyState: safety);

        final result = await update(entry(requiresIdle: true));

        expect(result.isFailure, isTrue);
        expect(
          result.error.type,
          ConfigurationManagementErrorType.validationFailed,
        );
        verifyNothingSent();
      });

      test('a setting that does not require idle is written with the '
          'machine idle $condition', () async {
        lifecycle = SystemLifecycle.operational(safetyState: safety);

        expect((await update(entry())).isSuccess, isTrue);
      });
    }

    test('refuses the write while the link is closed', () async {
      lifecycle = SystemLifecycle.disconnected();

      final result = await update(entry());

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.machineNotReady,
      );
      expect(
        result.error.message,
        'Connect to the controller to change Maximum spindle speed.',
      );
      verifyNothingSent();
    });

    test('refuses the write while the connection initializes', () async {
      lifecycle = SystemLifecycle.initializing();

      final result = await update(entry());

      expect(
        result.error.type,
        ConfigurationManagementErrorType.machineNotReady,
      );
      verifyNothingSent();
    });

    test('reads the lifecycle at each write', () async {
      expect((await update(entry(requiresIdle: true))).isSuccess, isTrue);

      lifecycle = running();

      expect((await update(entry(requiresIdle: true))).isFailure, isTrue);
      verify(() => communicationRepository.sendCommand(any())).called(1);
    });

    test('rejects a blank value before sending anything', () async {
      final result = await update(entry(), value: '   ');

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.invalidConfiguration,
      );
      verifyNothingSent();
    });

    test('rejects an entry that is not editable', () async {
      final result = await update(entry(editable: false));

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.invalidConfiguration,
      );
      verifyNothingSent();
    });

    test('rejects an entry with no backing setting', () async {
      final result = await update(entry(settingId: null));

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.invalidConfiguration,
      );
      verifyNothingSent();
    });

    test('reports a send the controller connection refused', () async {
      when(
        () => communicationRepository.sendCommand(any()),
      ).thenAnswer((_) async => false);

      final result = await update(entry());

      expect(result.isFailure, isTrue);
      expect(
        result.error.type,
        ConfigurationManagementErrorType.communicationFailed,
      );
    });
  });
}
