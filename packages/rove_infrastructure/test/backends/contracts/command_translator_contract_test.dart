import 'package:cnc_machine_domain/backend_seam.dart';
import 'package:cnc_machine_domain/testing.dart';
import 'package:rove_infrastructure/testing.dart';
import 'package:test/test.dart';

import 'machine_command_samples.dart';

/// A link on which the controller has reported its units, so no command
/// waits on them.
const _unitsReported = TranslationContext(millimetresPerMachineUnit: 1.0);

/// What a caller above the seam may rely on from any
/// [BackendCommandTranslator], whichever backend it serves.
void commandTranslatorContract(
  String backendName,
  BackendCommandTranslator Function() create,
) {
  /// @spec §spec:seam-correctness-testing — every `MachineCommand` subtype
  /// is either translated or declared unsupported, on every backend.
  group('BackendCommandTranslator contract: $backendName', () {
    late BackendCommandTranslator translator;

    setUp(() => translator = create());

    for (final command in machineCommandSamples) {
      test('${command.runtimeType} is translated or declared unsupported', () {
        final wire = translator.translate(command, _unitsReported);
        final declaredUnsupported = translator.unsupportedCommands.contains(
          command.runtimeType,
        );

        expect(
          wire == null,
          declaredUnsupported,
          reason:
              '${command.runtimeType}: translate returned '
              '${wire == null ? 'null' : 'a wire command'} but the '
              'backend ${declaredUnsupported ? 'declares' : 'does not declare'}'
              ' it unsupported',
        );
      });
    }

    test('declares only real command types as unsupported', () {
      final sampledTypes = {
        for (final command in machineCommandSamples) command.runtimeType,
      };

      expect(
        translator.unsupportedCommands.difference(sampledTypes),
        isEmpty,
        reason: 'a declared type that no command has can never be refused',
      );
    });

    test('a translated command carries a non-empty payload', () {
      final emptyPayloads = [
        for (final command in machineCommandSamples)
          if (translator.translate(command, _unitsReported) case final wire?)
            if (_payloadLength(wire) == 0) command.runtimeType,
      ];

      expect(emptyPayloads, isEmpty);
    });

    test('equal commands translate to equal wire commands', () {
      final unstable = [
        for (final command in machineCommandSamples)
          if (_payload(translator.translate(command, _unitsReported)) !=
              _payload(translator.translate(command, _unitsReported)))
            command.runtimeType,
      ];

      expect(unstable, isEmpty);
    });
  });
}

int _payloadLength(BackendWireCommand wire) => switch (wire) {
  TextWireCommand(:final text) => text.length,
  BinaryWireCommand(:final bytes) => bytes.length,
};

/// A wire command's payload in a form that compares by value.
String? _payload(BackendWireCommand? wire) => switch (wire) {
  null => null,
  TextWireCommand(:final text) => 'text:$text',
  BinaryWireCommand(:final bytes) => 'bytes:${bytes.join(',')}',
};

void main() {
  /// @spec §spec:seam-correctness-testing — a subtype that the sample list
  /// omits fails the suite, so no command escapes the contract.
  group('MachineCommand sample list', () {
    test('holds one sample of every declared subtype', () {
      final sampled = [
        for (final command in machineCommandSamples)
          command.runtimeType.toString(),
      ];

      expect(sampled.toSet(), declaredMachineCommandSubtypes());
      expect(sampled, hasLength(sampled.toSet().length));
    });
  });

  /// @spec §spec:backend-seam — the contract runs over the sessions of
  /// the registered drivers, so it covers every backend the app can
  /// connect to.
  final drivers = TestBackends(link: FakeConnectionStateProvider.new).drivers;
  for (final driver in drivers.all) {
    commandTranslatorContract(
      driver.backend.displayName,
      () => driver.openSession().commandTranslator,
    );
  }
}
