/// Reassembles grblHAL's lines from the frames a WebSocket carries them
/// in.
///
/// grblHAL writes lines, and a frame may end anywhere in one. The framer
/// holds the unfinished end of a frame and prepends it to the next, so
/// its reader sees whole lines only.
class GrblLineFramer {
  /// Incomplete line fragment carried across WebSocket frames.
  String _pendingFragment = '';

  /// The end of the last frame that no terminator has closed yet, empty
  /// when the last frame ended on a line boundary.
  String get pendingFragment => _pendingFragment;

  /// Returns the lines [frame] completes, each trimmed, empty lines left
  /// out, and holds what it leaves unfinished.
  List<String> take(String frame) {
    if (frame.isEmpty) return const [];

    // Prepend any incomplete line fragment from the previous frame.
    final assembled = _pendingFragment.isEmpty
        ? frame
        : '$_pendingFragment$frame';
    _pendingFragment = '';

    // If the frame does not end with a newline, the last token from
    // split() is incomplete. Hold it for the next frame.
    final endsWithNewline =
        assembled.endsWith('\n') ||
        assembled.endsWith('\r\n') ||
        assembled.endsWith('\r');
    if (endsWithNewline) return _lines(assembled);

    final lastNewline = assembled.lastIndexOf('\n');
    if (lastNewline == -1) {
      // The whole frame is one fragment with no newline. Real-time
      // reports are self-framing (<...>), so one is a line as it stands.
      // All other content is held for the next frame.
      final trimmed = assembled.trim();
      if (trimmed.startsWith('<') && trimmed.endsWith('>')) {
        return _lines(assembled);
      }
      _pendingFragment = assembled;

      return const [];
    }
    _pendingFragment = assembled.substring(lastNewline + 1);

    return _lines(assembled.substring(0, lastNewline + 1));
  }

  /// Drops the held fragment.
  void reset() => _pendingFragment = '';

  /// The lines of [text], which ends on a line boundary. The WebSocket
  /// wraps grblHAL's newline-based serial protocol, so one frame may
  /// carry several.
  static List<String> _lines(String text) => [
    for (final line in text.split(_lineEnd))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  static final RegExp _lineEnd = RegExp(r'\r?\n');
}
