import 'gcode_comments.dart';

/// The characters a text line may carry to a controller that reads its
/// real-time commands from the same byte stream as its lines (grblHAL).
///
/// The controller acts on a refused character as it arrives, wherever it
/// falls in a line, instead of reading it as part of the line:
///
/// - a control character other than the tab: 0x18 resets the controller,
///   and the rest are dropped from the line;
/// - `?`, `!` and `~`: status report, feed hold, and cycle start;
/// - DEL, which deletes the character before it from the line;
/// - every character outside ASCII, because each byte of its UTF-8 form is
///   0x80 or above, where the real-time command codes lie.
///
/// The tab is allowed: the controller drops it without acting on it, and
/// G-code needs no space between words. This is the one definition that
/// the message plane, the pre-run check, the sender, and the setting
/// editor share.
abstract final class StreamedLineCharacters {
  /// The space, the first printable ASCII character.
  static const int _firstPrintable = 0x20;

  /// `~`, the last printable ASCII character.
  static const int _lastPrintable = 0x7E;

  static const int _tab = 0x09;

  /// The carriage return that ends a line saved with CRLF endings.
  static const String _carriageReturn = '\r';

  /// Status report, feed hold, cycle start.
  static const Set<int> _realtimeCharacters = {0x3F, 0x21, 0x7E};

  /// Returns whether a line may not carry the code point [rune].
  static bool isRefused(int rune) =>
      (rune < _firstPrintable && rune != _tab) ||
      rune > _lastPrintable ||
      _realtimeCharacters.contains(rune);

  /// Returns whether [text] holds a character a line may not carry.
  static bool anyRefused(String text) => text.runes.any(isRefused);

  /// Returns the 0-based column, in characters, of the first refused
  /// character outside the comments of program line [line], or null when
  /// there is none. A carriage return that ends the line does not count.
  static int? firstRefusedInCode(String line) =>
      GCodeComments.firstColumnInCode(
        line.endsWith(_carriageReturn)
            ? line.substring(0, line.length - _carriageReturn.length)
            : line,
        isRefused,
      );
}
