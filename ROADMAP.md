# Development Roadmap

## Envelope check tests §road:envelope-check-tests

Spec: §spec:work-envelope-protection, §spec:ci-coverage-gates.

### Tests that catch a wrong envelope check §road:envelope-checker-mutants

Test `envelope_violation_checker.dart` until its tests fail for each wrong
rule the mutation gate can make of it. The gate counts 67 surviving
mutants in that file, more than half of the `cnc_machine_domain`
baseline. Where a mutant behaves as the code does, state so instead of
testing it. Lower the package's line of `.mutation-baseline` to the new
count. §spec:ci-coverage-gates. Closes section.

**Verify:** Run `bash tools/ci/mutation.sh cnc_machine_domain`: it passes
at the lowered baseline, and each mutant left in
`envelope_violation_checker.dart` is one the change states is equivalent.

## Line cursor as a function §road:line-cursor-function

Spec: §spec:layered-design.

### Line cursor decision §road:line-cursor-decision

Move the choice of the line a run's cursor stands on to
`ProgramExecutionPolicy`: a function of the current line, the reported
line, how the run reads it and whether execution is held. Today
`ProgramExecutionBloc` repeats the choice for the running, paused,
tool-change and aborting states (`_onLineNumberUpdated`), and makes it
again for a stop in flight. §spec:layered-design. Closes section.

**Verify:** Run `bash tools/ci/mutation.sh rove_domain`: the gate covers
the function and the survivors are at or below the baseline. Run the
program execution journeys on both simulators: they pass unchanged.

## Sealed fact states §road:sealed-fact-states

Spec: §spec:fsm-type-safety.

### Sealed machine fact states §road:seal-machine-fact-states

Seal `MachineConfigurationState`, `MachineCoordinatesState`,
`MachinePerformanceState`, `MachineSafetyState` and
`MachineSystemInfoState`, each `abstract` today, where it has more
than one shape, and consume each with an exhaustive `switch`
(`packages/rove_application/lib/src/blocs/`). §spec:fsm-type-safety.
Closes section.

**Verify:** Run `tools/ci/analyze.sh`: it passes. Add a subclass to one
of the sealed states on a scratch branch: every `switch` over it fails to
compile until it handles the new shape.

## Run state as a function §road:run-state-function

Spec: §spec:layered-design, §spec:seam-correctness-testing.

### Run state transition §road:run-state-transition

Extract from `ProgramExecutionBloc` the choice of the state that follows
a run status (`_applyRunStatus` and the methods it calls) as a pure
function of the current state, the status, the run's plan and the time.
The bloc keeps the subscriptions, the timers and the published tasks, and
acts on what the function returns. Test the function over every pairing
of a state and a status. Depends on §road:line-cursor-decision.
§spec:layered-design, §spec:seam-correctness-testing. Closes section.

**Verify:** Run the decision tables: every pairing of a run state and a
run status yields one result. Run `bash tools/ci/mutation.sh`: the gate
covers the extracted functions and the survivors are at or below the
baseline. Run the program execution journeys on both simulators: they
pass unchanged.

## Execution control surface §road:execution-control-surface

Spec: §spec:program-execution, §spec:linuxcnc-program-execution.

### Rename ProgramExecutionState → interpreter state §road:rename-program-execution-state

`ProgramExecutionState`/`ProgramExecutionBloc` names read like "the
machine is executing/moving," but they are the program-streaming and
interpreter lifecycle — the conflation that caused motion controls to be
wrongly bound to them. Rename the type/bloc (and the residual
`executionState` field on `GCodeOverlayViewState`) to an
interpreter/program-state vocabulary distinct from the motion executor
(`ActivityState`). Mechanical, cross-cutting rename across
`rove_application`, `rove_ui`, and tests — no behavior change.
§spec:program-execution.

## Defects the simulators exposed §road:simulator-exposed-defects

Spec: §spec:simulator-journeys, §spec:grblhal-message-routing,
§spec:linuxcnc-program-execution, §spec:bridge-daemon.

Each workstream is a defect seen while a journey or a live suite ran
against a simulator. None has a failing test on `main` yet, so each
lands with one (§spec:simulator-journeys).

### Truncated LinuxCNC run §road:linuxcnc-truncated-run-outcome

End a run as failed, not completed, when the interpreter reports that
the file ended with no program end and dropped its last move
(`controller_paced_program_runner.dart`).
§spec:linuxcnc-program-execution.

### Abort after the last line is read §road:linuxcnc-abort-after-read-end

End a run as stopped when the operator aborts at the controller after
the interpreter has read a short program to its end
(`controller_paced_program_runner.dart`).
§spec:linuxcnc-program-execution.

### Errors to every bridge session §road:bridge-error-fan-out

Deliver each controller error to every bridge session, so a second
session neither takes an error from the app nor misses one
(`bridge/linuxcnc_ws`). §spec:bridge-daemon,
§spec:backend-agnostic-journeys.

### Check-mode entry order §road:check-mode-entry-order

Enter check mode on grblHAL whichever order the controller writes
`[MSG:Enabled]` and the `$C` reply in, since grblHAL writes the message
first and the entry waits for the reply first and then times out
(`check_mode_streaming_service.dart`). §spec:pre-run-validation.

### Sim that stops answering §road:grblhal-sim-stops-answering

Diagnose the grblHAL sim going silent during a dwell with its process
alive, and fail `tools/ci/grblhal-sim-app.sh` when the sim stops
answering status requests. §spec:simulator-journeys.

### Alarm test that skips itself §road:alarm-test-self-skip

Make the connect-in-Alarm test fail, not skip, when a reset during a
move leaves the sim idle, and tag it by the capability it needs if the
sim cannot hold the alarm (`connection_bloc_hardware_test.dart`).
§spec:backend-agnostic-journeys.

### Lost-reply marker with unread bytes §road:lost-reply-marker-unread-bytes

Decide whether a controller that holds unread bytes outside its
receive buffer count is a case for the record or a gap of the sim
(`grbl_origin_router.dart`, `sim/grblhal`).
§spec:grblhal-message-routing.

### Run shown complete before its motion §road:run-complete-before-motion

Find why a sender-paced run was shown complete while the controller
had its motion planned and not begun, and fix it in the rest
confirmation of `grbl_origin_router.dart`. It failed once on the
`grblhal-sim-app` job, in run 1 of
`run_completes_after_motion_hardware_test.dart`, and has not failed
against a local simulator. The test prints the run's messages around
the moment it was shown complete, which the next failure supplies.
§spec:program-execution, §spec:simulator-journeys.

### Accepted LinuxCNC move that never starts §road:linuxcnc-move-not-started

Find why the LinuxCNC sim took an MDI move and stayed idle, with its
interpreter idle and no error reported, before the app had connected. It
failed once on the `linuxcnc-sim-app` job, in "a moving machine the app
joins shows no stale link", and has not failed against a local simulator.
The failure message prints the controller's command serial, motion mode,
queue and position, which the next failure supplies
(`linuxcnc_sim_fixture.dart`). §spec:simulator-journeys.
Closes section.

**Verify:** Run both sim jobs twenty times each: no run fails, and no
test reports itself skipped at run time. On the LinuxCNC sim, run a
program with no program end: History reports it failed and names the
controller's message. Start a short program and abort it from a second
session once it is read: History reports it stopped. Raise an error
while two sessions are connected: both report it. Stop the grblHAL
sim's replies without ending its process: the job fails.

## Off-isolate program parsing §road:off-isolate-program-parsing

### Parse programs off the UI isolate §road:parse-programs-off-ui-isolate

Run the G-code processor's parse of a loaded program, and its parse
again in the controller's start modes, on a background isolate whose
result reaches the UI isolate without a copy, such as through
`Isolate.exit`, so neither a load nor a mode change runs the parser on
the UI isolate (`gcode_processor.dart`, `pre_run_validation_cubit.dart`).
§spec:frame-budget. Closes section.

**Verify:** Load the reference program in profile mode: no frame goes
over budget while it loads. Select a program that assumes inches on a
controller in G20: the toolpath and the run time estimate update without
a stall.

## Bloc lint §road:bloc-lint-gate

Spec: §spec:code-quality-static-analysis.

### Bloc lint in CI §road:bloc-lint

Run `bloc_lint` with its recommended rules in `tools/ci/lint.sh`.
Confirm first that the pinned release supports the repository's SDK,
and how it runs: its documentation runs it as `bloc lint .`, apart
from `dart analyze`. §spec:code-quality-static-analysis. Closes section.

