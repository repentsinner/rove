import 'package:gcode_core/gcode_core.dart' show BoundingBox;
import 'package:mocktail/mocktail.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

class MockInterpreterValidationService extends Mock
    implements InterpreterValidationService {}

class MockCheckModeValidationService extends Mock
    implements CheckModeValidationService {}

GCodeFile _file({String content = 'G0 X1\n', String? path, String? checksum}) =>
    GCodeFile(
      filename: 'part.nc',
      content: content,
      lineCount: content.split('\n').length,
      estimatedTime: Duration.zero,
      boundingBox: BoundingBox.fromCoordinates(
        minX: 0,
        maxX: 1,
        minY: 0,
        maxY: 0,
        minZ: 0,
        maxZ: 0,
      ),
      sizeBytes: content.length,
      path: path,
      checksum: checksum,
      status: GCodeFileStatus.ready,
    );

/// @spec §spec:controller-interpreter-validation — each program pacing has
/// its own way of asking the controller whether it accepts a program.
void main() {
  setUpAll(() => registerFallbackValue(<String>[]));

  group('InterpreterProgramValidator', () {
    late MockInterpreterValidationService service;
    late InterpreterProgramValidator validator;

    setUp(() {
      service = MockInterpreterValidationService();
      validator = InterpreterProgramValidator(service);
    });

    test('validates only a file with a controller-resident path', () {
      expect(validator.canValidate(_file(path: 'job.ngc')), isTrue);
      expect(validator.canValidate(_file()), isFalse);
      expect(validator.canValidate(_file(path: '')), isFalse);
    });

    test('a clean program yields no errors', () async {
      when(
        () => service.validate('job.ngc', contentSha256: null),
      ).thenAnswer((_) async => InterpreterValidationResult.valid);

      expect(await validator.validate(_file(path: 'job.ngc')), isEmpty);
    });

    test('asks for a verdict on the bytes the program holds', () async {
      const fetchedChecksum = 'aa11';
      when(
        () => service.validate('job.ngc', contentSha256: fetchedChecksum),
      ).thenAnswer((_) async => InterpreterValidationResult.valid);

      await validator.validate(
        _file(path: 'job.ngc', checksum: fetchedChecksum),
      );

      verify(
        () => service.validate('job.ngc', contentSha256: fetchedChecksum),
      ).called(1);
    });

    test('a fault is one blocking error citing the interpreter line', () async {
      when(() => service.validate('job.ngc', contentSha256: null)).thenAnswer(
        (_) async => const InterpreterValidationResult(
          ok: false,
          errorText: 'Unknown word',
          lineText: 'G1 Q5',
          lineNumber: 3,
        ),
      );

      final error = (await validator.validate(_file(path: 'job.ngc'))).single;

      // The interpreter's line number is 1-based; the error's index is not.
      expect(error.lineIndex, 2);
      expect(error.commandText, 'G1 Q5');
      expect(error.severity, ValidationSeverity.blocking);
      expect(error.stage, ValidationStage.interpreter);
      expect(error.description, 'Unknown word (line 3: G1 Q5)');
    });
    test('a fault on an unknown line cites the line text it was given, '
        'or the error alone', () async {
      // Neither result carries a line number, so the line is unknown.
      when(() => service.validate('cited.ngc', contentSha256: null)).thenAnswer(
        (_) async => const InterpreterValidationResult(
          ok: false,
          errorText: 'Unknown word',
          lineText: 'G1 Q5',
        ),
      );
      when(() => service.validate('bare.ngc', contentSha256: null)).thenAnswer(
        (_) async => const InterpreterValidationResult(
          ok: false,
          errorText: 'File ended with no percent sign',
        ),
      );

      final cited = (await validator.validate(_file(path: 'cited.ngc'))).single;
      final bare = (await validator.validate(_file(path: 'bare.ngc'))).single;

      expect(cited.lineIndex, 0);
      expect(cited.commandText, 'G1 Q5');
      expect(cited.description, 'Unknown word (G1 Q5)');
      expect(bare.lineIndex, 0);
      expect(bare.commandText, 'File ended with no percent sign');
      expect(bare.description, 'File ended with no percent sign');
    });
  });

  group('CheckModeProgramValidator', () {
    /// @spec §spec:pre-run-validation — a finding cites the file line the
    /// operator sees
    test('streams the lines a run sends and cites each rejection at its '
        'file line', () async {
      final service = MockCheckModeValidationService();
      when(() => service.validate(['N2 G0 X1', 'N4 G1 Q5'])).thenAnswer(
        (_) async => CheckModeReport(
          results: const [
            CheckModeLineResult(lineIndex: 0, ok: true),
            CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 20),
          ],
        ),
      );
      final validator = CheckModeProgramValidator(service);

      final errors = await validator.validate(
        _file(content: '(setup)\nG0 X1\n\nG1 Q5 ; bad word\n'),
      );

      expect(errors.single.lineIndex, 3);
      expect(errors.single.commandText, 'G1 Q5');
      expect(errors.single.errorCode, 20);
      expect(errors.single.stage, ValidationStage.parser);
    });

    /// @spec §spec:pre-run-validation — a line the controller refuses
    /// would end the run there, so every refusal blocks a start
    test('reports every refusal as blocking and overridable, whatever its '
        'code', () async {
      final service = MockCheckModeValidationService();
      when(() => service.validate(any())).thenAnswer(
        (_) async => CheckModeReport(
          results: const [
            CheckModeLineResult(lineIndex: 0, ok: false, errorCode: 25),
            CheckModeLineResult(lineIndex: 1, ok: false, errorCode: 20),
            CheckModeLineResult(lineIndex: 2, ok: false, errorCode: 1),
          ],
        ),
      );

      final errors = await CheckModeProgramValidator(
        service,
      ).validate(_file(content: 'S1 S2\nG99.9\nN\n'));

      expect(errors.map((e) => e.severity), [
        for (var i = 0; i < 3; i++) ValidationSeverity.blocking,
      ]);
      expect(errors.every((e) => e.overridable), isTrue);
    });

    test('streams a program whose characters outside ASCII are all in '
        'comments without the comments', () async {
      final service = MockCheckModeValidationService();
      when(
        () => service.validate(['N2 G0 X1', 'N3 G1 X2  Y3']),
      ).thenAnswer((_) async => CheckModeReport(results: const []));
      final validator = CheckModeProgramValidator(service);

      final errors = await validator.validate(
        _file(
          content: '(Ø6 mm endmill)\nG0 X1 ; µm, why?\nG1 X2 (25°!) Y3\r\n',
        ),
      );

      expect(errors, isEmpty);
      verify(() => service.validate(['N2 G0 X1', 'N3 G1 X2  Y3'])).called(1);
    });
  });
}
