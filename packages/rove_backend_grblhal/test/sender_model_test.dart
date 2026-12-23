import 'dart:io';

import 'package:test/test.dart';

import '_sender_model.dart';

/// Seeds the sweep runs: 0 up to this count. Every seed is one generated
/// program, one model controller, and one schedule.
const int _sweepSeedCount = 500;

/// Seeds kept because they once exposed a defect. A seed is added here
/// together with the fix, and never removed.
const List<int> _regressionSeeds = [7930, 8423];

/// Set this environment variable to replay one seed instead of the sweep:
///
///     SENDER_MODEL_SEED=1234 dart test test/sender_model_test.dart
///
/// A failure prints the seed that broke an invariant, so the variable takes
/// that number unchanged.
const String _replaySeedVariable = 'SENDER_MODEL_SEED';

List<int> _seedsToRun() {
  final replay = int.tryParse(Platform.environment[_replaySeedVariable] ?? '');
  if (replay != null) return [replay];

  return [..._regressionSeeds, for (var s = 0; s < _sweepSeedCount; s++) s];
}

/// Run [seed] and return a failure report, or null when every invariant
/// holds. The report carries the seed and the shrunk reproduction.
String? _failureReport(int seed, {int Function(SenderModelCase)? reportedRx}) {
  SenderViolation? run(SenderModelCase testCase) => runSenderModelCase(
    testCase,
    reportedRxCapacity: reportedRx?.call(testCase),
  );

  final generated = SenderModelCase.generate(seed);
  final violation = run(generated);
  if (violation == null) return null;

  // Shrink toward the same invariant, so that the reproduction shows the
  // defect the seed found and not a different one.
  final minimal = shrinkSenderModelCase(
    generated,
    (candidate) => run(candidate)?.invariant == violation.invariant,
  );

  return 'seed $seed broke ${run(minimal)}\n'
      'minimal reproduction: $minimal\n'
      'replay: $_replaySeedVariable=$seed dart test '
      'test/sender_model_test.dart';
}

