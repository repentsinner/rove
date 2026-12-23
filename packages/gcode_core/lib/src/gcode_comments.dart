/// Comments in a line of G-code: a parenthesised span `(…)`, and a
/// semicolon that comments out the rest of the line.
///
/// A semicolon inside parentheses belongs to that comment, and a
/// parenthesis left open runs to the end of the line, as the controllers
/// Rove drives read them. [strip] is the one definition of a line's code:
/// the sender, the parser, and every check read the code through it.
abstract final class GCodeComments {
  static const int _open = 0x28; // (
  static const int _close = 0x29; // )
  static const int _semicolon = 0x3B; // ;

  /// The block-delete marker, which a controller honours only as the first
  /// character of a block.
  static const String blockDelete = '/';

  /// Returns [line] with every comment removed, trimmed. The words after a
  /// parenthesised comment stay, because the controller runs them.
  static String strip(String line) {
    final code = StringBuffer();
    _scan(line, (column, rune) {
      code.writeCharCode(rune);
      return false;
    });
    return code.toString().trim();
  }

  /// Returns [code] without a leading [blockDelete] marker, trimmed.
  static String withoutBlockDelete(String code) => code.startsWith(blockDelete)
      ? code.substring(blockDelete.length).trim()
      : code;

  /// Returns the 0-based column, in characters, of the first character
  /// outside comments that [matches], or null when there is none.
  ///
  /// The column counts Unicode code points, as an editor does.
  static int? firstColumnInCode(String line, bool Function(int rune) matches) {
    int? found;
    _scan(line, (column, rune) {
      if (!matches(rune)) return false;
      found = column;
      return true;
    });
    return found;
  }

  /// Calls [visit] with the column and code point of each character of
  /// [line] outside comments, in order, until it returns true.
  static void _scan(String line, bool Function(int column, int rune) visit) {
    var inParentheses = false;
    var column = 0;
    for (final rune in line.runes) {
      final index = column++;
      if (inParentheses) {
        if (rune == _close) inParentheses = false;
        continue;
      }
      if (rune == _semicolon) return;
      if (rune == _open) {
        inParentheses = true;
        continue;
      }
      if (visit(index, rune)) return;
    }
  }
}