**Verify:** Run `tools/ci/lint.sh`: it passes. Add a public method to a
bloc on a scratch branch: `bloc_lint` fails.

## Validation report as functions §road:validation-report-functions

Spec: §spec:layered-design, §spec:pre-run-validation.

### Findings and their tasks §road:validation-findings-tasks

Extract from `PreRunValidationCubit` the findings made of an envelope
report (`_runStage1`, `_formatEnvelopeViolation`) and the choice of the
tasks that follow from the findings, the file's assumptions and the
controller's state (`_syncConditionTasks` and the methods it calls) as
pure functions, each with its own tests. The cubit keeps its memos, its
subscriptions and the publishing of the tasks. §spec:layered-design.
Closes section.

**Verify:** Run the functions' tests and the existing
`PreRunValidationCubit` tests: the cubit's pass unchanged.

## Override-despite-errors blocked by stale program FSM §road:override-despite-errors-fsm

Spec: §spec:program-execution, §spec:controller-interpreter-validation.

"Override — run despite errors" lets an operator start a job past blocking
pre-run validation findings, but it clears only the validation term of the
start gate (`PreRunValidationGate.startBlocked` in
`ProgramExecutionBloc._onStartRequested`). When validation fails because the
controller interpreter aborts on a fault — a tool absent from the tool table,
a move outside the work envelope — the program-execution FSM latches in a
terminal non-Idle state (the LinuxCNC interpreter-abort-reported-as-complete
behavior), so the earlier guard `state is! ProgramExecutionIdle && state is!
ProgramExecutionInitial` rejects cycle-start with "Cannot perform start
program in current execution state." The operator checks the override,
presses Start, and gets an opaque invalid-state error instead of a running
job — the affordance fails exactly when it is offered.

### Override start clears a stale terminal FSM §road:override-start-clears-fsm

Starting with the validation override active resets the program-execution FSM
to Idle when it is parked in a terminal state from a prior validation abort,
so cycle-start proceeds instead of failing the state guard. If a reset is
genuinely required first, the Run panel states that as the next action rather
than surfacing the opaque invalid-state error. `rove_application` + `rove_ui`.
Closes section.

**Verify:** Load a program that fails interpreter validation (e.g. an M6 to a
tool absent from the tool table), check "Override — run despite errors," and
press Start — the job runs (or the UI names the single action needed to make
it run), never the bare "Cannot perform start program in current execution
state."

## LinuxCNC integration correctness §road:linuxcnc-integration-correctness

Spec: §spec:linuxcnc-program-execution, §spec:linuxcnc-jog-control. Dart-side
projection fixes surfaced by review; each enforces an existing spec
criterion rather than adding behavior.

### Program-cursor field verification §road:linuxcnc-cursor-field-verification

Settle the program cursor and abort detection's dependence on the
`motion_line` vs `read_line` distinction by instrumenting the sim — the open
item §spec:linuxcnc-program-execution flags as "settled by instrumentation,
not assumed." The abort-vs-clean-complete logic holds only if `read_line`
leads and `motion_line` lags; neither is confirmed against a running
controller. `linuxcnc_protocol` + sim conformance.

### Homed-flag single source §road:linuxcnc-homed-consistency

Derive both "all axes homed" and "homing in progress" from one stat
representation, or assert the top-level `homed[]` length covers the joint
count. Today the homed check reads the top-level `homed[]` array while
homing-in-progress reads per-joint `joint[].homing`; if the bridge populates
one and not the other, the homed flag silently goes false and drops
`canJog`/`canRunProgram` (§spec:linuxcnc-jog-control gates). `rove_application`.
Closes section.

## LinuxCNC bridge responsiveness & robustness §road:linuxcnc-bridge-robustness

Spec: §spec:bridge-daemon. Closes the gap between the daemon's
request-isolation criterion and the implementation, where blocking
`linuxcnc`/subprocess calls run on the single serving loop and an unguarded
handler can unwind it. Distinct from §road:display-process-hardening (the
`[DISPLAY]` session-owner guarantees: fault-escape, NML rebind, clean exit);
these harden the daemon in any posture, including `[APPLICATIONS]` with a
single client. `bridge/linuxcnc_ws`.

### Off-loop blocking calls §road:bridge-offload-blocking

Move synchronous NML access (`stat.poll`, command dispatch, `wait_complete`)
and the rs274 `subprocess.run` (§spec:controller-interpreter-validation) off
the serving loop via `asyncio.to_thread`/an executor, serializing NML behind
a lock since the binding is not reentrant. Today a single validate (up to
30s) or a wedged settle-wait freezes every connection — status polling,
jogs, e-stop acks. `bridge/linuxcnc_ws`.

### Per-connection fault containment §road:bridge-fault-containment

Wrap the dispatch loop so any handler exception (not only
`KeyError`/`TypeError`/`ValueError`) returns an error reply and keeps
serving, and close the WebSocket in a `finally`; widen the inbound guard to
cover `MessageToDict` on a malformed `args` struct. A malformed client
message currently escapes the handler and leaves a half-open socket with
orphaned NML state. The session-owner serve-loop guarantee stays in
§road:display-process-hardening. `bridge/linuxcnc_ws`.

### Settle-wait honored before dispatch §road:bridge-wait-complete-honored

Check `wait_complete`'s return before issuing a mode-dependent command; on a
non-DONE result return an error rather than dispatching into an unsettled
mode. The settle-before-jog guarantee (§spec:linuxcnc-jog-control) is
asserted but not enforced — the return is discarded, so a timed-out switch
still dispatches the jog it was meant to gate. `bridge/linuxcnc_ws`.

This is the standing candidate for the reference machine's silent jog: the
daemon queues `c.jog` and task echoes the serial, but no motion follows,
while the same call from a standalone script moves the machine. A jog
dispatched into an unsettled mode is dropped by the motion controller, and
only the long-running daemon contends for mode. Confirm or eliminate it
before instrumenting further.

### Atomic program upload §road:bridge-atomic-upload

Set an explicit upload size limit (the data-plane default rejects programs
over 1 MiB with an unmapped 413) and write uploads to a temp file then
`os.replace` into `PROGRAM_PREFIX`, so an interrupted PUT never leaves a
truncated `.ngc` that `program_open` would run
(§spec:linuxcnc-program-execution). `bridge/linuxcnc_ws`.

### Relative program prefix resolution §road:linuxcnc-relative-program-prefix

Resolve a relative `[DISPLAY] PROGRAM_PREFIX` against the INI's own
directory rather than the process working directory, so uploads and
listings land in the same place regardless of how LinuxCNC was launched.
`program_prefix()` returns the raw INI value and the callers `os.walk` and
`os.path.join` it, so a relative prefix follows the daemon's cwd —
correct only when it happens to be started from the config directory.
Surfaced on the reference machine, where the bridge silently served an
empty program list (§spec:linuxcnc-program-execution).
`bridge/linuxcnc_ws`. Closes section.

**Verify:** Poll status on one connection while a second runs a
multi-second validate — the poll returns promptly, not after the validate.
Send a malformed command — that connection gets an error reply and stays
open while the daemon keeps serving others. Interrupt a large upload
mid-transfer — no runnable file appears at the target name. Start the
daemon from a directory other than the config's with a relative
`PROGRAM_PREFIX` — the program list and uploads resolve to the same
directory LinuxCNC uses.

## Hoist live tests into journeys §road:hoist-live-tests

Spec: §spec:backend-agnostic-journeys.

### LinuxCNC jog activity §road:linuxcnc-jog-activity

Show the motion the app's own jog puts on a LinuxCNC controller from the
moment the jog goes out. On grblHAL the link's record
(`LinkMotionRecord`, `grbl_origin_router.dart`) holds a jog in motion
from its line on the wire until a status report after its reply shows
rest. No record sees the bridge's `jog` command frame, so `JogActivity`
on LinuxCNC covers the send alone, and the app shows the machine at rest
until a status snapshot shows axis velocity. In that window the pre-run
gate keeps the verdict computed before the jog, so a start is checked
from a position the machine is leaving. Remove `jogActivity` from the
LinuxCNC targets' parity gaps in `test/journeys/journey_capabilities.dart`.
The journey in `envelope_journeys_test.dart` that holds no verdict while a
jog moves the machine, and the jogging-machine journey in
`connect_journeys_test.dart`, then run on the LinuxCNC targets and are
the acceptance test. §spec:backend-agnostic-journeys, §spec:jogging, §spec:work-envelope-protection.

