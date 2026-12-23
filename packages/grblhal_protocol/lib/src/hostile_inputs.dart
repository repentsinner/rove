import 'dart:convert';
import 'dart:math';

/// Generates the inputs a parser totality test feeds a parser: arbitrary
/// text, and real protocol lines damaged the way a transport damages them.
///
/// Generation is a pure function of the seed, so a failure replays from
/// the seed and the input's position in the sequence.
///
/// `linuxcnc_protocol` carries the same class: the two protocol packages share no
/// dependency that could hold it once. Change both together.
class HostileInputs {
  /// [realLines] are well-formed protocol messages to damage; at least one
  /// is required.
  HostileInputs(int seed, {required List<String> realLines})
    : assert(realLines.isNotEmpty, 'a totality test needs real lines'),
      _random = Random(seed),
      _realLines = realLines;

  final Random _random;
  final List<String> _realLines;

  /// Longest input the short strategies produce.
  static const int _maxShortLength = 96;

  /// Length of a very long line: well past any receive buffer.
  static const int _longLineLength = 70000;

  /// One in this many inputs is a very long line. They cost the most to
  /// parse, so they are rare.
  static const int _longLineOdds = 200;

  /// Most edits one mutation applies to a real line.
  static const int _maxEdits = 4;

  static const int _codeUnitRange = 0x10000;
  static const int _asciiRange = 0x80;

  /// The punctuation both wire formats build their framing from, with the
  /// digits and signs their numbers use.
  static const String _structural = '<>[]{}|:,."\\\$=+-eE0123456789 \t\r\n';

  /// Replacements for a number: empty, overflowing, and non-numeric.
  static const List<String> _hostileNumbers = [
    '',
    '-',
    '.',
    '-0',
    '1e999',
    '-1e999',
    'NaN',
    'Infinity',
    '99999999999999999999999999',
    '-99999999999999999999999999',
    '0x7fffffffffffffff',
    '1.2.3',
    '1,,2',
  ];

  static final RegExp _number = RegExp(r'-?\d+(?:\.\d+)?');

  late final List<String Function()> _strategies = [
    _randomCodeUnits,
    _randomAscii,
    _structuralSoup,
    _truncated,
    _mutated,
    _spliced,
    _hostileNumber,
    _mistypedJson,
  ];

  /// Feeds [parse] the first [count] inputs generated from [seed] and
  /// describes the first one it throws on: the seed, the input's position,
  /// the input, the error, and where it was thrown. Returns null when
  /// [parse] returned for every input.
  static String? firstThrow(
    void Function(String input) parse, {
    required int seed,
    required int count,
    required List<String> realLines,
  }) {
    var position = 0;
    for (final input in HostileInputs(seed, realLines: realLines).take(count)) {
      try {
        parse(input);
      } on Object catch (error, stackTrace) {
        final frames = '$stackTrace'.split('\n').take(_reportedFrames);
        return 'seed $seed, input $position threw $error\n'
            'input (${input.length} code units): ${describe(input)}\n'
            '${frames.join('\n')}';
      }
      position++;
    }
    return null;
  }

  /// [input] as a Dart string literal body: printable ASCII as it is,
  /// every other code unit as a `\u` escape, cut after
  /// [_describedLength] code units.
  static String describe(String input) {
    final shown = input.length > _describedLength
        ? input.substring(0, _describedLength)
        : input;
    final escaped = shown.codeUnits.map(
      (unit) => unit >= _firstPrintable && unit <= _lastPrintable
          ? String.fromCharCode(unit)
          : '\\u${unit.toRadixString(16).padLeft(4, '0')}',
    );
    return escaped.join() + (shown.length < input.length ? '…' : '');
  }

  static const int _describedLength = 240;
  static const int _reportedFrames = 6;
  static const int _firstPrintable = 0x20;
  static const int _lastPrintable = 0x7e;

  /// The next [count] inputs of the sequence.
  Iterable<String> take(int count) sync* {
    for (var i = 0; i < count; i++) {
      yield _random.nextInt(_longLineOdds) == 0
          ? _veryLong()
          : _strategies[_random.nextInt(_strategies.length)]();
    }
  }

  String _realLine() => _realLines[_random.nextInt(_realLines.length)];

