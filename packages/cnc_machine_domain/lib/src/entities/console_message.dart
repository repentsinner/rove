/// Domain entity representing a message in the console.
///
/// Messages carry a [coalescingKey] that determines which messages collapse
/// together in the console display. The key groups messages by category
/// (e.g. all Idle status reports coalesce, all error:20 coalesce) rather
/// than requiring exact string equality.
class ConsoleMessage {
  static int _nextId = 0;

  /// Monotonic identity that survives coalescing and copy operations.
  ///
  /// Distinct from value equality: two messages with the same `value`
  /// and `isOutgoing` compare equal via `==`, but carry different `id`s
  /// when constructed independently. UI code anchors scroll positions on
  /// `id` so coalescing and list-reference rebuilds don't shift the
  /// viewport.
  final int id;

  /// Message data as a string for display.
  final String value;

  /// Whether this message was sent from the user (true) or received from machine (false).
  final bool isOutgoing;

  /// Number of times this message has been repeated/coalesced.
  final int count;

  /// Key for coalescing logic. Messages with the same key collapse together
  /// in the console, with the latest value replacing the previous and the
  /// count incrementing.
  ///
  /// Derived from message content:
  /// - Status reports `<State|...>` -> `status:State` (e.g. `status:Idle`)
  /// - `ok` -> `ack`
  /// - `error:N` -> `error:N`
  /// - User commands -> `user:<command>`
  /// - Everything else -> exact value
  final String coalescingKey;

  const ConsoleMessage._({
    required this.id,
    required this.value,
    required this.isOutgoing,
    required this.coalescingKey,
    this.count = 1,
  });

  /// Factory for incoming machine messages (always isOutgoing: false).
  ///
  /// [rawMessage] is the string representation of the parsed message result.
  factory ConsoleMessage.fromMachine(String rawMessage) {
    return ConsoleMessage._(
      id: _nextId++,
      value: rawMessage,
      isOutgoing: false,
      coalescingKey: _deriveKey(rawMessage),
    );
  }

  /// Factory for outgoing user commands (always isOutgoing: true)
  factory ConsoleMessage.fromUser(String command) {
    return ConsoleMessage._(
      id: _nextId++,
      value: command,
      isOutgoing: true,
      coalescingKey: 'user:$command',
    );
  }

  /// Factory for error messages (always isOutgoing: false)
  factory ConsoleMessage.error(String error) {
    return ConsoleMessage._(
      id: _nextId++,
      value: error,
      isOutgoing: false,
      coalescingKey: error,
    );
  }

  /// Create a copy with updated count and value (for coalescing)
  ConsoleMessage coalesceWith(String newValue) {
    return ConsoleMessage._(
      id: id,
      value: newValue,
      isOutgoing: isOutgoing,
      coalescingKey: coalescingKey,
      count: count + 1,
    );
  }

  /// Create a copy with updated count (for message deduplication)
  ConsoleMessage copyWithCount(int newCount) {
    return ConsoleMessage._(
      id: id,
      value: value,
      isOutgoing: isOutgoing,
      coalescingKey: coalescingKey,
      count: newCount,
    );
  }

  /// Create a copy with updated value (for replace-in-place scenarios)
  ConsoleMessage copyWithValue(String newValue) {
    return ConsoleMessage._(
      id: id,
      value: newValue,
      isOutgoing: isOutgoing,
      coalescingKey: coalescingKey,
      count: count,
    );
  }

  /// Derive a coalescing key from the raw message string.
  ///
  /// Groups messages by category so that interleaved reports coalesce:
  /// - `<Idle|MPos:...|FS:...>` → `status:Idle:FS,MPos`
  /// - `<Idle|MPos:...|FS:...|WCO:...>` → `status:Idle:FS,MPos,WCO`
  /// - `<Run|MPos:...|FS:...>` → `status:Run:FS,MPos`
  /// - `ok` → `ack`
  /// - `error:20` → `error:20`
  ///
  /// Status reports include a sorted field signature so reports with
  /// the same fields coalesce (values update in-place) while reports
  /// with different field sets get separate lines. grblHAL sends WCO
  /// and Ov fields periodically — without the signature, a single
  /// coalesced line flickers between short and long forms.
  static String _deriveKey(String value) {
    // Status reports: <State|Field:val|Field:val|...>
    if (value.startsWith('<')) {
      final pipeIndex = value.indexOf('|');
      if (pipeIndex > 1) {
        final state = value.substring(1, pipeIndex);
        final fields = _extractFieldSignature(value, pipeIndex);
        return 'status:$state:$fields';
      }
      return value;
    }

    // Acknowledgment
    if (value == 'ok') return 'ack';

    // Error responses: error:N
    if (value.startsWith('error:')) return value;

    // Everything else: exact match
    return value;
  }

  /// Extract sorted field names from a status report string.
  ///
  /// Given `<Idle|MPos:0,0,0|FS:0,0|WCO:0,0,0>` and pipeIndex
  /// pointing to the first `|`, returns `"FS,MPos,WCO"`.
  static String _extractFieldSignature(String report, int firstPipe) {
    final fields = <String>[];
    var i = firstPipe + 1;
    final end = report.length - 1; // skip trailing '>'

    while (i < end) {
      final colon = report.indexOf(':', i);
      if (colon < 0 || colon >= end) break;
      fields.add(report.substring(i, colon));

      // Advance past this field's value to the next '|' or end.
      final nextPipe = report.indexOf('|', colon + 1);
      i = nextPipe < 0 ? end : nextPipe + 1;
    }

    fields.sort();
    return fields.join(',');
  }

  /// Whether this message can coalesce with another based on key
  bool canCoalesceWith(ConsoleMessage other) {
    return isOutgoing == other.isOutgoing &&
        coalescingKey == other.coalescingKey;
  }

  @override
  bool operator ==(Object other) {
    if (other is! ConsoleMessage) return false;
    if (isOutgoing != other.isOutgoing) return false;
    if (value != other.value) return false;
    return true;
  }

  @override
  int get hashCode => Object.hash(isOutgoing, value);

  @override
  String toString() => value;
}