void main() {
  /// @spec §spec:seam-correctness-testing — Model-based sender tests: the
  /// character-counting sender against a model controller with a finite
  /// receive buffer and planner, under generated programs and reply timing
  group('CharacterCountingStreamingService against a model controller', () {
    test('never overruns the receive buffer, matches every reply to its '
        'line in order, ends every run, and sends or drops every line of '
        'another subsystem, which offers lines whenever it wants before '
        'and during the run', () {
      final seeds = _seedsToRun();
      final failingSeeds = [
        for (final seed in seeds)
          if (runSenderModelCase(SenderModelCase.generate(seed)) != null) seed,
      ];

      // Only the first failing seed is shrunk and printed in full; the
      // list names the rest.
      expect(
        failingSeeds,
        isEmpty,
        reason:
            '${failingSeeds.length} of ${seeds.length} seeds broke an '
            'invariant. The first:\n'
            '${failingSeeds.isEmpty ? '' : _failureReport(failingSeeds.first)}',
      );
    });

    test('sweeps programs that fill the buffer, error replies, holds, '
        'stops, and late status reports', () {
      final cases = [
        for (var seed = 0; seed < _sweepSeedCount; seed++)
          SenderModelCase.generate(seed),
      ];
      bool has(StepKind kind) =>
          cases.any((c) => c.steps.any((step) => step.kind == kind));

      expect(
        cases.any(
          (c) => c.lines.any((line) => wireBytes(line.text) == c.rxCapacity),
        ),
        isTrue,
        reason: 'no generated line fills the receive buffer exactly',
      );
      expect(
        cases.any((c) => c.lines.any((line) => line.errorCode != null)),
        isTrue,
        reason: 'no generated line draws an error reply',
      );
      expect(cases.any((c) => c.lines.isEmpty), isTrue);
      expect(
        cases.any((c) => c.foreignBeforeRun > c.foreignParsedBeforeRun),
        isTrue,
        reason: 'no run starts with another subsystem\'s line unparsed',
      );
      expect(
        cases.any((c) => c.foreignParsedBeforeRun > 0),
        isTrue,
        reason: 'no run starts with another subsystem\'s reply on the way',
      );
      expect(StepKind.values.where((kind) => !has(kind)), isEmpty);
      expect(
        cases.any(
          (c) =>
              c.linkLags && c.steps.any((step) => step.kind == StepKind.elapse),
        ),
        isTrue,
        reason: 'no status report arrives after the record\'s bound',
      );

      final tallies = [
        for (final testCase in cases)
          () {
            final tally = ForeignTally();
            runSenderModelCase(testCase, tally: tally);

            return tally;
          }(),
      ];
      expect(
        tallies.any((tally) => tally.held > 0),
        isTrue,
        reason: 'no line of another subsystem had to wait for room',
      );
      expect(
        tallies.any((tally) => tally.dropped > 0),
        isTrue,
        reason: 'no waiting line was dropped by a reset',
      );
      expect(
        tallies.any((tally) => tally.emptyLines > 0),
        isTrue,
        reason: 'no run ended with an error held',
      );
    });

    test('generates the same case from the same seed', () {
      const seed = 7;

      expect(
        '${SenderModelCase.generate(seed)}',
        '${SenderModelCase.generate(seed)}',
      );
    });
  });

  /// @spec §spec:seam-correctness-testing — A failing case is reported as a
  /// minimal reproduction and is replayable from a recorded seed
  group('a sender that overruns the model controller', () {
    // A seed whose program holds more than one buffer of lines.
    const seed = 0;

    // The sender and the message plane are told the receive buffer is twice
    // its real size, which is the defect the first invariant exists to
    // catch.
    int doubled(SenderModelCase testCase) => testCase.rxCapacity * 2;

    test('is caught, and the report names the invariant and the seed', () {
      final report = _failureReport(seed, reportedRx: doubled);

      expect(report, startsWith('seed $seed broke rxOverrun: '));
      expect(report, contains('replay: $_replaySeedVariable=$seed dart test'));
    });

    test('is shrunk to the two lines that overflow, with no schedule', () {
      final generated = SenderModelCase.generate(seed);
      final minimal = shrinkSenderModelCase(
        generated,
        (candidate) =>
            runSenderModelCase(
              candidate,
              reportedRxCapacity: doubled(candidate),
            )?.invariant ==
            SenderInvariant.rxOverrun,
      );

      // One line always fits, so two is the least that can overflow, and
      // they overflow in the opening burst before any step runs.
      expect(minimal.lines, hasLength(2));
      expect(minimal.steps, isEmpty);
      expect(
        minimal.lines.fold(0, (sum, line) => sum + wireBytes(line.text)),
        greaterThan(minimal.rxCapacity),
      );
      expect(generated.lines.length, greaterThan(minimal.lines.length));
    });
  });

  /// @spec §spec:seam-correctness-testing — No injected fault shall leave a
  /// reply attributed to a command that did not cause it once the faulted
  /// exchange has settled
  group('a marker answered after the record retired it', () {
    /// Lines of ten bytes on the wire. Room for one beside the room the
    /// record keeps for its markers, so each line goes only when the one
    /// before it is answered.
    const rxCapacity = 18;
    const lines = [
      ProgramLine(text: 'N1G1X000', fileLineIndex: 0),
      ProgramLine(text: 'N2G1X000', fileLineIndex: 1),
      ProgramLine(text: 'N3G1X000', fileLineIndex: 2),
      ProgramLine(text: 'N4G1X000', fileLineIndex: 3),
    ];

    /// The first line runs, and two reports show the controller idle with
    /// its buffer empty. They arrive after its reply, which sends the
    /// second line, and each after the record's bound: the first draws the
    /// marker, the second retires it. The controller then reads the second
    /// line and the marker, and the second line's reply sends the third.
    /// The marker's report and acknowledgement are next on the way.
    const retiredThenRead = [
      ModelStep(StepKind.parse),
      ModelStep(StepKind.execute),
      ModelStep(StepKind.freshStatus),
      ModelStep(StepKind.freshStatus),
      ModelStep(StepKind.deliver, 1),
      ModelStep(StepKind.elapse, 200),
      ModelStep(StepKind.deliver, 1),
      ModelStep(StepKind.elapse, 200),
      ModelStep(StepKind.deliver, 1),
      ModelStep(StepKind.parse),
      ModelStep(StepKind.execute),
      ModelStep(StepKind.parse),
      ModelStep(StepKind.deliver, 1),
    ];

    SenderModelCase withSteps(List<ModelStep> steps) => SenderModelCase(
      rxCapacity: rxCapacity,
      plannerCapacity: 4,
      lines: lines,
      linkLags: true,
      steps: steps,
    );

    test('retires no line ahead of the controller', () {
      expect(
        runSenderModelCase(
          withSteps([...retiredThenRead, const ModelStep(StepKind.deliver, 2)]),
        ),
        isNull,
      );
    });

    test('credits no line when its report is lost and its acknowledgement '
        'arrives', () {
      expect(
        runSenderModelCase(
          withSteps([
            ...retiredThenRead,
            const ModelStep(StepKind.loseReply),
            const ModelStep(StepKind.deliver, 1),
          ]),
        ),
        isNull,
      );
    });

    test('credits no line when its acknowledgement is lost and its report '
        'arrives', () {
      expect(
        runSenderModelCase(
          withSteps([
            ...retiredThenRead,
            const ModelStep(StepKind.deliver, 1),
            const ModelStep(StepKind.loseReply),
            const ModelStep(StepKind.parse),
            const ModelStep(StepKind.deliver, 1),
          ]),
        ),
        isNull,
      );
    });
  });

  /// @spec §spec:seam-correctness-testing — Bytes in flight shall never
  /// exceed the model's receive buffer
  group('a line that goes with only a retired marker held', () {
    test('waits for room beside the marker, which may still be unread', () {
      // A dwell withholds the first line's reply while two reports show the
      // buffer empty. The first draws the marker, which sits unread behind
      // the dwell; the second retires it. The dwell ends, and the second
      // line, too long to go beside the marker, is next.
      const behindDwell = SenderModelCase(
        rxCapacity: 20,
        plannerCapacity: 4,
        lines: [
          ProgramLine(text: 'N1G4P1', fileLineIndex: 0),
          ProgramLine(text: 'N2G1X00000000000', fileLineIndex: 1),
        ],
        linkLags: true,
        steps: [
          ModelStep(StepKind.dwell),
          ModelStep(StepKind.parse),
          ModelStep(StepKind.freshStatus),
          ModelStep(StepKind.freshStatus),
          ModelStep(StepKind.elapse, 200),
          ModelStep(StepKind.deliver, 1),
          ModelStep(StepKind.elapse, 200),
          ModelStep(StepKind.deliver, 1),
          ModelStep(StepKind.endDwell),
          ModelStep(StepKind.deliver, 1),
        ],
      );

      expect(runSenderModelCase(behindDwell), isNull);
    });
  });

  /// @spec §spec:grblhal-message-routing — Every line draws exactly one
  /// reply, so order attributes each reply to its line
  group('a line the controller rejects', () {
    // Five lines of one length, in a buffer that holds two. The second is
    // rejected. Had the controller answered it twice, the second answer
    // would retire the third line unread, and the fifth would overrun the
    // buffer.
    final line = [for (var n = 1; n <= 5; n++) 'N${n}G0X1'];
    final rejected = SenderModelCase(
      rxCapacity: 2 * wireBytes(line.first),
      plannerCapacity: 4,
      lines: [
        for (var i = 0; i < line.length; i++)
          ProgramLine(
            text: line[i],
            fileLineIndex: i,
            errorCode: i == 1 ? 2 : null,
          ),
      ],
      steps: const [
        ModelStep(StepKind.parse),
        ModelStep(StepKind.parse),
        ModelStep(StepKind.deliver, 3),
      ],
    );

    test('draws one reply, and no line is retired before it is read', () {
      expect(runSenderModelCase(rejected), isNull);
    });

    // The controller holds the error, so the lines after the rejected one
    // are refused too, and the run executes none of them. The record
    // clears the held error once, after the run has ended.
    test('holds its error through the run, which ends with one empty '
        'line', () {
      final tally = ForeignTally();

      expect(runSenderModelCase(rejected, tally: tally), isNull);
      expect(tally.emptyLines, 1);
    });

    // One line at a time, so the rejected line is the last unanswered
    // when its error arrives, and nothing after it clears the error.
    test('in a buffer that holds one line, holds its error through the run, '
        'which ends with one empty line', () {
      final tally = ForeignTally();
      final oneLine = SenderModelCase(
        rxCapacity: wireBytes(line.first),
        plannerCapacity: rejected.plannerCapacity,
        lines: rejected.lines,
        steps: rejected.steps,
      );

      expect(runSenderModelCase(oneLine, tally: tally), isNull);
      expect(tally.emptyLines, 1);
    });

    test('draws no empty line when the run ends on an ok', () {
      final tally = ForeignTally();
      final lastPasses = rejected.copyWith(
        lines: [
          for (final programLine in rejected.lines) programLine.withoutError(),
        ],
      );

      expect(runSenderModelCase(lastPasses, tally: tally), isNull);
      expect(tally.emptyLines, 0);
    });
  });

  /// @spec §spec:seam-correctness-testing — A run shall end: every program
  /// either completes or stops with an error
  group('a line longer than the receive buffer', () {
    test('is sent alone, and the run ends', () {
      const rxCapacity = 16;
      final oversize = SenderModelCase(
        rxCapacity: rxCapacity,
        plannerCapacity: 4,
        lines: [
          const ProgramLine(text: 'N1G0X1', fileLineIndex: 0),
          ProgramLine(
            text: 'N2G1X'.padRight(rxCapacity, '0'),
            fileLineIndex: 1,
          ),
          const ProgramLine(text: 'N3G0X0', fileLineIndex: 2),
        ],
        steps: const [],
      );

      expect(runSenderModelCase(oversize), isNull);
    });
  });
}