  /// Arbitrary UTF-16, lone surrogates and control characters included.
  String _randomCodeUnits() => String.fromCharCodes([
    for (var i = _random.nextInt(_maxShortLength); i > 0; i--)
      _random.nextInt(_codeUnitRange),
  ]);

  String _randomAscii() => String.fromCharCodes([
    for (var i = _random.nextInt(_maxShortLength); i > 0; i--)
      _random.nextInt(_asciiRange),
  ]);

  /// Framing characters in no valid order: near-misses of every message
  /// shape.
  String _structuralSoup() => String.fromCharCodes([
    for (var i = _random.nextInt(_maxShortLength); i > 0; i--)
      _structural.codeUnitAt(_random.nextInt(_structural.length)),
  ]);

  /// A real line cut at the start, the end, or both.
  String _truncated() {
    final line = _realLine();
    final start = _random.nextInt(line.length + 1);
    final end = start + _random.nextInt(line.length - start + 1);
    return _random.nextBool()
        ? line.substring(start, end)
        : line.substring(0, end);
  }

  /// A real line with a few characters replaced, inserted, or deleted.
  String _mutated() {
    final units = _realLine().codeUnits.toList();
    for (var edits = 1 + _random.nextInt(_maxEdits); edits > 0; edits--) {
      final unit = _random.nextBool()
          ? _structural.codeUnitAt(_random.nextInt(_structural.length))
          : _random.nextInt(_codeUnitRange);
      final at = _random.nextInt(units.length + 1);
      switch (_random.nextInt(3)) {
        case 0:
          units.insert(at, unit);
        case 1 when at < units.length:
          units[at] = unit;
        case _ when at < units.length:
          units.removeAt(at);
      }
    }
    return String.fromCharCodes(units);
  }

  /// The head of one real line joined to the tail of another: two messages
  /// run together by a lost line break.
  String _spliced() {
    final head = _realLine();
    final tail = _realLine();
    return head.substring(0, _random.nextInt(head.length + 1)) +
        tail.substring(_random.nextInt(tail.length + 1));
  }

  /// A real line with one of its numbers replaced by a hostile one.
  String _hostileNumber() {
    final line = _realLine();
    final numbers = _number.allMatches(line).toList();
    if (numbers.isEmpty) return line;
    final target = numbers[_random.nextInt(numbers.length)];
    return line.replaceRange(
      target.start,
      target.end,
      _hostileNumbers[_random.nextInt(_hostileNumbers.length)],
    );
  }

  /// A real JSON line that stays valid JSON while one value changes type,
  /// which reaches the code behind the syntax check. A line that is not
  /// JSON is returned as it is.
  String _mistypedJson() {
    final line = _realLine();
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      return line;
    }
    return jsonEncode(_mistype(decoded));
  }

  /// Replace one value on a random path through [node].
  Object? _mistype(Object? node) {
    const replaceOdds = 4;
    if (node is Map<String, Object?> &&
        node.isNotEmpty &&
        _random.nextInt(replaceOdds) != 0) {
      final key = node.keys.elementAt(_random.nextInt(node.length));
      return {...node, key: _mistype(node[key])};
    }
    if (node is List<Object?> &&
        node.isNotEmpty &&
        _random.nextInt(replaceOdds) != 0) {
      final index = _random.nextInt(node.length);
      return [...node]..[index] = _mistype(node[index]);
    }
    return _wrongValues[_random.nextInt(_wrongValues.length)];
  }

  static const List<Object?> _wrongValues = [
    null,
    true,
    'text',
    '',
    -1,
    0,
    1.5,
    9007199254740993,
    -9223372036854775808,
    1e308,
    <Object?>[],
    <Object?>[null],
    <String, Object?>{},
    <String, Object?>{'type': 'status'},
  ];

  /// A real line stretched far past any buffer, by repetition or by one
  /// endless field.
  String _veryLong() {
    final line = _realLine();
    if (line.isEmpty || _random.nextBool()) {
      final filler = _structural[_random.nextInt(_structural.length)];
      final at = _random.nextInt(line.length + 1);
      return line.replaceRange(at, at, filler * _longLineLength);
    }
    return line * (_longLineLength ~/ line.length + 1);
  }
}
