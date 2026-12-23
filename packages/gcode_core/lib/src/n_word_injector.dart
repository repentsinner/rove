import 'gcode_comments.dart';

/// Utilities for G-code N-word (sequence number) injection and extraction.
///
/// grblHAL only reports `Ln:` (current executing line) when G-code lines
/// contain N-words. Most G-code files lack N-words. This class injects them
/// so line tracking works for any file.
class NWordInjector {
  /// An N-word in a block as grblHAL reads it: after it has removed every
  /// character up to the space and upper-cased the rest
  /// (`gc_normalize_block`).
  static final _nWordRegex = RegExp(r'N(\d+)');

  /// What grblHAL removes from a block before it reads words.
  static final _normalizedAway = RegExp(r'[\x00-\x20]');

  /// A named parameter, `#<name>`, whose letters are not words.
  static final _namedParameter = RegExp(r'<[^>]*>');

  /// Maximum N-word value accepted by grblHAL (`MAX_LINE_NUMBER`).
  static const int maxLineNumber = 10000000;

  /// Extract existing N-word from a G-code line, if present.
  ///
  /// Reads the line as grblHAL does, so `n10`, `N 10` and an N-word after
  /// other words all count: grblHAL rejects a block with two N-words.
  /// Returns null if the line has no N-word.
  /// Example: "N100 G1 X10" returns 100.
  static int? extractNWord(String line) {
    final block = GCodeComments.strip(line)
        .replaceAll(_normalizedAway, '')
        .replaceAll(_namedParameter, '')
        .toUpperCase();
    final match = _nWordRegex.firstMatch(block);
    if (match == null) return null;
    return int.parse(match.group(1)!);
  }

  /// Inject an N-word at the start of a line.
  ///
  /// If the line already has an N-word, preserves it and returns the
  /// existing value. Returns the (possibly modified) line and the N-word
  /// value.
  static ({String line, int nWord}) injectNWord(
    String line,
    int sequenceNumber,
  ) {
    final existing = extractNWord(line);
    if (existing != null) {
      return (line: line, nWord: existing);
    }
    return (line: 'N$sequenceNumber $line', nWord: sequenceNumber);
  }

  /// The program demarcation block. grblHAL reads it only when it is the
  /// whole block, and rejects it after an N-word.
  static const String programDemarcation = '%';

  /// Inject N-words using **1-based file line numbers** (sparse numbering).
  ///
  /// Input: full file lines (including comments and blanks).
  /// Output: only executable lines with `N<1-based file line>` prepended.
  /// Comments, blanks, and whitespace-only lines are excluded from output.
  /// Every comment is stripped before output ([GCodeComments.strip]).
  ///
  /// A block-delete slash stays the first character, ahead of the N-word,
  /// because grblHAL honours it only there. A lone [programDemarcation]
  /// is sent as it is, with no N-word.
  ///
  /// The `nWordToLineIndex` mapping maps N-word value → 0-based file line
  /// index. For injected N-words this is trivially `N → N - 1`.
  ///
  /// Existing N-words are preserved: the original value is used in the
  /// mapping and the line retains its N-word.
  ///
  /// When the highest file line number (1-based) exceeds [maxLineNumber],
  /// falls back to sequential numbering with an offset table. The
  /// [NWordInjectionResult.usedSequentialFallback] flag is set.
  static NWordInjectionResult injectFileLineNumbers(List<String> fileLines) {
    // If the file has more lines than grblHAL can number, number the
    // commands in order instead.
    final sequential = fileLines.length > maxLineNumber;
    final injectedLines = <String>[];
    final mapping = <int, int>{};
    final fileLineIndices = <int>[];
    var nextNumber = 1;

    for (var i = 0; i < fileLines.length; i++) {
      // Comments never reach the controller: it ignores them, and the
      // characters in them could act as real-time commands on the wire.
      final command = GCodeComments.strip(fileLines[i]);
      if (command.isEmpty) continue;
      fileLineIndices.add(i);

      if (command == programDemarcation) {
        injectedLines.add(command);
        continue;
      }

      final block = GCodeComments.withoutBlockDelete(command);
      final marker = block == command ? '' : GCodeComments.blockDelete;
      final existing = extractNWord(block);
      if (existing != null) {
        injectedLines.add('$marker$block');
        mapping[existing] = i;
        continue;
      }
      final number = sequential ? nextNumber++ : i + 1;
      injectedLines.add('${marker}N$number $block');
      mapping[number] = i;
    }

    return NWordInjectionResult(
      lines: injectedLines,
      nWordToLineIndex: mapping,
      commandIndexToFileLineIndex: fileLineIndices,
      usedSequentialFallback: sequential,
    );
  }
}

/// Result of N-word injection.
class NWordInjectionResult {
  /// Lines with N-words injected.
  final List<String> lines;

  /// Maps N-word value to original 0-based line index in the input list.
  final Map<int, int> nWordToLineIndex;

  /// Maps command index (position in [lines]) to 0-based file line index.
  ///
  /// Parallel to [lines]: `commandIndexToFileLineIndex[i]` is the 0-based
  /// file line index for `lines[i]`. Used by the streaming service to
  /// report execution position without parsing N-words from command strings.
  final List<int> commandIndexToFileLineIndex;

  /// Whether the injector fell back to sequential numbering because the
  /// file exceeded [NWordInjector.maxLineNumber] lines.
  final bool usedSequentialFallback;

  const NWordInjectionResult({
    required this.lines,
    required this.nWordToLineIndex,
    required this.commandIndexToFileLineIndex,
    this.usedSequentialFallback = false,
  });
}
