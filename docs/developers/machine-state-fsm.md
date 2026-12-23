# Machine State FSM, Job Control, and Tool Change Handling

Developer-facing walkthrough of the machine state machines and the M6
tool-change flow, cross-referenced to the source files that implement
them. Complements SPEC.md §spec:system-lifecycle (System Lifecycle), §spec:fsm-type-safety (FSM Type
Safety), and §spec:machine-state-abstraction (Machine State Abstraction).

This is a code map, not the spec. When code paths drift, read the
source — the file references here name the canonical location, but
specific line numbers and method bodies will rot over time.

## Machine Status FSM (grblHAL States)

**Source**: `packages/grblhal_protocol/lib/src/machine_status.dart`

`MachineStatus` enum, 13 states:

- `idle`: Ready for commands (`isReady=true`, `isActive=false`)
- `running`: Executing program (`isActive=true`)
- `paused`: Paused by feed hold (`isActive=false`)
- `jogging`: Manual jog in progress (`isActive=true`)
- `homing`: Homing sequence active (`isActive=true`)
- `hold`: Feed hold active, awaiting resume (`isActive=false`)
- `door`: Door open safety state (`isActive=false`)
- `tool`: M6 tool change pending — awaiting operator confirmation
  (`isActive=false`). **Key state for the M6 flow.**
- `check`: Check mode (`isReady=true`)
- `alarm`: Machine alarm (`hasError=true`)
- `error`: Machine error (`hasError=true`)
- `sleep`: Machine asleep (`isReady=false`)
- `unknown`: Unknown state

**Command access extension** (`MachineStatusCommandAccess`):

- `isCommandAccepting` returns true only for `idle`, `running`,
  `jogging`, `check`.
- `tool` rejects `$` commands (error:8) despite being non-error —
  grblHAL requires Idle for `$` access during a tool-change hold.

## System Lifecycle FSM (Two-Tier Hierarchical)

**Source**: `packages/cnc_machine_domain/lib/src/entities/system_lifecycle.dart`

### Outer tier — `SystemPhase`

- `disconnected`: No connection.
- `connecting`: Transport handshake in progress.
- `initializing`: grblHAL detected, init sequence running.
- `operational`: Controller initialized and streaming.

### Inner tier — `ModeClassification` (only meaningful while operational)

```dart
enum ModeClassification {
  featureReady,    // Idle, Check — features can activate
  featureActive,   // Run, Jog, Hold, Tool — feature FSM is driving
  restricted,      // Home, Alarm, Door, Sleep, Unknown, Error, Paused
}
```

Machine modes map as:

- **featureReady**: Idle, Check
- **featureActive**: Run, Jog, Hold, Tool
- **restricted**: Home, Alarm, Door, Sleep, Unknown, Error, Paused

Note: `alarm` is operational — the machine is reachable and
initialized, just locked for safety.

## Program Execution FSM

**Source**: `packages/rove_application/lib/src/blocs/program_execution/`

### States

- `ProgramExecutionInitial`
- `ProgramExecutionIdle`: Ready to start.
- `ProgramExecutionStarting`: Transition to running.
- `ProgramExecutionRunning`: carries a `toolChangePending: bool`
  field — true when the machine has entered the `tool` state and
  is waiting on operator confirmation.
- `ProgramExecutionPaused`: Feed hold active.
- `ProgramExecutionStopping`: Transition to stopped.
- `ProgramExecutionStopped`: Operator stopped the program.
- `ProgramExecutionCompleted`: Program finished.
- `ProgramExecutionError`: Alarm fired during execution.

### Tool-change events

- `ProgramExecutionToolChangeConfirmed`: Operator confirms the tool
  change; the BLoC sends cycle start to resume.

### Valid transitions

Validated by `isValidTransition()`:

```
Initial    → Idle | Starting
Idle       → Starting
Starting   → Running
Running    → Running | Paused | Stopping | Completed | Error
Paused     → Running | Stopping | Error
Stopping   → Stopped
Stopped    → Idle
Completed  → Idle
Error      → Idle
```