### LinuxCNC stored G30 §road:linuxcnc-stored-g30

Show a move the app's console sends a LinuxCNC controller as motion from
the moment it goes out. The record that holds a grblHAL line in flight
until a status report shows rest sees no bridge `mdi` command frame, so
the app shows the machine idle until a status snapshot shows the
interpreter running. The G30 journey in `cached_facts_journeys_test.dart`
waits for the app to show the move away done, and on a machine resting
away from its stored G30 it reads that idle as the move's end while the
controller still moves. Remove `storedG30` from the LinuxCNC targets' parity
gaps in `test/journeys/journey_capabilities.dart`. That G30 journey then
runs on the LinuxCNC targets and is the acceptance test. This shares its
cause with §road:linuxcnc-jog-activity, and one record of the app's own
motion commands may close both. §spec:backend-agnostic-journeys.
Closes section.

**Verify:** Run both sim jobs: every journey runs against both sims
except those excluded by a capability the sim lacks or a parity gap of
Rove's backend, and the job log lists each exclusion and its
capability. `test/hardware` no longer holds
a grblHAL or a LinuxCNC copy of any hoisted test. Run the journeys against the grblHAL
bench: the homing and tool-change journeys run there and pass.

## Joining a busy grblHAL controller §road:grblhal-join-busy

Spec: §spec:grblhal-join-busy.

### Join behind a held parser §road:grblhal-join-held-parser

Open a joined link when the build-info probe goes unanswered while status
reports arrive, judging another sender only from a receive buffer that
refills with bytes the link did not send, in
`grblhal_connection_strategy.dart`, `grbl_origin_router.dart`,
`grblhal_initialization.dart`, and the connection bloc, with the
not-reading-commands task in `grblhal_initialization_tasks.dart`.
§spec:grblhal-join-busy,
§spec:connection-lifecycle. Closes section.

**Verify:** On the pinned grblHAL sim, start `G21 G91` / `G1 X-5 F60` /
`G1 X5` / `G90` / `M2`, close the link at line 2, and reconnect: the
link opens joined instead of failing with `anotherSender`, shows Run and
the position, claims no run, and verifies command access once M2
completes. The elapsed-time-after-reconnect journey runs on the grblHAL
targets and passes, with `joinRunning` no longer a grblHAL parity gap.

## Capability-gated controls §road:capability-gated-controls

Spec: §spec:capability-provenance.

### grblHAL recovery and tool-change gating §road:grblhal-recovery-gating

Decide, then implement, three grblHAL behaviors the firmware audit
raised:

- Whether to gate `$X` by alarm code. grblHAL refuses it for alarms 11,
  16 and 17, and for 12 while a limit is engaged (`system.c`), which
  requires `$10` to report alarm codes.
- What to offer once a grblHAL e-stop input is released. The firmware
  then accepts `$X` and soft reset; the adapter offers nothing.
- Whether to send the tool-change acknowledgement (`CMD_TOOL_ACK`, 0xA3)
  on entering Tool state, which would make jog and MDI work during a
  tool change. Verify on the bench before advertising either there.
- Which capability Confirm Tool Change reads. It reads none: on
  LinuxCNC the interpreter waits and is not paused, so `canResume`
  would disable it there.

The Reset task actions take no capability until the first two are
decided, and Confirm Tool Change takes none until the last is.

## Resume from line §road:resume-from-line

Spec: §spec:resume-from-line.

The aborting phase (§spec:linuxcnc-program-execution) captures the resting
line on a controller-paced abort; the resume action below consumes it as
the resume point.

### Resting line behind the reported line §road:grblhal-resting-line-lead

Resolve the line a stopped sender-paced run rests on from the rest
position against the program's moves, so a resume point never skips a
move the machine did not finish. grblHAL reports in `Ln:` the planner
block its stepper is preparing, which leads the motion by its segment
buffer, up to a tenth of a second. A stopped run names that line, and on
the grblHAL sim it named the line after the one the machine rested on in
seven of nine runs of the stopped-run journey. Set `reportedLineLead` to
0 for the grblHAL targets in `test/journeys/grblhal_target.dart`; the
stopped-run journey in `run_outcome_journeys_test.dart` is then the
acceptance test. §spec:resume-from-line, §spec:program-execution.

### Streaming from offset §road:streaming-from-offset

Add `startIndex` to `CommandStreamingService.streamProgram()`.
Depends on resume-preamble-generator, wire-sparse-n-words.

### Resume-from-line use case §road:resume-from-line-use-case

Orchestrate snapshot lookup → preamble → operator confirmations →
`ProgramExecutionUseCase`. `rove_application`. Depends on
§road:streaming-from-offset.

### Resume-from-line UI §road:resume-from-line-ui

Resume button, line picker, state preview, confirmation dialogs.
`rove_ui`. Depends on §road:resume-from-line-use-case. Closes
section.

## Job session persistence §road:job-session-persistence

Spec: §spec:resume-from-line.

### Session write integration §road:session-write-integration

Persist `JobSession` on state transitions and periodically
(~100 acks / 5s). `rove_application`.

### Reconnect validation §road:reconnect-validation

Validate controller state against persisted session on connect.
Returns sealed `ResumeAvailable`/`ResumeRefused`. Depends on
§road:session-write-integration.

### Reconnect resume UI §road:reconnect-resume-ui

Resume prompt on connect. `rove_ui`. Depends on
§road:reconnect-validation. Closes section.

## Single-block step §road:single-block-step

Spec: §spec:single-block-step.

### Step-hold run state §road:step-hold-state

Add the StepHold state and its transitions to the execution state
machine, and a step mode to the sender-paced runner that withholds each
next line until the one it dispatched has executed and the machine is
idle (`program_execution_state.dart`, `program_execution_bloc.dart`,
`sender_paced_program_runner.dart`). StepHold is exempt from the rule
that ends a run on an idle report. §spec:single-block-step.

### Step controls §road:step-controls

Offer a step-mode toggle and a next-line action through
`resolveExecutionControls`, in the run panel (`run_job.dart`) and the
visualizer's action button, with Stop live at a boundary. Depends on
§road:step-hold-state. §spec:single-block-step. Closes section.

**Verify:** Load a program, turn step mode on, and start: one line
runs, the machine comes to rest, and the run panel offers the next line
and Stop. Ask for the next line: the next one runs and the machine
rests again, a spindle start included. Feed-hold mid-line and resume:
the line completes and the run rests at its boundary. Turn step mode
off at a boundary and resume: the program runs on without stopping.

## Proportional jog removal §road:proportional-jog-removal

Spec: §spec:jogging.

### Strip proportional jog §road:strip-proportional-jog

Remove `flutter_joystick` from `pubspec.yaml` and
`dart_dependency_validator.yaml`; delete `filterJoystickInput*` from
`packages/cnc_machine_domain/lib/src/services/safety_validator.dart`
and orphaned tests in `packages/rove_domain/test/services/`; remove
`ContinuousJogUseCase` from `rove_application`. Closes section.

## G-Code pre-run validation §road:gcode-pre-run-validation

Spec: §spec:program-execution, §spec:pre-run-validation,
§spec:controller-interpreter-validation.

Stage 1a (envelope checking) and Stage 2 controller-interpreter
validation for the LinuxCNC backend landed
(§spec:controller-interpreter-validation): every program is validated
through the controller's own RS274 interpreter at load, blocking Start on
failure, validate-on-load by default. The workstreams below refine the
gating and lint surface around it.

### Remaining program interpretation §road:remaining-program-interpretation

Resolve a G92 offset a program sets, the bulge of an R-format arc, arcs
in the G18 and G19 planes, G90.1 arc centres, and rotary axis words in
the parse the envelope check and the scene share, and have the run-time
estimate read that parse (`gcode_parser.dart`,
`envelope_violation_checker.dart`, `execution_time_profile_builder.dart`).
§spec:pre-run-validation.

### Validation override severity model §road:validation-override-severity

Split blocking validation findings into **controller-authoritative**
faults (the live controller will reject them anyway — e.g. tool absent
from the tool table, syntax errors; overriding only moves the fault from
load-time to mid-cut) and **Rove-conservative** blocks (standalone `rs274`
lacks the live HAL/Python environment — remaps, O-word subroutines,
custom M-codes — and the envelope check may flag an unset WCO). The
operator override (run despite errors) is offered only for the
Rove-conservative class; controller-authoritative faults are
non-overridable. `cnc_machine_domain` (severity model) + `rove_ui`.
§spec:pre-run-validation, §spec:controller-interpreter-validation.

