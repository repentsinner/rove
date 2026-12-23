import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart'
    show GCodeComments, StreamedLineCharacters;

/// Returns a finding for each line of [content] that holds, outside its
/// comments, a character no line may carry to the controller
/// ([StreamedLineCharacters]). Each cites the 0-based file line and the
/// column, in characters, of the first such character.
///
/// The finding blocks the start and cannot be overridden: the line cannot
/// be sent, so a run would end at it (§spec:pre-run-validation).
List<ValidationError> refusedCharacterFindings(String content) {
  final lines = content.split('\n');
  return [
    for (var index = 0; index < lines.length; index++)
      if (StreamedLineCharacters.firstRefusedInCode(lines[index])
          case final column?)
        ValidationError(
          lineIndex: index,
          column: column,
          commandText: GCodeComments.strip(lines[index]),
          errorCode: -1,
          severity: ValidationSeverity.blocking,
          stage: ValidationStage.characters,
          overridable: false,
          description: _describe(lines[index], index, column),
        ),
  ];
}

/// The first printable ASCII character, the space.
const int _firstPrintable = 0x20;

/// DEL, and the last of the C1 control characters that follow it. None
/// of these has a glyph to show.
const int _delete = 0x7F;
const int _lastC1Control = 0x9F;

/// Digits in a `U+` code point label.
const int _codePointDigits = 4;
const int _hexRadix = 16;

String _describe(String line, int index, int column) {
  final rune = line.runes.elementAt(column);
  final isControl =
      rune < _firstPrintable || (rune >= _delete && rune <= _lastC1Control);
  final hex = rune
      .toRadixString(_hexRadix)
      .toUpperCase()
      .padLeft(_codePointDigits, '0');
  final shown = isControl
      ? 'U+$hex'
      : '"${String.fromCharCode(rune)}" (U+$hex)';
  return 'Character $shown at line ${index + 1}, column ${column + 1} '
      "can't be sent to the controller. Remove it, or move it into a "
      'comment.';
}
