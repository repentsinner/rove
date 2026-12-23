import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rove_ui/rove_ui.dart';

void main() {
  group('TokenTheme', () {
    test('empty theme returns defaultForeground for any scope', () {
      final theme = TokenTheme.empty(
        defaultForeground: const Color(0xFFABCDEF),
      );
      final style = theme.resolve('keyword.control');
      expect(style.foreground, const Color(0xFFABCDEF));
      expect(style.bold, false);
      expect(style.italic, false);
    });

    test('exact scope match returns correct foreground', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'keyword.control',
          'settings': {'foreground': '#c678dd'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('keyword.control');
      expect(style.foreground, const Color(0xFFC678DD));
    });

    test('prefix matching: keyword rule matches keyword.control', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'keyword',
          'settings': {'foreground': '#c678dd'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('keyword.control');
      expect(style.foreground, const Color(0xFFC678DD));
    });

    test('more specific scope wins over less specific', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'keyword',
          'settings': {'foreground': '#111111'},
        },
        {
          'scope': 'keyword.control',
          'settings': {'foreground': '#222222'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('keyword.control');
      expect(style.foreground, const Color(0xFF222222));
    });

    test('parses fontStyle bold and italic', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'comment',
          'settings': {'foreground': '#5c6370', 'fontStyle': 'bold italic'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('comment');
      expect(style.foreground, const Color(0xFF5C6370));
      expect(style.bold, true);
      expect(style.italic, true);
      expect(style.underline, false);
    });

    test('parses fontStyle underline and strikethrough', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'markup.deleted',
          'settings': {'fontStyle': 'strikethrough underline'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('markup.deleted');
      expect(style.underline, true);
      expect(style.strikethrough, true);
    });

    test('comma-separated scope string applies to all scopes', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'keyword, support.function',
          'settings': {'foreground': '#AABB00'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      expect(theme.resolve('keyword').foreground, const Color(0xFFAABB00));
      expect(
        theme.resolve('support.function').foreground,
        const Color(0xFFAABB00),
      );
    });

    test('scope as list applies to all scopes', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': ['keyword', 'support.function'],
          'settings': {'foreground': '#AABB00'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      expect(theme.resolve('keyword').foreground, const Color(0xFFAABB00));
      expect(
        theme.resolve('support.function').foreground,
        const Color(0xFFAABB00),
      );
    });

    test('unmatched scope returns defaultForeground', () {
      final theme = TokenTheme.fromJson([
        {
          'scope': 'keyword',
          'settings': {'foreground': '#c678dd'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      final style = theme.resolve('string.quoted');
      expect(style.foreground, const Color(0xFFCCCCCC));
    });

    test('no-scope entry acts as global default', () {
      final theme = TokenTheme.fromJson([
        {
          'settings': {'foreground': '#ABB2BF'},
        },
      ], defaultForeground: const Color(0xFFCCCCCC));

      // Global default matches any scope.
      final style = theme.resolve('anything.here');
      expect(style.foreground, const Color(0xFFABB2BF));
    });
  });

  group('TokenStyle', () {
    test('apply overrides foreground color', () {
      const style = TokenStyle(foreground: Color(0xFFFF0000));
      const base = TextStyle(color: Color(0xFF000000), fontSize: 12);
      final applied = style.apply(base);
      expect(applied.color, const Color(0xFFFF0000));
      expect(applied.fontSize, 12);
    });

    test('apply sets bold and italic', () {
      const style = TokenStyle(bold: true, italic: true);
      const base = TextStyle(fontSize: 12);
      final applied = style.apply(base);
      expect(applied.fontWeight, FontWeight.bold);
      expect(applied.fontStyle, FontStyle.italic);
    });

    test('apply sets underline decoration', () {
      const style = TokenStyle(underline: true);
      const base = TextStyle(fontSize: 12);
      final applied = style.apply(base);
      expect(applied.decoration, TextDecoration.underline);
    });

    test('equality and hashCode', () {
      const a = TokenStyle(foreground: Color(0xFFFF0000), bold: true);
      const b = TokenStyle(foreground: Color(0xFFFF0000), bold: true);
      const c = TokenStyle(foreground: Color(0xFF00FF00), bold: true);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });
  });
}