### Guidance precondition/task clarity §road:guidance-precondition-task-clarity

Refactor `GuidanceCubit`/§spec:guidance so the ladder distinguishes
operator *tasks* (connect, clear alarm, select file) from autonomous
*preconditions* surfaced in the status bar (initializing, homing,
validating) as a first-class property, rather than the current flat
1–N "rung" vocabulary that conflates them. Pure clarity/naming —
no behavior change. `rove_application`. §spec:guidance.

### Violation axis underline §road:violation-axis-underline

Underline only violated axis words, not the entire line. Uses
`SegmentViolation.violatedAxes`. Depends on
§road:unified-gcode-command-model.

### Modal state checker §road:modal-state-checker

Extract G92 lint from `FileManagementBloc._onSelectFile()` into
`ModalStateChecker` producing `ValidationError` objects.
`cnc_machine_domain`.

### Lint overlay annotations §road:lint-overlay-annotations

Wire `ValidationStage.lint` through overlay renderer with info gutter
icon. `rove_ui`. Depends on §road:modal-state-checker.

### Lint summary user tasks §road:lint-summary-user-tasks

Derive summary UserTasks from `ValidationReport` lint findings.
Remove direct `UserTasksRepository` call. Depends on
§road:modal-state-checker.

## Work envelope & workpiece safety §road:work-envelope-workpiece-safety

Spec: §spec:work-envelope-protection, §spec:pre-run-validation.

### Segment entry violation §road:segment-entry-violation

Track entry/exit state along path so segments starting outside the
envelope are flagged. Currently only destination endpoints are
checked.

## Z-axis reference chain §road:z-axis-reference-chain

Spec: §spec:z-axis-reference-chain, §spec:work-envelope-protection.

Landed: domain model, cubit, effective envelope, spindle-tool
assembly, scene composer rendering, DI wiring.

### Progressive validity animation §road:progressive-validity-animation

Animate unconstrained DOFs. A per-element `unconstrainedAxes` bitmask,
sinusoidal oscillation in `prepareFrame()`.

### Spindle-tool assembly origin §road:spindle-tool-assembly-origin

The scene draws the tool, its holder at the tool's stickout, and the
spindle nose on the holder's gauge line, with the tool tip at MPos. Two
parts of §spec:z-axis-reference-chain remain. Anchor the spindle nose at
MPos instead of the tip, which needs to know whether the controller's
reported position includes the tool length offset: grblHAL applies it,
so a nose anchor would drop the drawn tip below the toolpath during a
run. And take stickout from a measured absolute tool length when one is
known, ahead of `LB`. Touches
`packages/rove_application/lib/src/services/scene_composer.dart`.

**Verify:** On the LinuxCNC sim and the grblHAL bench, with and without
an active tool length offset, the drawn tool tip follows the toolpath
during a run. Measure the tool against a calibrated tool setter with a
different length: the tool moves relative to the holder.

### Spindle interface profile field §road:spindle-interface-profile-field

Add `spindleInterface.type` to `MachineProfile` with taxonomy (er20,
er25, bt30, hsk63, r8, morse2, iso30, ...). Derive `repeatable` from
type — no override. Settings UI exposes the field; default is the
most conservative value (non-repeatable) for new profiles.

### Workpiece Z-probe profile field §road:workpiece-z-probe-profile-field

Add `workpieceZProbe.type` to `MachineProfile` (none / paper /
touchPlate / touchProbe3D). Settings UI exposes the field. Consumed
by future probe workflows and the §spec:through-cut-depth-correction
ε floor when through-cut work resumes.

### Tool clamping epoch §road:tool-clamping-epoch

Monotonic counter on `MachineProfile`. Increment on M6 event, `$$`
diff to Z homing parameters, power cycle when
`spindleInterface.repeatable` is false, and operator-asserted
disturbance. Persisted values that depend on tool length store the
epoch under which they were captured. Depends on
§road:spindle-interface-profile-field.

### Collet disturbance affordance §road:collet-disturbance-affordance

UI button visible only when `spindleInterface.repeatable` is false.
Bumps `toolClampingEpoch` and invalidates `current_tool_TLO` +
downstream nodes. Depends on §road:tool-clamping-epoch.

### Tool change reach validation §road:tool-change-reach-validation

Compare remaining program Z range against updated effective envelope
after tool change. UserTask gates cycle start. Depends on
extend-modal-state. Closes section.

## Tool and holder fidelity §road:tool-holder-fidelity

Spec: §spec:tool-parameters, §spec:supported-tool-types,
§spec:swept-sections, §spec:fluted-cutters, §spec:holder-sections.

The rendered tool and holder let the operator recognize the tool in the
spindle at a glance. These workstreams land in `packages/tool_geometry`;
the scene composer consumes them through
§road:spindle-tool-assembly-origin.

### Holder sections §road:holder-sections

Add the polygon and slotted holder sections, so a library holder or a
vendor nut can carry hex flats or spanner slots (§spec:holder-sections).
Closes section.

**Verify:** `dart test` in `packages/tool_geometry`: a hex holder
segment shades each flat with one normal and keeps its corners sharp,
and a slotted segment's slot walls are creases.

## Tool recognition §road:tool-recognition

Spec: §spec:z-axis-reference-chain "Tool selection",
§spec:tool-geometry-catalog.

The viewport draws the tool the program calls for, from the machine
profile's tool library, so the operator can confirm the right tool and
collet nut are in the spindle. The library is display only.

### Tooling profile fields §road:tooling-profile-fields

Add `tooling.defaultTool` and `tooling.defaultHolder` to the machine
profile, offer the built-in catalog in two pickers on the profile page,
and draw the profile's defaults in place of the first bundled tool and
the catalog's default holder. Touches
`packages/rove_application/lib/src/services/scene_composer.dart`.

**Verify:** A new profile draws the 1/8 in end mill in an ER16 mini nut.
Pick the 1/16 in end mill and ER11 on the profile page: the viewport
redraws both, and the choice survives a restart.

### Tool library file §road:tool-library-file

Add `tooling.library`: pick a Fusion `.tools` file on the profile page,
unzip and parse it, and list its cutters and holders in the default
pickers. Let the operator name each library holder's ER collet size, in
`tooling.holderCollets`, so the scene draws its collet. An unreadable
library or an unresolved default falls back to the built-in defaults
with the cause named on the profile page, and a duplicate tool number
is flagged. Depends on §road:tooling-profile-fields.

**Verify:** Pick a `.tools` export, then a library tool and holder as
defaults: the viewport draws them. Move the file away and restart: the
viewport draws the built-in defaults, and the profile page says the
library is missing. Restore it, name the library holder's collet as
ER16: the viewport draws an ER16 collet inside it, and the holder's
outline and gauge line do not move.

### Tool selection by number §road:tool-selection-by-number

Select the drawn tool by number: before a run, from the last `T` word
at or before the line the viewport shows; during a run, from the tool
the controller reports. Confirm that grblHAL's status report carries
the tool number, and if it does not, follow the program's `T` at the
executing line. Depends on §road:tool-library-file.

**Verify:** On the LinuxCNC sim, with a library numbering two tools, load
a program that changes from T1 to T2. Scrubbing the preview across the
change redraws the tool, and running the program redraws it at the
`M6`. Repeat on the grblHAL bench.

### Program tool check §road:program-tool-check

Read the tool list from a program's header comments, taking the format
from a Fusion post's output, and name any tool whose type or diameter
disagrees with the library entry for its number before the run starts.
Depends on §road:tool-selection-by-number. Closes section.

**Verify:** Load a program whose header lists T1 as a 6 mm flat end mill
against a library whose T1 is a 1/4 in ball end mill: Rove names the
mismatch before the run.

## MDI state refresh §road:mdi-state-refresh

Spec: §spec:mdi-state-refresh.

### Command state classifier §road:command-state-classifier

Pure function classifying G-code lines by mutated register groups.
`gcode_core`.

### grblHAL MDI state refresh §road:grblhal-mdi-state-refresh

Re-query affected registers after `ok` for state-mutating commands.
Depends on §road:command-state-classifier.

### Program-run state refresh §road:program-run-state-refresh

