import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart' show GCodeComments, NWordInjector;

/// Asks the connected controller whether it accepts a program, before the
/// program runs (§spec:controller-interpreter-validation).
///
/// How a controller can be asked follows from who paces its programs
/// ([ProgramPacing]). A sender-paced controller has no file, so the
/// program is streamed through its parser with motion disabled. A
/// controller-paced one opens the resident file with its own
/// interpreter. One validator exists per pacing, and the caller selects
/// by the connected backend's pacing.
abstract interface class ControllerProgramValidator {
  /// The stage this validation reports as while it runs and on the
  /// errors it finds.
  ValidationStage get stage;

  /// Whether the controller executes no motion while this validation runs,
  /// so the machine stays where it was when the validation began.
  bool get holdsMachine;

  /// Whether the controller has something to validate [file] against.
  bool canValidate(GCodeFile file);

  /// Validate [file], returning the errors the controller reports. Empty
  /// when the controller accepts the program. Throws when the validation
  /// could not be carried out, which says nothing about the program.
  Future<List<ValidationError>> validate(GCodeFile file);

  /// Abandon a validation in progress.
  Future<void> cancel();
}

/// Validates on a sender-paced controller by streaming the program through
/// its parser in check mode, where it parses every line and moves nothing.
class CheckModeProgramValidator implements ControllerProgramValidator {
  final CheckModeValidationService _checkModeService;

  const CheckModeProgramValidator(this._checkModeService);

  @override
  ValidationStage get stage => ValidationStage.parser;

  /// Check mode parses every line and moves nothing.
  @override
  bool get holdsMachine => true;

  @override
  bool canValidate(GCodeFile file) => true;

  @override
  Future<List<ValidationError>> validate(GCodeFile file) async {
    // The lines a run sends, so the parser checks what the controller
    // will run. Each result names the command it answers; the injection
    // maps that command to its file line.
    final fileLines = file.content.split('\n');
    final injection = NWordInjector.injectFileLineNumbers(fileLines);
    final fileLineOf = injection.commandIndexToFileLineIndex;
    final report = await _checkModeService.validate(injection.lines);

    return [
      for (final result in report.errors)
        if (result.lineIndex < fileLineOf.length)
          ValidationError(
            lineIndex: fileLineOf[result.lineIndex],
            commandText: GCodeComments.strip(
              fileLines[fileLineOf[result.lineIndex]],
            ),
            errorCode: result.errorCode ?? -1,
            // The run would end at this line (§spec:program-execution).
            severity: ValidationSeverity.blocking,
            stage: stage,
          ),
    ];
  }

  @override
  Future<void> cancel() => _checkModeService.cancel();
}

/// Validates on a controller-paced controller by having its own
/// interpreter open the resident program, against the live tool table and
/// parameters.
class InterpreterProgramValidator implements ControllerProgramValidator {
  final InterpreterValidationService _interpreterService;

  const InterpreterProgramValidator(this._interpreterService);

  @override
  ValidationStage get stage => ValidationStage.interpreter;

  /// The interpreter reads the file apart from the motion controller,
  /// which goes on taking commands.
  @override
  bool get holdsMachine => false;

  /// The interpreter opens a controller-resident path. A file that has
  /// none (a local file not yet uploaded) cannot be validated this way.
  @override
  bool canValidate(GCodeFile file) => file.path?.isNotEmpty ?? false;

  @override
  Future<List<ValidationError>> validate(GCodeFile file) async {
    final result = await _interpreterService.validate(
      file.path!,
      contentSha256: file.checksum,
    );
    if (result.ok) return const [];

    // The interpreter cites the offending line by its text; line_number
    // is 1-based (0 when unknown). ValidationError carries a 0-based
    // line index, so a known line maps to lineNumber - 1.
    final hasLine = result.lineNumber > 0;
    return [
      ValidationError(
        lineIndex: hasLine ? result.lineNumber - 1 : 0,
        commandText: result.lineText.isNotEmpty
            ? result.lineText
            : result.errorText,
        errorCode: -1,
        severity: ValidationSeverity.blocking,
        stage: stage,
        description: _formatFault(result),
      ),
    ];
  }

  /// Does nothing. The bridge has no command that stops its interpreter,
  /// and the service takes only the reply that carries its request's key,
  /// so the verdict of an abandoned request reaches no later one.
  @override
  Future<void> cancel() async {}

  /// The error message and, when known, the faulting line.
  static String _formatFault(InterpreterValidationResult result) {
    if (result.lineNumber > 0) {
      return '${result.errorText} (line ${result.lineNumber}: '
          '${result.lineText})';
    }
    if (result.lineText.isNotEmpty) {
      return '${result.errorText} (${result.lineText})';
    }
    return result.errorText;
  }
}
