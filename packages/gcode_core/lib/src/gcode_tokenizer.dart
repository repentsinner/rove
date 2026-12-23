import 'package:meta/meta.dart';

/// A single token from a G-code line, tagged with a TextMate scope.
///
/// An empty [scope] indicates whitespace or unrecognized text.
@immutable
class GCodeToken {
  /// The literal text of this token.
  final String text;

  /// TextMate scope string, or empty for whitespace/unrecognized text.
  final String scope;

  const GCodeToken(this.text, this.scope);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GCodeToken && text == other.text && scope == other.scope;

  @override
  int get hashCode => Object.hash(text, scope);

  @override
  String toString() => 'GCodeToken($text, $scope)';
}

/// Regex tokenizer that splits a G-code line into scope-tagged [GCodeToken]s.
///
/// Assigns TextMate scopes matching the VS Code token naming convention,
/// so any VS Code color theme produces sensible syntax coloring via
/// prefix matching.
///
/// Scope assignments:
/// - G-commands → `keyword.control`
/// - M-commands → `support.function`
/// - Axis coords (X, Y, Z, A, B, C) → `variable.parameter`
/// - Arc/secondary params (I, J, K, R, L, P, Q, H, D, E) → `variable.other`
/// - Feed rate (F) → `constant.other`
/// - Spindle speed (S) → `constant.numeric`
/// - Tool number (T) → `entity.name.tag`
/// - Line numbers (N) → `comment`
/// - Comments (; … and (…)) → `comment`
/// - Program markers (%) → `meta.preprocessor`
class GCodeTokenizer {
  const GCodeTokenizer();

  // G-command: G followed by digits, optional decimal point and digits.
  static final _gCommand = RegExp(r'G\d+(?:\.\d+)?', caseSensitive: false);

  // M-command: M followed by digits.
  static final _mCommand = RegExp(r'M\d+', caseSensitive: false);

  // Word: letter + optional sign + number (integer or decimal).
  static final _word = RegExp(r'([A-Z])([+-]?\d*\.?\d+)', caseSensitive: false);

  // Semicolon comment: ; to end of line.
  static final _semicolonComment = RegExp(r';.*$');

  // Parenthetical comment: (…).
  static final _parenComment = RegExp(r'\([^)]*\)');

  // Program marker: % on its own.
  static final _programMarker = RegExp(r'^%$');

  /// Axis letters that map to `variable.parameter`.
  static const _axisLetters = {'X', 'Y', 'Z', 'A', 'B', 'C'};

  /// Secondary parameter letters that map to `variable.other`.
  static const _otherParamLetters = {
    'I',
    'J',
    'K',
    'R',
    'L',
    'P',
    'Q',
    'H',
    'D',
    'E',
  };

  /// Tokenize a single G-code line into scope-tagged spans.
  ///
  /// The concatenation of all returned token texts equals [line].
  /// Whitespace and unrecognized characters get an empty scope.
  List<GCodeToken> tokenize(String line) {
    if (line.isEmpty) return const [];

    // Track which character positions are claimed by a token.
    final tokens = <_RawToken>[];

    // --- Comments first (highest priority — mask everything inside) ---

    // Semicolon comment: everything from ; to end.
    final semiMatch = _semicolonComment.firstMatch(line);
    if (semiMatch != null) {
      tokens.add(_RawToken(semiMatch.start, semiMatch.end, 'comment'));
    }

    // Parenthetical comments.
    for (final m in _parenComment.allMatches(line)) {
      tokens.add(_RawToken(m.start, m.end, 'comment'));
    }

    // Program marker.
    final markerMatch = _programMarker.firstMatch(line);
    if (markerMatch != null) {
      tokens.add(
        _RawToken(markerMatch.start, markerMatch.end, 'meta.preprocessor'),
      );
    }

    // Determine the command region (exclude trailing semicolon comment).
    final commandEnd = semiMatch?.start ?? line.length;

    // --- G and M commands (must match before generic words) ---
    for (final m in _gCommand.allMatches(line)) {
      if (m.start >= commandEnd) break;
      if (_overlapsAny(tokens, m.start, m.end)) continue;
      tokens.add(_RawToken(m.start, m.end, 'keyword.control'));
    }

    for (final m in _mCommand.allMatches(line)) {
      if (m.start >= commandEnd) break;
      if (_overlapsAny(tokens, m.start, m.end)) continue;
      tokens.add(_RawToken(m.start, m.end, 'support.function'));
    }

    // --- Parameter words ---
    for (final m in _word.allMatches(line)) {
      if (m.start >= commandEnd) break;
      if (_overlapsAny(tokens, m.start, m.end)) continue;

      final letter = m.group(1)!.toUpperCase();
      final scope = _scopeForLetter(letter);
      if (scope != null) {
        tokens.add(_RawToken(m.start, m.end, scope));
      }
    }

    // Sort by position.
    tokens.sort((a, b) => a.start.compareTo(b.start));

    // Build output list, filling gaps with empty-scope spans.
    return _buildSpans(line, tokens);
  }

  /// Map a parameter letter to its TextMate scope, or null if unrecognized.
  static String? _scopeForLetter(String letter) {
    if (_axisLetters.contains(letter)) return 'variable.parameter';
    if (_otherParamLetters.contains(letter)) return 'variable.other';
    if (letter == 'F') return 'constant.other';
    if (letter == 'S') return 'constant.numeric';
    if (letter == 'T') return 'entity.name.tag';
    if (letter == 'N') return 'comment';
    // G and M are handled separately.
    return null;
  }

  /// Check whether a proposed range overlaps any existing token.
  static bool _overlapsAny(List<_RawToken> tokens, int start, int end) {
    for (final t in tokens) {
      if (start < t.end && end > t.start) return true;
    }
    return false;
  }

  /// Convert raw tokens + gaps into a contiguous [GCodeToken] list.
  static List<GCodeToken> _buildSpans(String line, List<_RawToken> tokens) {
    final result = <GCodeToken>[];
    var pos = 0;

    for (final t in tokens) {
      if (t.start > pos) {
        result.add(GCodeToken(line.substring(pos, t.start), ''));
      }
      result.add(GCodeToken(line.substring(t.start, t.end), t.scope));
      pos = t.end;
    }

    if (pos < line.length) {
      result.add(GCodeToken(line.substring(pos), ''));
    }

    return result;
  }
}

/// Internal helper for tracking token positions during tokenization.
class _RawToken {
  final int start;
  final int end;
  final String scope;
  const _RawToken(this.start, this.end, this.scope);
}