Refresh the fixture table and modal state a program line changes
(§spec:mdi-state-refresh "Program lines"), un-skipping "leaves the app
showing the state the controller ends in" in
`test/hardware/controller_truth_hardware_test.dart` and hoisting it into
a journey (§spec:backend-agnostic-journeys). Depends on
§road:command-state-classifier. Closes section.

## G-code points of interest §road:gcode-points-of-interest

Spec: §spec:gcode-points-of-interest.

### POI G28/G30 resolution §road:poi-g28-g30-resolution

Resolve G28/G30 final EEPROM destination from named destination
system (Machine Home / Tool Change) when connected. Show both
intermediate and final position.

## Program navigation §road:program-navigation

Spec: §spec:program-navigation.

### Time to intervention §road:time-to-intervention

Compute time-to-next-intervention and job ETA. Refine from elapsed vs
predicted during execution. `rove_application`. Depends on
tool-section-model.

### Tool section hierarchy UI §road:tool-section-hierarchy-ui

Render tool sections as sticky headers via
`sticky_hierarchical_scroll`. `rove_ui`. Depends on
tool-section-model.

### Live ETA display §road:live-eta-display

Countdown to next intervention, wall-clock ETA. `rove_ui`. Depends on
§road:time-to-intervention. Closes section.

## Sender-managed M6 — manual core §road:m6-manual-core

Spec: §spec:probing-tool-length.

Thin vertical slice: sender-managed M6 on a machine with `$341=0`,
no Tool Setter, and no pre-flight pause configured. Routes to G30,
operator swaps the tool, routes back. Establishes the phase model,
orchestrator, and bloc wiring that later M6 sections layer on.

### Rename TLO to Tool Setter §road:rename-tlo-to-tool-setter

`tloPosition` → `toolSetterPosition` in `ToolLengthMeasure` and
`ToolSetterCalibrate` to align with §spec:named-destinations naming.
`gcode_core`.

### Tool change workflow model §road:tool-change-workflow-model

Sealed `ToolChangePhase` hierarchy (`ToolChangeMotion`,
`ToolChangeOperatorPause`) and `ToolChangeWorkflow extends
MotionPlan` composite. Motion phases use `ClearanceRoute` built
through the injected `RouteBuilder`
(§spec:route-construction-service). Phase list is composed from
`MachineDestination(kind: toolChange)` coordinates and the pre-M6
position. `gcode_core`. Depends on §road:rename-tlo-to-tool-setter.

### Program execution workflow state §road:program-execution-workflow-state

Add `workflow` and `currentPhaseIndex` fields to
`ProgramExecutionToolChange`. The bloc updates `currentPhaseIndex` as
the orchestrator advances. `rove_application`. Depends on
§road:tool-change-workflow-model.

### Tool change orchestrator §road:tool-change-orchestrator

`ToolChangeOrchestrator` use case that streams motion phases through
the existing command streaming service, emits/clears per-phase
UserTasks, advances `currentPhaseIndex`, and reports completion back
to `ProgramExecutionBloc` which issues `CycleStartCommand` to resume
program streaming. `rove_application`. Depends on
§road:program-execution-workflow-state.

### M6 mode precheck §road:m6-mode-precheck

Query `$341` at connect time; emit a sticky UserTask recommending
`$341=0` when `$341 ≥ 1`. The orchestrator refuses to build a
workflow while the UserTask is active — M6 falls through to the
controller's firmware-managed sequence. `rove_application`. Depends
on §road:tool-change-orchestrator.

### M6 manual pre-visualization §road:m6-manual-previsualization

Wire `ToolChangeWorkflow` segments into `SceneManager` so the full
clearance + return motion renders in the 3D view before the first
phase executes, with the execution cursor tracking the active phase.
Clear the workflow overlay on completion. `rove_application`,
`rove_ui`. Depends on §road:tool-change-orchestrator. Closes section.

**Verify:** Load a program containing M6 against a controller
with `$341=0` and neither `toolSetter` nor `preflightPause`
enabled. Run the job. On M6 the 3D view renders the full clearance
route from the pre-M6 position to G30 and back before any motion
occurs, and a "Change tool and confirm" UserTask appears only
once motion stops at G30. Confirm the UserTask — the workflow
resumes, the machine returns to the pre-M6 position, and program
streaming continues. Power-cycle the controller and set `$341=1`.
Reconnect — a sticky "`$341=0` recommended" UserTask appears. Run
the same program — M6 fires but no sender-driven motion preview
or phase UserTasks appear; the operator cycle-starts through the
firmware's own manual tool change.

## M6 TLS probe §road:m6-tls-probe

Spec: §spec:probing-tool-length.

Adds automatic tool-length measurement to the M6 workflow when
the Tool Setter well-known destination is enabled, configured,
and calibrated. Without calibration the workflow is blocked; with
Tool Setter disabled the operator touches off manually.

### Tool change TLS phase §road:tool-change-tls-phase

Extend `ToolChangeWorkflow` so the phase list includes a
`ToolLengthMeasure` motion phase (route to Tool Setter XY at
clearance Z via `RouteBuilder`, then `ProbeApproach` + double-tap +
`G43.1`) when `toolSetter` is enabled, configured, and a reference
length is stored. `gcode_core`. Depends on
§road:tool-change-workflow-model.

### Tool Setter calibration guards §road:tool-setter-calibration-guards

Connect-time UserTasks for the two Tool Setter precondition failures:
enabled-but-null-coordinates and enabled-but-uncalibrated. The
orchestrator refuses to build a workflow with a TLS phase while
either UserTask is active. `rove_application`. Depends on
§road:tool-change-orchestrator.

### Probe segment rendering §road:probe-segment-rendering

Distinguished motion category for probe segments
(§spec:probing-tool-length Pre-Visualization Contract), rendered with
the probe-target terminator. Shared with the general
§road:probe-pre-visualization workstream — whichever lands first
delivers the encoding. `rove_ui`.

### M6 TLS pre-visualization §road:m6-tls-previsualization

Pre-viz renders the full TLO probe phase (approach, double-tap,
retract) as probe segments in the 3D view alongside clearance motion.
During execution the controller's `PRB` response drives the `G43.1`
offset; the DRO reflects the updated TLO. `rove_application`,
`rove_ui`. Depends on §road:tool-change-tls-phase,
§road:tool-setter-calibration-guards, §road:probe-segment-rendering.
Closes section.

**Verify:** Enable `toolSetter` in the machine profile, enter its
XY + approach-Z coordinates, and run `ToolSetterCalibrate` with a
reference tool. Load a program with M6. Pre-viz now shows
clearance → probe approach → double-tap → `G43.1` apply → return.
Run the job — the machine probes the Tool Setter after the
manual swap; the DRO shows the new TLO. Clear the calibration
(e.g. by editing profile JSON) — reconnect and the "Tool Setter
enabled but not calibrated" UserTask appears; running M6 does not
build a TLS phase. Disable `toolSetter` — pre-viz omits the probe
phase and the tool-swap pause prompts the operator to touch off
manually.

## M6 pre-flight pause §road:m6-pre-flight-pause

Spec: §spec:probing-tool-length.

