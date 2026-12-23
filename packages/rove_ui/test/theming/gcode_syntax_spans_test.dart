import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/testing.dart';
import 'package:rove_ui/rove_ui.dart';

/// The inputs a span build reads: the line, the theme, and the base style.
typedef _SpanInputs = ({String line, TokenTheme theme, TextStyle style});

/// A span memo keyed by line text alone, which returns spans resolved
/// against whichever theme filled the entry.
class _TextKeyedSpanMemo {
  final _entries = <String, List<GCodeToken>>{};
  final _themes = <String, TokenTheme>{};

  List<TextSpan> spans(String line, TokenTheme theme, TextStyle style) {
    final tokens = _entries.putIfAbsent(
      line,
      () => const GCodeTokenizer().tokenize(line),
    );
    return gcodeLineSyntaxSpans(
      tokens: tokens,
      tokenTheme: _themes.putIfAbsent(line, () => theme),
      baseStyle: style,
    );
  }
}

void main() {
  final tokenTheme = TokenTheme.fromJson([
    {
      'scope': 'keyword.control',
      'settings': {'foreground': '#C678DD'},
    },
    {
      'scope': 'variable.parameter',
      'settings': {'foreground': '#E06C75'},
    },
    {
      'scope': 'constant.other',
      'settings': {'foreground': '#D19A66'},
    },
    {
      'scope': 'comment',
      'settings': {'foreground': '#5C6370', 'fontStyle': 'italic'},
    },
  ], defaultForeground: const Color(0xFFABB2BF));

  const baseStyle = TextStyle(
    fontFamily: 'Inconsolata',
    fontSize: 12,
    color: Color(0xFFABB2BF),
  );

  const tokenizer = GCodeTokenizer();

  group('gcodeLineSyntaxSpans', () {
    test('returns empty list for empty tokens', () {
      final spans = gcodeLineSyntaxSpans(
        tokens: const [],
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );
      expect(spans, isEmpty);
    });

    test('colors G-command with keyword.control foreground', () {
      final tokens = tokenizer.tokenize('G1 X10');
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      // First span is G1 → keyword.control → #C678DD
      expect(spans.first.text, 'G1');
      expect(spans.first.style!.color, const Color(0xFFC678DD));
    });

    test('axis parameters get variable.parameter color', () {
      final tokens = tokenizer.tokenize('G1 X10');
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      // Last span is X10 → variable.parameter → #E06C75
      final xSpan = spans.last;
      expect(xSpan.text, 'X10');
      expect(xSpan.style!.color, const Color(0xFFE06C75));
    });

    test('whitespace spans use base style', () {
      final tokens = tokenizer.tokenize('G1 X10');
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      // Middle span is whitespace.
      final spaceSpan = spans[1];
      expect(spaceSpan.text, ' ');
      expect(spaceSpan.style, baseStyle);
    });

    test('comment gets italic style', () {
      final tokens = tokenizer.tokenize('; a comment');
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      expect(spans, hasLength(1));
      expect(spans.first.style!.color, const Color(0xFF5C6370));
      expect(spans.first.style!.fontStyle, FontStyle.italic);
    });

    test('reconstructed text matches original', () {
      const line = 'N10 G1 X25.4 Y-12.7 F800 ; cut';
      final tokens = tokenizer.tokenize(line);
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      final reconstructed = spans.map((s) => s.text).join();
      expect(reconstructed, line);
    });

    test('preserves base font family and size', () {
      final tokens = tokenizer.tokenize('G0');
      final spans = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );

      expect(spans.first.style!.fontFamily, 'Inconsolata');
      expect(spans.first.style!.fontSize, 12);
    });
  });

  group('GCodeSyntaxSpanCache', () {
    final otherTheme = TokenTheme.fromJson([
      {
        'scope': 'keyword.control',
        'settings': {'foreground': '#61AFEF'},
      },
    ], defaultForeground: const Color(0xFFFFFFFF));

    test('produces same output as uncached function', () {
      final cache = GCodeSyntaxSpanCache();
      const line = 'G1 X10 F800';
      final tokens = tokenizer.tokenize(line);

      final uncached = gcodeLineSyntaxSpans(
        tokens: tokens,
        tokenTheme: tokenTheme,
        baseStyle: baseStyle,
      );
      final cached = cache.spans(line, tokenTheme, baseStyle);

      expect(cached.length, uncached.length);
      for (int i = 0; i < cached.length; i++) {
        expect(cached[i].text, uncached[i].text);
        expect(cached[i].style, uncached[i].style);
      }
    });

    test('a hit reuses the entry and returns equal spans', () {
      final cache = GCodeSyntaxSpanCache();
      const line = 'G0 X5';

      final first = cache.spans(line, tokenTheme, baseStyle);
      final second = cache.spans(line, tokenTheme, baseStyle);

      expect(cache.length, 1);
      expect(second, equals(first));
    });

    test('a different baseStyle reuses the same entry', () {
      final cache = GCodeSyntaxSpanCache();
      const line = 'G0 X10';

      final spans1 = cache.spans(line, tokenTheme, baseStyle);
      const altStyle = TextStyle(
        fontFamily: 'Courier',
        fontSize: 16,
        color: Color(0xFFFF0000),
      );
      final spans2 = cache.spans(line, tokenTheme, altStyle);

      expect(cache.length, 1);
      expect(spans1.first.text, spans2.first.text);
      expect(spans1.first.style!.fontFamily, 'Inconsolata');
      expect(spans2.first.style!.fontFamily, 'Courier');
    });

    test('different lines produce separate cache entries', () {
      final cache = GCodeSyntaxSpanCache();
      cache.spans('G0 X1', tokenTheme, baseStyle);
      cache.spans('G1 X2', tokenTheme, baseStyle);
      expect(cache.length, 2);
    });

    test('inserting past capacity evicts the least recently used line', () {
      final cache = GCodeSyntaxSpanCache(capacity: 2);
      cache.spans('G0 X1', tokenTheme, baseStyle);
      cache.spans('G0 X2', tokenTheme, baseStyle);
      // The hit makes X1 the most recently used, leaving X2 the oldest.
      cache.spans('G0 X1', tokenTheme, baseStyle);
      cache.spans('G0 X3', tokenTheme, baseStyle);

      expect(cache.length, 2);
      expect(cache.contains('G0 X1'), isTrue);
      expect(cache.contains('G0 X2'), isFalse);
      expect(cache.contains('G0 X3'), isTrue);
    });

    test('the default capacity bounds the cache', () {
      final cache = GCodeSyntaxSpanCache();
      for (var i = 0; i <= gcodeSyntaxSpanCacheCapacity; i++) {
        cache.spans('G1 X$i', tokenTheme, baseStyle);
      }
      expect(cache.length, gcodeSyntaxSpanCacheCapacity);
      expect(cache.contains('G1 X0'), isFalse);
    });

    test('a theme change drops entries built for the old theme', () {
      final cache = GCodeSyntaxSpanCache();
      const line = 'G1 X10';
      cache.spans(line, tokenTheme, baseStyle);
      cache.spans('G0 X1', tokenTheme, baseStyle);

      final spans = cache.spans(line, otherTheme, baseStyle);

      expect(cache.length, 1);
      expect(spans.first.style!.color, const Color(0xFF61AFEF));
    });

    test('clear empties the cache', () {
      final cache = GCodeSyntaxSpanCache();
      cache.spans('G0 X1', tokenTheme, baseStyle);
      cache.spans('G1 X2', tokenTheme, baseStyle);
      expect(cache.length, 2);

      cache.clear();
      expect(cache.length, 0);
    });
  });

  group('GCodeSyntaxSpanCache equivalence', () {
    // More lines than the cache holds, so the sequence evicts and refills.
    const lines = [
      'G0 X0 Y0',
      'G1 X10 F800',
      'G1 Y10',
      'G0 Z5 (retract)',
      'M3 S12000',
      '; comment only',
      '',
      'G2 X5 Y5 I2.5 J0',
    ];
    const capacity = 3;
    const altStyle = TextStyle(fontFamily: 'Courier', fontSize: 16);
    final themes = [
      tokenTheme,
      TokenTheme.fromJson([
        {
          'scope': 'keyword.control',
          'settings': {'foreground': '#61AFEF', 'fontStyle': 'bold'},
        },
      ], defaultForeground: const Color(0xFFFFFFFF)),
    ];
    const styles = [baseStyle, altStyle];

    final inputs = <MemoInput<_SpanInputs, Object?>>[
      MemoInput<_SpanInputs, String>(
        'line',
        draw: (r) => lines[r.nextInt(lines.length)],
        write: (s, v) => (line: v, theme: s.theme, style: s.style),
      ),
      MemoInput<_SpanInputs, TokenTheme>(
        'theme',
        draw: (r) => themes[r.nextInt(themes.length)],
        write: (s, v) => (line: s.line, theme: v, style: s.style),
      ),
      MemoInput<_SpanInputs, TextStyle>(
        'base style',
        draw: (r) => styles[r.nextInt(styles.length)],
        write: (s, v) => (line: s.line, theme: s.theme, style: v),
      ),
    ];
    final initial = (line: lines.first, theme: themes.first, style: baseStyle);

    List<TextSpan> fresh(_SpanInputs s) => gcodeLineSyntaxSpans(
      tokens: tokenizer.tokenize(s.line),
      tokenTheme: s.theme,
      baseStyle: s.style,
    );

    void check(
      List<TextSpan> Function(_SpanInputs) memo, {
      required int seed,
    }) => checkMemoEquivalence<_SpanInputs, List<TextSpan>>(
      seed: seed,
      initial: initial,
      inputs: inputs,
      memo: memo,
      fresh: fresh,
      equals: listEquals,
    );

    test('matches a fresh build over every line, theme and style', () {
      for (final seed in const [1, 2, 3, 4, 5]) {
        final cache = GCodeSyntaxSpanCache(capacity: capacity);
        check((s) => cache.spans(s.line, s.theme, s.style), seed: seed);
      }
    });

    test('catches a memo keyed by line text alone', () {
      final memo = _TextKeyedSpanMemo();
      expect(
        () => check((s) => memo.spans(s.line, s.theme, s.style), seed: 1),
        throwsA(isA<MemoDivergence>()),
      );
    });
  });
}
