import 'package:flutter_test/flutter_test.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_backend_grblhal/src/grbl_protocol_service.dart';

import '../../utils/real_run_stack.dart';

const _line = 'G1 X10.000 Y10.000 Z10.000 F1000';

/// Longer than the controller's receive buffer, so the feed waits for room
/// after the first burst.
final _longProgram = List.filled(12, _line).join('\n');

/// A query another subsystem sends on the link during a run.
const _query = r'$G';

/// Bytes the query takes in the receive buffer.
final int _queryBytes = GrblProtocolService.wireByteCount(_query);

/// A receive capacity that the first burst of the run fills to within
/// less than the query's bytes.
const int _rxCapacity = 74;

const _executing = ActivityExecuting(context: ExecutionContext.program);

/// A run shares its link with every other subsystem's lines
/// (§spec:program-execution, §spec:grblhal-message-routing). The
/// controller's replies name no line, so a reply frees receive-buffer space
/// for the run only when the run sent the line it answers. The lifecycle,
/// the execution bloc, the runners, the streaming service, and the message
/// plane are the real components (see [ScriptedRun]).
void main() {
  setUpAll(ScriptedRun.registerFallbacks);

  int acknowledged(ScriptedRun run) => switch (run.state) {
    ProgramExecutionRunning(:final commandsAcknowledged) =>
      commandsAcknowledged,
    final other => fail('the run is ${other.runtimeType}'),
  };

  void testRun(String description, void Function(ScriptedRun run) body) {
    test(description, () {
      ScriptedRun.run(
        backend: ControllerBackend.grblHal,
        program: _longProgram,
        body,
      );
    });
  }

  testRun('a run started as the link turns operational does not count the '
      'replies to the connect-time queries as its own', (run) {
    run.connect(answerQueries: false);
    // Each connect-time query is one line.
    final queries = run.sent.length;
    expect(queries, greaterThan(0), reason: 'connect-time queries in flight');

    run
      ..request(const ProgramExecutionStartRequested())
      ..report(_executing);
    final firstBurst = run.fedLines.length;
    expect(firstBurst, lessThan(_longProgram.split('\n').length));

    // The controller answers in send order: the queries first.
    for (var i = 0; i < queries; i++) {
      run.acknowledge();
    }

    expect(acknowledged(run), 0);
    expect(
      run.fedLines,
      hasLength(firstBurst),
      reason:
          'the controller still holds every line of the first burst, so '
          'a further line would overrun its receive buffer',
    );

    run.acknowledge();

    expect(acknowledged(run), 1);
    expect(run.fedLines, hasLength(firstBurst + 1));
  });

  testRun('a reply to a query sent during the run retires no line of the '
      'run', (run) {
    run
      ..connect()
      ..request(const ProgramExecutionStartRequested())
      ..report(_executing);
    final firstBurst = run.fedLines.length;

    run.sendFromAnotherSubsystem(_query);
    // Replies arrive in send order: the first burst, then the query.
    for (var i = 0; i < firstBurst; i++) {
      run.acknowledge();
    }
    expect(acknowledged(run), firstBurst);
    final fedBeforeQueryReply = run.fedLines.where((l) => l != _query).length;

    run.acknowledge();

    expect(acknowledged(run), firstBurst);
    expect(
      run.fedLines.where((line) => line != _query),
      hasLength(fedBeforeQueryReply),
    );
  });

  /// @spec §spec:grblhal-message-routing — a line reaches the wire only
  /// when every unanswered line plus that line fits in the receive capacity
  testRun('a query sent while the run holds the receive buffer full waits '
      'for room, is sent, and is answered, and the controller never holds '
      'more than its buffer', (run) {
    run
      ..connect()
      ..reportBuffer(rxBytesAvailable: _rxCapacity)
      ..request(const ProgramExecutionStartRequested())
      ..report(_executing);
    final firstBurst = run.fedLines.length;
    expect(
      _rxCapacity - run.heldBytes,
      lessThan(_queryBytes),
      reason: 'the first burst leaves no room for the query',
    );

    final querySent = run.sendFromAnotherSubsystem(_query);

    expect(querySent(), isNull);
    expect(run.fedLines, isNot(contains(_query)));

    // The reply to the run's first line frees room. The query waited
    // first, so it goes ahead of the run's next line.
    run.acknowledge();

    expect(querySent(), isTrue);
    expect(run.fedLines.indexOf(_query), firstBurst);
    expect(acknowledged(run), 1);

    // The controller answers what it holds in order: the rest of the
    // first burst, then the query, whose reply retires no line of the run.
    for (var i = 1; i < firstBurst; i++) {
      run.acknowledge();
    }
    expect(acknowledged(run), firstBurst);
    run.acknowledge();
    expect(acknowledged(run), firstBurst);

    final programLines = _longProgram.split('\n').length;
    while (acknowledged(run) < programLines - 1) {
      run.acknowledge();
    }
    expect(
      run.fedLines.where((line) => line != _query),
      hasLength(programLines),
    );
    expect(run.peakHeldBytes, lessThanOrEqualTo(_rxCapacity));
  });

  /// @spec §spec:grblhal-message-routing — a line longer than the capacity
  /// shall be sent when no line is unanswered
  test('a line longer than the receive buffer is fed alone once every line '
      'ahead of it is answered, and the run goes on', () {
    // Every axis word padded with zeros past the buffer's size.
    final number = '1.'.padRight(_rxCapacity ~/ 3, '0');
    final oversize = 'G1 X$number Y$number Z$number';
    final program = [_line, oversize, _line].join('\n');
    ScriptedRun.run(backend: ControllerBackend.grblHal, program: program, (
      run,
    ) {
      run
        ..connect()
        ..reportBuffer(rxBytesAvailable: _rxCapacity)
        ..request(const ProgramExecutionStartRequested())
        ..report(_executing);
      expect(run.fedLines, hasLength(1));

      run.acknowledge();
      expect(run.fedLines, hasLength(2));
      expect(
        GrblProtocolService.wireByteCount(run.fedLines.last),
        greaterThan(_rxCapacity),
      );

      run.acknowledge();
      expect(run.fedLines, hasLength(3));

      run.acknowledge();
      expect(acknowledged(run), 3);
    });
  });
}