Adds the symmetric pre-flight pause phases (default label "TLS
Pre/Post Pause", commonly renamed "Dust Shoe") that bookend the
core workflow. Both outbound and inbound phases run together or
neither runs.

### Tool change preflight phases §road:tool-change-preflight-phases

Extend `ToolChangeWorkflow` so an enabled + configured
`preflightPause` inserts matched outbound (before tool swap) and
inbound (after return) phases, each with a `ClearanceRoute` and a
`ToolChangeOperatorPause` carrying the destination's label in the
prompt (default prompts: "Remove <label>" / "Reinstall <label>").
The outbound/inbound symmetry invariant is enforced in the builder.
`gcode_core`. Depends on §road:tool-change-workflow-model.

### M6 preflight pre-visualization §road:m6-preflight-previsualization

Pre-viz renders the pre-flight routes at the head and tail of the
motion sequence; per-phase UserTasks appear at each pause using the
`preflightPause` destination label. `rove_application`, `rove_ui`.
Depends on §road:tool-change-preflight-phases,
§road:tool-change-orchestrator. Closes section.

**Verify:** Enable `preflightPause`, rename its label to "Dust
Shoe", and configure its coordinates. Load a program with M6.
Pre-viz shows: pre-M6 position → Dust Shoe → G30 → (optional
TLS) → return → Dust Shoe. Run the job — the first UserTask reads
"Remove Dust Shoe and confirm", and the trailing UserTask reads
"Reinstall Dust Shoe and confirm". Disable `preflightPause` —
both bookending phases disappear in a single re-load of the
workflow.

## M6 Z-reference chain wiring §road:m6-z-reference-chain-wiring

Spec: §spec:probing-tool-length, §spec:z-axis-reference-chain.

Wires the §spec:z-axis-reference-chain mechanism (counter,
epoch-based chain invalidation, reach validation) to the M6
workflow's completion. Depends on §spec:z-axis-reference-chain
infrastructure landing first.

### M6 epoch bump §road:m6-epoch-bump

`ToolChangeOrchestrator` increments `toolClampingEpoch` on successful
workflow completion and invokes the §spec:z-axis-reference-chain
invalidation path — `current_tool_TLO` always, plus `WCS_Z_origin`
when no calibrated TLS phase ran. `rove_application`. Depends on
§road:tool-clamping-epoch, §road:tool-change-orchestrator.

### M6 reach validation surface §road:m6-reach-validation-surface

After workflow completion, the §spec:z-axis-reference-chain
tool-change reach validator compares the remaining program's deepest
Z against the updated effective envelope; a blocking UserTask
prevents cycle-start resumption when the new tool cannot reach the
required depth. `rove_application`, `rove_ui`. Depends on
§road:m6-epoch-bump, §road:tool-change-reach-validation. Closes
section.

**Verify:** With §spec:z-axis-reference-chain DOF animation wired,
run a program with a deep pocket that fires M6 partway through. Swap
to a tool of equivalent stick-out — the workflow completes, the DOF
animation briefly re-settles, the program resumes. Swap to a
significantly shorter tool (stick-out reduced by ~50%) — on
completion a UserTask blocks cycle-start with "tool cannot reach
Z={min} — only {available}mm of travel below workpiece," naming the
offending program line.

## Probing & tool length workflows §road:probing-tool-length-workflows

Spec: §spec:probing-tool-length.

Non-M6 probe work: probe profile library, surface mapping, probe
pre-visualization. M6-specific workstreams
live in the dedicated M6 sections above.

### Probe library repo §road:probe-library-repo

External repo with JSON probe profiles. Blocked — requires repo
creation (user action).

### Surface map Z correction §road:surface-map-z-correction

Real-time Z adjustment via bilinear interpolation. Depends on
surface-map-routine.

### Probe pre-visualization §road:probe-pre-visualization

Wire probe MotionPlans into 3D visualizer. Depends on all routine
workstreams. See §road:probe-segment-rendering (M6 TLS section) —
same encoding.

### Probe result display §road:probe-result-display

Render contact points as `LabeledPoint` markers. Depends on
§road:probe-pre-visualization.

### Corner orientation UI §road:corner-orientation-ui

Visual corner picker. Depends on §road:probe-pre-visualization.
Closes section.

## MPG pendant support §road:mpg-pendant-support

Spec: §spec:pendant-input.

### Pendant infrastructure adapter §road:pendant-infrastructure-adapter

`MpgPendantAdapter` implementing `PendantInputService` and
`PendantDisplayService`.

### Pendant input mapping §road:pendant-input-mapping

Map pendant events to BLoC events. Depends on
§road:pendant-infrastructure-adapter.

### Pendant display feedback §road:pendant-display-feedback

Map cubit state to pendant display at ~10 Hz. Depends on
§road:pendant-infrastructure-adapter.

### Pendant DI lifecycle §road:pendant-di-lifecycle

DI registration and lifecycle. Depends on
§road:pendant-input-mapping, §road:pendant-display-feedback.

### Pendant status UI §road:pendant-status-ui

Connection status indicator. Depends on §road:pendant-di-lifecycle.
Closes section.

## Steady readouts §road:steady-readouts

Spec: §spec:live-value-layout-stability.

### Live number component §road:live-number-component

Add one shared component for a live number that takes the value, its
format and its declared range, and lays it out with fixed-advance
digits, a fixed number of decimal places, and a reserved width, sign
position and unit (`rove_ui`). §spec:live-value-layout-stability.

### Status bar and DRO on the component §road:steady-status-bar-dro

Render every live number of the status bar and the DRO through the
component, each with a widget test at the narrowest and widest value of
its range and at each sign. Depends on §road:live-number-component.
§spec:live-value-layout-stability. Closes section.

**Verify:** Watch the status bar while a rate crosses from 99.9 to
100.0: nothing beside it moves. Jog an axis through zero: the DRO's
digits and its neighbors hold their places.

## Link quality §road:link-quality

Spec: §spec:link-quality.

### Poor-link task §road:poor-link-task

Raise one warning task while the link level is poor, stating what was
measured and a remedy where the cause is established.
§spec:link-quality. Closes section.

**Verify:** On a Mac on Wi-Fi, set AirDrop to receive from everyone
while connected: within a couple of seconds a task reports the poor
link. Turn AirDrop off: the task clears some seconds later.

## Global stop affordance §road:global-stop-affordance

Spec: §spec:emergency-stop.

Nice-to-have. The controller's hardware E-stop button (SLB, Carbide) is
the emergency stop; pulling power is the backstop. A software button
over the network is a non-safety convenience, not a safety device
(ISO 13850). Job abort (`SoftResetCommand`, §spec:program-execution) and
post-alarm recovery (§spec:alarm-management) already ship; the only
residual gap is a stop control available outside a running program.

### Always-available stop control §road:always-available-stop

Surface a global stop affordance that issues `SoftResetCommand` when no
program is running (jog, MDI, idle with queued motion), reusing the
existing abort path. `rove_ui`, `rove_application`. Closes section.

## Unified theming §road:unified-theming

Spec: §spec:theming.

### Open VSX theme browser §road:openvsx-theme-browser

Open VSX search, preview, download `.vsix`, extract to
`~/.rove/themes/`. Blocked — requires network access UI patterns and
license review. Closes section.

## CI pipeline efficiency §road:ci-pipeline-efficiency

Spec: §spec:ci-pipeline-architecture.

### CI merge queue §road:ci-merge-queue

Require a merge queue in the ruleset, so each change is tested on the
`main` it lands on. Blocked: requires an org-owned public repo.

## CD pipeline §road:cd-pipeline

Spec: §spec:cd-pipeline.

### CD macOS signing §road:cd-macos-signing

Apple Developer ID codesigning and notarization. Blocked — requires
Apple Developer account.

### Flatpak packaging §road:flatpak-packaging

Flatpak manifest and Flathub submission. Blocked — requires stable
release cadence.

## Package publishing — tech_vis §road:package-publishing-tech-vis

Spec: §spec:visualization-package-structure, §spec:package-structure.

### Adopt hosted tech_vis §road:adopt-hosted-tech-vis

Replace the `tech_vis` git dependency in root `pubspec.yaml`,
`cnc_scene_description`, and `gcode_core` with a hosted range on the
first pub.dev release. Blocked — requires that release.

## Package publishing — in-monorepo §road:package-publishing-in-monorepo

Spec: §spec:package-structure.

### Publish tool_geometry §road:publish-tool-geometry

Verify `dart pub publish --dry-run`. Publish. Prep done (LICENSE,
README, metadata).

### Publish grblhal_protocol §road:publish-grblhal-protocol

Same. Prep done.

### Publish gcode_core §road:publish-gcode-core

Publish after decoupling. Depends on §road:publish-grblhal-protocol.

## Unified G-code command model §road:unified-gcode-command

Spec: §spec:gcode-parser.

### Unified GCodeCommand hierarchy §road:unified-gcode-command-model

Sealed `GCodeCommand` hierarchy with `fileLineIndex`.
`GCodePath.executableCommands`. Touches `gcode_core`,
`cnc_machine_domain`, `rove_application`, `rove_ui`.

## Signals pilot §road:signals-pilot

Spec: §spec:state-management, §spec:memoized-derivations,
§spec:derived-state-ratchet.

### Effects write no signal §road:signals-effect-lint

Add a rule to the analyzer plugin (`packages/rove_analyzer_plugin`)
that refuses a write to a signal inside an `effect`, the
copy-kept-by-events shape the derived-state ratchet counts.
§spec:derived-state-ratchet.

### One projection on signals §road:signals-projection-pilot

Convert one view cubit that only projects other components' state, the
status bar's, to a signals `computed` that calls the same domain
derivation, with the blocs it reads exposed through an adapter. Keep it
only if the derived-state shape counts, `.rebuild-budget.json` and the
from-scratch equivalence test are no worse than the cubit's; otherwise
remove it. Infrastructure and the feature blocs stay as they are.
Depends on §road:signals-effect-lint. §spec:state-management,
§spec:memoized-derivations. Closes section.

**Verify:** Run the status bar's widget and equivalence tests against
the signals version: they pass unchanged. Compare the shape counts and
the rebuild budget with the cubit's, and state the result in the change
that keeps or removes the pilot.

## Camera front-bias §road:camera-front-bias

Spec: §spec:camera-front-bias.

### Fix camera front bias §road:fix-camera-front-bias

Fix auto-orbit so the camera defaults to and prefers the operator's
side, the profile's `machineFront`. Touches
`packages/rove_application/lib/src/services/camera_control_service.dart`.
The initial pose and the `_randomizeAnimationRanges` window already
center on the front. In
`_createAnimationCycleFromPosition` (the idle-timeout re-entry
path), drift the new oscillation window's center toward the front
azimuth instead of centering on the operator's last manual azimuth
— bias the center by a fraction per re-entry so the camera reaches
the front over several cycles rather than a single hard swing. Do
not constrain manual mode azimuth. Lands ahead of and independent
of the §spec:camera-control refactor; the policy carries forward
into the cinematographer when that refactor lands.

**Verify:** Launch the app with no controller connected. Confirm
the initial 3D view shows the machine envelope from the operator's
side (−Y looking toward +Y) with the front of the work area facing
the camera. Wait through several auto-orbit cycles and confirm the
camera never crosses behind the machine. Drag-orbit the camera
manually to the back of the machine (positive-Y side); confirm the
drag is unconstrained and the back view holds while the operator
is interacting. Stop interacting and wait through the 8-second
idle timeout; confirm the auto-orbit resumes from the back side
and progressively drifts toward the front over multiple cycles
rather than snapping or hard-swinging in one transition.

## Camera control refactor §road:camera-control-refactor

Spec: §spec:camera-control, §spec:subject-framing,
§spec:camera-target-responsiveness.

### Camera rig repository §road:camera-rig-repository

Move `camera_rig` to its own repository and consume it as a git
dependency, as `tech_vis` is consumed. Check first that nothing in the
package names a CNC concept. Requires a maintainer to create the
repository. Closes section.

**Verify:** Drag with the secondary button: the look-at point moves
with the pointer. Let go and wait 8 s: the view drifts back to the tool.
Run a program with fine detail and long fast cuts: the camera moves in
for the detail and backs out for the long cuts, without pulsing at each
change. Build and test `camera_rig` with no other monorepo package
present.

## Program library & Explorer §road:program-library-explorer

Spec: §spec:program-library, §spec:linuxcnc-program-execution.

Converges file management on a single Explorer pane backed by a
per-backend program directory: grblHAL browses an operator folder
persisted on the profile; LinuxCNC browses the controller's `nc_files`
and fetches selected bytes over the HTTP data-plane. Reshapes the
LinuxCNC program-execution primary path from upload-then-run to
browse-and-fetch; the `PUT` upload plumbing stays as a secondary
"add a file" convenience.

The profile field, bridge `GET` list/fetch routes, the directory-backed
program-source seam, and the Explorer pane have shipped. The remaining
subsections are deferred to later batches.

### Program folder guidance rung §road:program-folder-guidance-rung

Wire guidance rung 8 "Program folder set" (§spec:guidance) — surfaced on
grblHAL when `programDirectory` is null with an "Open Folder" action,
auto-satisfied on LinuxCNC whose root resolves from the controller.
`rove_application`. The `programDirectory` profile field it reads has
shipped. Closes section.

**Verify:** [grblHAL] Open Settings → Machine Profile with no program
directory set — the Explorer shows an "Open Folder" placeholder and a
guidance UserTask "Program folder set" appears. Choose a folder
containing `.nc`/`.gcode` files — the Explorer lists them, the guidance
task clears, and the folder persists across an app restart. Select a
file — it renders in the 3D view and overlay; run it — it streams as
before.

## LinuxCNC sim config consumption §road:linuxcnc-sim-config-consumption

Spec: §spec:sim-development-loop.

### Consume the machine sim config §road:consume-machine-sim-config

Replace the hand-written sim config
(`conformance_ci/sim_machine.inc`) by consuming a sim variant of the
reference machine's own config at a pinned ref
(§spec:sim-development-loop). Blocked — requires the machine config to
grow that variant (user action).

**Verify:** The conformance and dev-mode sims boot from the pinned
config; `sim_machine.inc` is gone; bumping the pin is a one-line
change.

## Sidebar view-stack refinements §road:sidebar-view-stack-refinements

Spec: §spec:sidebar-section-context.

### Hug-content pane sizing §road:view-stack-content-sizing

Adopt a workbench_shell "hug-content-until-overflow" pane-sizing mode so
short view panes (e.g. Homing) size to their content instead of
stretching to an even apportioned height, removing sidebar whitespace —
touches the sidebar layout in `packages/rove_ui/lib/src/layouts/`
(§spec:sidebar-section-context). Blocked — requires the upstream
workbench_shell sizing mode. Unblocked when workbench_shell ships
content-sized panes.

**Verify:** With Workpiece Setup active and all panes expanded, short
panes size to their content with no trailing whitespace; the stack
scrolls only when total content exceeds the sidebar.

## G-code validation optimizations §road:gcode-validation-optimizations

Spec: §spec:controller-interpreter-validation.

Deferred — optimizations of validate-on-load, scoped when load latency or
library size warrants. Build on the landed `validate` command
(§spec:controller-interpreter-validation).

### Memoize validation by hash §road:validate-memoize

Cache validation results keyed on a hash of the file and the tool table
plus parameters, so an unchanged file skips re-interpretation and a
tool-table edit invalidates. `rove_application` + `bridge/linuxcnc_ws`.
§spec:controller-interpreter-validation.

### Background library validation §road:validate-library-sweep

Validate the `nc_files` library through the controller interpreter during
idle and surface per-file pass/fail status in the program library.
`bridge/linuxcnc_ws` + `rove_ui`. §spec:controller-interpreter-validation,
§spec:program-library. Depends on §road:validate-memoize. Closes section.

**Verify:** With several programs in `nc_files` (one referencing an absent
tool), the program library shows a pass mark on the valid files and a fail
mark on the bad one without the operator selecting them; the marks update
after a tool-table edit.

## LinuxCNC render fidelity §road:linuxcnc-render-fidelity

Spec: §spec:linuxcnc-render-fidelity.

Deferred — through-cut CAM work does not exercise these, and validation
guards correctness regardless of render fidelity. Unblocked when
controller-specific or multi-tool programs become a target use case.

### Render controller path IR §road:glcanon-ir-render

For programs Rove's parser cannot faithfully reproduce (O-word
subroutines, remaps, expressions), render the controller's interpreted
path instead of Rove's parse. `bridge/linuxcnc_ws` + `rove_ui`.
§spec:linuxcnc-render-fidelity. Builds on the landed controller-
interpreter path (§spec:controller-interpreter-validation).

