import 'package:gcode_core/gcode_core.dart' show GCodeParser;
import 'package:rove_domain/rove_domain.dart';
import 'package:test/test.dart';

/// @spec §spec:program-execution — the execution rules as a decision
/// table: every branch is reachable here without a controller, a clock,
/// or a state-management framework.
void main() {
  group('refuseStart', () {
    StartRefusal? refuse({
      RunPhase phase = RunPhase.notRunning,
      bool configurationOwed = false,
      bool reportInches = false,
      bool canRunProgram = true,
      bool jogActive = false,
      GCodeFile? selectedProgram,
      GCodeFile? validatedProgram,
      bool validationBlocksStart = false,
    }) => ProgramExecutionPolicy.refuseStart(
      phase: phase,
      configurationOwed: configurationOwed,
      reportInches: reportInches,
      canRunProgram: canRunProgram,
      jogActive: jogActive,
      selectedProgram: selectedProgram ?? _program,
      validatedProgram: validatedProgram ?? _program,
      validationBlocksStart: validationBlocksStart,
    );

    /// @spec §spec:pre-run-validation — a verdict counts only for the
    /// program it was computed for
    test('refuses when the verdict is for another program', () {
      expect(
        refuse(validatedProgram: _otherProgram),
        StartRefusal.programNotValidated,
      );
    });

    test('refuses when the selected program was edited since its '
        'verdict', () {
      expect(
        refuse(selectedProgram: _editedProgram),
        StartRefusal.programNotValidated,
      );
    });

    test('names the missing verdict before the findings of another '
        'program', () {
      expect(
        refuse(validatedProgram: _otherProgram, validationBlocksStart: true),
        StartRefusal.programNotValidated,
      );
    });

    /// @spec §spec:jogging — a program does not start while a jog of the
    /// operator's is active
    test('refuses while a jog is active', () {
      expect(refuse(jogActive: true), StartRefusal.jogActive);
    });

    test('allows a start when idle, ready and unblocked', () {
      expect(refuse(), isNull);
    });

    test('refuses in every phase but not-running and ended', () {
      for (final phase in RunPhase.values) {
        if (phase == RunPhase.notRunning || phase == RunPhase.ended) continue;
        expect(refuse(phase: phase), StartRefusal.notIdle, reason: '$phase');
      }
    });

    /// @spec §spec:derived-state — starting the program again ends the
    /// last run's record, as an attempt again ends an event task
    test('allows a start over an ended run', () {
      expect(refuse(phase: RunPhase.ended), isNull);
    });

    test('refuses a ready machine while the controller owes its '
        'configuration', () {
      expect(refuse(configurationOwed: true), StartRefusal.configurationOwed);
    });

    /// @spec §spec:machine-state-abstraction — a controller that reports
    /// inches runs no program, whose checks read positions as millimetres
    test('refuses a ready machine whose controller reports inches, with '
        'its configuration loaded', () {
      expect(refuse(reportInches: true), StartRefusal.inchReports);
    });

    test('names the machine before the inch reports', () {
      expect(
        refuse(reportInches: true, canRunProgram: false),
        StartRefusal.machineNotReady,
      );
    });

    test('names the machine before the owed configuration, so an alarm is '
        'not reported as missing settings', () {
      expect(
        refuse(configurationOwed: true, canRunProgram: false),
        StartRefusal.machineNotReady,
      );
    });

    test('refuses when the machine cannot run a program', () {
      expect(refuse(canRunProgram: false), StartRefusal.machineNotReady);
    });

    test('refuses when validation blocks the start', () {
      expect(
        refuse(validationBlocksStart: true),
        StartRefusal.validationBlocked,
      );
    });

    test('reports the most basic obstacle first', () {
      expect(
        refuse(
          phase: RunPhase.running,
          canRunProgram: false,
          validationBlocksStart: true,
        ),
        StartRefusal.notIdle,
      );
      expect(
        refuse(canRunProgram: false, validationBlocksStart: true),
        StartRefusal.machineNotReady,
      );
    });
  });

  /// @spec §spec:program-execution — a sender-paced run completes when its
  /// feed has finished and the machine is idle, and External State
  /// Reconciliation: a report from a controller that restarted ends the
  /// run as stopped, whichever of the banner and the report arrives first
  group('onSenderActivity', () {
    SenderActivityReaction react({
      required RunPhase phase,
      bool machineIdle = false,
      bool toolChanging = false,
      bool feedDone = false,
      bool controllerRestarted = false,
    }) => ProgramExecutionPolicy.onSenderActivity(
      phase: phase,
      machineIdle: machineIdle,
      toolChanging: toolChanging,
      feedDone: feedDone,
      controllerRestarted: controllerRestarted,
    );

    test('a restart stops a run whose feed is finished, where the same '
        'idle report would otherwise complete it', () {
      expect(
        react(phase: RunPhase.running, machineIdle: true, feedDone: true),
        SenderActivityReaction.complete,
      );
      expect(
        react(
          phase: RunPhase.running,
          machineIdle: true,
          feedDone: true,
          controllerRestarted: true,
        ),
        SenderActivityReaction.stopAfterExternalReset,
      );
    });

    test('a restart stops a run that is still feeding', () {
      expect(
        react(phase: RunPhase.running, controllerRestarted: true),
        SenderActivityReaction.stopAfterExternalReset,
      );
    });

    test('a paused or tool-change run at idle was reset from outside', () {
      for (final phase in [RunPhase.paused, RunPhase.toolChange]) {
        expect(
          react(phase: phase, machineIdle: true),
          SenderActivityReaction.stopAfterExternalReset,
          reason: '$phase',
        );
      }
    });

    test('a running program enters tool change when the controller asks', () {
      expect(
        react(phase: RunPhase.running, toolChanging: true),
        SenderActivityReaction.enterToolChange,
      );
    });

    test('is not complete at idle while the feed is still going', () {
      expect(
        react(phase: RunPhase.running, machineIdle: true),
        SenderActivityReaction.none,
      );
    });

    test('is not complete while buffered motion drains', () {
      expect(
        react(phase: RunPhase.running, feedDone: true),
        SenderActivityReaction.none,
      );
    });
  });

  /// @spec §spec:seam-correctness-testing — the sender's decision holds
  /// its invariants over its whole input space.
  group('onSenderActivity over every input', () {
    final verdicts = {
      for (final phase in RunPhase.values)
        for (final machineIdle in _booleans)
          for (final toolChanging in _booleans)
            for (final feedDone in _booleans)
              for (final controllerRestarted in _booleans)
                (
                  phase: phase,
                  machineIdle: machineIdle,
                  toolChanging: toolChanging,
                  feedDone: feedDone,
                  controllerRestarted: controllerRestarted,
                ): ProgramExecutionPolicy.onSenderActivity(
                  phase: phase,
                  machineIdle: machineIdle,
                  toolChanging: toolChanging,
                  feedDone: feedDone,
                  controllerRestarted: controllerRestarted,
                ),
    };

    test('gives one verdict for every value of every input', () {
      expect(verdicts, hasLength(RunPhase.values.length * (1 << 4)));
    });

    test('reaches every verdict', () {
      expect(verdicts.values.toSet(), SenderActivityReaction.values.toSet());
    });

    test('completes only when the machine is idle', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (verdict != SenderActivityReaction.complete) continue;
        expect(input.machineIdle, isTrue, reason: '$input');
      }
    });

    test('completes exactly a running program whose feed is done, at idle, '
        'on a controller that did not restart and asks for no tool', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == SenderActivityReaction.complete,
          input.phase == RunPhase.running &&
              input.machineIdle &&
              input.feedDone &&
              !input.controllerRestarted &&
              !input.toolChanging,
          reason: '$input',
        );
      }
    });

    test('stops every run of its own a restart finds, whatever the report '
        'says', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (!input.controllerRestarted ||
            !_senderRunInProgress.contains(input.phase)) {
          continue;
        }
        expect(
          verdict,
          SenderActivityReaction.stopAfterExternalReset,
          reason: '$input',
        );
      }
    });

    test('without a restart, stops exactly a paused or tool-change run at '
        'idle', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (input.controllerRestarted) continue;
        expect(
          verdict == SenderActivityReaction.stopAfterExternalReset,
          input.machineIdle &&
              (input.phase == RunPhase.paused ||
                  input.phase == RunPhase.toolChange),
          reason: '$input',
        );
      }
    });

    test('enters tool change exactly from a running program the controller '
        'asks, unless it restarted', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == SenderActivityReaction.enterToolChange,
          input.phase == RunPhase.running &&
              input.toolChanging &&
              !input.controllerRestarted,
          reason: '$input',
        );
      }
    });

    // A sender's run is never starting or aborting, so those read as no
    // run of its own.
    test('ignores every report in a phase no run of its own has', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (_senderRunInProgress.contains(input.phase)) continue;
        expect(verdict, SenderActivityReaction.none, reason: '$input');
      }
    });
  });

  /// @spec §spec:linuxcnc-program-execution — a controller-paced run is
  /// complete only when the interpreter read the program to its end, and
  /// an idle short of it is an abort
  group('onControllerActivity', () {
    ControllerActivityReaction react({
      required RunPhase phase,
      bool machineIdle = false,
      bool toolChanging = false,
      bool readFrontierReachedEnd = false,
    }) => ProgramExecutionPolicy.onControllerActivity(
      phase: phase,
      machineIdle: machineIdle,
      toolChanging: toolChanging,
      readFrontierReachedEnd: readFrontierReachedEnd,
    );

    test('an aborting run at idle is finalized', () {
      expect(
        react(phase: RunPhase.aborting, machineIdle: true),
        ControllerActivityReaction.finalizeAbort,
      );
    });

    test('a paused or tool-change run at idle was reset from outside', () {
      for (final phase in [RunPhase.paused, RunPhase.toolChange]) {
        expect(
          react(phase: phase, machineIdle: true),
          ControllerActivityReaction.stopAfterExternalReset,
          reason: '$phase',
        );
      }
    });

    test('a start awaiting confirmation at idle has not started yet', () {
      expect(
        react(phase: RunPhase.starting, machineIdle: true),
        ControllerActivityReaction.none,
      );
    });

    test('completes at idle once the controller read to the end', () {
      expect(
        react(
          phase: RunPhase.running,
          machineIdle: true,
          readFrontierReachedEnd: true,
        ),
        ControllerActivityReaction.complete,
      );
    });

    test('idle short of the end is an abort, not a completion', () {
      expect(
        react(phase: RunPhase.running, machineIdle: true),
        ControllerActivityReaction.failAtIdle,
      );
    });

    test('keeps running while executing', () {
      expect(
        react(phase: RunPhase.running, readFrontierReachedEnd: true),
        ControllerActivityReaction.none,
      );
    });

    test('a running program enters tool change when the controller asks', () {
      expect(
        react(phase: RunPhase.running, toolChanging: true),
        ControllerActivityReaction.enterToolChange,
      );
    });
  });

  /// @spec §spec:seam-correctness-testing — the controller-paced decision
  /// holds its invariants over its whole input space.
  group('onControllerActivity over every input', () {
    final verdicts = {
      for (final phase in RunPhase.values)
        for (final machineIdle in _booleans)
          for (final toolChanging in _booleans)
            for (final readFrontierReachedEnd in _booleans)
              (
                phase: phase,
                machineIdle: machineIdle,
                toolChanging: toolChanging,
                readFrontierReachedEnd: readFrontierReachedEnd,
              ): ProgramExecutionPolicy.onControllerActivity(
                phase: phase,
                machineIdle: machineIdle,
                toolChanging: toolChanging,
                readFrontierReachedEnd: readFrontierReachedEnd,
              ),
    };

    test('gives one verdict for every value of every input', () {
      expect(verdicts, hasLength(RunPhase.values.length * (1 << 3)));
    });

    test('reaches every verdict', () {
      expect(
        verdicts.values.toSet(),
        ControllerActivityReaction.values.toSet(),
      );
    });

    test('completes only when the machine is idle', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (verdict != ControllerActivityReaction.complete) continue;
        expect(input.machineIdle, isTrue, reason: '$input');
      }
    });

    test('completes only once the program was read to its end', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (verdict != ControllerActivityReaction.complete) continue;
        expect(input.readFrontierReachedEnd, isTrue, reason: '$input');
      }
    });

    test('completes exactly a running program read to its end, at idle, '
        'with no tool asked for', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == ControllerActivityReaction.complete,
          input.phase == RunPhase.running &&
              input.machineIdle &&
              input.readFrontierReachedEnd &&
              !input.toolChanging,
          reason: '$input',
        );
      }
    });

    test('fails at idle exactly a running program short of its end', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == ControllerActivityReaction.failAtIdle,
          input.phase == RunPhase.running &&
              input.machineIdle &&
              !input.readFrontierReachedEnd &&
              !input.toolChanging,
          reason: '$input',
        );
      }
    });

    test('finalizes an abort exactly when its drain reaches idle', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == ControllerActivityReaction.finalizeAbort,
          input.phase == RunPhase.aborting && input.machineIdle,
          reason: '$input',
        );
      }
    });

    test('treats an idle report as a reset exactly for a paused or '
        'tool-change run', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == ControllerActivityReaction.stopAfterExternalReset,
          input.machineIdle &&
              (input.phase == RunPhase.paused ||
                  input.phase == RunPhase.toolChange),
          reason: '$input',
        );
      }
    });

    test('enters tool change exactly from a running program the controller '
        'asks', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == ControllerActivityReaction.enterToolChange,
          input.phase == RunPhase.running && input.toolChanging,
          reason: '$input',
        );
      }
    });

    // A start waits on the controller, so no report under it is judged,
    // and neither is one with no run.
    test('ignores every report under a start and with no run', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (_controllerRunJudged.contains(input.phase)) continue;
        expect(verdict, ControllerActivityReaction.none, reason: '$input');
      }
    });
  });

  /// @spec §spec:seam-correctness-testing — a start is allowed for exactly
  /// one combination of inputs.
  /// @spec §spec:program-library — a run holds its program from its start
  /// until it ends
  group('runHoldsProgram', () {
    test('holds the program in every phase of a run in progress', () {
      for (final phase in RunPhase.values) {
        final inProgress = switch (phase) {
          RunPhase.notRunning ||
          RunPhase.ended ||
          RunPhase.interrupted => false,
          _ => true,
        };
        expect(
          ProgramExecutionPolicy.runHoldsProgram(phase),
          inProgress,
          reason: '$phase',
        );
      }
    });
  });

  group('refuseStart over every input', () {
    test('allows a start only when no run is in progress, configured, '
        'ready, not jogging and unblocked', () {
      for (final phase in RunPhase.values) {
        for (final configurationOwed in _booleans) {
          for (final canRunProgram in _booleans) {
            for (final jogActive in _booleans) {
              for (final selectedProgram in _programs) {
                for (final validatedProgram in _programs) {
                  for (final validationBlocksStart in _booleans) {
                    for (final reportInches in _booleans) {
                      final refusal = ProgramExecutionPolicy.refuseStart(
                        phase: phase,
                        configurationOwed: configurationOwed,
                        reportInches: reportInches,
                        canRunProgram: canRunProgram,
                        jogActive: jogActive,
                        selectedProgram: selectedProgram,
                        validatedProgram: validatedProgram,
                        validationBlocksStart: validationBlocksStart,
                      );
                      // With nothing selected there is no program to refuse;
                      // the start finds no file to run.
                      final verdictCovers =
                          selectedProgram == null ||
                          selectedProgram == validatedProgram;
                      final allowed =
                          (phase == RunPhase.notRunning ||
                              phase == RunPhase.ended) &&
                          !configurationOwed &&
                          !reportInches &&
                          canRunProgram &&
                          !jogActive &&
                          verdictCovers &&
                          !validationBlocksStart;
                      expect(
                        refusal == null,
                        allowed,
                        reason:
                            '$phase owed=$configurationOwed '
                            'inches=$reportInches '
                            'canRun=$canRunProgram jog=$jogActive '
                            'selected=$selectedProgram '
                            'validated=$validatedProgram '
                            'blocked=$validationBlocksStart',
                      );
                    }
                  }
                }
              }
            }
          }
        }
      }
    });
  });

  /// @spec §spec:program-execution — External State Reconciliation: a
  /// restart is judged before a halt, so a reset that leaves the
  /// controller in alarm reads as stopped in either order
  group('onSenderHalt over every input', () {
    final verdicts = {
      for (final phase in RunPhase.values)
        for (final controllerRestarted in _booleans)
          (
            phase: phase,
            controllerRestarted: controllerRestarted,
          ): ProgramExecutionPolicy.onSenderHalt(
            phase: phase,
            controllerRestarted: controllerRestarted,
          ),
    };

    test('gives one verdict for every value of every input', () {
      expect(verdicts, hasLength(RunPhase.values.length * 2));
    });

    test('reaches every verdict', () {
      expect(verdicts.values.toSet(), SenderHaltReaction.values.toSet());
    });

    test('stops exactly a run of its own on a controller that restarted, '
        'and fails none of them', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == SenderHaltReaction.stopAfterExternalReset,
          input.controllerRestarted &&
              _senderRunInProgress.contains(input.phase),
          reason: '$input',
        );
      }
    });

    test('otherwise fails exactly a run that is executing, paused or '
        'changing tools', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        expect(
          verdict == SenderHaltReaction.fail,
          !input.controllerRestarted &&
              _senderRunInProgress.contains(input.phase),
          reason: '$input',
        );
      }
    });
  });

  /// @spec §spec:linuxcnc-program-execution — an e-stop under a program
  /// the controller was running ends it through the abort, which reports
  /// the lines the controller reached
  group('onControllerHalt over every input', () {
    const underWay = {RunPhase.running, RunPhase.paused, RunPhase.toolChange};
    final verdicts = {
      for (final phase in RunPhase.values)
        for (final stopsAllMotion in _booleans)
          (
            phase: phase,
            stopsAllMotion: stopsAllMotion,
          ): ProgramExecutionPolicy.onControllerHalt(
            phase: phase,
            stopsAllMotion: stopsAllMotion,
          ),
    };

    test('gives one verdict for every value of every input', () {
      expect(verdicts, hasLength(RunPhase.values.length * 2));
    });

    test('reaches every verdict', () {
      expect(verdicts.values.toSet(), ControllerHaltReaction.values.toSet());
    });

    test('an alarm fails a run that is executing, paused or changing '
        'tools, and no other', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (input.stopsAllMotion) continue;
        expect(
          verdict,
          underWay.contains(input.phase)
              ? ControllerHaltReaction.fail
              : ControllerHaltReaction.none,
          reason: '$input',
        );
      }
    });

    /// A halt that stops all motion ends a start not yet confirmed and
    /// the drain of an abort too.
    test('a halt that stops all motion ends every run in progress', () {
      for (final MapEntry(key: input, value: verdict) in verdicts.entries) {
        if (!input.stopsAllMotion) continue;
        final expected = switch (input.phase) {
          RunPhase.aborting => ControllerHaltReaction.finalizeAbort,
          RunPhase.running ||
          RunPhase.paused ||
          RunPhase.toolChange => ControllerHaltReaction.abort,
          RunPhase.starting => ControllerHaltReaction.fail,
          RunPhase.notRunning ||
          RunPhase.stopping ||
          RunPhase.stopUnconfirmed ||
          RunPhase.ended ||
          RunPhase.interrupted => ControllerHaltReaction.none,
        };
        expect(verdict, expected, reason: '$input');
      }
    });
  });

  group('timeouts', () {
    test('completion is overdue only for a running, fully fed program', () {
      for (final phase in RunPhase.values) {
        for (final fed in [true, false]) {
          expect(
            ProgramExecutionPolicy.completionOverdue(
              phase: phase,
              streamingComplete: fed,
            ),
            phase == RunPhase.running && fed,
            reason: '$phase streamingComplete=$fed',
          );
        }
      }
    });
  });

  /// @spec §spec:jogging — a jog cancel discards the controller's whole
  /// receive buffer, so a jog waits for a sender-paced run to have no line
  /// there
  group('jog over every input', () {
    const unansweredCounts = [0, 1, 3];

    test('a jog cancel is withheld exactly while no jog is active and '
        'lines of a run are unanswered', () {
      for (final jogActive in [false, true]) {
        for (final unanswered in unansweredCounts) {
          expect(
            ProgramExecutionPolicy.mayCancelJog(
              jogActive: jogActive,
              unansweredRunLines: unanswered,
            ),
            jogActive || unanswered == 0,
            reason: 'jogActive: $jogActive, unanswered: $unanswered',
          );
        }
      }
    });

    test('a jog starts only where the machine allows one, no run excludes '
        'it, and no run line is unanswered', () {
      for (final machineCanJog in [false, true]) {
        for (final runExcludes in [false, true]) {
          for (final unanswered in unansweredCounts) {
            expect(
              ProgramExecutionPolicy.mayJog(
                machineCanJog: machineCanJog,
                runExcludesJog: runExcludes,
                unansweredRunLines: unanswered,
              ),
              machineCanJog && !runExcludes && unanswered == 0,
              reason:
                  'machineCanJog: $machineCanJog, runExcludes: $runExcludes, '
                  'unanswered: $unanswered',
            );
          }
        }
      }
    });

    test('a run that ended with lines still in the buffer excludes a jog', () {
      expect(
        ProgramExecutionPolicy.mayJog(
          machineCanJog: true,
          runExcludesJog: false,
          unansweredRunLines: 1,
        ),
        isFalse,
      );
    });
  });

  group('Stop over every input', () {
    // The rule (§spec:program-execution): Stop is honoured whenever the
    // machine may move. It is refused only for an idle machine with no
    // run, where the control is not offered, and a second Stop while one
    // is in flight sends nothing more.
    ControlRoute stop(
      RunPhase phase,
      ActivityState? activity, {
      bool machineCanAbort = true,
    }) => ProgramExecutionPolicy.onStop(
      phase: phase,
      activity: activity,
      machineCanAbort: machineCanAbort,
    );

    /// @spec §spec:capability-provenance — a Stop the controller alone
    /// takes is sent only while the controller offers the abort
    test('with no run, a machine in motion whose controller offers no '
        'abort refuses Stop', () {
      for (final phase in {..._noRunInProgress, RunPhase.stopUnconfirmed}) {
        for (final activity in _inMotion) {
          expect(
            stop(phase, activity, machineCanAbort: false),
            ControlRoute.refused,
            reason: '$phase, $activity',
          );
        }
      }
    });

    test('a run in progress stops whether or not the last report offers '
        'the abort', () {
      for (final phase in _runInProgress) {
        for (final activity in _activities) {
          expect(
            stop(phase, activity, machineCanAbort: false),
            ControlRoute.run,
            reason: '$phase, $activity',
          );
        }
      }
    });

    test('a machine at rest refuses Stop with no run, whatever the '
        'controller offers', () {
      for (final phase in _noRunInProgress) {
        expect(stop(phase, const ActivityIdle()), ControlRoute.refused);
      }
    });

    test('a run in progress stops in every phase, whatever the report', () {
      for (final phase in _runInProgress) {
        for (final activity in _activities) {
          expect(
            stop(phase, activity),
            ControlRoute.run,
            reason: '$phase, $activity',
          );
        }
      }
    });

    test('a second Stop while one is in flight sends nothing', () {
      for (final activity in _activities) {
        expect(
          stop(RunPhase.stopping, activity),
          ControlRoute.inFlight,
          reason: '$activity',
        );
      }
    });

    test('with no run, a machine in motion is stopped by the controller', () {
      for (final phase in _noRunInProgress) {
        for (final activity in _inMotion) {
          expect(
            stop(phase, activity),
            ControlRoute.controller,
            reason: '$phase, $activity',
          );
        }
      }
    });

    test('after a stop the controller did not confirm, a machine still in '
        'motion is stopped by the controller again', () {
      for (final activity in _inMotion) {
        expect(
          stop(RunPhase.stopUnconfirmed, activity),
          ControlRoute.controller,
          reason: '$activity',
        );
      }
    });

    test('only a machine at rest with no run refuses Stop', () {
      final refused = {
        for (final phase in RunPhase.values)
          for (final activity in _activities)
            if (stop(phase, activity) == ControlRoute.refused)
              (phase, activity),
      };
      expect(refused, {
        for (final phase in {..._noRunInProgress, RunPhase.stopUnconfirmed})
          for (final activity in _activities)
            if (!_inMotion.contains(activity)) (phase, activity),
      });
    });
  });

  group('Resume over every input', () {
    // The rule (§spec:program-execution): the controller ignores a cycle
    // start while a hold decelerates, and a stop in flight or not yet
    // confirmed is not to be undone, so all three refuse Resume. A paused
    // run resumes. With no run, a hold that has stopped the machine is the
    // controller's to release.
    ControlRoute resume(
      RunPhase phase,
      ActivityState? activity, {
      bool machineCanResume = true,
    }) => ProgramExecutionPolicy.onResume(
      phase: phase,
      activity: activity,
      machineCanResume: machineCanResume,
    );

    /// @spec §spec:capability-provenance — a hold is released only while
    /// the controller offers the resume
    test('a hold the controller offers no resume for refuses Resume in '
        'every phase', () {
      for (final phase in RunPhase.values) {
        expect(
          resume(phase, _held, machineCanResume: false),
          ControlRoute.refused,
          reason: '$phase',
        );
      }
    });

    test('a paused run the controller reports no hold for resumes '
        'whatever the last report offers', () {
      // The report can be older than the pause, and a link gone stale
      // sends none.
      for (final activity in _activities) {
        if (activity is ActivityHolding) continue;
        expect(
          resume(RunPhase.paused, activity, machineCanResume: false),
          ControlRoute.run,
          reason: '$activity',
        );
      }
    });

    test('a decelerating hold refuses Resume in every phase', () {
      for (final phase in RunPhase.values) {
        expect(
          resume(phase, _decelerating),
          ControlRoute.refused,
          reason: '$phase',
        );
      }
    });

    test('a stop in flight or unconfirmed refuses Resume', () {
      for (final phase in [RunPhase.stopping, RunPhase.stopUnconfirmed]) {
        for (final activity in _activities) {
          expect(
            resume(phase, activity),
            ControlRoute.refused,
            reason: '$phase, $activity',
          );
        }
      }
    });

    test('a paused run resumes unless its hold is decelerating', () {
      for (final activity in _activities) {
        if (activity == _decelerating) continue;
        expect(
          resume(RunPhase.paused, activity),
          ControlRoute.run,
          reason: '$activity',
        );
      }
    });

    test('a running run the controller holds resumes once the hold is '
        'complete', () {
      // A hold from the controller's own button or console reaches the run
      // only as a report, so the run still reads running.
      expect(resume(RunPhase.running, _held), ControlRoute.run);
    });

    test('with no run, a completed hold is released by the controller', () {
      for (final phase in _noRunInProgress) {
        expect(resume(phase, _held), ControlRoute.controller, reason: '$phase');
      }
    });

    test('nothing else resumes', () {
      final allowed = {
        for (final phase in RunPhase.values)
          for (final activity in _activities)
            if (resume(phase, activity) != ControlRoute.refused)
              (phase, activity),
      };
      expect(allowed, {
        for (final activity in _activities)
          if (activity != _decelerating) (RunPhase.paused, activity),
        (RunPhase.running, _held),
        for (final phase in _noRunInProgress) (phase, _held),
      });
    });
  });

  group('reportedLineIndex', () {
    test('maps a 1-based reported line to its 0-based index', () {
      expect(ProgramExecutionPolicy.reportedLineIndex(1), 0);
      expect(ProgramExecutionPolicy.reportedLineIndex(10), 9);
    });

    test('reads a non-positive line, or none, as no line', () {
      expect(ProgramExecutionPolicy.reportedLineIndex(0), isNull);
      expect(ProgramExecutionPolicy.reportedLineIndex(-1), isNull);
      expect(ProgramExecutionPolicy.reportedLineIndex(null), isNull);
    });
  });

  group('advancedReadFrontier', () {
    int? advance(int? current, int? reported) =>
        ProgramExecutionPolicy.advancedReadFrontier(
          current: current,
          reportedReadLine: reported,
        );

    test('maps a 1-based report to a 0-based frontier', () {
      expect(advance(null, 1), 0);
      expect(advance(3, 10), 9);
    });

    test('ignores a non-positive line', () {
      expect(advance(null, 0), isNull);
      expect(advance(null, -1), isNull);
    });

    test('never moves backward or repeats', () {
      expect(advance(5, 6), isNull);
      expect(advance(5, 3), isNull);
    });

    test('a report of none neither advances nor clears it', () {
      // The controller drops its read line at Idle; the run keeps the
      // frontier it reached for the end-of-file test.
      expect(advance(null, null), isNull);
      expect(advance(5, null), isNull);
    });
  });

  group('readFrontierReachedEnd', () {
    const lines = ['G0 X1', 'G1 X2', 'M2', ''];

    test('an unknown frontier has not reached the end', () {
      expect(
        ProgramExecutionPolicy.readFrontierReachedEnd(null, lines),
        isFalse,
      );
    });

    test('a frontier is judged the same against a last line already '
        'found', () {
      for (final frontier in [null, 0, 1, 2, 3]) {
        expect(
          ProgramExecutionPolicy.readFrontierReachedLine(frontier, 2),
          ProgramExecutionPolicy.readFrontierReachedEnd(frontier, lines),
          reason: 'frontier $frontier',
        );
      }
      expect(ProgramExecutionPolicy.readFrontierReachedLine(null, 0), isFalse);
      expect(ProgramExecutionPolicy.readFrontierReachedLine(0, 0), isTrue);
    });

    test('the last line is the last non-blank one', () {
      expect(ProgramExecutionPolicy.lastProgramLineIndex(lines), 2);
      expect(ProgramExecutionPolicy.readFrontierReachedEnd(1, lines), isFalse);
      expect(ProgramExecutionPolicy.readFrontierReachedEnd(2, lines), isTrue);
      expect(ProgramExecutionPolicy.readFrontierReachedEnd(3, lines), isTrue);
    });

    test('a program with no code has no end to reach', () {
      expect(
        ProgramExecutionPolicy.lastProgramLineIndex(const ['', ' ']),
        isNull,
      );
      expect(
        ProgramExecutionPolicy.readFrontierReachedEnd(0, const ['', ' ']),
        isFalse,
      );
    });
  });

  /// @spec §spec:program-execution — a hold the backend reports without
  /// its line lands on the holding command after the executing move
  group('furthestLineIndex', () {
    test('moves on to a line ahead', () {
      expect(ProgramExecutionPolicy.furthestLineIndex(5, current: 3), 5);
    });

    test('stays on a line behind or equal', () {
      expect(ProgramExecutionPolicy.furthestLineIndex(2, current: 3), 3);
      expect(ProgramExecutionPolicy.furthestLineIndex(3, current: 3), 3);
    });

    test('stands on the one line known', () {
      expect(ProgramExecutionPolicy.furthestLineIndex(0, current: null), 0);
      expect(ProgramExecutionPolicy.furthestLineIndex(null, current: 3), 3);
      expect(
        ProgramExecutionPolicy.furthestLineIndex(null, current: null),
        isNull,
      );
    });
  });

  group('cursorAfterReport', () {
    // Lines 0 and 3 move, and the tool change on line 2 holds between them.
    const lines = ['G0 X1', '(note)', 'M6 T2', 'G1 X2'];
    const motions = {0: 0, 1: 0, 2: 0, 3: 1};

    int? cursor({
      required int? current,
      required int reported,
      ReportedLines reportedLines = const ReportedLines.ofFile(),
      bool held = false,
      bool optionalStop = false,
      List<String> programLines = lines,
    }) => ProgramExecutionPolicy.cursorAfterReport(
      current: current,
      reported: reported,
      reportedLines: reportedLines,
      held: held,
      optionalStop: optionalStop,
      programLines: programLines,
      motionIndexByFileLine: motions,
    );

    test('stands on the reported line of the file', () {
      expect(cursor(current: null, reported: 1), 0);
      expect(cursor(current: 0, reported: 4), 3);
    });

    test('reads the report as the run does', () {
      final numbered = ReportedLines.numbered(const {10: 0, 20: 3});

      expect(cursor(current: 0, reported: 20, reportedLines: numbered), 3);
    });

    test('stays when the report names no line', () {
      final numbered = ReportedLines.numbered(const {10: 0});

      expect(cursor(current: 0, reported: 4, reportedLines: numbered), 0);
      expect(cursor(current: null, reported: 0), isNull);
      expect(cursor(current: 0, reported: 0, held: true), 0);
    });

    test('never moves back', () {
      expect(cursor(current: 3, reported: 1), 3);
    });

    test('moves to the command that holds execution', () {
      expect(cursor(current: 0, reported: 1, held: true), 2);
      expect(cursor(current: 0, reported: 1), 0);
    });

    test('stays on the holding command as the hold is reported again', () {
      expect(cursor(current: 2, reported: 1, held: true), 2);
      expect(cursor(current: 2, reported: 1), 2);
    });

    test('takes an optional stop as a hold only while it is on', () {
      const optional = ['G0 X1', '(note)', 'M1', 'G1 X2'];

      expect(
        cursor(current: 0, reported: 1, held: true, programLines: optional),
        0,
      );
      expect(
        cursor(
          current: 0,
          reported: 1,
          held: true,
          optionalStop: true,
          programLines: optional,
        ),
        2,
      );
    });
  });

  group('heldLineIndex', () {
    int held(List<String> lines, int motionLine, {bool optionalStop = false}) =>
        ProgramExecutionPolicy.heldLineIndex(
          motionLineIndex: motionLine,
          programLines: lines,
          motionIndexByFileLine: motionIndexByFileLine(
            GCodeParser().parseString(lines.join('\n')),
            lines.length,
          ).byFileLine,
          optionalStop: optionalStop,
        );

    test('advances from a rapid to the program pause after it', () {
      expect(held(const ['G0 X10', 'M0', 'G1 X20'], 0), 1);
    });

    test('skips comments and blanks before the holding command', () {
      expect(held(const ['G0 X10', '; stop here', '', 'M60', 'G0 X0'], 0), 3);
    });

    test('lands on each holding command', () {
      for (final command in const ['M0', 'M00', 'M60', 'M6 T2']) {
        expect(held(['G0 X10', 'S1000', command, 'G0 X0'], 0), 2);
      }
    });

    // An M1 holds only while optional stop is on, which the controller
    // reports with the hold.
    test('lands on an M1 while optional stop is on', () {
      expect(held(const ['G0 X10', 'M1', 'G1 X20'], 0, optionalStop: true), 1);
      expect(
        held(const ['G0 X10', 'M01', 'M0', 'G1 X20'], 0, optionalStop: true),
        1,
      );
    });

    test('passes over an M1 while optional stop is off', () {
      expect(held(const ['G0 X10', 'M1', 'G1 X20'], 0), 0);
      expect(held(const ['G0 X10', 'M01', 'M0', 'G1 X20'], 0), 2);
    });

    test('stays on the move without a holding command before the next', () {
      expect(held(const ['G0 X10', 'G1 X20', 'M0'], 0), 0);
    });

    test('ignores a holding command inside a comment', () {
      expect(held(const ['G0 X10', '(M0)', 'G0 X0'], 0), 0);
    });

    test('stays on the line without a motion index', () {
      expect(
        ProgramExecutionPolicy.heldLineIndex(
          motionLineIndex: 0,
          programLines: const ['G0 X10', 'M0'],
          motionIndexByFileLine: const {},
        ),
        0,
      );
    });
  });
}

