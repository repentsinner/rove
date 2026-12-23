import 'package:flutter/painting.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:workbench_shell/workbench_shell.dart';

/// Convert a tokenized G-code line into styled [TextSpan]s.
///
/// Takes the output of [GCodeTokenizer.tokenize] and resolves each
/// token's TextMate scope against the active [TokenTheme] to produce
/// colored, styled spans suitable for [RichText] display.
///
/// [baseStyle] provides the default font family, size, and color.
/// Token styles (foreground, bold, italic, underline) override the
/// base style per-span.
List<TextSpan> gcodeLineSyntaxSpans({
  required List<GCodeToken> tokens,
  required TokenTheme tokenTheme,
  required TextStyle baseStyle,
}) {
  if (tokens.isEmpty) return const [];

  return tokens
      .map((token) {
        if (token.scope.isEmpty) {
          // Whitespace or unrecognized — use base style.
          return TextSpan(text: token.text, style: baseStyle);
        }

        final tokenStyle = tokenTheme.resolve(token.scope);
        return TextSpan(text: token.text, style: tokenStyle.apply(baseStyle));
      })
      .toList(growable: false);
}

/// Pre-resolved token: text + scope resolution result, without
/// [baseStyle] applied. Cached by [GCodeSyntaxSpanCache] so that
/// tokenization and scope resolution run once per unique line text,
/// not once per frame.
class _ResolvedToken {
  final String text;

  /// Null for whitespace / unrecognized tokens (use base style).
  final TokenStyle? style;

  const _ResolvedToken(this.text, this.style);
}

/// Default number of lines a [GCodeSyntaxSpanCache] holds.
///
/// The G-code overlay shows as many 20 px lines as its height allows, about
/// 10 by default and near 110 at the full height of a 2160 px display.
/// The window only moves forward, so past lines hit again only when their
/// text recurs, such as retracts and repeated passes. 256 holds twice the
/// tallest window, which keeps those recurring lines warm, and a few
/// tokens per entry keep the bound small in memory.
const int gcodeSyntaxSpanCacheCapacity = 256;

/// Memoizing cache for G-code syntax spans.
///
/// During execution the visible window scrolls but line content does
/// not change. This cache stores tokenization + [TokenTheme] scope
/// resolution per line text and produces [TextSpan] lists on demand
/// with an arbitrary [baseStyle].
///
/// Entries are keyed by line text and the theme they were resolved
/// against. A call with a different theme drops every entry, so a span
/// never carries a stale theme. The cache holds at most [capacity] lines
/// and evicts the least recently used, so it stays bounded across every
/// program opened.
class GCodeSyntaxSpanCache {
  static const _tokenizer = GCodeTokenizer();

  /// Maximum number of lines held before the least recently used is evicted.
  final int capacity;

  /// The theme every cached entry was resolved against.
  TokenTheme? _tokenTheme;

  /// Resolved tokens keyed by line text, least recently used first.
  ///
  /// A Dart map iterates in insertion order, so moving a hit to the end
  /// keeps the first key the least recently used.
  final Map<String, List<_ResolvedToken>> _cache = {};

  GCodeSyntaxSpanCache({this.capacity = gcodeSyntaxSpanCacheCapacity})
    : assert(capacity > 0, 'capacity must be positive');

  /// Builds [TextSpan]s for [lineText] under [tokenTheme], applying
  /// [baseStyle].
  ///
  /// Tokenization and scope resolution are cached; only [baseStyle]
  /// application runs per call.
  List<TextSpan> spans(
    String lineText,
    TokenTheme tokenTheme,
    TextStyle baseStyle,
  ) {
    return _resolvedFor(lineText, tokenTheme)
        .map((r) {
          if (r.style == null) {
            return TextSpan(text: r.text, style: baseStyle);
          }
          return TextSpan(text: r.text, style: r.style!.apply(baseStyle));
        })
        .toList(growable: false);
  }

  /// Number of cached entries (for testing).
  int get length => _cache.length;

  /// Whether [lineText] has a cached entry (for testing).
  bool contains(String lineText) => _cache.containsKey(lineText);

  /// Discards all cached entries.
  void clear() => _cache.clear();

  List<_ResolvedToken> _resolvedFor(String lineText, TokenTheme tokenTheme) {
    if (!identical(tokenTheme, _tokenTheme)) {
      _cache.clear();
      _tokenTheme = tokenTheme;
    }

    final hit = _cache.remove(lineText);
    if (hit != null) return _cache[lineText] = hit;

    if (_cache.length >= capacity) _cache.remove(_cache.keys.first);
    return _cache[lineText] = _resolve(lineText, tokenTheme);
  }

  static List<_ResolvedToken> _resolve(String lineText, TokenTheme theme) {
    final tokens = _tokenizer.tokenize(lineText);
    if (tokens.isEmpty) return const [];
    return tokens
        .map((token) {
          if (token.scope.isEmpty) {
            return _ResolvedToken(token.text, null);
          }
          return _ResolvedToken(token.text, theme.resolve(token.scope));
        })
        .toList(growable: false);
  }
}
