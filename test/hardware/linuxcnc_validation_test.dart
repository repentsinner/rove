@Tags(['linuxcnc-sim'])
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:rove_backend_linuxcnc/src/bridge_interpreter_validation_service.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

import 'linuxcnc_sim_fixture.dart';

const String _cleanName = 'validation_clean.ngc';
const String _faultingName = 'validation_faulting.ngc';

const String _cleanProgram = 'G21 G90\nG0 X-5 Y-5\nM2\n';

/// G12345 is no G-code, so the interpreter faults on the second line.
const String _faultingLine = 'G12345 X1';
const String _faultingProgram = 'G21 G90\n$_faultingLine\nM2\n';
const int _faultingLineNumber = 2;

/// @spec §spec:controller-interpreter-validation — a validate request on
/// the LinuxCNC sim takes the verdict that carries its key, so two
/// programs validated at once each get their own, and a verdict on other
/// bytes than the app holds is inconclusive.
void main() {
  final sim = LinuxCncSimFixture();
  late BridgeInterpreterValidationService validation;

  setUpAll(LinuxCncSimFixture.registerFallbacks);
  setUp(() {
    sim.setUp();
    validation = BridgeInterpreterValidationService(
      send: sim.transport.sendMessage,
      incomingFrames: sim.protocol.messageStream,
      link: sim.bloc,
    );
  });
  tearDown(sim.tearDown);

  /// Stores [program] on the controller and returns the path a validate
  /// request names it by.
  Future<String> store(String name, String program) async {
    await LinuxCncSimFixture.upload(name, program);

    return '${LinuxCncSimFixture.uploadFolder}/$name';
  }

  String checksumOf(String program) =>
      sha256.convert(utf8.encode(program)).toString();

  test('two programs validated at once each take their own verdict', () async {
    await sim.connect();
    final clean = await store(_cleanName, _cleanProgram);
    final faulting = await store(_faultingName, _faultingProgram);

    // The second request goes out while the first still validates.
    final first = validation.validate(
      faulting,
      contentSha256: checksumOf(_faultingProgram),
    );
    final second = validation.validate(
      clean,
      contentSha256: checksumOf(_cleanProgram),
    );

    final refused = await first;
    expect(refused.ok, isFalse);
    expect(refused.lineText, _faultingLine);
    expect(refused.lineNumber, _faultingLineNumber);
    expect(await second, InterpreterValidationResult.valid);
  });

  test('a verdict on other bytes than the app holds is inconclusive', () async {
    await sim.connect();
    final clean = await store(_cleanName, _cleanProgram);

    await expectLater(
      validation.validate(clean, contentSha256: checksumOf(_faultingProgram)),
      throwsA(isA<InterpreterValidationException>()),
    );
  });

  test('a program the controller does not hold is refused at once', () async {
    await sim.connect();

    await expectLater(
      validation
          .validate(
            '${LinuxCncSimFixture.uploadFolder}/absent.ngc',
            contentSha256: null,
          )
          .timeout(const Duration(seconds: 5)),
      throwsA(isA<InterpreterValidationException>()),
    );
  });
}