const _booleans = [false, true];

final _program = GCodeFile(
  filename: 'job.ngc',
  path: '/programs/job.ngc',
  content: 'G0 X10',
);

/// The same path read again after an edit: a different program.
final _editedProgram = _program.copyWith(content: 'G0 X20');

final _otherProgram = GCodeFile(
  filename: 'other.ngc',
  path: '/programs/other.ngc',
  content: 'G0 X10',
);

/// No program, one program, the same path edited, and another program.
final _programs = <GCodeFile?>[null, _program, _editedProgram, _otherProgram];

/// The phases a sender-paced run in progress has: its runner reports no
/// start awaiting confirmation and no abort draining.
const _senderRunInProgress = {
  RunPhase.running,
  RunPhase.paused,
  RunPhase.toolChange,
};

/// The phases in which a report of activity is judged for a
/// controller-paced run.
const _controllerRunJudged = {
  RunPhase.running,
  RunPhase.paused,
  RunPhase.toolChange,
  RunPhase.aborting,
};

/// The phases with a run in progress.
const _runInProgress = {
  RunPhase.starting,
  RunPhase.running,
  RunPhase.paused,
  RunPhase.toolChange,
  RunPhase.aborting,
};

/// Phases with no run of the app's in progress and no stop in flight.
const _noRunInProgress = {
  RunPhase.notRunning,
  RunPhase.ended,
  RunPhase.interrupted,
};

const _held = ActivityHolding(phase: HoldPhase.complete);
const _decelerating = ActivityHolding(phase: HoldPhase.decelerating);

/// One report of each kind, and none.
const List<ActivityState?> _activities = [
  null,
  ActivityIdle(),
  ActivityExecuting(context: ExecutionContext.program),
  _held,
  _decelerating,
  ActivityToolChanging(),
  ActivityWaiting(),
  ActivityJogging(),
  ActivityHoming(),
  ActivityChecking(),
];

/// The reports in which the machine moves, holds, or waits: the ones Stop
/// has something to stop in.
final _inMotion = <ActivityState?>{
  const ActivityExecuting(context: ExecutionContext.program),
  _held,
  _decelerating,
  const ActivityToolChanging(),
  const ActivityWaiting(),
};