### Tool-length-accurate rendering §road:tlo-render

Apply tool-length offsets so the rendered path matches the controller's
tool-shifted path for multi-tool jobs. `rove_ui`.
§spec:linuxcnc-render-fidelity. Closes section.

**Verify:** Loading a multi-tool program with differing tool lengths
renders each tool's path at its offset Z, matching the native backplot; a
subroutine-driven program renders the path the controller will execute.

## LinuxCNC bridge deployment §road:linuxcnc-bridge-deployment

Spec: §spec:linuxcnc-display-supplant.

Makes `[DISPLAY] = rove` the production runtime on an arbitrary LinuxCNC
install. The sim already runs the bridge as the sole `[DISPLAY]`
(`conformance_ci/sim_dev.ini`); production adds the reliability bar that
owning the session imposes and the install path arbitrary hosts need.
Distribution is a Debian package (LinuxCNC's own platform), not PyPI: the
`linuxcnc` binding is a non-redistributable system extension and only apt
can express the host-LinuxCNC version dependency
(§spec:linuxcnc-display-supplant). The from-source venv path (README)
remains for development.

### Display process hardening §road:display-process-hardening

As `[DISPLAY]` the bridge owns the session: its exit tears the stack down.
Guarantee no unhandled fault escapes the serve loop, rebind NML across
transient errors, and propagate a clean exit code on shutdown. Prerequisite
for `[DISPLAY]` on hardware an operator cuts on; `[APPLICATIONS]`
(crash-survivable, alongside) is the pre-hardening posture.
`bridge/linuxcnc_ws`.

### LinuxCNC version-skew negotiation §road:version-skew-negotiation

On connect, reject or warn when the bridge's host `linuxcnc_version`
mismatches what the client expects. The hello already carries the field
(protocol-version skew already fails at handshake, §spec:wire-protocol);
this adds the binding-version dimension so a mismatched install fails
loudly instead of misbehaving. `bridge/linuxcnc_ws` + `rove_application`.
Prerequisite for inviting arbitrary installs.

### Debian package §road:bridge-deb-package

Build a `.deb` that `Depends:` on the LinuxCNC package (resolving the
binding-version coupling at install time), bundles the bridge's Python
dependencies (Debian's protobuf is too old to satisfy the pin), installs
the daemon, and writes the `[DISPLAY]` (or `[APPLICATIONS]`) INI stanza in
postinst. Replaces the manual venv+pip README steps for operators; the
from-source venv path stays for development. Built via dh-virtualenv or an
equivalent venv-in-deb tool. Deferred until an external operator install
appears. Depends on §road:display-process-hardening,
§road:version-skew-negotiation. Closes section.

**Verify:** On a clean LinuxCNC host, installing the `.deb` pulls the
LinuxCNC dependency, produces a working `[DISPLAY] = rove` config, and
LinuxCNC boots with the bridge as its display and Rove connects. Kill the
bridge process mid-session — it
restarts, or LinuxCNC tears down cleanly with a diagnosable exit, rather
than hanging. Point a mismatched-version Rove at the bridge — the
connection is refused with a version message, not a silent malfunction.

## Execution-time estimate fidelity §road:execution-time-estimate-fidelity

Spec: §spec:execution-time-estimation.

The Current Job ETA models motion time at programmed feeds only. Each
workstream below closes a known under- or over-estimation source. All
build on the `ExecutionTimeProfile` already produced at job start.

### Override-aware remaining time §road:override-aware-remaining

Scale remaining time by the live feed and rapid overrides the operator
dials in-cut. The base estimate assumes 100%; a job run at 50% feed
takes ~2× as long. Both backends already report current overrides in
status (grbl `Ov:`, LinuxCNC `feedrate`/`rapidrate`), so this is a
display-time scaling, not new data. Feed and rapid scale different
segment classes, so apply them per class, not as one factor.
`rove_application`.

### Per-segment remaining time §road:per-segment-remaining

Replace fraction-of-total with the profile's cumulative-time table so a
job that is slow at the end reads accurately mid-run. Blocked on
aligning the file-line cursor to the motion-command index the table uses
(`commandToMotionIndex` exists but its motion counting must be proven
equal to the parser's). Depends on §road:override-aware-remaining (both
touch the same getter). `rove_application`.

### Acceleration modeling §road:acceleration-modeling

Model accel/decel ramps instead of assuming instantaneous feed. Removes
the documented 5–15% short-segment underestimate; needs per-axis
acceleration (grbl `$120-$122`; absent on LinuxCNC status, available
from the INI). `rove_domain` estimator.

### Tool-change dwell §road:toolchange-dwell

Add M6 dwell to the estimate. Manual changes pause indefinitely
(un-estimable — exclude and annotate); automatic changes add a probe
cycle whose time is derivable. Depends on the deferred M6 surface
(§spec:linuxcnc-program-execution). `rove_application`. Closes section.

**Verify:** Run a job at 50% feed override — remaining time roughly
doubles versus 100%. Run a program that is dense (slow) only in its final
third — mid-run remaining tracks the real slowdown rather than a linear
projection. On a short-segment program, the estimate lands within a few
percent of wall-clock rather than 5–15% under.

## Projections and events §road:projections-and-events

Spec: §spec:derived-state, §spec:derived-state-ratchet,
§spec:event-journal, §spec:user-tasks, §spec:notification-center,
§spec:program-execution.

### Event task content §road:event-task-content

Offer *Run from here* on a run outcome that names a line, beside its Show
line, in its task and its History entry: it takes that line as the
explicit start of a run. Depends on §road:resume-from-line.
§spec:user-tasks, §spec:event-journal. Closes section.

**Verify:** Run a program to completion: History reports when it
completed, the alert sounds while the window is behind another, and the
run panel shows no line, with Start running from the top. Stop a run
partway: its task names the line it stopped at and offers *Run from here*, and the panel shows no line. Acknowledge the task: it
leaves Tasks and stays in History. Disconnect from LinuxCNC during a run
and reconnect after it ends: the outcome event states no duration. Let
homing run past its time and then finish: the timeout task clears once
the machine reports homed. Jog against a limit several times: one task
shows the count. On a long move, Progress and Remaining advance between
line reports. The shape counts sit at or below their baseline, and
`tools/ci/lint.sh` passes.

## Frame timing ratchet §road:frame-timing-ratchet

### GPU timing gate §road:gpu-timing-gate

Run `tools/frame-timing.sh` on a dedicated GPU machine in CI and fail
when a figure in its `summary.json` exceeds a committed baseline by
more than the tolerance. Blocked: no self-hosted runner with a GPU
is registered. Unblocked when one is. §spec:frame-budget-ratchet.
Closes section.

**Verify:** Trigger the timing workflow on the GPU runner: it posts
the percentile figures and passes against the baseline. Add a
deliberate per-frame stall on a scratch branch: the workflow fails and
names the figure that regressed.

## Screen-space line renderer §road:screen-space-line-renderer

### Native-safe render target capture §road:native-safe-capture

Pause Thermion's render loop around `capture()` on native builds, as
the web build already does, in the pinned Thermion fork, and bump the
`thermion_dart` pin. §spec:screen-space-line-renderer.

### In-app line capture §road:line-pixel-test

Compare an in-app capture of the render target with a screenshot at
named display scales to report `s`, alongside `tech_lines`' headless
pixel test. Depends on §road:native-safe-capture.
§spec:screen-space-line-renderer.

### Present scale §road:line-present-scale

Report the present scale from the Thermion fork on Linux and macOS and
pass it to `tech_lines` through `setPresentScale`, and snap the 3D view
to whole physical pixels on Windows. §spec:screen-space-line-renderer.

### Linux fractional-scale presentation §road:linux-fractional-scale-presentation

Drop the Linux resample handling once Flutter's Linux embedder presents
at the compositor's fractional scale, so the present scale is 1 there
too. Blocked — Flutter's Linux embedder renders at GTK's integer scale.
Unblocked when a stable Flutter release presents at the fractional
scale. Depends on §road:line-present-scale.
§spec:screen-space-line-renderer. Closes section.

**Verify:** On Windows at 125 % and on macOS in its default mode, open
a program and orbit the 3D view slowly: toolpath, grid and dimension
lines hold a steady width with no shimmer, hairlines fade rather than
break up, and a line on a model face shows no stipple. The in-app
capture matches the screenshot on both. On Linux at a 1.25 output scale,
thin lines shimmer visibly less than before, and the comparison reports
`s = 0.625`.

## Homing switches in the sims §road:sim-homing-switches

Spec: §spec:backend-agnostic-journeys, §spec:sim-development-loop.

### LinuxCNC sim homing switches §road:linuxcnc-sim-homing-switches

Home the LinuxCNC sim through simulated home switches with a non-zero
search velocity (`bridge/linuxcnc_ws/conformance_ci/sim_yyxz.hal`,
`sim_machine.inc`), declare `needs-homing-switches` for its target, and
adapt `linuxcnc_sim_test.dart`, which expects instant homing.
§spec:sim-development-loop.

### grblHAL sim limit switches §road:grblhal-sim-limit-switches

Add a patch in `sim/grblhal/patches/` that drives the simulator's limit
inputs from a per-axis switch position against counted motor steps,
seed real homing in `sim/grblhal/settings.txt`, and declare
`needs-homing-switches` for its target. Its homing cycles then home every
axis, which grblHAL bounds, so declare `needs-work-envelope` for it too.
§spec:simulator-journeys.
Closes section.

**Verify:** Run both sim jobs: the homing journeys run against both
sims and pass, and a homing request shows the machine homing before it
shows it homed.