## Job Control UI

**Source**: `packages/rove_ui/lib/src/widgets/sidebars/run_job.dart`

### Job controls

- **Start/Resume**: starts the job when idle, resumes when paused.
  Enabled when a job is selected, the machine is operational, and
  status is idle.
- **Pause**: sends feed hold (`GrblFeedHoldCommand`). Enabled only
  during running.
- **Stop**: sends soft reset. Enabled during running or paused.
- **Reset**: clears execution state back to idle. Enabled after
  completion or error.

### Feed-hold overlay

**Source**: `packages/rove_ui/lib/src/widgets/feed_hold_overlay.dart`

Bottom-right visual button with three states:

- **Grey** (disabled): file loaded, not executing.
- **Orange**: executing — tap to feed hold (pause).
- **Green**: paused — tap to resume (cycle start).

Also appears in start/resume contexts.

## M6 Tool Change Handling

**Source**: `packages/rove_application/lib/src/blocs/program_execution/program_execution_bloc.dart`

### Detection

When the machine enters `tool`, the BLoC pauses streaming and sets
`toolChangePending = true`:

```dart
if (event.status == MachineStatus.tool) {
  _log.info('Machine entered Tool state — pausing streaming for M6');
  _programExecutionUseCase.pauseStreaming();
  _emitValidated(
    emit,
    currentState.copyWith(
      toolChangePending: true,
      lastUpdate: DateTime.now(),
    ),
  );
  return;
}
```

### Confirmation and resume

The `ProgramExecutionToolChangeConfirmed` event sends cycle start via
`resumeProgram()`:

```dart
Future<void> _onToolChangeConfirmed(
  ProgramExecutionToolChangeConfirmed event,
  Emitter<ProgramExecutionState> emit,
) async {
  _log.info('Tool change confirmed — sending cycle start and resuming');

  // pauseStreaming() has already paused the send loop.
  // Send cycle start (0x7E) via resumeProgram(), which calls
  // resumeStreaming() afterwards.
  final result = await _programExecutionUseCase.resumeProgram();
}
```

grblHAL exits the `tool` state on cycle start and resumes command
processing.

### Transition summary

```
Running (toolChangePending = false)
  ↓  M6 executed; machine enters Tool state
Running (toolChangePending = true)
  ↓  UI displays tool-change prompt
ProgramExecutionToolChangeConfirmed event
  ↓  BLoC sends cycle start via resumeProgram()
Running (toolChangePending = false)
  ↓  streaming resumes, execution continues
```

## Jogging FSM

**Source**: `packages/rove_application/lib/src/blocs/jogging/jogging_state.dart`

States:

- `JoggingDisabled`: the lifecycle is not operational.
- `JoggingReady`: ready with settings.
- `JoggingActive`: a jog is being sent, or the link's record shows one
  in motion.

The state is derived from the lifecycle and `JogActivity`, the first
state included. Every state carries the operator's jog settings.

Jogging is enabled only when `_canJog()` is true — i.e.
`modeClassification == featureReady`. Jogging is disabled during Run,
Tool state, Hold, and any other non-`featureReady` mode.

**Source**: `packages/rove_application/lib/src/blocs/jogging/jogging_bloc.dart`

Jog button state is derived from
`SystemLifecycleOperational.modeClassification`.

## Control Enablement Rules

All control enabling is driven by `SystemLifecycleCubit` state:

- Only `SystemLifecycleOperational` carries machine-mode info.
- Feature BLoCs check `modeClassification` to validate operations.
- The UI derives button states from BLoC state, never directly from
  lifecycle.

Example from `run_job.dart`:

```dart
final isMachineIdle =
    isOperational && lifecycle.machineStatus == MachineStatus.idle;
final canStartWithLifecycle = isMachineIdle && controlStates.canStart;
```

Tool-change confirmation is implicit in
`ProgramExecutionRunning.toolChangePending`.
