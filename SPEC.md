# Rove Specification

A Flutter/Dart CNC controller for grblHAL and LinuxCNC machines with
high-performance 3D visualization and real-time machine communication.

---

## Problem Statement §spec:problem-statement

*Status: complete*

Desktop CNC users lack a modern, safe, cross-platform G-code sender that
combines low-latency machine control with high-quality 3D toolpath
visualization. Existing senders (gSender, CNCjs, UGS) are either
Electron-based with performance limitations, platform-locked, or lack
safety-first design for hobbyist operators who risk damaging machines
through unfamiliarity.

The gap extends to LinuxCNC: its native GUIs (AXIS, GMOCCAPY,
QtDragon) are local desktop applications, and remote operation means
desktop streaming — pixels, not machine state. Rove serves both
controller families (§spec:linuxcnc-backend); grblHAL support continues unchanged.
(REQUIREMENTS §req:problem-statement.)

---

## Target Users §spec:target-users

*Status: not started*

**Brenda (beginner hobbyist)**: Just purchased a first CNC machine. Needs
step-by-step guidance, fears crashing the machine during manual
operations.

**Mark (experienced maker)**: Years of CNC experience. Needs fast,
reliable software that stays out of the way. Values efficiency over
hand-holding.

The system serves both by providing an adaptive interface: detailed
guidance for beginners that progressively streamlines as competency grows.

---

## Platform Scope §spec:platform-scope

*Status: in progress*

The system targets macOS, iOS, Linux, Windows, and Android. There is no
web build. WebSocket connections from a browser trigger cross-site
scripting restrictions that prevent reliable communication with CNC
controllers.

The primary development target is the 2024 iPad Pro M4. Desktop platforms
are equally supported.

**Why Flutter/Dart**: Developer expertise advantage over React/Redux
alternatives. Native performance guarantees 120fps rendering and
sub-20ms control latency. BLoC state management aligns with real-time
event-driven CNC control.

---

## Architecture §spec:architecture

*Status: in progress*

### Layered Design §spec:layered-design

*Status: in progress*

The system follows Domain-Driven Design with Clean Architecture:

```text
UI (Flutter widgets)
    ↓ depends on
Presentation (view models)
    ↓ depends on
Application (policy functions, state-owning BLoCs and Cubits, Use Cases, Services)
    ↓ depends on
Domain (Entities, Value Objects, Domain Services, Repository interfaces)
    ↑ implemented by
Infrastructure (Repository impls, WebSocket adapters, Rendering backends)
```

Outer layers depend on inner layers. Infrastructure implements domain
interfaces. The domain layer contains no framework dependencies.

**Flutter boundary**: the domain packages, `rove_application` and
`rove_presentation` shall not import Flutter or `dart:io`; CI fails a
build that does (`DOMAIN_PKGS` in `tools/ci/_helpers.sh`). Flutter
belongs to `rove_ui`, `rove_rendering` and the app shell. `package:bloc`
is plain Dart, so a BLoC or Cubit may sit on either side of the line.

**Placement**: code lands by what it does.

- A decision shall be a pure function of the facts it reads, returning
  a verdict: `HomingPolicy.next`, `ProgramExecutionPolicy.startAvailable`,
  `composeMachineDefinition`. Tests call it directly.
- State that must be held (a controller fact, a memoized derivation, an
  attempt in progress) shall live in a BLoC or Cubit in
  `rove_application`, which computes its next state by calling the
  decisions.
- An effect (a command sent, a timeout started, a task handed over)
  shall run in the holder or in a use case, acting on a decision's
  verdict.
- A view model shall live in `rove_presentation`. A view model combines
  several owners for one view, or holds state only the UI has, such as
  which section is visible. `rove_application` shall not import
  `rove_presentation`.
- `rove_ui` shall read the application owner directly when there is
  nothing to combine or shape.

*Why*: a decision is testable when it is a function, whichever package
holds it, so placement serves reading and ownership rather than test
reach. A presentation cubit that only mirrors an application owner was
rejected: it duplicates the owner's state and stream and adds a hop
between the owner and the UI. Moving the state owners out of BLoC and
Cubit was rejected too: each needed a hand-rolled stream, equality
check and disposal that re-implement Cubit, and the timing of one such
stream broke tests that Cubit's emit had kept correct.

**Known boundary deviations**: none remain. Each was a crossing
that has since been closed:

1. ~~Presentation → Infrastructure~~: Resolved. `rove_ui` does not
   depend on `rove_infrastructure`. The visualizer takes its rendering
   backend as a `CncSceneRendererBackend` and its theme as a
   `CncSceneTheme`, both provided by the app shell. The Output panel
   reads the log through the `LogBuffer` port. The app shell, as the
   composition root, is the only place that names the Thermion
   backend, the visualizer theme factory, and the logging service.

2. ~~Application carries Flutter widget types~~: Resolved.
   `SlotId`, `SlotRegistry`, `SidebarSlot`, and `SidebarZone` are
   rove-owned and live in `rove_ui`. `rove_application` carries no slot
   type and does not depend on `workbench_shell`; the open shell's
   composition root (`lib/di/injection.dart`) binds the empty registry,
   following the edition-differing pattern (§spec:route-construction-service).
   This reverses an earlier move that parked these types in
   `workbench_shell`: the chrome never consumed them, so they stranded
   unused machinery in a generic library and forced `rove_application`
   to depend on the chrome for a type it only registered. Owning the
   registry in `rove_ui` also unblocked the `workbench_shell` 0.2.x
   upgrade, which dropped the rove-specific slot ids.

3. ~~Application exposes protocol types~~: Resolved.
   `MachineMessageDistributor` now maps all protocol Result types to
   domain event types (`cnc_machine_domain`) at the distributor
   boundary. All six application-layer cubits consume domain-typed
   streams; none import `grblhal_protocol` directly.

**Deferred application-layer debt**: An audit of `rove_application`
identified layering smells beyond those already on the roadmap.
Documented here so the context survives across sessions:

- State holders in `rove_application` still make decisions inline and
  shape state for views. Each holder is split by the placement rule
  above, member by member: a decision becomes a function, shaping moves
  to `rove_presentation`, and the holder keeps its state and effects.

- Workflow-coordinator BLoCs (notably `ProfileManagementBloc`) carry
  constructor side effects, kept-for-symmetry repository subscriptions,
  and direct reach into `SceneManager`. Shrink opportunistically when
  a BLoC fights a feature change; do not refactor speculatively.

- Cross-BLoC subscription density inside `rove_application` forms an
  ad-hoc event graph with hidden ordering dependencies. Cost surfaces
  as testing pain, not runtime defects. Address per-feature.

**Scene coordination**: `SceneManager` coordinates the 3D scene and
holds no cubit or bloc. Three collaborators carry what it used to
conflate:

- One `SceneInputContributor` per input source owns that source's
  subscription and translates each state change into a typed
  `ScenePatch`. A patch carries values, never the source's state
  object.
- `SceneManager` applies patches to the scene configuration and
  decides which categories to recompose, through the `SceneComposer`
  factories.
- `SceneRendererPush` owns the rendering backend handle and the
  per-category replay cache.

Values the coordinator reads on demand, outside any patch, come
through `SceneSnapshots`. Contributors attach in a fixed order, which
fixes the order in which changes from the same tick apply.

**Domain rendering semantics**: The domain describes *what* to render
(axis labels, rapid moves, feed moves, tool paths) using semantic types
and enums. It does not specify *how* things look. Visual properties
(colors, text styles, line widths) are resolved by the infrastructure
rendering layer, which consults the Flutter theme to maintain
look-and-feel consistency with the host application. This keeps the
domain free of Flutter framework types (`Color`, `TextStyle`, `Widget`,
`Canvas`) while allowing the visualizer theme to inherit from Flutter's
Material/Cupertino theming system.

**Why DDD + Clean Architecture**: The system manages complex real-time
state (machine position, alarm conditions, G-code execution progress)
across multiple subsystems (communication, rendering, file management).
Layered architecture isolates business rules from framework concerns,
enabling independent testing and safe incremental modernization.

**Why Strangler Fig migration**: The original monolithic BLoCs grew
unwieldy as features accrued. Rather than a risky rewrite, legacy BLoCs
are gradually replaced with focused domain-aligned components. Legacy
and modern code coexist during migration.

**Logging contract**: Domain code logs through `package:logging` `Logger`
instances. Each service creates a named logger
(`final _log = Logger('ServiceName')`). Infrastructure configures the
root listener — ring buffer, DevTools routing, console output — via
`Logger.root.onRecord.listen(...)`. The root listener shall produce
exactly one console line per log record. Value objects must not log (they
are side-effect-free). This keeps the dependency arrow inward: domain
depends on a pure Dart package, not on infrastructure.

**Module isolation**: Each architectural module (domain services, value
objects, protocol parsers) maintains strict interface boundaries and
minimal dependencies. The enforcement criterion is package-extraction
readiness: any module that *could* be published as a standalone Dart
package (depending only on `package:logging`, `package:equatable`, and
similar pure Dart packages — never on Flutter, infrastructure, or
application layers) is verified loosely coupled. This discipline yields:

- Clear API surfaces between modules
- Independent development and testing without full-app context
- Reduced merge contention across concurrent workstreams
- Safe incremental replacement of any module without cascading changes
- Parallel agent development — isolated packages scope each work unit to
  a single directory with its own tests, eliminating cross-cutting
  conflicts and reducing context requirements

The extraction mechanism is Dart's monorepo `packages/` convention. Each
extracted module lives in `packages/<name>/` with its own `pubspec.yaml`,
`lib/`, and `test/`. The root app depends on extracted packages via
`path:` references. The domain layer is the first extraction target;
infrastructure modules follow as their interfaces stabilize.

### State Management §spec:state-management

*Status: in progress*

The system uses BLoC for complex event-driven workflows (communication,
jogging, program execution) and Cubits for simple reactive state
(machine coordinates, connection status, machine configuration).

State management targets 120Hz+ update rates. Machine status reports
arrive at 125Hz (8ms intervals). The UI must reflect position changes
within 20ms of receipt.

**Why BLoC**: Predictable event-driven state transitions suit CNC control
where every state change must be auditable. Separates machine state
(from controller) from application state (local settings). Rejected
alternatives: Provider/ChangeNotifier lacks structure for
high-frequency event streams, Riverpod imposed a different mental
model with a then-smaller ecosystem, and GetX's all-in-one opinions
conflict with the layered architecture.

**UI state derivation**: UI controls derive enabled/disabled state
exclusively from FSMs, never from lower-level sources (transport
streams, connection services). `SystemLifecycleCubit` is the single
source for "is the machine reachable and what mode is it in." Feature
BLoCs (`JoggingBloc`, `HomingBloc`, `ProgramRunBloc`) are the
single source for feature-specific state. The UI never re-derives
these answers from infrastructure.

**Command emission**: Two patterns coexist depending on whether the
operation has lifecycle state:

- *Lifecycle operations* (connection, homing, jogging, program
  execution): the UI dispatches events to the feature BLoC. The BLoC
  validates preconditions against `SystemLifecycleCubit`, executes via
  a use case, and manages state transitions. The BLoC is the command
  path. Connection is a lifecycle operation because it progresses
  through multiple observable phases (TCP, probing, verifying access)
  with distinct failure modes at each step (§spec:connection-lifecycle).
- *Stateless commands* (set work zero, switch WCS, send G-code): the
  UI calls the domain service directly. The FSMs update reactively
  when underlying state changes. No BLoC mediates because the
  operation is atomic.

**Why this split**: `SystemLifecycleCubit` is a derived state machine —
it observes connection, machine state, and initialization, then emits
a composite phase. It does not control the transport. Feature BLoCs
are command mediators — they own multi-step operation lifecycles. The
UI reads both for enablement but only routes commands through feature
BLoCs when the operation has state to manage.

### Dependency Injection §spec:dependency-injection

*Status: complete*

The system uses `injectable` + `GetIt` for service registration. Widget
code accesses dependencies via `context.read<T>()`. Non-widget code uses
`GetIt<T>()`.

Heavy services (rendering backends) use lazy singleton registration.
Code-generated configuration via `build_runner`.

**Export control**: Each extracted package controls its public API via
barrel files (`lib/<package_name>.dart`). Internal types — cubits,
services, and repositories that consumers must not depend on directly —
are excluded from barrel exports. Presentation code cannot import
`package:<name>/src/...` paths (enforced by `package:lints`
`avoid_relative_lib_imports` and Dart's implicit `src/` privacy
convention). This makes layering violations compile-time errors rather
than review-time conventions.

**Why barrel files over DI scoping**: Dart's package export mechanism
is zero-cost, requires no runtime changes, and leverages existing
tooling (`dart analyze` flags `src/` imports). DI scoping (`GetIt`
named scopes) would achieve similar isolation at runtime but adds
registration complexity and is invisible to static analysis.

**Enforcement boundary**: `SystemLifecycleCubit` and feature BLoCs
(`JoggingBloc`, `HomingBloc`, `ProgramRunBloc`, etc.) are
exported. Internal data sources (`MachineStateCubit`, `ConnectionBloc`,
`MachineInitializationService`) are not exported from
`rove_application`. They remain accessible within the package for DI
wiring and constructor injection into `SystemLifecycleCubit`, but
external code (UI, infrastructure) cannot resolve them.

**Barrel structure**: `rove_application.dart` exports UI-facing blocs,
cubits, states, services, models, and slots. `di.dart` exports DI
modules for the composition root. `testing.dart` exports internal
types (connection bloc, use cases, internal services) for root-level
integration tests. Use cases and internal services are implementation
details consumed only within the package.

**DI module alignment**: Each DI module registers only types belonging
to its architectural layer:

| Module | Registers | Depends on |
|---|---|---|
| `InfrastructureModule` | Transport, protocol adapters, repository impls, streaming factory | Domain interfaces; `rove_application` barrel for scene/rendering types |
| `DomainModule` | Domain services, parsers, use cases | Domain interfaces (repos resolved from infrastructure at runtime) |
| `BlocModule` | BLoCs, Cubits, application services (message distribution, communication, initialization) | Domain services, use cases, repos |

The composition root (`lib/di/injection.dart`) discovers both modules
via `getIt.init()`. It does not register types itself — all types are
auto-registered by their owning module.

**Why module alignment matters**: When an infrastructure module imports
application-layer types for DI wiring, it forces the application barrel
to export those types — exactly the coupling that barrel exports prevent.
All registrations use `@lazySingleton`; GetIt resolves dependencies at
first access, not at registration time, so module init order does not
constrain which module registers which type.

**Cross-cutting dependency resolution**: When an infrastructure type
needs an application-layer dependency, neither package can import the
other. The system resolves this via dependency inversion through
domain-level abstractions: the domain package defines a provider
interface, the application layer implements it, and the infrastructure
layer consumes it. All three packages see the domain interface. The
application module registers its implementation against the domain
type; the infrastructure module resolves it at access time via GetIt.
No manual wiring in the composition root.

The canonical example is connection state. `CommunicationRepositoryImpl`
(infrastructure) needs connection state to guard commands and derive
status, but the connection FSM (`ConnectionBloc`) lives in the
application layer. A `ConnectionStateProvider` interface in
`cnc_machine_domain` — where `CncConnectionState` is already defined —
breaks the cycle: `ConnectionBloc` implements `ConnectionStateProvider`,
`BlocModule` registers it as both types, and `InfrastructureModule`
resolves `ConnectionStateProvider` when constructing
`CommunicationRepositoryImpl`.

**Why not a raw stream parameter**: The previous design injected
`Stream<CncConnectionState>` directly into `CommunicationRepositoryImpl`
via the composition root. This worked for a single app shell but broke
the opencore model (§spec:opencore-architecture): each app shell's composition root had to
duplicate the wiring, with no compile-time enforcement. A missing
registration produced a runtime `GetIt` resolution error in downstream
consumers (`MovementRepository`, `SettingsRepository`,
`CommandStreamingServiceFactory`, etc.) — a cascade failure far from the
root cause. The domain interface makes the contract explicit and the
registration automatic.

### System Lifecycle §spec:system-lifecycle

*Status: complete*

The system models its connection lifecycle as a two-tier hierarchical
state machine. The outer tier tracks the **system phase** — whether the
controller is reachable and reporting. The inner tier tracks the
**machine mode** — what the controller is doing right now. Machine mode
is only meaningful inside the `operational` phase.

```text
System Phase
├── disconnected        → no machine mode, all features disabled
├── connecting          → no machine mode, transport handshake in progress
├── initializing        → link open, first status report awaited, features gated
└── operational         → machine mode is authoritative
    │
    │  featureReady:
    ├── Idle            → jog, start job, probe, set work zero
    ├── Check           → jog (limited), cancel check mode
    │
    │  featureActive:
    ├── Run             → override feed/spindle, pause, stop
    ├── Hold            → resume, stop
    ├── Jog             → cancel jog
    ├── Tool            → confirm tool change
    │
    │  restricted:
    ├── Home            → wait for completion (position unreliable)
    ├── Alarm           → recovery actions only (Home/Unlock)
    ├── Door            → wait for door close
    └── Sleep           → wake (any command)
```

**Why two tiers, not two parallel axes**: Machine mode (Idle, Run,
Alarm, etc.) has no meaning before the controller reports it — no status
reports are streaming and the controller may not have identified itself.
Treating system phase and machine mode as independent parallel states
forces every consumer to guard against the combination "machine reports
Idle but the link is not up yet." A hierarchical model eliminates this:
machine mode exists only within `operational`.

**System phase definitions**:

| Phase | Entry condition | Exit condition |
|-------|----------------|----------------|
| `disconnected` | App start, or transport closed | User initiates connection |
| `connecting` | Transport handshake begins (WebSocket TCP + stream validation per §spec:connection-lifecycle) | First grblHAL response received, or timeout |
| `initializing` | Link open: the handshake identified the backend and verified the stream (§spec:connection-lifecycle). Status polling starts | First status report on this connection, completed initialization, or the readiness timeout |
| `operational` | The controller has reported its state; machine mode streaming | Transport lost or user disconnects |

**Readiness predicate**: The phase shall become `operational` when the
controller has reported its state on this connection. Status polling
shall start when the link opens and shall not wait for the backend's
initialization (§spec:protocol). Completed initialization also satisfies
the predicate, for a backend that is complete before its first report.
`operational` therefore states that position and machine mode are live.
It does not state that the controller's configuration is loaded.

A link that opens and then reports nothing shall become `operational`
when the readiness timeout (order of seconds) elapses. *Why*: staleness
is judged only while `operational` (§spec:status-report-watchdog), so
the timeout turns a silent link into a stale-transport task instead of
an initialization that never ends.

**Owed configuration**: A backend's initialization is complete when the
controller has answered its queries and reported its status. Until then
the configuration is *owed*. The owed state is a fact of the
connection's initialization, carried on `SystemLifecycleState`, and it
ends without a reconnect when the answers arrive.

Completion shall depend on the controller having answered, not on which
settings its answers held. For grblHAL the mark is the answer to the
build info query, the last line of the sequence, received while the
queries are out: the controller answers lines in order, so every query
before it was answered too. *Why*: a controller that omits a setting has
still said everything it will say. Waiting for a particular setting
would leave such a controller owing its configuration for the whole
session, with no program able to start.

The initialization shall tell the lifecycle of a change in its
completion or its wait from the handler of the message that caused it,
and the lifecycle reads both values then (§spec:derived-state). On an
idle controller the capability below is therefore granted with the
answer, within the time the controller takes to give it.

While the configuration is owed:

- The lifecycle shall withhold every capability whose safety check
  reads the configuration: `canRunProgram`, because a program is
  validated against the work envelope, and `canJog`, because a jog is
  clamped to it. Every consumer that asks gets one answer, and the
  start and jog controls are disabled. *Why*: the settings arrive one
  at a time, the axis rates before the axis travels, so a consumer that
  checks only for the value it reads would act in the interval between
  them. The rejected alternative, refusing at each gate alone, leaves
  the capability advertised while the gate refuses it, and a request
  issued on the capability is dropped.
- A start request shall be refused with a task that names the reason
  (§spec:program-execution). The machine's own readiness is judged
  first, so an alarm is reported as an alarm and not as missing
  settings.
- The readiness ladder shall not reach its ready rung, and shows that
  the settings are loading (§spec:guidance).
- A consumer of the configuration shall treat it as absent: it draws no
  work envelope, runs no envelope validation, refuses a jog whose rate
  or travel limit it cannot resolve, and raises no task about a setting
  it has not read. Each catches up when the configuration arrives.
- The queries for fixture offsets and modal state shall be owed when
  the link is operational and initialization is complete, whichever
  comes later, and sent when the controller is at rest
  (§spec:derived-state). *Why*: a controller that refuses the
  initialization queries refuses those too, so asking earlier draws an
  error.

**Status report mask**: Rove requires bits 0 to 8 of the grblHAL
status report mask (`$10`) and bit 10, the value 1535. Bits 0 to 8
carry the fields Rove reads: the position, the buffer (`Bf:`, the
receive capacity), the line number, feed and speed, the pins (`Pn:`),
the work offset (`WCO:`), the overrides, the probe, and the report on a
work offset change. Bit 10, the alarm substate, puts the alarm code in
every poll, which a poll otherwise omits (§spec:alarm-context). A mask
with more bits set holds.

**Configuration owed again**: Completion holds only while the mask is
known to hold. The initialization shall listen for as long as the link
is open, and the configuration shall be owed again on either of these:

| Event | Why the configuration no longer holds |
|---|---|
| The controller prints its start-up banner after completion | The mask is not known until it is read again |
| A read of the mask lacks a bit Rove requires | The features that read `Bf:`, `Pn:`, and `WCO:` act on fields the reports no longer carry |

- After a restart the mask alone shall be read. The settings shall not
  be dumped again, and the mask shall not be written unless a read
  shows it lacking. *Why*: grblHAL loads its `$` settings once, at
  power-up (`grbllib.c` calls `settings_init` before its reset loop),
  so a soft reset leaves them as they were. A setting written in the
  session is read back on its own (setting writes, below), and a
  restore of the defaults owes every setting. A power-up closes the
  network link, and the next connection initializes afresh.
- A mask that lacks a bit shall be written again and read back. Reads
  and rewrites together shall be tried at most three times, until a
  read shows the mask holds or the controller restarts, and each
  rewrite shall be logged. A read the controller does not answer within
  the answer timeout counts as a try.
- When the tries are used up, a condition task shall say which mask
  the controller reported, or that it did not answer, and that jogging
  and programs wait for `$10=1535`. Its action restarts the controller,
  which restores the tries.
- While the configuration is owed again, the lifecycle withholds the
  capabilities above, so jogging and program start wait for the read.
  A restart resets the modal state, the tool, the tool length offset,
  and possibly G92, so the stored positions, the G92 offset, the tool
  length offset, the tool, and the modal state the app holds shall be
  discarded, and asked for again when the controller settles.

*Why*: the rejected alternative, refreshing only at connect, leaves
every copy of a fact the restart reset in place for the rest of the
session, and a mask written once and never read drifts without notice
when another client or the operator changes it. The rejected
alternative of re-running the whole sequence after every restart costs
a settings dump after every stop of a sender-paced run, which ends with
a soft reset, for settings the reset cannot change.

**Setting writes**: A setting the app holds shall be read back from the
controller whenever a `$N=` line is answered, whatever sent it: the
configuration panel, the console, or a macro. The cache shall take the
value the read returns. A write the controller refuses therefore leaves
the cache holding the controller's value. *Why*: only the controller
knows what it stored. It may clamp, round, or refuse the value, and a
cache that took the written value would state a setting the controller
does not hold.

Completion does not promise a work envelope. A controller that answers
the queries and reports no travel limits is complete, and each consumer
of the envelope shall then treat it as unknown: a jog is refused
(§spec:jogging), and the program is left not validated rather than
reported as validated with no findings (§spec:pre-run-validation).

LinuxCNC learns its configuration from status snapshots, so its
initialization is complete at once and nothing is owed.

**Deferred initialization queries**: grblHAL does not answer the `$`
queries of its initialization sequence in every state. It refuses the
settings dump with error 8 while a cycle runs or holds, and a setting
write in every state but Idle, Alarm, E-stop, and Check. It answers the
metadata and build info queries in every state, a critical alarm
included. It stops reading lines while a hold, an open door, a tool
change, or a homing cycle suspends its main loop, and runs the lines it
was sent when that state ends. One rule covers every such state.

The queries are *in flight* from the moment they are sent until one of
these ends it:

| What ends the flight | Evidence |
|---|---|
| The sequence is answered | The answer to its last query arrives after a setting |
| The controller refused | The answer to its last query arrives with no setting before it |
| The controller restarted | Its start-up banner, which empties its line buffer |
| The controller did not answer | The answer timeout (order of seconds) elapses while the reported status accepts the queries |

- The queries shall be sent when the configuration is owed, none are in
  flight, the last reported status accepts them (Idle, Check, Alarm),
  and attempts remain. They shall not be sent in any other status. An
  emergency stop is reported as an alarm and accepts them too.
- A status that refuses the queries shall not end the flight. *Why*:
  the controller handles lines in order, so queries sent at rest are
  answered ahead of the motion that follows, and queries a suspended
  state left unread are answered when it ends. Sending them again on
  every change of status repeats the metadata dumps and a settings
  write for no gain.
- The answer timeout shall run only while the reported status accepts
  the queries, so queries left unread are not counted as unanswered.
- After a refusal the queries shall wait for a newer status report,
  because the one that prompted them was out of date.
- The queries shall be sent at most three times to a controller that
  reports an accepting status and does not answer. A refusing status or
  a controller restart restores every attempt. When the attempts are
  used up the configuration stays owed, and the timeout task's action
  restarts the controller, which begins a fresh set.
- Whether to send shall be derived from these facts on every status
  report and whenever one of them changes (§spec:derived-state).

While the last reported status refuses the queries and the
configuration is owed, the initialization shall hand over exactly one
condition task that names the reason (§spec:user-tasks). Every refusing
status has a task:

| Status | UserTask | Resolution |
|---|---|---|
| Run, Jog, Home | "Machine Settings Not Loaded": the machine is moving | Motion ends |
| Hold | "Machine is paused. Resume or stop to continue." | Cycle start or stop |
| Door | "Safety door open. Close door to continue." | Physical door close |
| Sleep | "Machine asleep. Wake to continue." | Any command wakes |
| Tool | "Tool change in progress." | Cycle start |

A machine in alarm loads its settings at connect, so its one task is the
machine-state alarm task (§spec:first-vertical-slice), the same task an
alarm raised later shows. The alarm keeps its restricted classification:
it withholds jogging and program start, and the position shows as
unreliable where the alarm code says so.

*Why* an alarm accepts the queries: grblHAL answers every one of them in
alarm, and an operator who connects to an alarmed machine recovers it
with the settings in hand. The rejected alternative, deferring the
queries until the alarm clears, adds a second alarm task beside the
first and leaves the travel limits unknown until the operator unlocks.

The operator resolves the state through normal workflow. The system
shall not clear an alarm, resume a hold, or stop a motion to obtain the
configuration.

*Why*: an operator who joins a moving machine most needs to see where
it is, so status comes first and the configuration follows when the
controller can give it. The rejected alternative, *gate until idle*,
holds the phase at `initializing` until the queries are answered. It
hides the position and mode for the length of the cut, and it starts
neither status polling nor the watchdog, so a link that dies during the
wait goes unreported.

*Why*: whether the controller answers is a property of the status it
reports, so one derivation serves a cut in progress and an alarm. The
rejected alternative, a list of command-blocked states, sends the
queries into a refusal in any state the list omits and leaves the
outcome to a timeout.

**Alarm is operational**: An alarmed machine is still reachable and
streaming status, whether or not its configuration is loaded. The DRO updates, the scene renders,
and UserTasks surface recovery actions. Alarm restricts which machine
operations are valid (no jogging, no job start) but does not degrade
the system to a non-operational phase. Tearing down the scene or
disabling the DRO during alarm would remove the operator's situational
awareness precisely when they need it most.

**Machine mode classification**: Within `operational`, machine modes
fall into three categories that determine what features and displays
are valid:

| Classification | Modes | Meaning |
|---|---|---|
| `featureReady` | Idle, Check | Feature FSMs (jogging, execution) can activate |
| `featureActive` | Run, Jog, Hold, Tool | A feature FSM is driving |
| `restricted` | Home, Alarm, Door, Sleep | Position unreliable or machine locked |

`ModeClassification` is a domain enum. `SystemLifecycle` exposes
structural accessors on the sealed base with non-operational defaults:

- `isOperational` — true only for `SystemLifecycleOperational`
- `machineStatus` / `modeClassification` / `alarmCode` — non-null
  only when operational
- `isPositionReliable` — false during Home, Alarm with position-lost
  codes (1, 3, 6–9, 11), and all pre-operational phases

The classification enum exists so novel consumers can switch on it
directly.

**Predicate ownership rule**: A predicate belongs on `SystemLifecycle`
only when multiple unrelated features need the same question answered
(e.g., `isPositionReliable` — used by DRO, visualizer, and jogging).
Single-consumer predicates belong in the consuming feature's BLoC,
derived via pattern-match on `SystemLifecycleOperational`. This
prevents `SystemLifecycle` from accumulating feature-specific knowledge.

**Consumer pattern**: Feature-level state machines (JoggingBloc,
ProgramRunBloc, SceneManager) consume the system lifecycle as a
single input signal rather than independently querying connection
status, initialization progress, and machine state. Each feature
pattern-matches on `SystemLifecycleOperational` and composes the
machine mode with its own internal state to determine valid operations:

- **JoggingBloc**: `_canJog()` — the `canJog` capability, which the
  lifecycle withholds while the configuration is owed
- **HomingBloc**: `_canHome()` — `machineStatus ∈ {Idle, Alarm}`
- **ProgramRunBloc**: `_canStartJob()` — the `canRunProgram`
  capability, which the lifecycle withholds while the configuration is
  owed
- **SceneManager**: `operational` → flush; not `operational` → clear
- **DRO**: `isPositionReliable` → show live coordinates;
  `operational` + `!isPositionReliable` → show "homing...";
  `initializing` → show "connecting"; `disconnected` → show placeholder

**Encapsulation enforcement**: `SystemLifecycleCubit` is the sole
public API for connection state, initialization progress, and machine
mode. It owns the full lifecycle: subscribes to `ConnectionBloc`
internally, drives `MachineInitializationService` start/stop, clears
dependent cubits on disconnect, and sends post-connect commands.
Internal data sources (`ConnectionBloc`, `MachineStateCubit`,
`MachineInitializationService`) are registered in DI for constructor
injection into `SystemLifecycleCubit` but are not exported from the
`rove_application` barrel. Feature BLoCs and UI resolve
`GetIt<SystemLifecycleCubit>()` for the composite signal.
`SystemLifecycleState` carries connection metadata (`profileName`,
`url`, `deviceInfo`) so consumers need not resolve connection-layer
types for any purpose.

**`AppIntegrationLayer`**: A thin provider shell in `rove_ui`. It
provides application services to the widget tree via
`RepositoryProvider` and `BlocProvider`, triggers initial BLoC setup
(e.g. `AlarmErrorMetadataCubit.initialize`), and hosts the layout
root. It does not
subscribe to streams, drive state transitions, or orchestrate
lifecycle events — that is `SystemLifecycleCubit`'s responsibility.

**Phase as a derived value**: The phase transition is a pure function
of the connection state, whether the controller has reported its state,
the initialization progress, the readiness timeout, and the current
phase (§spec:derived-state).
`SystemLifecycleCubit` gathers those facts, applies the function, and
performs the side effects of a transition. It decides nothing itself, so
every path into a phase runs the same entry effects.

**What this is not**: The system lifecycle does not model feature-level
state (jogging phases, execution progress, scene categories). It
answers one question: "is the machine reachable, is its configuration
loaded, and what mode is it in?" Feature BLoCs answer their own questions about what
operations are valid given that answer.

### Derived State §spec:derived-state

*Status: in progress*

An operator reads the task list and the status bar as statements about
the machine. A statement that outlives the condition it describes is a
false one: a stale-status warning on a closed link, a machine mode shown
after the controller is gone, a run shown as running with nothing to run
it (§req:quality-attributes machine safety isolation). Each of these has
the same cause. A component keeps its own copy of something another
component owns, and a call on some other code path is what keeps the copy
current. A path that omits the call leaves the copy wrong, and no test of
either component alone can see it.

The system separates **facts** from **derived values**.

A fact has exactly one owner, and only the owner changes it:

| Owner | Facts |
|---|---|
| Link | Connection state, time of the last status report, whether the controller's reports confirm the machine at rest (§spec:program-execution) |
| Controller | Safety, activity, capabilities, mode flags, interpreter position |
| Sender | Lines fed and acknowledged on a sender-paced run, and the controller's start count noted when the run starts (§spec:execution-pacing) |
| Operator | Requests: connect, start, pause, stop, the selected program; acknowledgements of events and dismissals of tasks |
| Session | Whether this connection has reached `operational` |

A derived value is everything computed from facts: the system phase
(§spec:system-lifecycle), transport staleness
(§spec:status-report-watchdog), the readiness rung (§spec:guidance), and
every task that describes a condition.

- A derived value shall be a pure function of facts, held in a domain
  package, taking the time as an argument (§spec:layer-purity-enforcement).
- A component shall recompute a derived value when any of its facts
  changes, and shall not correct a stored value in response to an event.
- A component shall not hold a copy of a fact it does not own. It reads
  the fact from the owner's state when it recomputes.
- A decision that depends on its own previous result takes that result
  as an input, so it stays a function: the phase transition takes the
  current phase.

**Projections and events.** Everything the operator reads is one of two
kinds of value, and each kind has its own surfaces.

- A **projection** states what is true now. The panels, the status bar,
  the G-code overlay's cursor, the 3D view and the condition tasks are
  projections. Each is a derived value of current facts, and it changes
  when a fact changes.
- An **event** states what happened, and when. The event journal
  (§spec:event-journal) records it once, at the time it happened, and
  it is not derived again. The log, the History panel and the event
  tasks read it from the journal.

The two shall not stand in for each other:

- A steady surface shall show only projections. It shall not show a
  value an event left behind, such as the line a finished run reached or
  the outcome of the last attempt.
- A condition shall be derived from current facts, not from a flag an
  event set. A timer that expires is an event. The condition it suggests,
  such as an attempt still in progress past its time, is derived from the
  facts that show the attempt in progress, and clears when they change.
- An event shall be stated in the past tense, with the time it
  happened, and published to the event journal, which carries it to the
  log and the History panel and, when the operator needs to act on it,
  to the Tasks panel.
- A component shall publish an event only through the journal. It shall
  not write an event task or an operator-facing notice by another path.

**Edges, outcomes and activity.** An event is one of three kinds, and
the kind decides whether a task carries it.

- An **edge** is the start or end of a condition the machine reports,
  such as an alarm raised or a door closed. The condition is the task,
  derived from the facts, and both edges go to the journal. An edge is
  not an event task, apart from a latched condition.
- A **latched** condition is one the operator needs to know held, even
  when it ended before they saw it, such as an E-stop or a lost link
  during a run. Its start edge is an attention event, so it stays a task
  until acknowledged.
- An **outcome** is how an operation the app started ended: a run, a
  jog, a probe, a settings write. No machine fact holds it afterwards,
  so the journal is its only record. An outcome the operator needs to
  review is an attention event.
- **Activity** is what the operator or the app did, such as a file
  loaded or a profile saved. It goes to the journal alone.

*Why one entry point*: when each reporter writes the log, a task and a
notice itself, "every event reaches the log" holds only where each call
site remembers it, which is the path-repair shape this section removes.
Publishing through the journal makes the log and History complete by
construction.

*Why two kinds*: a projection is checked against the machine at every
recompute, so it cannot outlive what it describes. An event is true of
its time and of nothing later. Shown in a steady place, it reads as a
statement about now, and the operator acts on a machine that has moved
on. A homing-timeout task that outlives the homing it described, and a
finished run's last line shown beside an enabled Start, are both events
read as projections.

**Evidence an event states.** An event states what the app observed when
it happened, and says what it did not observe.

- An event shall carry the facts the app observed at its time: what
  happened, to which program or axis, and when.
- A value the app did not observe shall be left out, and the event shall
  say why. A run is observed whole only when one link carried it from its
  start to its end and reported throughout. A link that closed or went
  stale during the run leaves its duration and its progress over the gap
  unobserved.
- An event shall not state a value derived from an assumption the app
  cannot check, such as a duration across a gap.

*Why*: on LinuxCNC a run continues while the app is disconnected, and the
app's clock sees only the parts it was connected for. A duration from the
app's start time states a value the app never measured. The event states
what is known, and confidence grows only with what is observed.

**Condition tasks and event tasks.** Every task is a projection. A task
either describes a condition that holds now, or an attention event the
operator has not yet acknowledged.

- A condition task shall be present exactly while its condition holds,
  apart from an occurrence the operator has dismissed (§spec:user-tasks).
  Its reporter derives the full set of its condition tasks from current
  facts and replaces the previous set, as the guidance ladder does
  (§spec:guidance).
- An event task shall be derived from the journal. It is present while
  its attention event is unacknowledged and no later event of the same
  subject that asks nothing has closed it, such as a later attempt of the
  operation it reports. Attention events of one subject accumulate, as a
  run's refused commands and streaming errors do, and a re-report of the
  same task replaces the earlier one.
- Acknowledging an event task records an operator fact in the journal.
  It changes no machine fact, and the event stays in History.
- A reporter shall not pair a report call on one event with a clear call
  on another for a condition task.
- A task source has one reporter. A component shall not clear tasks of a
  source it does not report.
- A value cached from a controller or profile fact shall be recomputed
  when that fact changes, and discarded when the link closes.

*Why a projection, not a reported task*: a task reported once by an
event is a held copy, which is the shape this section removes. Derived
from the journal and the operator's acknowledgements, an event task
clears on the same recompute as every other task, and its source keeps
the event after the task is gone.

**Run outcomes.** The run panel, the G-code overlay's cursor, the 3D
execution cursor and the status bar are projections of the run's owner:
the controller on a controller-paced run, the streamer on a sender-paced
one (§spec:execution-pacing). The owner holds the program counter: the
line a run in progress is executing or held on, and the line the next run
starts from.

How a run ended is an event. LinuxCNC's interpreter reads idle after a
completed run, a stopped one and no run at all, and the streamer's run
ends with the run, so neither owner holds the outcome afterwards.

- The run's state shall hold only a run in progress: starting, running,
  paused or held, at a tool change, or stopping. When a run ends, the app
  shall publish its outcome to the journal and the run's state shall
  return to idle.
- The outcome event shall state the program, how the run ended
  (completed, stopped, failed with the controller's error, or
  interrupted when its link closed), and the time. It states the line
  reached when the app observed it, and the duration only when the app
  observed the whole run.
- After a run ends, the run panel shall show the owner's program counter:
  no line while no run is in progress, and a start runs from the start.
  A run from another line takes that line from an explicit choice, never
  from a value an ended run left behind.
- No surface but the journal's shall show how the last run ended: the
  History panel, the log, and the outcome's event task while it is
  unacknowledged. A run that did not complete is an attention event.

*Why not keep the outcome in the run's state*: a held outcome is an event
in a steady place. Shown as "Line 20 of 20" beside an enabled Start, it
says the next run continues from line 20, while the owner starts from the
top. Shown after a pick, it describes a program that never ran.

**Cached controller facts.** The app holds copies of facts the
controller owns: its settings, its stored offsets and positions (work
offsets, G28, G30, G92, the tool length offset), the tool, and its
modal state. It cannot recompute them, so it asks for them again.

- A cached controller fact shall be refreshed whenever anything could
  have changed it, and an action that depends on it shall wait for a
  fresh value.
- What could have changed a fact shall be read from what the controller
  reports: the reply to a line names the line it answers, and the
  backend reads off it which facts the line may have changed. A lost
  reply names every fact the lost lines may have changed. A field the
  controller reports unsolicited, such as the tool after a tool change,
  sets the fact directly.
- A refresh shall be owed from the moment the fact may have changed
  until its query is on the wire. It is sent when the controller is at
  rest and no run holds the link, and a query the link refuses stays
  owed. One predicate defines rest for every consumer.
  - At rest means operational and idle, an alarm with the machine idle
    included, and neither door, sleep, nor check mode.
  - A run holds the link from its start until it ends, and while the
    link's record holds a line of a run or a check-mode stream
    unanswered.
  - The record's lost-reply marker (§spec:grblhal-message-routing) is not
    a refresh and is exempt from the run gate, because its answer is what
    lets a stalled run go on.

  *Why*: a controller that moves refuses some queries and leaves others
  unread, so an attempt made while it moves is lost. grblHAL reports Idle
  through a dwell and between lines, so a query sent then would take
  turns ahead of the run's next line. An owed refresh waits for the state
  that answers it.
- The offsets are fresh when no refresh of them is owed and every
  offsets query the refresh sent has been answered. Only answers to the
  refresh's own queries count, because an answer to another sender's
  query may predate the change. What is owed and which queries are
  unanswered are held per link (§spec:memoized-derivations): a query sent
  on one link is neither awaited nor counted on the next, and a send that
  fails after its link closed changes nothing the open link reads.
- A route to a controller destination shall wait for a fresh offsets
  answer before it is built, and shall be refused, with the operator
  told why, when the controller does not answer in time. One drive is
  prepared or sent at a time.
- A modal state older than the last motion other than a jog, the last
  answered G-code line, or a restart shall be treated as unknown, and a
  comparison against it asks for the parser state when it is made.
  *Why*: a stale modal state confirms an assumption the controller no
  longer holds, which drops a warning the program needs.
- The parser state shall not be asked for when a run starts. *Why*: the
  query would queue behind the run's first lines and answer too late to
  inform the start. The comparison is made at rest, before the start, and
  its tasks do not gate the start.

**Observable behavior at the link boundary.** These hold on both
backends, and are the invariants the tests assert:

- When the transport closes, the phase shall become `disconnected`
  whether or not the operator requested it. The transport owns whether
  the link is open, and the connection state follows it; a disconnect
  request is one cause of closing, not the only path out of
  `operational` (§spec:system-lifecycle).
- While the phase is `disconnected`, the task list shall hold no task
  derived from controller facts, and no stale-transport task.
- While the phase is `disconnected`, no controller fact shall be shown
  as live: the machine mode, position, and overrides show their
  disconnected presentation (§spec:system-lifecycle).
- Transport staleness shall be reported only while the phase is
  `operational`, and shall clear when reports resume, when the link
  closes, and when a later connection becomes operational.
- A run shall not be shown as running while the phase is `disconnected`.
  A sender-paced run ends as interrupted when its link closes, because
  the sender that owned it has no controller to feed. A controller-paced
  run clears, and is derived again from the controller snapshot on
  connect (§spec:execution-pacing).
- A connection that reaches `operational` shall show the same state
  whatever the previous connection left behind.
- After a run ends, no steady surface shall show its outcome, its last
  line or its duration.

**Testing.** A derived value is checked the way the execution policy is
(§spec:seam-correctness-testing).

- Each policy with an enumerable input space shall be checked over the
  whole space against the invariants above.
- A recorded session shall replay through the composed application, with
  only the link scripted and with the link closed after each recorded
  message in turn. Every invariant above shall hold at every step, and a
  reconnect shall show the state a fresh connection shows. *Why*: a cut
  can land mid-run, mid-query, or mid-handshake, and only the whole stack
  shows which component keeps a copy across it.
- A test of a derived value that crosses two components shall use both
  real components. A mock on either side removes the interaction under
  test.
- A fix for a defect that crosses two components shall land with a
  composed scenario, and a lint shall count the shapes that keep a copy
  by events (§spec:derived-state-ratchet). A value an event leaves in a
  steady surface is such a shape, and the count covers it.

**Why derive, not repair each path**: adding the missing call fixes one
path and leaves the shape that produced it. The number of paths grows
with every connection state and every backend, and each one is a place
to omit the call. A derived value has no call to omit.

**Why pure functions in the domain, not stream combinators in the
cubits**: combining streams also recomputes on every change, but the
decision stays inside an object that needs a scheduler, subscriptions,
and fakes to test. A function over a record of facts is enumerable, and
the same function runs under a recorded session with no cubit at all.

**Why not one application-wide store**: a single reducer over all facts
gives the same property and replaces every bloc to get it. The property
is needed where a value crosses an ownership boundary, so it is applied
there, and the blocs keep their shape.

**Why not move blocs to make decisions testable**: moving a bloc to
another package changes where the code lives and leaves the decisions
inside it. What a test can reach depends on whether a decision is a
function, not on which package holds it (§spec:layered-design).

**Tradeoff accepted**: a recomputing component does work on every fact
change, including the status reports that arrive at the polling rate.
The policies are constant-time over a handful of fields, and a component
emits only when the derived value changes (§spec:widget-rebuild-scope).

**Scope.** The rule governs values that cross an ownership boundary. A
component's private bookkeeping for its own operation, such as a
sender's count of bytes in flight, is a fact that component owns.

### Memoized Derivations §spec:memoized-derivations

*Status: in progress*

A derived value recomputed on every fact change (§spec:derived-state)
holds at the controller boundary, where each function reads a handful of
fields. Above that boundary some derivations read a whole program: the
run time profile, the validation report, the toolpath scene. Recomputing
those on every status report spends the frame budget (§spec:frame-budget),
so a component holds the result. A held result is correct only while
nothing it read has changed. A result kept current by events goes wrong
on the path that omits the event, which is the defect §spec:derived-state
removes.

A **memoized derivation** is a derived value held together with the key
it was computed from.

- A memoized derivation shall be a pure function of named inputs. Its key
  holds one component per input, and nothing outside the key affects the
  result.
- A component shall return the held result only when every key component
  matches the current input, and shall recompute it otherwise. It shall
  not update a memoized result in place in response to an event.
- The component that owns a derivation shall hold its memo, and every
  consumer shall read the same instance of that owner. A consumer shall
  not keep its own memo of the same derivation.
- A memo shall be held in the domain or application layer. A derivation
  whose inputs include a presentation value, such as the theme, may be
  held by the presentation component that owns it, under the same rules.

*Why*: a memo of a pure function is correct by construction, because the
key comparison answers "has anything this result read changed?" at the
moment of the read. A copy kept current by events answers that question
only on the paths that send the event. Holding the memo at one owner
keeps one key per derivation, so two consumers cannot disagree about the
same value.

**Keys.** A key component names one input. An immutable input, such as
the selected program, is keyed by its identity, so a program read again
is another key. A mutable owner exposes a version that increases on
every change. Every value the function reads is part of the key: the
program, the machine definition and configuration, the profile, the
controller facts it reads, and the start modes. A value equality cheaper
than the input, such as a signature string, is a valid key component only
when two inputs with the same signature give the same result.

*Why*: an input left out of the key is a fact the memo copies without
watching. Identity compares in constant time and cannot be fooled by two
programs with equal names, and a version does the same for an owner that
changes in place.

*Rejected — content hashes for every input*: hashing a whole program on
each read costs what the memo saves. Identity is enough, because the
program value is immutable and a new read makes a new value.

**Invalidation.** A memo goes stale only by key mismatch, detected when
the memo is read or when an input's owner notifies a change. A component
shall not clear a memo through a separate call on some code paths, such
as on disconnect or on file change. An input that becomes absent makes
the absent value its key component, and the comparison discards the old
result.

*Why*: a clear call is the event-kept copy in another form. A path that
omits it leaves a result that reads facts no longer current, and the key
comparison already covers every path.

**Long-running derivations.** A parse, a toolpath geometry build on a
background isolate (§spec:renderer-architecture), and a scene build run
while their inputs can change. Each shall carry the key it was started
with, and its result shall carry that key back. A component shall discard
a result whose key differs from the current inputs' key and start no
work from it. Cancelling a superseded derivation is an optimization; the
key check alone keeps a stale result out.

*Why*: a counter that tags each request is a key with one component.
Naming every input generalises it, so a result that finishes after any of
its inputs changed is caught, not only one that finishes after a newer
selection.

**Bounded memory.** A memo that holds more than one result is a table. A
memo table shall have a stated bound on its entries and evict at it. Its
entries shall be keyed so that one computed from other inputs cannot be
read: an input the whole table depends on, such as the theme, is part of
every entry's key or replaces the table when it changes.

*Why*: a table keyed by line text grows with every program opened in a
session. A bound turns that into a fixed cost, and a full key means
eviction affects only speed, never correctness.

**Testing.** Each memoized derivation shall have a from-scratch
equivalence check: after each step of a sequence of input changes, the
memo's result equals a fresh computation over the current inputs. The
sequences shall include randomised changes over every key component, an
input becoming absent and returning, and a disconnect followed by a
reconnect. For a long-running derivation, the check shall deliver results
out of order and assert that only a result matching the current key is
used. The check shall also count computations: across reads whose
inputs are equal, a memo computes once. *Why*: a memo that recomputes on
every read still equals a fresh computation, so the equivalence check
passes while the derivation spends the frame budget it exists to save. The recorded sessions replayed through the composed application
(§spec:derived-state) check every memo in the scope table after each
message, after a cut there, and after the reconnect. A review of a change
that adds a field holding a derived result shall ask which inputs the
result reads and where its key is compared.

*Why*: the equivalence check states the rule as a test. A memo that
passes it has no input outside its key and no stale entry it can return.
A lint cannot tell a memo from a fact a component owns, so the review
question covers new memos instead.

*Rejected — forbid caching above the controller boundary*: recomputing a
whole-program derivation per status report breaks the frame budget, and
re-reading the program per frame multiplies the cost.

*Rejected — event-driven invalidation with a test per path*: the number of
paths grows with every state and backend (§spec:derived-state). A key
comparison has no path to forget.

**Scope.** These memoized derivations conform, each named by its owner and
the inputs its key covers.

| Owner | Derivation | Inputs |
|---|---|---|
| `ProgramRunBloc` | Run time profile (§spec:execution-time-estimation) | Program, its program shape, machine definition |
| `ProgramExecutionUseCase` | Controller-paced run projection (§spec:execution-pacing) | Open program path, program held for it, link generation |
| `GCodeProcessor` | Program shape (§spec:pre-run-validation) | Program, start modes |
| `PreRunValidationCubit` | Stage 1 report and its envelope classification (§spec:pre-run-validation) | Program shape, start position, work coordinate offset, work envelope |
| `PreRunValidationGate` | Published validation verdict | Validation verdict, and the program, start modes, start position, work coordinate offset and work envelope it was computed from, compared with their owners' at the start decision |
| `GCodeOverlay` | Line-error index (§spec:gcode-file-view) | Validation report, the program it names, the program shown |
| `GCodeSyntaxSpanCache` | Syntax spans per line (§spec:theming) | Line text, token theme |
| `RouteManagementCubit` | Current clearance routes (§spec:route-management) | Machine position, controller destinations, profile destinations and clearance, machine configuration, route builder |
| `MachineSystemInfoCubit` | Controller build info | Link generation |
| `PinsSignalsCubit` | Pin enumeration (§spec:live-introspection) | Link generation the enumeration started on |
| `MonospaceColumnWidthCache` | Status panel column widths (§spec:widget-rebuild-scope) | Key column strings, longest value and direction lengths, text scaler, column text styles |
| `SceneManager` | Route structure (§spec:scene-composition) | Lifecycle, route offer, routes, destinations, machine position's presence |
| `SceneManager` | Work origin (§spec:scene-composition) | Lifecycle, work offset, work coordinate system |
| `SceneManager` | Toolpath style: maximum feed rate and spindle speed, and the theme (§spec:theming) | Machine configuration, visualizer theme |
| `SceneManager` | Framing target (§spec:framing-target) | Lifecycle, machine position, work offset, work envelope, program, run start position, run phase, idle model bounds, subject lookahead |
| `SceneManager` | Timed path ahead of the cursor (§spec:machine-aware-toolpath-visualization) | Program drawn, the run's program, run time profile, the execution cursor's move, feed and rapid overrides |
| `SceneManager` | Subject lookahead (§spec:subject-framing) | Timed path ahead of the cursor, time spent in the active move in quanta, work offset, start position |
| `SceneManager` | Toolpath execution progress (§spec:scene-composition) | Execution cursor, the run's program, program drawn, machine position, work offset |

The toolpath scene build in the rendering package conforms through the
long-running rule above. Its internals are specified in
§spec:renderer-architecture.

### FSM Type Safety §spec:fsm-type-safety

*Status: complete*

All FSMs use Dart 3 sealed class hierarchies — invalid state
combinations are unrepresentable at compile time. Consumers
pattern-match exhaustively via `switch`; the compiler rejects code
that forgets a case.

**Why sealed classes over enums**: Each state subclass carries only
the fields meaningful in that state (e.g., `HomingFailed` carries
`message`, `HomingIdle` carries nothing). Enums cannot model this.
Hand-written using Dart 3 language features (`sealed class`,
`final class`) — no codegen.

**Transition validation**: Each feature BLoC validates state
transitions through `_emitValidated()`. The transition table is the
single source of truth for the FSM's state graph, auditable and
testable in isolation. Test coverage includes transition table audits
and invalid-transition rejection tests.

The target mechanism is an exhaustive `switch` expression on the
sealed state hierarchy. Each case branch returns the set of legal
successor states (or validates the proposed transition directly).
The compiler enforces that every sealed subtype is handled — adding
a new state without updating the transition logic is a compile-time
error. This replaces the current `Map<Type, Set<Type>>` +
`runtimeType` lookup, which validates at runtime only and is
invisible to the compiler when a new subtype is introduced.

**FSM completeness**: All stateful BLoC/Cubit components now have
sealed state hierarchies, an `isValidTransition` exhaustive switch,
an `_emitValidated` emission path, and table-driven transition tests
with exhaustive source-state mapping.

### Profile Readiness §spec:profile-readiness

*Status: complete*

A machine profile is a precondition to connection — it supplies the
controller address, named destinations, clearance height, fixture
labels, and (on grblHAL) the program directory (§spec:program-library).
Without a profile, the system lifecycle cannot leave
`disconnected`. The UI must surface this precondition rather than
silently disabling controls.

**Profile readiness is derived state, not lifecycle state**.
`SystemLifecycle` (§spec:system-lifecycle) answers "is the machine reachable and what
mode is it in?" Profile existence is upstream of that question. Adding
a `SystemPhase.unconfigured` would force every lifecycle consumer to
handle a case unrelated to machine communication. Instead, UI widgets
compose `ProfileManagementBloc` state with `SystemLifecycleState` to
derive session readiness.

**The connection block is two persistent controls** — a profile
selector and a connect/disconnect button — present whenever at least one
profile exists. Neither appears or disappears with lifecycle state;
their *enabled* state and the button's *label* derive from the composed
`ProfileManagementBloc` × `SystemLifecycleState` condition. This serves
the "switch between machines by tapping" story (§req:user-stories): an
operator with both controller types reaches every saved profile from one
always-present selector, not by editing settings or managing windows.

| Condition | Profile selector | Connect/disconnect button |
|---|---|---|
| No profiles exist (`ProfileManagementEmpty`) | Replaced by "Create Profile" button | Hidden |
| Profiles exist, none active (`activeProfile == null`) | Enabled, "Select a profile" hint | "Connect", disabled |
| Active profile, disconnected | Enabled, shows active profile name | "Connect", enabled |
| Active profile, connecting/initializing | Disabled, shows active profile name | Lifecycle-driven (§spec:system-lifecycle) |
| Active profile, operational | Disabled, shows active profile name | "Disconnect", enabled |

**Why persistent controls, not state-driven appearance**: a control
that vanishes when a profile becomes active forces profile switching out
of the session sidebar and into the settings panel — the operator must
leave the connection surface to change what they connect to. A control
the operator can always see, even when disabled, communicates both the
current binding and where to change it. The selector is *disabled* while
connected (the binding is fixed for the live session) rather than
*hidden*: it still names the active profile, which is the connection
surface's answer to "which machine am I on."

**Why static button labels, not profile-qualified**: the button reads
"Connect" / "Disconnect", not "Connect to {name}". The control's job is
the verb; the noun (which machine) belongs to the adjacent selector and,
on desktop, to the window title (§spec:window-title, controller axis — a
follow-on). A label that interpolates the profile name duplicates the
selector and changes the button's text on every profile switch for no
added meaning. "Connect" ↔ "Disconnect" toggling by connection state is
retained: it is a single toggle action whose label names the available
verb, not a control whose *meaning* shifts.

**Why not a split button**: a combined connect-button-with-profile-menu
(the VS Code Commit pattern) was rejected. It collapses two distinct
acts — choosing the target and acting on it — into one widget whose
primary label and affordances morph with state, the appearance-by-state
coupling this section avoids. Two plain controls read more clearly and
reuse the existing `DropdownButton` and semantic `FilledButton` styling
(§spec:action-button-semantic-roles) without a new composite widget.

**Why not one-profile-per-window**: a multi-window model (one machine
per window, VS Code's workspace-per-window) is a coherent eventual fit
and is *not* adopted now. It does not satisfy §req:user-stories' "same
machine list… by tapping" — switching would become window management,
not a tap — and it is a larger architectural change (per-window scoping
of `SystemLifecycleCubit`, `ProfileManagementBloc`, and the connection)
riding a Flutter desktop multi-window capability that only reached
stable in 2026. The persistent selector is forward-compatible: if Rove
later adopts multi-window for *simultaneous* connections, the selector
relocates to a window launcher and the in-window control is retired.
Deferred until simultaneous machine connections are a demonstrated need,
not merely fast switching — which the selector already provides.

**Empty-state affordances**: When no profile exists, profile-dependent
UI sections (named destinations, fixture labels, clearance height)
show contextual hints directing the user to create a profile rather
than rendering as empty or hidden. The goal is discoverability — a
new user should understand that these features exist and how to
activate them.

**Why not a dedicated cubit**: The composition is local to the
session initialization widget. Multiple consumers now need the same
derived state — the session sidebar, UserTask guidance, and
potentially a status bar indicator. `GuidanceCubit` (§spec:guidance) extracts
this composition into a shared observer.

### Guidance §spec:guidance

*Status: in progress*

Individual subsystems (profile management, connection, machine state,
file management) each report UserTasks when their local state is
problematic. These reports are uncoordinated — a disconnected user sees
"No G-code file loaded" alongside "Not connected," both true but only
one actionable. The system lacks a unified evaluation of *what the
operator should do next* to reach a running job.

**Precondition ladder**: Guidance is an ordered list of preconditions,
where each rung gates the next. The system evaluates from the top and
surfaces only the lowest unsatisfied precondition as the active
guidance task. Exactly one guidance UserTask is visible at a time.

| Rung | Precondition | UserTask? | Action |
|------|---|---|---|
| 1 | Profile exists | Yes | "Open Settings" (navigate) |
| 2 | Profile active | Yes | "Select Profile" (navigate) |
| 3 | Connected | Yes | "Connect" (applicationAction) |
| 4 | Initialized | No — status bar | — |
| 5 | Not alarmed | Yes | "$H" or "$X" (machineCommand) |
| 6 | Homed | No — status bar | — |
| 7 | Not feature-locked | No — status bar | — |
| 8 | Program folder set | Yes | "Open Folder" (applicationAction) |
| 9 | File loaded | Yes | "Open File" (applicationAction) |
| 10 | File selected | Yes | "Select File" (navigate) |
| 11 | Ready to cut | Yes | "Start Job" (applicationAction) |
| 12 | Active job | No — empty pane | — |

Rungs 1–2 derive from `ProfileManagementBloc`. Rungs 3–7 derive from
`SystemLifecycleCubit`. Rung 8 derives from the active profile's
`programDirectory` (grblHAL) and is auto-satisfied on LinuxCNC, whose
root resolves from the controller (§spec:program-library). Rungs 9–10
derive from `FileManagementBloc`. Rung 11 is the terminal guidance step —
all preconditions satisfied. Rung 12 is the terminal state — the job the
ladder guided the user toward is now executing.

**Actionable rungs only**: Rungs that surface a UserTask must have at
least one action. Transient states where the operator cannot act
(initializing, homing in progress, waiting for idle) appear in the
status bar only — not in the UserTasks panel. This rule applies to
all UserTasks, not just guidance (§spec:user-tasks).

**Rung 11 — Ready to cut**: The final guidance UserTask. Styled as
`UserTaskType.guidance` but visually distinguished (green) to signal
that all preconditions are met. The default action is "Start Job,"
which dispatches to `ProgramRunBloc`.

**Validation gates Ready, but is not a rung.** Pre-run validation
(§spec:controller-interpreter-validation) runs autonomously on program
selection — the operator never performs it — so it is a precondition of
"Ready to cut," not an actionable rung the operator works through. While
validation runs, the ladder holds below Ready in a transient state
(status bar "Validating…", no task), the same treatment as homing-in-
progress. A blocking result holds the ladder below Ready and emits **no**
guidance task: the operator's action ("fix the program or tool table,
re-select") is owned by the independent error-category validation task
(§spec:pre-run-validation), not by guidance. A clean result — or a
transport failure, deliberately non-blocking — advances to Ready. The
ladder **reflects** this gate; §spec:program-execution **enforces** it
(every start surface, not just the guidance task). Backend-neutral:
grblHAL validates via `$C` check mode, LinuxCNC via `rs274`; both feed
one report.

**Rung 12 — Active job**: No UserTask. The UserTasks panel shows a
centered empty-state pane. During execution, the panel oscillates
between empty and intervention tasks (tool change, pause) as operator
actions become needed. When an intervention completes, the panel
returns to empty. Job completion returns to rung 11 (Ready) or
wherever the ladder re-evaluates.

**Why a ladder, not weighted states**: The preconditions span
independent FSMs (profile, connection, machine, file). Weighting
states within each FSM doesn't help because the guidance crosses FSM
boundaries. Dependency order is the natural structure — you can't
check "file valid" before "file loaded," can't load a file before
"connected" (for controller-side validation), can't connect before
"profile exists." The ordering *is* the directionality.

**Why one active task**: Presenting all unmet preconditions
simultaneously overwhelms a new user ("fix 5 things") and buries
the actionable item. A single "next step" matches how operators
actually work through setup: one thing at a time, top to bottom.
Error and warning UserTasks from other subsystems remain independent
and may appear alongside the guidance task — the ladder governs only
the guidance channel.

**Relationship to existing proactive reporters**: Several blocs
already report proactive UserTasks (§spec:profile-readiness exploration). The ladder
consolidates the *guidance* concern into a single observer. Two
changes:

1. **Subsume path-to-Running tasks**: Proactive reports that exist
   solely to guide toward Running (e.g., `notConnected`,
   `noFiles`, `noSelection`, `noProfiles`) move into the ladder.
   The originating blocs stop reporting them independently.
2. **Preserve domain-specific tasks**: Reactive error reports
   (streaming failures, jog failures, operation errors) and
   domain-detail tasks (alarm code recovery actions, file processing
   errors) remain in their originating blocs. These are not
   guidance — they are contextual responses to specific conditions.

The ladder uses `UserTaskSource.guidance` so its tasks are
identifiable and clearable as a group.

**`GuidanceCubit`**: A Cubit in `rove_application` that listens to
`ProfileManagementBloc`, `SystemLifecycleCubit`, and
`FileManagementBloc`. On any input change, it evaluates the ladder
top-to-bottom and emits the current rung (or `activeJob`). It
reports one UserTask for actionable rungs and clears it when the
rung is satisfied. Registered in DI alongside existing cubits.

**State shape**: The emitted state is a sealed hierarchy mirroring
the ladder. Each variant carries the data needed for its guidance
UserTask (e.g., `GuidanceNeedsConnection(profileName)`,
`GuidanceNeedsAlarmRecovery(alarmCode)`). Consumers pattern-match
exhaustively.

**UI consumption**: The UserTasks panel (§spec:user-tasks) shows guidance
alongside error/warning tasks from other subsystems. The status bar
shows transient non-actionable rungs (initializing, homing, waiting).
Both channels read `GuidanceCubit` — no divergence.

**Extensibility**: New preconditions (e.g., workpiece geometry
configured, tool table loaded, WCO set) insert into the ladder at
the appropriate dependency position. The sealed state hierarchy
enforces exhaustive handling when rungs are added.

### Machine State Abstraction §spec:machine-state-abstraction

*Status: in progress*

The domain models machine state as three orthogonal dimensions:
`SafetyState`, `ActivityState`, and `Set<MachineCapability>`.
`cnc_machine_domain` has no dependency on `grblhal_protocol` or any
protocol-specific package.

**Why three dimensions**: grblHAL's flat enum conflates "is the
machine safe?", "what is it doing?", and "what can the operator do
next?" LinuxCNC represents these as orthogonal sub-systems.
Decomposing lets each consumer ask only the question it needs.
Protocol adapters map their native model into the shared abstraction
without information loss.

**Why `eStop` is distinct from `alarm`**: E-stop is a power-level
event requiring hardware reset. Alarms are controller-level,
clearable with `$X`. LinuxCNC distinguishes these natively. grblHAL
reports an e-stop as alarm code 10. Its adapter shall map that code,
or an asserted e-stop input (`Pn:E`) whatever code is held, to
`SafetyEStop` with no `canClearAlarm` or `canHome` capability. The
domain preserves the distinction for appropriate recovery guidance.

`SafetyEStop` shall carry what clears it once the switch is released,
named by the backend: a reset on grblHAL, enabling the machine on
LinuxCNC. It shall carry whether the e-stop input is asserted, or
unknown when the backend does not report the input. The LinuxCNC
snapshot does not report it apart from the e-stop state, and a
LinuxCNC machine starts in a software e-stop with no switch pressed.

*Why* the backend names the recovery: the controller's capability set
is empty while the link initializes, so a recovery chosen from it would
offer a soft reset that LinuxCNC does not support.

On grblHAL, releasing the e-stop switch does not clear the e-stop: the
controller stays in alarm 10 after the release, and a soft reset
clears it (`protocol.c`, `protocol_exec_rt_system`). `$X` is refused
while the switch is held (`system.c`, `check_status`). A reset sent
while the switch is held is dropped (`protocol.c`,
`protocol_enqueue_realtime_command`). After the reset, the controller
starts idle, or in alarm 11 when homing is required at start-up
(`protocol.c`, `protocol_main_loop`). An e-stop therefore ends in a
controller restart, and any alarm the controller starts in is a new
alarm with its own recovery.

An e-stop shall make the position unreliable while it holds, on both
backends.

*Why*: an e-stop can stop the axes mid-move, and a stepper stopped that
way can lose steps.

**Homed state and pendant mode**: The grblHAL adapter shall report the
homed flag (`H:`) as the status update's homed state, and the pendant
mode (`MPG:`) as its MPG mode. grblHAL writes each only when it changes,
in its complete report, and, for `H:`, in the report after a `$G`
(`report.c`, `report_realtime_status`; `system.c`,
`output_parser_state`). Each fact shall have one holder: the adapter
holds the homed state, and the link record holds the pendant mode. A
report without the field shall keep the last reported value. The holder
shall clear it to unknown when the controller restarts and when the
link closes, and every reader shall take the held value as is, with
null as unknown. `H:` appears only while homing is enabled, so a machine
with homing off (`$22` bit 0 clear) never reports homed, and the system
shall tell that apart from a machine not yet homed.

While a pendant holds the controller's input, the adapter shall withhold
every capability that sends a line: jog, run, home, MDI, set work
offset, and clear alarm, and the link record shall refuse every text
line, whoever sends it. A condition task shall say why while the mode
holds. When the pendant takes or releases the input, the link record
shall discard its unanswered lines and start a new epoch, as at a
restart.

*Why*: grblHAL stops reading the sender's stream while the pendant
holds its input, and resets that stream's read buffer when the pendant
lets go (`stream.c`, `stream_mpg_enable`). A line Rove sends then goes
unread, a control offered then does nothing, and a line left unanswered
at the handover is never answered. Refusing at the record covers the
senders no capability gates, such as the pin poll and setting writes.

**Report units**: While the controller reports positions in inches
(`$13=1`), the lifecycle shall withhold jog and run, as it withholds
them while the configuration is owed, and a condition task shall say
why. The configuration holds the one copy of `$13`, and the lifecycle
derives the capabilities again when it changes. The system shall not
convert reported positions.

*Why* refuse rather than convert: every position, offset, probe result,
and feed rate in the reports is in inches then, and each consumer that
plans motion reads them as millimetres. Converting would touch every
reader, and a reader missed would plan a move 25.4 times too short. A
refusal sits at the one capability gate, and the operator clears it
with one setting.

**Why a capability set, not per-BLoC predicates**: Centralizes
derivation in the protocol adapter, making rules explicit, testable,
and protocol-specific. LinuxCNC's mode gating becomes an adapter
concern — the domain sees only `canJog: true/false`.

**`ModeClassification`** (featureReady, featureActive, restricted)
remains as a coarse UI posture grouping, derived from `SafetyState` +
`ActivityState` without protocol-specific input.

**Protocol adapter contract**: Each protocol provides an exhaustive
mapping from native state to decomposed types. The adapter runs at
the boundary where parsed protocol messages enter the domain
(`MachineMessageDistributor`). The grblHAL adapter lives in
`rove_backend_grblhal` alongside `GrblProtocolService`.

#### Capability Provenance §spec:capability-provenance

*Status: in progress*

A capability states that the operator can do something now. An adapter
that advertises a capability its controller then refuses makes a false
statement, the failure §spec:derived-state exists to prevent.

- An adapter shall advertise a capability only in the states where its
  controller accepts the command the capability gates.
- Each rule shall cite the controller source that establishes it:
  grblHAL core for grblHAL, and the task layer's command acceptance for
  LinuxCNC.
- For LinuxCNC, the adapter shall offer what the AXIS display offers in
  the same state, unless the task layer refuses it. AXIS is the reference
  display, so an operator moving from it meets the same affordances.
- An adapter shall withhold a capability whose command the controller
  accepts with a side effect the operator does not ask for. The LinuxCNC
  bridge switches to manual mode before a spindle or coolant command, and
  that switch aborts a running MDI command, so neither is offered while
  the interpreter runs.
- Every control that sends the machine a command shall take its enabled
  state from a capability, and shall not inspect backend, mode or
  activity directly.

*Why the controller's source*: the gating lives in the state checks
each command handler makes, so the source is where a rule can be read
and checked again when the controller changes.

---

## Communication §spec:communication

*Status: in progress*

### Transport §spec:transport

*Status: complete*

The system communicates with machine controllers exclusively over
WebSocket. The transport layer (`WebSocketTransportService`) is
protocol-agnostic — it sends strings and receives strings — and is
shared by all controller backends.

**Why WebSocket**: grblHAL controllers expose a WebSocket interface;
the LinuxCNC bridge (§spec:bridge-daemon) exposes one by design. Network-based
communication decouples the sender from physical connection details
(USB, WiFi, Ethernet).

**Why two backends, not N**: The system targets grblHAL and LinuxCNC
(§spec:linuxcnc-backend) — not generic multi-firmware support (Grbl, Marlin, etc.).
Each backend gets deep integration (grblHAL extended alarms,
real-time reports, settings; LinuxCNC task/interpreter state, joint
model) without lowest-common-denominator compromises. A backend is
added only with full seam implementations (§spec:backend-seam), superseding the
earlier grblHAL-exclusive stance.

### Protocol §spec:protocol

*Status: in progress*

The `GrblProtocolService` interprets grblHAL's text-based protocol:
status reports (`<...>`), ok/error responses, alarm messages, and
configuration settings (`$N=V`). The `GrblRealtimeReportParser` extracts
machine position, work position, feed rate, spindle state, buffer
counts, and status subcodes from status reports.

**Status subcodes**: The first field of a realtime report carries an
optional subcode after the state name (e.g. `Alarm:11`, `Hold:0`,
`Door:3`). The parser extracts this as a typed `StatusSubcode` sealed
class — not a raw `int?`. Subtypes: `AlarmSubcode(GrblAlarmCode)`,
`HoldSubcode(HoldPhase)`, `DoorSubcode(DoorPhase)`. States without
subcodes produce `null`. `RealtimeReportResult` and downstream types
carry the subcode alongside `MachineStatus`.

**Why typed**: The subcode means different things per state — an alarm
code is not a door phase. A raw `int?` would require callers to
cross-reference the status enum to interpret the value. The sealed
hierarchy makes misinterpretation a compile-time error.

An alarm subcode shall keep the number the controller reported, including
a code outside `GrblAlarmCode`, so a newer firmware's alarm shows as
reported rather than as 0.

**Status report mask**: The connect sequence shall write `$10` with bits
0 to 8 (positions, buffer state, line numbers, feed and speed, pin state,
work offset, overrides, probe coordinates, sync on a work offset change)
and bit 10 (alarm substate). Other bits are left clear.

*Why*: bit 10 puts the alarm code in the state field (`Alarm:N`) of every
report, the source §spec:alarm-context reads it from. Without it every
report reads plain `Alarm`, a run that ends in an alarm keeps no code, and
the run's error does not clear with the alarm. Bits 0 to 8 are the fields
the parser and the projections read. A mask of 511 was rejected: it reads
as every field, yet grblHAL's mask runs to bit 14, and 511 leaves the
alarm substate off.

The `MachineMessageDistributor` routes parsed messages to the appropriate
domain handlers (alarms, position updates, configuration responses).

**Status polling interval**: `ProtocolService` defines the single poll
interval (8ms / 125Hz). `MachineStatusService` reads this at construction;
no caller overrides it. Status polling starts when the link opens
(§spec:system-lifecycle) and uses this interval throughout.

**Why 8ms**: The target is one status update per display frame at 120Hz
(macOS ProMotion, modern iPad). 8ms (125Hz) slightly overshoots 120Hz
to ensure no frame starves for data. 144Hz displays (gaming Windows
systems) would need ~7ms; 8ms still delivers a fresh report within
every other frame at 144Hz, acceptable for CNC status display.

**Controller headroom**: Benchmark against a grblHAL controller (ESP32,
WebSocket over WiFi via VPN, 2026-03-16) showed 15% response loss at
8ms with 4.5ms avg RTT. Loss climbs steeply below 4ms (25% at 3ms,
34% at 2ms). Lost responses are harmless — the next request arrives
8ms later. VPN added latency; re-benchmark on direct LAN to get
baseline numbers.

### Connection Lifecycle §spec:connection-lifecycle

*Status: in progress*

Backend detection (§spec:backend-detection) routes a new connection before the
handshake below begins; the phases here describe the grblHAL path.

The system validates grblHAL serial stream ownership before declaring
a connection established. WebSocket TCP success alone is insufficient
— grblHAL accepts multiple connections but only one client holds the
serial stream. A second client's WebSocket is open but inert.

**Why**: Without stream validation, the app enters unrecoverable
limbo — transport reports "connected" while initialization stalls
indefinitely (no status reports, no command responses).

**Design decisions**:

- `ConnectionBloc` owns the handshake FSM as sole connect/disconnect
  path. Bloc (not Cubit) because the handshake has events and
  multi-step async workflows.
- Handshake phases: `disconnected` → `tcpConnecting` → `probing`
  (send `0x87` complete report request) → `verifyingAccess` (send
  `$I`) → `connected`. Command-blocked states (Hold, Alarm, Home,
  Door, Sleep) skip `verifyingAccess` — buffered commands would be
  rejected. A probe left unanswered at the handshake timeout while
  status reports arrive shall not by itself fail the handshake. The
  link opens joined, and `error(anotherSender)` follows only from the
  evidence §spec:grblhal-join-busy names. No messages →
  `error(noResponse)`.
- Buffered G-code access: accepted in Idle, Run, Jog, Check, Tool;
  blocked (error or left unread) in Hold, Alarm, Home, Door, Sleep.
  `$` system commands follow their own rule, which differs per command
  (§spec:system-lifecycle, deferred initialization queries). Real-time
  commands work in all states.
- Sealed connection state — each phase carries exactly the data it
  guarantees. `connected` always has `url` and `machineStatus`.
  Pattern matching makes unhandled phases a compile-time error.
- `ConnectionBloc` is the sole emitter of `CncConnectionState` and
  implements `ConnectionStateProvider` (§spec:dependency-injection).
  `CommunicationRepositoryImpl` consumes the provider to derive
  connection state for command guards and status queries. The
  dependency is resolved through the domain interface — no manual
  wiring in the composition root.

#### Joining a Busy Controller §spec:grblhal-join-busy

*Status: not started*

A grblHAL controller answers a status request while its parser is held,
and reads no line until the parser is released. A line that waits for
the planner to empty holds the parser: a program end (M2, M30), a dwell
(G4), a program pause (M0), a tool change (M6), and a spindle or coolant
change. A full planner or a full receive buffer holds it too. A link
that opens while another link's line holds the parser therefore receives
status reports and no answer to its build-info probe. That output is the
same as a controller whose input another sender holds.

**Controller output**: grblHAL core reports the following. The
networking plugin, which decides whether a second WebSocket client is
admitted, is outside this table.

| Output | What it shows | What it does not show |
|---|---|---|
| Status report | The controller is alive. The stream handler takes real-time bytes out of the input before buffering it, and every wait loop runs the real-time handler that writes the report | Whether the parser reads lines |
| State field | Run through the wait of a program end, Idle through a dwell, Tool through the wait before a tool change, Hold after M0 | Whether the parser is held |
| `Bf:` first field | Planner blocks free. It falls when the parser adds a block and rises as blocks complete | Which link sent the line the parser read |
| `Bf:` second field | Receive buffer bytes free on the stream the controller reads. It falls only as bytes arrive and rises only as the parser reads them | Which link sent the bytes |
| `Ln:` | The line number of the executing planner block, else of the last parsed line. Absent when the program carries no N-words | Whether a line arrived after the link opened, because it rises as blocks already queued run |
| `ok`, `error` | Answers in line order, written to the stream the controller reads. Core grblHAL selects a newly connected stream as that stream | Which link sent the line answered |

A joining link therefore receives the answers to the lines another link
left in the controller ahead of the answers to its own lines.

**Rule**:

- The handshake shall send the build-info probe (`$I`) in the states it
  sends it in and wait for its answer for the handshake timeout. The
  probe is answered when its `[VER:…]` line arrives. An `ok`, an
  `error`, or a push message received before that line shall not count
  as the probe's answer. *Why*: the lines another link left are answered
  ahead of the probe, so the first reply on a joining link is often not
  the probe's.
- When the timeout elapses with status reports arriving and no evidence
  of another sender, the handshake shall complete with command access
  unverified. The link is then *joined*. The probe stays in the
  controller's receive buffer and in the link's record of unanswered
  lines (§spec:grblhal-message-routing), and is answered when the parser
  reaches it.
- Evidence of another sender is a status report whose receive buffer
  free count (`Bf:` second field) lies below the highest count reported
  on this link by more than the bytes this link has sent since that
  report. The handshake shall fail with `anotherSender` on that
  evidence. A joined link shall close with `anotherSender` on it while
  its probe is unanswered. *Why*: while the parser is held the free
  count falls only as bytes arrive, and while the parser drains the
  buffer the count only rises. A fall that this link's own bytes do not
  explain is a stream feeding the controller from elsewhere.
- A joined link shall send no line until the probe's `[VER:…]` line
  arrives. A line offered before then shall be refused and its caller
  told that the controller has not yet read this link's first line.
  Real-time commands shall be sent as on any link, so feed hold, cycle
  start, and reset stay available. *Why*: with the probe the only line
  in flight, every reply before its `[VER:…]` line belongs to another
  link. With a second line in flight the record could not tell those
  replies from its own.
- A reply received before the probe's `[VER:…]` line shall answer no
  line in this link's record. It frees no receive capacity the record
  owns and is handed to no run.
- A joined link claims no run (§spec:derived-state). No run is in
  progress in the app, and the app shall not attribute the reported
  `Ln:`, a reply, or the motion to a program it holds. The machine mode
  and the position show as reported. Program start and jogging stay
  withheld, because the configuration is owed (§spec:system-lifecycle).
  The owed initialization queries shall wait for the probe's answer as
  well as for a status that accepts them.
- When the probe's answer arrives, command access is verified, and the
  link proceeds as one whose handshake verified it.
- While the probe is unanswered past the handshake timeout and the last
  status report shows Idle or Check, the link shall present one
  condition task (§spec:user-tasks): the controller is not reading
  commands, it may be finishing a dwell, or another sender may hold its
  input. The task's action disconnects. It clears when the probe is
  answered or the link closes. In Run, Jog, and Tool the
  configuration-owed task already names the reason. *Why*: a dwell
  reports Idle with the planner and the receive buffer unchanged, which
  is also what a controller reports whose input another sender holds.
  The reports cannot tell the two apart, and the operator can.

**Alternatives rejected**:

- *Judge from status alone in Run and defer the probe until rest.* A
  dwell reports Idle, so rest cannot be told from a held parser. A
  probe sent later also queues behind the lines another link left, and
  their replies would be attributed to the first line sent. A probe
  sent at once marks the end of those lines.
- *A rising `Ln:` as evidence of feeding.* It rises as the planner runs
  blocks already queued, and it is absent without N-words.
- *A falling planner free count as evidence of feeding.* The parser
  reading lines another link left in the receive buffer causes it too.
- *More replies than this link's lines as evidence of feeding.* Lines
  another link left draw replies too, and the controller does not report
  how many lines it holds.
- *A longer handshake timeout.* A held parser waits for the planner to
  drain, for a dwell, or for an operator, and no bound covers all three.
- *A feed hold or a reset to gain access.* The system shall not stop a
  motion to obtain the configuration (§spec:system-lifecycle).
- *Closing with `anotherSender` after a bound in Idle.* It refuses a link
  to a controller finishing a long dwell.

### State Synchronization §spec:state-synchronization

*Status: in progress*

The app mirrors remote grblHAL state locally. Perfect sync is
infeasible — transport is unreliable, reports can be lost, the
controller can change state between polls. The system bounds
staleness and detects divergence.

**Threat model**: Silent transport failure (half-open TCP, NAT
timeout), missed status reports (congestion), independent controller
state change (pendant, alarm), post-gap modal drift, and hung
operations (firmware stall, operator inaction on M6).

#### Status Report Watchdog §spec:status-report-watchdog

*Status: complete*

Staleness threshold 250ms (~31 missed reports at 125Hz). Reuses the
polling loop as an implicit heartbeat — no separate keepalive.
Recovery triggers lightweight re-sync (§spec:post-gap-resync) if gap
exceeded 1s.

Staleness is a derived value (§spec:derived-state): the phase is
`operational` and the time since the last report exceeds the threshold.
A closed link is not stale, because no report is expected on it.

#### Link Quality §spec:link-quality

*Status: in progress*

A machine link can deliver nearly its full report rate and still be
unfit for control. A link that goes silent for a tenth of a second
several times a second loses little from a rate averaged over two
seconds, while jog input arrives unevenly and the position display
stutters. The watchdog (§spec:status-report-watchdog) does not see it
either: its threshold is a silence of 250 ms, and these stalls are
shorter. Link quality measures how evenly status reports arrive and
turns that into a level the operator can read
(§req:success-criteria, criteria 9–11).

**Measures**: over a sliding window of status-report arrivals the system
computes three things.

| Measure | Definition |
|---|---|
| Report rate | Reports received per second |
| Report gap | The interval between consecutive reports: median, 99th percentile, and maximum |
| Answered fraction | Reports received divided by status requests sent |

**Why gaps, not round-trip time**: a status report carries nothing that
pairs it with the request that caused it, and a controller answers a
burst of requests with one report (§req:constraints). Round-trip time
is therefore an estimate that degrades exactly when the link does. The
gap between arrivals needs no pairing and is what the operator
experiences: it is the age of the freshest position on screen.

**Why "answered", not "lost"**: a request that drew no report of its own
was either dropped or coalesced with its neighbors, and the system
cannot tell which. The figure is named for what is known.

**Levels**: each measure maps to healthy, degraded, or poor, and the link
takes the worst of the three. Gap thresholds are multiples of the
backend's status interval (§spec:protocol), so one rule
holds for both backends.

| Level | Report rate | 99th-percentile gap | Answered fraction |
|---|---|---|---|
| Healthy | at least 95% of target | up to 4 intervals | at least 95% |
| Degraded | at least 90% of target | up to 10 intervals | at least 90% |
| Poor | below 90% | above 10 intervals | below 90% |

**Why these gap thresholds**: at an 8 ms interval on a 120 Hz display, a
gap of two intervals repeats at most one frame, which is not visible.
Four intervals is about 32 ms, where motion on screen visibly stutters.
Ten intervals is 80 ms, approaching the delay at which an operator
feels control input lag. The periodic radio stall that prompted this
section measured about 100 ms and lands in poor.

**Why the 99th percentile, with the maximum reported beside it**: one
long gap in a window is a blip, and a level driven by the maximum would
flicker on it. A stall that recurs several times a second moves the
99th percentile. The maximum is shown to the operator but does not set
the level.

**Fast to warn, slow to clear**: the level worsens as soon as the window
measures worse. It improves only after the better level has held
continuously for 10 seconds. **Why**: a link that stalls intermittently
would otherwise flip the indicator several times a minute, and an
indicator that flickers gets ignored (§req:quality-attributes).

**Derived, not stored**: the link level is a derived value
(§spec:derived-state). It is a function of the report arrival times,
the requests sent, the system phase, and its own previous level, which
the hold above needs as an input. The poor-link warning below is a
condition task: present exactly while the level is poor.

**Reporting**: the level drives the performance indicator
(§spec:performance-indicator) in every state. When the level is poor,
the system also raises one warning task (§spec:user-tasks) that states
what was measured and, where a cause is established, what to try. The
task clears when the level leaves poor. A degraded link raises no task:
it has no operator action beyond what the indicator shows, and such
conditions belong in the status bar.

**Link quality does not gate Start**: a poor link does not block or
prompt at program start. **Why**: program streaming is buffered on the
controller and is unaffected by stalls shorter than those buffers
absorb, so blocking would refuse runs that would succeed. What a poor
link harms is real-time control, and the warning task is already
visible beside the readiness guidance (§spec:guidance) when the
operator prepares a run.

**Established causes**: the system suggests a specific cause or remedy
only for a pattern listed here, and words it as likely
(§req:quality-attributes). A pattern is listed when the correlation has
been measured, with the measurement recorded.

| Pattern | Host | Suggested cause and remedy | Evidence |
|---|---|---|---|
| Gaps of 50–150 ms recurring more than once a second, median gap normal | macOS | Peer-to-peer wireless features (AirDrop, Handoff). Turn them off, or use a wired connection | Toggling AirDrop between receive-from-everyone and off switched the stalls on and off on a 6 GHz link; router latency went from a 100 ms maximum to under 9 ms |

Any other pattern is reported by its measures alone.

**Why the host and the pattern, not the network interface**: on macOS
the peer-to-peer interface stays up whether or not it is disturbing the
link, so its presence is not evidence, and the system can neither read
the radio's schedule nor change it (§req:constraints).

**Alternatives rejected**:

- *A longer or heavier average of the rate.* It hides stalls better,
  not worse.
- *Probing the network beside the control connection.* A separate probe
  measures a different path from the one that carries status reports,
  and raw network probes need privileges a sandboxed app lacks.
- *Detecting the cause from interface state.* See above.

A distribution of report gaps over time, for investigating a link, is
deferred (§req:priorities).

#### Feature BLoC Reconciliation §spec:feature-bloc-reconciliation

*Status: complete*

All feature BLoCs tracking operation lifecycle subscribe to
`SystemLifecycleCubit` and reconcile on external machine mode
transitions. Stateless command handlers (work zero, WCS switch) are
exempt.

#### Post-Gap Re-Sync §spec:post-gap-resync

*Status: complete*

A gap that reaches the reconciliation threshold shall owe a refresh of
the modal state (`$G`), the offsets (`$#`), and the settings (`$$`),
and shall not end `operational` status. The re-sync shall be held as
owed while the machine is not at rest, and sent when it comes to rest
(§spec:derived-state). *Why*: the settings dump is refused while a
cycle runs, so a re-sync attempted then is lost. The rejected
alternative, dropping it, leaves the facts the gap may have changed
stale for the rest of the session.

On LinuxCNC the controller owns execution state, so a gap needs no
program-execution resync command: the loaded program and its hold/resume
state are projections of the status snapshot, re-derived when reports
resume (§spec:linuxcnc-program-execution). A reconnect onto a mid-job hold
therefore restores Resume/Stop with no separate adoption step. This resync
covers the modal/offset/settings state that is not snapshot-derived.

#### Streaming Flow Hold §spec:streaming-flow-hold

*Status: complete*

On stale `Bf:` data, the streaming service self-imposes a flow hold
(sender-side pause) rather than a grblHAL feed hold (`!`). The
controller continues executing buffered commands — no machine stop on
transient blips.

#### Operation Timeout §spec:operation-timeout

*Status: in progress*

Program execution (30s after last `ok`), homing (120s). Tool change
has no timeout — operator action required. Timeouts configurable via
machine profile.

A homing attempt that passes its time stays in progress, because the
controller may still be homing. The homing-timeout task reports it until
the attempt ends, and the deadline passing is an event
(§spec:derived-state).

### Communication Failure Hierarchy §spec:communication-failure-hierarchy

*Status: complete*

Errors that cross the transport → protocol → domain boundary carry
typed context so that upstream handlers can discriminate failure
modes exhaustively. A sealed hierarchy replaces the current mix of
flat exception classes, `dynamic` error streams, and untyped
`Object` handlers.

```text
sealed CommunicationFailure
  ├─ TransportFailure          (TCP reset, WebSocket close, timeout)
  ├─ ProtocolFailure           (malformed frame, unknown message type)
  └─ CommandRejection          (error:N response from controller)
```

`CommunicationCoordinationService` propagates
`CommunicationFailure` on its error stream (replacing
`StreamController<dynamic>`). BLoC `onError` handlers switch
exhaustively on the sealed type. Use-case `Result<T, E>` error
types reference the hierarchy where the failure originated in the
communication stack.

**Why sealed, not enum**: Each variant carries distinct payload —
`TransportFailure` holds the socket error and whether the connection
is recoverable; `ProtocolFailure` holds the raw message bytes;
`CommandRejection` holds the `GrblError` with code and description.
An enum cannot carry variant-specific data.

**Why not per-layer exceptions**: Throwing exceptions across async
stream boundaries loses type safety — `onError` receives `Object`.
Sealed values on typed streams preserve exhaustiveness through the
entire pipeline.

#### Deterministic Timer Abstraction §spec:deterministic-timer-abstraction

*Status: complete*

Feature BLoCs that enforce operation timeouts (§spec:operation-timeout) and the
status report watchdog (§spec:status-report-watchdog) each create `dart:async` `Timer`
instances directly. The watchdog already accepts a `DateTime
Function()` clock for deterministic testing, but BLoC timers do not
— tests must wrap the entire body in `fakeAsync` to control time.

A `TimerFactory` abstraction (constructor-injected into BLoCs)
decouples timer creation from `dart:async`. Production code uses the
real factory; tests inject a fake that exposes `elapse()` for
deterministic time advancement without `fakeAsync` ceremony.

**Why**: `fakeAsync` works but couples every timeout test to the
`fake_async` package and requires wrapping the entire test body.
A factory injection makes timeout logic unit-testable with plain
`test()` calls — same pattern as clock injection in
`StatusReportWatchdog`.

### MDI State Refresh §spec:mdi-state-refresh

*Status: in progress*

When the operator sends a state-changing command via MDI (e.g.,
`G92 X1`), the controller executes it immediately (`ok` = done for
non-planner commands), but the app's state model does not learn
about the change until the next explicit query or reconnect. The
connect-time sanity check (§spec:guidance) only fires on connect — so
state-mutating MDI commands produce no UserTask until the next
session.

The system shall re-query affected controller registers after `ok`
for any MDI command that mutates machine state. The fix has two
parts: a command classifier and a per-backend refresh hook.

**Command state classifier**: A pure function in `gcode_core`
classifies a G-code line by which machine state registers it
mutates. Returns a set of affected register groups (coordinate
offsets, tool state, active codes). The set of state-mutating
commands is small and defined by the G-code standard:

- Coordinate offsets: G92, G92.1, G92.2, G92.3, G10 L2/L20
- Home positions: G28.1, G30.1
- Tool length offset: G43, G43.1, G43.2, G49
- Tool: T, M6, M61

No G-code interpreter needed — pattern match on the G/M word.

**Backend refresh hook**: the classifier is backend-neutral
(`gcode_core`); the refresh it triggers is per-backend, owned below the
§spec:backend-seam seam. On grblHAL, after `ok` for a command whose
classifier output is non-empty, the communication layer re-queries the
affected registers (`$#` for coordinate/TLO state, `$G` for active
codes/tool); the response flows through `MachineMessageDistributor`
into the existing cubit/service streams. On LinuxCNC the hook is a
no-op: the whole-state poll carries the active `g5x_offset`, `g92_offset`,
and `tool_offset` every cycle, and the backend parser shall project the G92
and tool length offsets into the same updates the grblHAL `$#` reply
produces, so a mutated register surfaces on the next poll without a query.
The poll also carries the interpreter's active codes (`gcodes`, `mcodes`)
and its feed and speed (`settings`), and the backend parser shall project
them into the same modal state the grblHAL `$G` reply produces, with the F
and S words among the G words. A snapshot without active codes yields no
modal state. The cached-fact rules of §spec:derived-state apply unchanged:
a modal state discarded on motion is refilled by the next snapshot at rest.
The snapshot carries no tool number, so that fact stays absent on LinuxCNC
rather than being remembered from an earlier poll. The inactive G5x slots
and the stored G28 and G30 positions are not in the poll either: the
offsets query reads them from the bridge's stored parameters, and the
backend names them stale whenever the snapshot's parameter epoch moves
(§spec:linuxcnc-backend). No backend-neutral layer
(cubit, sanity check service, use case, UI) issues a refresh query —
the UI-fired `$#` §spec:work-coordinate-control removed is the leak this
hook replaces.

**Program lines**: A cached controller fact that a program line changes
(fixture offsets, home positions, tool length offset, active codes and
tool) shall be refreshed before it is next used. A run that sets a work
offset, selects a system, or changes units shall leave the fixture table
and the reported modal state showing the controller's values, not the
values from the start of the run.

*Why*: the controller owns these registers, and a program line mutates
them exactly as an MDI line does. The DRO stays correct because it reads
the work offset and system from status reports, while the fixture table
and the modal state are read only from `$#` and `$G`.

**Why classify, not always re-query**: Most MDI commands (`G0`,
`G1`, `M3`, `M5`) do not mutate persistent state. Re-querying `$#`
and `$G` after every `ok` would double the command traffic. The
classifier limits re-queries to the ~15 commands that actually
change state.

### VFD Telemetry §spec:vfd-telemetry

*Status: not started*

A grblHAL controller wired to a Modbus VFD (via the `modvfd` plugin)
exposes only output frequency in its status reports. Operators
running a router through sheet goods cannot see spindle current,
estimated torque, drive temperature, or fault codes — the signals
that predict tool breakage, thermal limits, and unattended-job
failure. The data exists on the VFD; the host has no path to it.

The system shall surface vendor-specific VFD telemetry in the Rove
UI by extending `modvfd` with a small set of operator-configurable
read slots, polled on the existing Modbus cycle and reported in the
realtime status stream alongside frequency.

**Design decisions**:

- **Generic register slots, not named fields**: `modvfd` exposes N
  configurable read slots (default `N=3`, compile-time
  `VFD_TELEMETRY_SLOTS`). Each slot is a `{register, mul, div,
  signed}` tuple stored as grblHAL `$` settings. The firmware
  attaches no meaning to a slot — Rove decides at runtime what each
  slot reads. Labels and units live in Rove's vendor profile JSON.
- **Vendor profiles in Rove**: Rove ships JSON profiles for known
  drives (Delta MS300/C2000, Hitachi WJ200, Yaskawa GA500, ABB
  ACS580, Huanyang HY-generic). A profile lists available
  telemetry channels (label, unit, register, scaling, signed); the
  operator selects which N to stream live. Toggling a channel in
  the UI rewrites the corresponding `$` settings via the standard
  grblHAL settings interface — no novel realtime command, no
  firmware reboot.
- **New `|VFD:` realtime report field**: `modvfd` today does not
  emit any field in the realtime status report — spindle RPM
  surfaces through the generic `|FS:` field at the spindle HAL
  layer. The patch registers an `on_realtime_report` hook that
  emits a new `|VFD:s0,s1,s2` field when any telemetry slot is
  configured, and emits nothing when all slots are zero. Rove
  parses the field positionally and rejoins values with the slot
  configuration it wrote. Bandwidth cost is ~3 short decimals per
  status report — negligible at typical poll rates.
- **Faults occupy a regular slot**: A drive fault register (e.g.,
  Delta `2201h`) is just another slot when the operator wants it
  visible. Treating faults as a special always-on channel would
  bake vendor knowledge into firmware and is rejected for the same
  reason as named slots.
- **Read-only**: This section covers telemetry only. Modbus writes
  beyond `modvfd`'s existing run/stop/freq commands (parameter
  setup, V/f curve tuning, fault history reads) require either a
  separate setup tool or a future passthrough mechanism — out of
  scope here.

**Why generic slots over named fields**: A named-slot design
(`torque_reg`, `current_reg`, …) bakes vendor assumptions into
firmware, inflates the upstream patch, and forces a firmware change
whenever Rove wants to surface a new channel. Generic slots keep
`modvfd`'s existing "lowest-common-denominator Modbus driver"
philosophy intact, push vendor knowledge into host-side data, and
reduce the upstream patch to a small loop over a settings array.

**Why N=3 by default**: Three channels cover the operator-critical
trio for through-cutting (output current, estimated torque,
drive/IGBT temperature) without inflating the realtime status
report or the `$` settings table. Advanced builds can raise
`VFD_TELEMETRY_SLOTS` at compile time. A higher default would pay
flash, settings-EEPROM, and report-bandwidth cost for channels
most users won't enable.

**Why `$` settings rather than a new realtime command**: grblHAL
already supports runtime `$` writes from the host. Rove treats
slot reconfiguration as a settings write — no new protocol, no new
parser path, no new failure mode. The firmware change is a single
read loop and a status-report extension.

**Why telemetry is read-only at this layer**: A bidirectional
Modbus passthrough (`<modbus:read,…>` / `<modbus:write,…>` realtime
commands) would maximize extensibility but requires binary payload
encoding in the realtime stream, bus-arbitration scheduling against
`modvfd`'s own polls, and a write allowlist to prevent operator
mis-writes from bricking a drive. The cost is disproportionate to
current user value — telemetry covers the dashboard need; parameter
setup is a once-per-install operation served by a vendor keypad or
a one-shot Modbus tool. Passthrough may be revisited if a concrete
in-app workflow (parameter setup wizard, fault history scrollback,
V/f tuning) demands it.

**Observable behavior**:

- With a Delta MS300 wired to grblHAL via `modvfd` and the MS300
  vendor profile selected, the operator sees live output current,
  estimated torque (signed %), and IGBT temperature in the Rove UI,
  updating at the realtime status report rate.
- The operator can swap any of the three live channels for another
  channel from the vendor profile (e.g., replace IGBT temperature
  with active fault code) without restarting the controller or the
  app. The change takes effect on the next status report.
- With a drive whose vendor profile is unknown, the operator can
  hand-enter `{register, mul, div, signed}` for each slot via an
  advanced settings UI; Rove labels them generically ("Channel 1",
  "Channel 2", …).
- With `modvfd` running an unpatched firmware (no telemetry slot
  support), the `|VFD:` field is absent from the realtime status
  report. Rove hides the telemetry panel rather than reporting
  zeros.
- Telemetry channels are read-only. No UI affordance writes to a
  VFD register beyond `modvfd`'s existing run/stop/frequency
  commands.

**Upstream coordination**: The firmware change lands as a patch to
`grblHAL/Plugins_spindle/vfd/modvfd.c` (~150–200 lines: settings
registration for the slot table, an extension to the existing
Modbus poll/response handlers to read configured slots, and a new
`on_realtime_report` hook emitting the `|VFD:` field). Acceptance
upstream is contingent on the patch staying vendor-agnostic — the
generic-slot design is chosen partly to make that case.

---

## G-Code Processing §spec:gcode-processing

*Status: in progress*

### Parser §spec:gcode-parser

*Status: in progress*

The `GCodeParser` processes G-code files in a single pass and produces
a `GCodePath` containing:

- `motionCommands` — G0 (rapid), G1 (linear), G2/G3 (arc) with
  position, type, and feed rate
- `pointsOfInterest` — non-motion events (M0, M1, M6, G28, G30)
  with position from modal state at point of encounter (see [§spec:gcode-points-of-interest])
- A bounding box (min/max coordinates across all axes)
- Total operation count

The parser handles comments (`;` and `(...)` styles) and tracks modal
state (feed rate, coordinate system, units, position).

#### Unified command model

Three independent parsing/filtering passes currently produce parallel
representations of the same G-code file: `GCodeParser` emits
`GCodePath.motionCommands`, `PreRunValidationCubit.parseGCodeCommands()`
filters blanks/comments into `List<String>`,
`NWordInjector.injectFileLineNumbers()` filters and prefixes with
N-words. Each re-derives file line mapping independently. Bugs arise
when consumers confuse segment indices with file line indices.

`GCodePath` shall be the single parsed owner with filtered views
sharing a common `GCodeCommand` base that always carries
`fileLineIndex`:

```text
sealed GCodeCommand
  fileLineIndex: int
  rawText: String
  ├── MotionCommand (position, center, feedRate, ...)
  └── NonMotionCommand (M-codes, S-codes, other executable lines)
```

`GCodePath` gains `executableCommands` (all non-blank, non-comment)
alongside existing `motionCommands`. `NWordInjector` and
`PreRunValidationCubit` consume `executableCommands` instead of
re-parsing. `SegmentViolation` references `MotionCommand` directly.

**Why sealed**: Motion commands carry position, center, and feed
rate. Non-motion commands carry none of that. A single class with
nullable fields obscures which commands produce geometry. The sealed
hierarchy makes consumers handle each case explicitly.

### Processing Pipeline §spec:processing-pipeline

*Status: complete*

The `GCodeProcessor` singleton coordinates parsing and scene updates.
When a file is loaded, it emits a stream of `GCodeProcessingEvent`
values (started → parsing → completed/failed), and a parse again in new
start modes emits parsing → completed/failed. The parsing and completed
events carry the parse's key, the program value and its start modes
(§spec:memoized-derivations). The `SceneManager` subscribes to this
stream and triggers scene rebuilds on a completion whose key is the
processor's current one.

### MotionPlan Hierarchy §spec:motionplan-hierarchy

*Status: complete*

The system generates procedural machine motion for operations beyond
G-code file playback: clearance routing between destinations, rapid test
patterns, cutting test patterns, and probe approaches. Each generated
motion needs both visualization (render as segments) and execution
(serialize to G-code), but these concerns have different lifecycles:
geometry updates per-frame during preview, G-code is produced only when
the user commits to execution.

`MotionPlan` is a sealed class hierarchy in `gcode_core` that unifies
all procedurally generated motion. Every subtype provides:

- `List<Segment> segments` — geometric representation for visualization.
  The renderer already consumes `List<Segment>`; no rendering pipeline
  changes are required.
- `List<String> toGCode()` — serialization to G-code command strings
  for machine execution. Produced on-demand, not cached.
- `Distance distance` — total travel distance (sum of segment distances).
- `Duration? estimatedTravelTime` — aggregate of segment travel times.
- `Point interpolate(double t)` — parametric position along the plan
  (t in [0, 1]), following the segment-based path.
- `BoundingBox bounds` — axis-aligned bounding box of all segment
  endpoints.

**Coordinate invariant**: All MotionPlans operate in machine coordinates
(MPos). When routing to work coordinate positions, callers convert to
MPos before constructing the plan. This matches the existing `Route`
convention (see route.dart coordinate system design decision).

**Units invariant**: Every MotionPlan computes in millimetres. Each line
it generates that carries a length or a feed rate shall name `G21`, and
so shall each line a use case adds to a plan, such as the probe line
after a `ProbeApproach`.

**Distance mode invariant**: Each generated motion line outside machine
coordinates shall name its distance mode: `G91` for a probe, retract, or
touch travel relative to where the tool stands. A sequence that names
`G91` shall end in `G90`. A `G53` line is absolute in machine
coordinates, and grblHAL takes `G10` axis values as absolute (`gcode.c`,
step 19 of `gc_execute_block`), so neither names a mode. A property
test shall switch over the sealed hierarchy, so a new subtype does not
compile until the test covers it.

*Why* the distance mode: a program can leave the controller in `G90`,
and a relative `G38.2 Z-25` read as absolute probes to work Z -25
instead of 25 mm down.

*Why*: a controller reads a line in its current units, and a program can
leave them at `G20`. A route or probe generated after such a program
would move 25.4 times as far as planned. Naming the units on each line
holds whatever line ran before it; a single `G21` at the start of a
block would not hold for a line sent on its own.

**Subtype catalog**:

| Subtype | Purpose |
|---------|---------|
| `ClearanceRoute` | 3-segment clearance path between two MPos points (lift → lateral → descend). Renamed from `Route`. |
| `RapidTestPattern` | Reciprocating rapid moves along a single axis for testing axis motion. |
| `CuttingTestPattern` | Plunge → cut → retract sequence for verifying feed rates and depth of cut. |
| `ProbeApproach` | Positions the tool above/beside a probe target point. The actual G38.x probe command is issued by the use case, not the plan. |

**Why sealed hierarchy**: Sealed classes give exhaustive switch coverage.
Adding a new motion pattern forces callers to handle it. The hierarchy
is intentionally flat — subtypes do not share implementation beyond
what `MotionPlan` provides. Each subtype owns its segment generation
and G-code serialization.

### Clearance Route Extension Seams §spec:clearance-route-optimization

*Status: complete*

The open edition builds sharp clearance routes. Two seams let a pro
edition extend this:

- **Construction seam**: `ClearanceRoute.fromSlots()` accepts
  pre-computed structural segments (lift, blend, traverse, blend,
  descend), so another builder's route needs no change to the route
  geometry or the rendering pipeline.
- **Invocation seam**: the `RouteBuilder` domain service
  (§spec:route-construction-service) is bound through DI, so another
  builder needs no change to `RouteManagementCubit`.

The `MachineKinematics` interface in `gcode_core` is a
controller-agnostic boundary for kinematic parameters.

### Dynamic Through-Cut Depth Correction §spec:through-cut-depth-correction

*Status: in progress*

Wood stock varies in thickness. CAM generates G-code assuming a nominal
stock thickness `T_nom` and programs through cuts at
`Z = -(T_nom + overcut)`, where overcut is typically 0.5–2mm to guarantee
part separation. When real stock thickness `T_real ≠ T_nom`:

- **Thinner stock**: the tool overshoots into the spoilboard by
  `(T_nom - T_real) + overcut` — unnecessary spoilboard damage that
  degrades vacuum hold-down.
- **Thicker stock**: the tool stops short of the bottom face — parts do
  not separate.

Re-entering CAM to adjust stock thickness per sheet is impractical in a
production routing workflow with variable natural materials.

**Solution**: The system preprocesses loaded G-code before streaming,
clamping all Z values that would penetrate below the probed spoilboard
surface to `Z_spoil + ε`, where `ε` is a controlled minimal overcut
(configurable, default 0.2mm). X and Y coordinates are unchanged. All
Z values above the spoilboard surface pass through unmodified.

**Two reference planes**:

| Plane | Source | Lifecycle |
|-------|--------|-----------|
| Spoilboard surface (`Z_spoil`) | Probed after surfacing | Capability-dependent — see "Spoilboard as session prior" below |
| Workpiece top (`Z_top`) | Probed each time stock is loaded | Per-job |

Actual stock thickness is `T_real = Z_top - Z_spoil` in WCS. The
system does not need nominal thickness from CAM — it measures both
planes directly.

**Spoilboard as session prior**: `Z_spoil` is captured in MPos at
probe time, but grblHAL applies the active TLO to MPos reporting, so
the stored value is coupled to the tool length in effect during the
probe:

```text
Z_spoil_MPos = spindle_gauge_line_MPos − tool_length_at_probe
```

On machines with a **repeatable spindle interface** in regime E
(see [§spec:z-axis-reference-chain]), tool length is persistent and `Z_spoil_MPos` remains
valid across power cycles until the spoilboard is resurfaced.

On machines with a **non-repeatable spindle interface** (regimes A,
B), tool length drifts with every collet cycle. A stored
`Z_spoil_MPos` is silently offset by accumulated drift — no error,
no warning, just slowly increasing spoilboard gouge or air cut
depending on drift direction. To prevent this silent failure mode,
`Z_spoil` is stored with a validity witness — the context under
which it was captured:

```text
spoilboardReference:
  mposZ: <float>
  capturedAt: <iso8601>
  capturedUnderWco: <float>          # WCS Z offset at probe time
  capturedAtClampingEpoch: <int>     # toolClampingEpoch at probe time
```

At session start, the system compares the current `toolClampingEpoch`
([§spec:z-axis-reference-chain]) against `capturedAtClampingEpoch`:

- **Epoch matches** (within-session continuation): prior is trusted,
  spoilboard node locks normally.
- **Epoch differs, repeatable spindle**: prior is trusted (tool
  length is persistent across the epoch boundary). Optional re-probe
  for thermal drift.
- **Epoch differs, non-repeatable spindle**: prior is presented as a
  hint. The spoilboard node oscillates per the [§spec:z-axis-reference-chain] DOF animation
  until the operator either re-probes or explicitly acknowledges the
  prior as valid for this session. The rewriter below refuses to run
  until the node is locked.

**Why require explicit acknowledgment rather than auto re-probe**:
Re-probing the spoilboard requires moving the spindle to a probe
location, which may be obstructed by the current workpiece clamping.
Forcing a re-probe on every session is operationally hostile.
Presenting the prior with a one-tap "re-probe" or "confirm
unchanged" affordance lets the operator make the call.

**Minimum overcut floor depends on workpiece Z probe type**: `ε`
must exceed the combined error budget of spoilboard flatness
tolerance and probe accuracy. The machine profile's
`workpieceZProbe.type` field ([§spec:z-axis-reference-chain]) sets a floor:

| Probe type | Minimum `ε` |
|---|---|
| `touchProbe3D` | 0.1 mm |
| `touchPlate` | 0.2 mm (default) |
| `paper` | 0.4 mm |
| `none` | Rewriter refuses to run |

The operator can increase `ε` above the floor but not below.
Configuring `ε` below the floor for the current probe type is a
configuration error.

**Through-cut detection**: The system identifies through-cut toolpaths
as all moves whose Z coordinate equals or is within a tolerance band of
the parsed G-code AABB's `zMin`. A pocket at the same depth as through
cuts is functionally equivalent — it also reaches the material bottom —
and receives the same treatment. The tolerance band accounts for
floating-point imprecision in G-code coordinates.

**Rewrite rule**: For any G-code move where `Z_commanded < Z_spoil`:

```text
Z_rewritten = Z_spoil + ε
```

This applies to G0, G1, G2, and G3 moves. Only the Z word is modified;
X, Y, I, J, K, F, and S words pass through unchanged. Modal state
tracking ensures the rewriter handles implicit Z (repeated from a
previous command).

**Why Z-clamping over path reconstruction**: Tabs, helical lead-ins,
ramp entries, and multi-pass step-downs all contain Z values. With
variable stock thickness, every one of these features is already
geometrically imprecise relative to the spoilboard — the error exists
today in any shop running variable-thickness stock. Z-clamping corrects
the floor without disrupting the relative geometry above it:

- **Tabs**: Tab Z values are above the spoilboard surface (they hold
  parts in). Clamping does not affect them.
- **Helical lead-ins**: The helix bottom is clamped; the helical arc
  X/Y geometry is preserved. The final plunge depth changes by the
  thickness delta, which is smaller than a typical step-down depth.
- **Ramp entries**: Same treatment as helical — the ramp's lowest Z
  is clamped, upper portion unchanged.
- **Multi-pass step-downs**: Intermediate passes are above the
  spoilboard surface and pass through unmodified. Only the final pass
  (at or near zMin) is rewritten.
- **Tool deflection**: At full-depth through cuts, tool deflection is
  already present. Reducing unnecessary overcut depth marginally
  reduces deflection (shorter unsupported tool length).

**Processing pipeline integration**: The rewriter sits between "file
parsed" and "stream to controller" in the `GCodeProcessor` pipeline.
The original parsed `GCodePath` is preserved for visualization. A
rewritten command stream is produced on-demand when the operator
commits to execution. The 3D visualizer can optionally show the
corrected depth (togglable).

**Operator workflow**:

1. Load G-code file — parser extracts AABB, detects candidate
   through-cut Z plane
2. System highlights detected through-cut paths in the 3D view
   (distinct color or annotation)
3. Operator probes workpiece top → `Z_top` established
4. `Z_spoil` resolved from session prior (locked) or re-probed
   (see "Spoilboard as session prior" above)
5. System displays: detected through-cut Z, actual stock thickness,
   corrected cut depth, overcut amount
6. Operator confirms or adjusts `ε`
7. On cycle start, rewritten commands stream to the controller

**Dependency**: Consumes the workpiece geometry model from [§spec:work-envelope-protection]
(material top Z, spoilboard surface Z). The `spoilboardReference`
session prior (above) provides `Z_spoil`, subject to validity-witness
checks against the current `toolClampingEpoch` ([§spec:z-axis-reference-chain]). The
top-of-stock probe during work zero setup provides `Z_top`.

**Open items requiring resolution**:

- **Detection confidence**: When through cuts and deep pockets coexist
  at different Z levels, the zMin heuristic may misclassify deep
  pockets. Closed-contour analysis (through cuts are typically closed
  profiles) or operator confirmation may be needed for ambiguous cases.
- **Tab height verification**: While tabs are above the clamping plane
  and thus unaffected by Z-clamping, the system should verify that tab
  heights remain structurally adequate for the corrected stock thickness.
  A tab designed for 18mm stock may be undersized for 25mm stock.
- **Arc Z interpolation**: G2/G3 arcs with Z movement (helical arcs)
  need the Z endpoint clamped. If only the endpoint is clamped but the
  start is above the spoilboard, the helix pitch changes. Whether this
  matters depends on the arc's Z span relative to the clamping delta.
- **Minimum overcut floor**: `ε` must account for spoilboard flatness
  tolerance. A surfaced spoilboard is not perfectly flat — `ε` should
  exceed the measured or estimated spoilboard surface variation.

### G-Code Points of Interest §spec:gcode-points-of-interest

*Status: in progress*

A loaded G-code program contains low-frequency, high-consequence events
that operators need to verify visually before running a job. The system
extracts these events and renders them as annotated markers in the 3D
visualizer alongside the toolpath geometry.

**Supported event types**:

| Type | Trigger | Position source | Why annotate |
|------|---------|-----------------|--------------|
| Program start | First motion command | Command endpoint | Verify entry point matches work setup |
| Program stop | Last motion command | Command endpoint | Verify exit clears workholding |
| Tool change | M6 | Last motion position before M6 | Operator must act; verify clearance height |
| Program pause | M0, M1 | Last motion position before M0/M1 | Operator intervention required |
| Home return | G28, G30 in G-code | Intermediate point from command; final position from controller EEPROM (§spec:named-destinations) | Rapid to machine home — verify clearance path |

G38.x probe commands are excluded. They rarely appear in
CAM-generated files — probing is sender-driven (TLO macros, work zero
routines, surface mapping). Autoleveling probe grids would produce
hundreds of markers, creating clutter.

**Parser integration**: The `GCodeParser` already walks every line and
tracks modal position state. POI extraction extends the parser's
single pass rather than duplicating line iteration in a separate
service. `GCodePath` carries two output lists:

- `motionCommands` — motion commands (G0–G3), renamed from `commands`
  to clarify scope as the parser gains additional output types.
- `pointsOfInterest` — non-motion events (M0, M1, M6, G28, G30)
  with position inherited from the parser's modal position state at
  the point of encounter.

**Position correlation**: M0, M1, and M6 do not carry explicit
coordinates. The parser assigns the current modal position (endpoint
of the most recent motion command) as the POI position. G28/G30
carry explicit intermediate coordinates in the command. For G28/G30,
the final EEPROM-stored position (from `$#` via §spec:named-destinations) is resolved
downstream when connected.

**Rendering**: POI markers use the established marker + callout label
pattern (§spec:labeled-points). Each event type maps to a distinct
`LineCategory` so the visualizer theme can assign differentiated
colors and iconography. POI markers belong to the `gcode` scene
category — they appear and disappear with the loaded file, not
with machine connection state.

---

## Frame Budget §spec:frame-budget

*Status: in progress*

Rove holds the display's refresh rate, 60 to 120 frames per second,
while the machine moves, a program streams, and the operator orbits
the 3D view (§req:quality-attributes). The 3D view animates its camera
every frame, so the application never idles and every frame pays for
whatever work runs in it. A missed frame shows as a stutter in the
toolpath or the DRO. That stutter is the latency-laden behavior Rove
exists to replace.

The system meets the budget under five rules:

- **Rate is never traded away.** The system shall not throttle, cap,
  or skip a display, render, or status-update path to fit the budget.
  When work does not fit in a frame, the work becomes cheaper.
- **Invariant work runs once.** Work whose inputs have not changed
  shall not run again. A change of reference frame, such as touching off a
  work offset, moves existing geometry rather than rebuilding it
  (§spec:reference-frame-transforms). Rebuild scope applies the same
  rule to the widget tree (§spec:widget-rebuild-scope,
  §spec:ui-rendering-performance).
- **The UI isolate does only frame work.** Work that scales with
  program size shall run off the UI isolate, so loading or re-deriving
  a large program costs no frames (§spec:off-isolate-geometry). The
  parse of the loaded program, and its parse again in other start modes,
  shall run on a background isolate that hands its result over without a
  copy. A newer program, a clear or other start modes supersede a parse in
  flight, and a superseded parse shall report nothing.
- **Steady state allocates nothing that outlives a frame.** Per-frame
  and per-report paths shall reuse their native and GPU resources and
  release what they create. An asynchronous update that spans frames
  runs at most once at a time, and newer input replaces any queued
  input, so updates neither pile up nor fall behind
  (§spec:live-label-textures).
- **Budgets ratchet.** CI measures frame cost against a committed
  baseline that only moves toward cheaper
  (§spec:frame-budget-ratchet).

**Observable behavior**: the performance indicator
(§spec:performance-indicator) reports the display's frame rate while
the operator orbits the 3D view during a running program with a
120,000-segment toolpath, while a program of that size loads, and
while the operator touches off a work offset.

**Why no rate limits**: a lower rate is the failure the product exists
to avoid. A cap also hides a cost rather than removing it, and the cost
returns when the rate is restored. Limiting one component, such as
redrawing a label at a fraction of the report rate, was rejected for
the same reason.

**Why the 3D view renders every frame**: rendering only when the scene
changes was rejected. The camera animates continuously, and a view
that renders only on change hides its per-frame cost until the scene
moves, which is when the operator is watching.

---

## 3D Visualization §spec:visualization

*Status: in progress*

### Renderer Architecture §spec:renderer-architecture

*Status: in progress*

The system uses a single rendering backend:

| Backend | Engine | Platforms |
|---------|--------|-----------|
| **Thermion** | Filament (Google) | macOS, iOS, Android, Linux, Windows |

`ThermionBackend` implements `CncSceneRendererBackend`, which defines:

- `initialize()` — set up the rendering context
- `updateCategory()` — incremental updates to a single scene category
- `setCameraState()` — camera positioning
- `prepareFrame()` — per-frame rendering

§spec:renderer-interface replaces this interface with one that carries
no CNC or engine vocabulary.

The backend draws each `tech_vis` primitive kind as the package's
renderer guide states. A line is a screen-space quad of constant pixel
width at any depth. A quad is a filled face through its four corners.
A billboard is the app's text, rasterized in the theme's typeface, on a
quad of the pixel size the text resolver reported. A marker is the
package's unit-sphere mesh, scaled each frame by the transform
`MarkerFactory.transform` returns. A mesh, such as the tool indicator,
is drawn as given. Billboard placement, callout leaders, and marker
transforms are recomputed every frame from one camera basis.

**Why Filament**: PBR materials, cross-platform shader support, and
GPU-accelerated rendering on all target platforms. True batching (all
geometry in minimal draw calls) handles 120,000+ triangle scenes.

**Display integration**: Thermion renders offscreen in its own
Filament GPU context and ferries frames to Flutter via
`TextureRegistry`. Where both contexts share a GPU (Metal/macOS) this
is zero-copy via a shared `IOSurface`; elsewhere it may cost a GPU
copy. Frame pacing is Thermion's free-running request loop, not
vsync-locked — a thermion_flutter implementation choice, not a
Filament limitation.

On Linux the app renders with Flutter's Skia renderer, not Impeller:
under Impeller the ferried texture arrives without error and is not
drawn, so the 3D view is blank. The Skia opt-out is temporary, because
Flutter has said it will remove the opt-out; the lasting fix is a
Linux texture path that Impeller draws.

**Why accept the texture-ferry overhead**: It is the only stable
cross-platform embedding today. If Flutter's `flutter_gpu` API
stabilizes on desktop, a direct custom renderer would eliminate the
two-context overhead; Rove's primitives (lines, quads, billboards,
unlit models) are within its capability. Tracked at the
[Flutter GPU dashboard](https://github.com/orgs/flutter/projects/134/views/1).

#### Off-Isolate Geometry Build §spec:off-isolate-geometry

*Status: complete*

Toolpath scene geometry is built on one long-lived background isolate,
the geometry worker. That covers segment derivation from the parsed
program, arc tessellation, and packing per-vertex attributes into typed
buffers. The UI isolate receives finished typed buffers and submits them
to the renderer, and renderer calls stay on the UI isolate. When a
program loads, the 3D view and the rest of the UI shall keep the
display's frame rate, and the toolpath shall appear once its geometry is
ready.

The toolpath of each frame signature but the machine one
(§spec:reference-frame-transforms) is built on the worker. The
machine-frame and spanning segments are built on the UI isolate as line
elements, from a sort of the program's segments by signature that runs
once per program.

*Why*: a program holds few machine-frame or spanning segments, typically
its `G53` park and tool-change moves. A signature with a start-relative
axis can hold the whole program, as a 2D program's does. The worker
request carries no work offset or start position, so the worker builds
each signature in its own frames and a translation places it.

The worker holds each category's program. The program shall cross to
the worker once per load, as its text, the modes its parse starts in and
the frame signature it draws, and the worker shall parse it there. A later build or recolor of the same program
shall send only the inputs that changed: the violating motion indices
and the visualization style. A recolor shall return only each batch's
per-vertex colors, which the renderer writes into the existing vertex
buffers; when the colors no longer fit the built layout, the renderer
rebuilds the category. Each category shall have at most one request in
flight, a newer request shall replace a queued one, and the system
shall discard the result of a request that newer input overtook
(§spec:frame-budget). The worker starts with the first request and
stops when the renderer is disposed.

Superseded work runs to completion on the worker rather than being
cancelled mid-build, so under rapid updates the newest result can trail
the newest input by up to two builds: the one in flight, then its own.
This latency is accepted. Cancelling a build in progress would need
cooperative checks inside segment derivation and packing, and the trail
stays bounded because a newer request replaces any queued one.

**Why a background isolate**: the work scales with program size, and
Dart runs synchronous work to completion on the isolate that starts
it. On the UI isolate, a large program blocks every frame until the
build ends. Typed buffers cross the isolate boundary without
per-element copying, whereas a list of line primitives is copied object
by object, so the isolate returns buffers rather than primitives.

**Why a long-lived worker**: sending a message copies its object graph
on the sending isolate, so a one-shot isolate per build makes the UI
isolate copy the whole program for every build and recolor. Holding the
program in the worker leaves a recolor's UI-isolate cost proportional to
its changed inputs rather than to the program.

**Why the worker parses the text**: a parsed program is a graph of
objects, so sending it costs the UI isolate a copy that scales with the
program. A string is immutable, so the program's text reaches an
isolate of the same group without a copy. The worker parses the text in
the start modes of the parse the scene draws, so both read the same
moves. The worker returns
buffers as transferable typed data, so they arrive without a second
copy.

**Alternatives rejected**: spreading the build across frames on the
UI isolate still spends the frame budget and complicates discarding a
stale build. A native builder would add a second language to the
geometry pipeline, and a background isolate already removes the frame
cost.

#### Live Label Textures §spec:live-label-textures

*Status: complete*

A callout whose label is live text keeps one texture for its lifetime
and redraws its pixels in place. The machine-position callout is one: it
shows live coordinates in the 3D view, so its text changes with every
status report while the machine moves. Each redraw shall release the
intermediate images and text layouts it creates. At most one redraw
shall be in flight. A report
that arrives during a redraw replaces any pending text, and the newest
text is drawn next. The callout redraws for every report that changes
its text (§spec:frame-budget).

**Why one redraw in flight**: rasterizing text and reading the pixels
back from the GPU can take longer than a frame. Overlapping redraws
hold their intermediate images until garbage collection, which shows
as memory growth and frame stalls while jogging. A single in-flight
redraw with newest-wins replacement bounds that cost and still shows
the latest position.

**Deferred alternative**: drawing the label from a glyph atlas,
rasterized once and composed as textured quads, removes rasterization
and readback from each update. It applies if the in-place redraw does
not fit the frame budget.

#### Engine-Neutral Renderer Interface §spec:renderer-interface

*Status: complete*

The app hands the renderer `tech_vis` primitives and the scene content
around them, and an engine implementation draws them. The interface
between them shall carry no CNC vocabulary and no engine type. The app
shell's composition root is the only place that names an engine
implementation (§spec:layered-design).

The interface takes:

- named categories of scene elements (primitives, callouts, models,
  program lines and movable segments), each replaced whole or with its
  line colors rewritten in place;
- a transform per category, which moves the category's geometry without
  rebuilding it (§spec:reference-frame-transforms);
- in-place updates to the endpoints and opacity of a category's movable
  segments, and to a callout's text (§spec:live-label-textures);
- a category's progress: a cursor its lines dim behind and a window end
  they highlight up to, read against the progress each line carries and
  held across the category's rebuilds. The caller replays progress to a
  renderer it attaches later, and the renderer keeps it across rebuilds
  of the category;
- the camera's pose, in the scene's declared `CoordinateConvention`, and
  each frame's lens and viewport, which the camera system owns
  (§spec:camera-lens);
- a resolver from each primitive's key to its color and line style, from
  a callout's chrome key to its leader and border color, and from a ground
  plane's fill key to its fill color at the fill's opacity.

Program lines carry a program and its inputs, and the renderer builds
their lines off its drawing isolate (§spec:off-isolate-geometry). The
program crosses to the building isolate once per category and is
prepared there, such as by a parse. A later build of an equal program
sends only the inputs, and a recolor rewrites the built colors while
the layout fits. Movable segments are placed one by one, so a
category's endpoint and opacity updates apply to the category that
holds them. An update set while the category rebuilds applies to
the category that lands, and the caller replays the newest of each to a
renderer it attaches later, as it does progress. A category holds at most one of each. The renderer
dispatches on the element type, and no category name or category class
carries meaning across the interface.

*Why a program the element carries*: the toolpath's build parses
G-code, which is CNC work, and it scales with the program, so it
belongs off the drawing isolate. An element that carries the program
and its build keeps the parse above the interface and the isolate
boundary in the renderer. Prebuilt packed buffers in the element were
rejected, because packing is the engine's format and the interface
names no engine.

It reports the camera each frame was drawn with, for overlays that
follow the drawn view. It reports nothing about the scene's content:
the scene reads model bounds from their files (§spec:model-bounds).

CNC meaning maps onto these operations above the interface:

| `CncSceneRendererBackend` | Under the interface |
|---|---|
| `setProgramTranslation` | The transform of the program-frame categories |
| Machine position and spindle nose in `prepareFrame` | The transform of their categories |
| Machine-position callout in `prepareFrame` | An in-place text update of that callout |
| `updateRouteSegmentEndpoints`, `updateRouteDimming` | Endpoint and opacity updates of the routes category's movable segments, which `SceneComposer.routeSegments` builds |
| `CncSceneCategory.toolpath` | A `ToolpathSource`, the program lines of each toolpath category, whose `ToolpathProgram` parses on the building isolate |
| `idleModelCenter` | None. The scene reads the idle model's bounds from its file (§spec:model-bounds) |
| `setVisualizerTheme(Object)` | The resolver, which `CncSceneTheme` implements |
| Execution progress in the frame context | The progress of each category that draws a toolpath, which `SceneManager` sets as the run advances |
| Callout chrome chosen by the machine-position key | The callout's chrome key, which the composer sets and the resolver maps to a color |
| `setMachineLimits` | None. The `ToolpathStyle` a toolpath build is handed carries the limits, and the build encodes feed rate and spindle speed into toolpath colors before the scene reaches the renderer |

The interface is pure Dart. The rendered view is a Flutter widget, which
the composition root takes from the bound implementation and gives to
the visualizer, so the interface carries no `Object`-typed widget. An
implementation maps the declared convention to its engine at its render
boundary, as `FilamentSpace` does for Filament (§spec:coordinate-system).
An implementation shall place every primitive within the tolerance it
records against `tech_vis`'s reference screen geometry.

The interface, `SceneRenderer`, and the scene element types it takes
live in `tech_vis_renderer`, which shall depend on `tech_vis` and
`vector_math` alone. `CncSceneRendererBackend` in
`cnc_scene_description` is the CNC scene's name for it and adds nothing,
so the interface reports nothing about the scene's content. The Thermion
implementation is `tech_vis_thermion`, which starts under `packages/`
and draws lines through `tech_lines`. It owns `ThermionSceneRenderer`,
the `SceneRenderer` that draws every frame: the category roots and
transforms, category progress, callout leaders, borders, draw order and
live text, ground grid redraws, dimension segment pools, movable
segments, marker transforms, and the viewer, light and camera setup. It
also owns the conversion of a category's elements to Filament, billboard
drawing, the convention mapping, the geometry worker, and the line,
billboard and ground fill material services. It takes the scene's
declared convention, lights, first camera and measurement keys, and a
factory for its viewer. It takes a billboard's content as premultiplied
RGBA pixels at the content's pixel size, as Flutter's `toByteData()`
returns them, from a `BillboardRasterizer` the app supplies. The
rasterizer returns a content's pixels, given the billboard's key, the
style resolver, and an optional fixed size and replacement text, or
nothing for content it does not draw. It also gives the fixed texture
size of content whose text is live, which a callout keeps and redraws
into in place (§spec:live-label-textures). The style resolver carries
colors and line styles alone, and the renderer reads no other type
through it. It may depend on `thermion_dart`, `tech_vis`,
`tech_vis_renderer`, `tech_lines`, `vector_math`, `logging` and `meta`,
and shall depend on no Flutter or CNC package, so its GPU tests run
headless under `dart test`, as `tech_lines`' do.
`tools/lint-boundary.sh` enforces the list. `rove_rendering`'s
`ThermionBackend` is the CNC wrapper of the scene renderer. It
implements `CncSceneRendererBackend` by delegating to the renderer,
creates the viewer through Thermion's Flutter plugin, and reports GPU
frame times. `rove_rendering` also keeps the visualizer theme, the
label text resolver, which also rasterizes the text through Flutter in
the theme's label styles and backgrounds, the tool indicator material,
the CNC instance of the convention mapping, and the bundle's material
loader. It also keeps the renderer's CNC wiring: the machine space and
lights, the first camera, the line source and the worker's packer over
it, the tool indicator as the mesh material, the ground grid and
dimension keys, and the asset keys of the app's ground fill and ground
grid materials. The composition root binds one label text resolver for the
scene composer and the renderer, and the app sets the visualizer theme
on it.

*Why a CNC wrapper*: the viewer comes from Thermion's Flutter plugin, so
it stays above `tech_vis_thermion`. The renderer takes
everything else CNC as data, so its tests run with neutral keys.

The renderer loads every material, the line, ground fill, tool
indicator and billboard materials alike, through one asset loader the
composition root supplies. The loader returns an asset's bytes by its
key and rejects a package this build's Filament cannot parse, which
would otherwise abort the render thread. `rove_rendering` supplies
the default loader, `loadBundledMaterial`, which reads Flutter's asset
bundle, and the root app binds it; the services that load materials
take whatever loader they are given.

`SceneManager` reads a model's bounds through the model bounds reader and
holds the one keyed result. `SceneComposer` composes the model's box,
filename label, ground plane and dimensions from it as ordinary elements,
and the converter draws the model file alone (§spec:model-bounds). The
idle model's category waits for its bounds to settle, so the renderer
loads the model file once.

*Why the caller's loader*: where assets live is the app's concern, and a
pure-Dart test serves them from files. A bundle read in each service
also duplicated the read and the version check four times.

*Why a rasterizer the app supplies*: label text styles, typefaces and
backgrounds are Flutter types, and the implementation shall name no
Flutter type. A resolver that also carried them made the renderer test
for the app's theme type. The rasterizer lives in `tech_vis_thermion`
because pixels in a texture are this engine's way to draw text. An
engine that draws text itself would take the content without one, so
the neutral interface carries no rasterizer.

`tech_vis_thermion` holds billboard drawing, the convention mapping
(`FilamentSpace`), and the drawing of quads, markers and mesh geometry
with their unlit materials. It packs lines into the line renderer's
batches from each line's primitive and a line data source the packer
reads by line index: the key of the batch the line joins, its sRGB
color, its progress at each end, and whether its batch draws per-vertex
colors. A batch draws per-vertex colors once any of its lines asks. The
source also says, for each batch key, whether the batch fades with the
ground, and under a ground fade the converter draws those batches in
the ground grid style. A packed batch reports whether it carries
progress, and a category's progress applies to those batches alone. `rove_rendering`'s source reads
each line's `LineCategory` or `ToolpathSegmentKey` in place, on the
geometry worker for a toolpath, and shall not allocate per line. The
geometry worker builds any program lines through their program and
packs them with the packer it is given, which `rove_rendering` makes
from that source.

`tech_vis_thermion`'s converter loads a model's file and places it.

*Why a source read by index*: the packer needs a batch, a color and
a progress for each line, and reading them from the app's keys tied it
to CNC vocabulary. A list of data objects beside the lines was rejected:
it allocates an object and a progress record for each straight move, on
the hot path of a whole toolpath (§spec:frame-budget). The geometry
worker packs where it builds the lines, so the buffers still cross the
isolate boundary as typed data (§spec:off-isolate-geometry).

`tech_vis_thermion`'s billboard tests render the billboards of
`tech_vis`'s reference screen geometry with plain content of each
fixture's content size, and compare each billboard's measured box with
the fixture's. They also check the sampling and blending that `tech_vis`
leaves to the renderer:

- content at a pixel-aligned anchor reaches the target one texel per
  pixel;
- content alpha blends premultiplied, with no dark fringe at its edges;
- content colors reach the target as the content gives them.

The app's own tests check that rasterized text content has the pixel
size the text resolver reports.

*Why billboards first*: billboard drawing has no test outside the app.
`rove_rendering` depends on `thermion_flutter` and places billboards
inside `ThermionBackend`, so a billboard test there runs the whole
backend. The drawing carries one CNC reference, the callout leader
style, so it moves ahead of the interface work. Glyph pixels are left
out of the renderer's tests, because the app's typeface rasterizes
differently on each platform.

The interface package's name states its role and names no engine. Each
implementation package's name names its engine, as `tech_vis_thermion`
names Thermion.

*Why role and engine names*: the interface outlives any one engine, so
an engine in its name would be wrong once a second engine implements
it. An implementation is bound to its engine's API, so its name tells
an app which engine it binds. A role name for an implementation was
rejected, because a second engine's implementation would need a new
name for the same role.

*Why*: §spec:renderer-architecture names Flutter GPU as a direct
renderer that would remove the texture-ferry overhead. An interface free
of engine and CNC terms lets that renderer, or an engine in an app
outside CNC, replace Thermion behind the composition root with no change
above it. Keeping `CncSceneRendererBackend` and writing a second
implementation of it was rejected, because each engine would
reimplement the route, program-frame and machine-position behavior that
belongs above the interface.

*Why outside `tech_vis`*: `tech_vis`'s SPEC rules out a renderer
interface and a scene container, because both carry engine and app
concerns such as a widget, a frame callback and camera targeting. It
also holds no color type, which the resolver needs. A layer of its own
keeps `tech_vis`'s boundary at the data it emits.

### Coordinate System §spec:coordinate-system

*Status: complete*

CNC machines use a right-handed coordinate system (X right, Y away from
operator, Z up). Filament uses right-handed Y-up (standard glTF
convention).

The scene declares its space to `tech_vis` as a Z-up, right-handed
`CoordinateConvention` and passes CNC machine coordinates to it as
they are. Scene composition, the camera basis, and every per-frame
placement stay in that space. The renderer converts a point or a
transform to Filament only where it hands it to the engine, in one
place (`FilamentSpace`, in `tech_vis_thermion`). `FilamentSpace` derives the mapping from the
declared convention: the up axis becomes Filament +Y, the first axis of
the convention's ground plane becomes +X, and the second becomes -Z. For
the CNC scene that is CNC.x → Filament.x, CNC.z → Filament.y,
-CNC.y → Filament.z. The mapping is a rotation, so handedness, winding,
and cross products survive it. A left-handed convention would need a
reflection, so `FilamentSpace` rejects one. Geometry uploads in the
declared space and takes the conversion from its transform alone. glTF
models are natively Y-up, matching Filament without rotation.

**Why convert at the render boundary**: A single transform point
minimizes precision loss and keeps all scene code in CNC-native
coordinates. `tech_vis` orients by the declared convention — the
camera's fallback up axis in a top view, the top face a label lies on,
and triangle winding — so it has to see the app's own space rather
than the engine's.

### Scene Composition §spec:scene-composition

*Status: in progress*

The `SceneManager` singleton subscribes to BLoC/Cubit state changes and
`GCodeProcessor` events. It composes a renderer-agnostic
`CncSceneDescription` of named categories. Each category holds scene
elements: `tech_vis` primitives, callouts whose leader the renderer
rebuilds each frame, ground planes and dimensions whose primitives the
renderer rebuilds each frame, and model files the renderer loads.

| Category | Contents |
|----------|----------|
| `static` | World axes (always visible) |
| `gcode` | Toolpath visualization (colored by move type) |
| `machine` | Machine position indicator, work envelope, and the ground plane under the envelope |
| `routes` | Named destination markers and the routes to them (requires machine connection and offered routes) |
| `workOrigin` | Active work origin marker and its callout (requires machine connection and a work offset) |
| `background` | Default idle model with AABB, filename label, ground plane, and dimensions (no G-code loaded and no machine operational) |

The idle model stands in for a machine. Once a machine is operational,
its work envelope and ground frame the scene, and the model would only
hide them, so the model leaves until the machine does.

Every primitive carries a key the renderer resolves its color from: a
`LineCategory`, or for a toolpath line a `ToolpathSegmentKey` holding
its category, execution progress, and per-vertex color. Labels are set
by a `LabelTextResolver` that the rendering layer implements in the
theme's typeface, so each label arrives sized in pixels. The resolver
is bound in dependency injection apart from the backend, because the
scene composes before any backend exists.

`SceneManager` pushes category updates directly to the rendering
backend. Categories are cached in-memory and replayed on backend
registration (e.g., after reconnect).

The scene reads the destinations, the routes and the lifecycle level
from their owners as it composes, through `SceneSnapshots`, and holds no
copy of them. A destination the route owner stops offering, as on
leaving `operational`, leaves the route markers and the home-return
travel together (§spec:derived-state).

The clearance offset and the side the operator works from come from
the active profile, which the profile repository owns. The scene reads
them there when the active profile changes and when it is built, so a
profile the repository does not hold, as after a failed load, leaves
the defaults: no clearance plane, and the standard front.

The toolpath's execution progress, its cursor and the end of its
lookahead window, is a function of the execution cursor, the program
drawn, the machine position, the work offset, and the timed path ahead
of the cursor (§spec:machine-aware-toolpath-visualization). The 3D view
reads it each frame and gives it to every toolpath category. A run that
stops short holds its last cursor, which indexes the moves of the run's
program, so another program drawn after it shows no progress.

*Why*: progress updated by two event paths drifted on the path that
updated one value and not the other, so the lookahead window lagged the
cursor between line reports. A function read each frame has no path to
omit.

The `SceneComposer` provides static factory methods for creating scene
elements: world axes, toolpaths, job envelopes, work envelopes, machine
models, labeled-point markers (see [§spec:labeled-points]), and callout billboards.

#### Reference Frames as Transforms §spec:reference-frame-transforms

*Status: complete*

The scene description declares the frame each category is built in.
The toolpath's work-frame part and its points of interest, and the job
envelope, are in program coordinates, the frame the G-code is written
in. Every other category is in machine coordinates, the renderer's
world space.

The toolpath shall be drawn as one category per frame signature of the
program's shape (§spec:pre-run-validation). A position's frame signature
is the frame of each of its axes, X, Y and Z. Each category shall be
placed with one translation, composed per axis from the offset of that
axis's frame.

| Frame | Positions | Axis offset |
|-------|-----------|-------------|
| Work | Named by an absolute word in work coordinates | The work coordinate offset |
| Machine | Named by a `G53` word | None |
| Start-relative | Resolved by an incremental move from the start position | The start position |

A category with a start-relative axis follows the live machine position
while the machine moves, and holds the run's start position during a
run. A point of interest shall be drawn in the category of the signature
of the position it marks, so it moves with the toolpath around it.

- A segment whose two ends share a signature shall be drawn in that
  signature's category.
- A segment whose ends have two known signatures spans them. It shall be
  drawn in a machine-frame category that a change of either translation
  rebuilds, as a home return is.
- A segment with an end at an unknown position shall not be drawn,
  except the home return below.
- A `G53` move shall be drawn as a machine-frame segment.

*Why*: a single transform cannot place a program that holds one axis
in two frames, such as a `G91` leg followed by a `G90` leg. Each
signature in its own category moves by its own translation, so no part
is rebuilt when one input changes.

*Why per signature*: a translation acts on each axis on its own, so a
position that holds its axes in different frames is still placed by one
rigid transform. A 2D program that never names Z draws at the live Z,
and a `G90 G0 Z5` before X and Y are named draws Z from the work offset
and X and Y from the start.

*Rejected — span every position with mixed frames*: most programs leave
an axis at the start for a while, and a 2D program leaves one there
throughout. Drawing those segments as spanning would rebuild most
programs on each jog.

*Why `G53` moves are drawn*: a `G53` park or tool-change move travels
across the machine, often near clamps and fixtures. The envelope check
covers it, and a move the operator cannot see is one the operator
cannot judge before Start. The
renderer parents each category's renderables under one transform
entity, and that entity's transform places the category in machine
space. A category given no transform sits at the identity. The work
coordinate offset, and any other input that relocates the program in
machine space, sets the transform of each program-frame category's
entity, one transform per category. When such an input changes, the
system shall move the existing geometry without rebuilding it or
uploading its vertex buffers again.

Renderables that the renderer positions every frame, such as billboards,
markers and callout leaders, compute their transforms in their
category's frame, so they move with it and need no update of their own.

Data that depends on where the program sits in machine space is
updated in place. Soft-limit violation coloring depends on the work
offset, so a work-offset change rewrites the per-vertex color of the
existing geometry. Through-cut detection depends only on the program
and does not run again. The travel of a G28/G30 home return is one
exception. It leaves the program and ends at a destination the
controller reports in machine coordinates, so it spans both frames. It
lives in its own machine-frame category, which a change of the work
offset or of the destinations rebuilds, at most two lines per home
return. The points of interest themselves depend only on the program.
The job envelope of a program that depends on its start is the other
exception. It is placed from the start as the bounds test places it
(§spec:pre-run-validation), so a move of the start rebuilds its twelve
edges and label, and it holds during a run.

**Why a transform**: operators touch off and switch work coordinate
systems mid-session, often with the spindle near the work and their
eyes on the 3D view. Rebuilding a 120,000-segment toolpath repeats
segment derivation, tessellation, and upload for a change that moves
every vertex by the same vector (§spec:frame-budget).

#### Scene Lifecycle Integration

The scene manager consumes the system lifecycle (§spec:system-lifecycle) as its primary
input signal. Connection-dependent categories clear on disconnect;
toolpath data persists across reconnect because it derives from the
loaded file, not from the controller.

| System phase | Scene behavior |
|--------------|----------------|
| `disconnected` | Only `static` and `background` categories render. `machine`, `routes` and `workOrigin` categories are cleared. Toolpath (`gcode`) persists from the loaded file. |
| `connecting` / `initializing` | Camera lerp begins toward anticipated machine position. |
| `operational` | All categories flush to the backend. Subsequent upstream changes push incrementally. |
| `operational` → `disconnected` | `machine`, `routes` and `workOrigin` cleared. Toolpath and background retained. Camera lerp to idle target begins. |

The `machine` and `tool` categories compose from the lifecycle level and
the machine position as their owners hold them, whatever change asked
for the composition. A position that arrives after `operational` builds
the tool, a lost position removes it, and a profile or envelope change
while the link is not operational draws neither.

**Why toolpath survives disconnect**: The toolpath derives from the
loaded G-code file, not from controller state. Clearing it on
disconnect would force the operator to re-load and re-parse the file
on reconnect — wasteful and disorienting. Connection-dependent
categories (`machine`, `routes`) clear because their data is invalid
without a live controller.

#### Toolpath Persistence Across App Restart

Toolpath state survives controller disconnect but not app quit. When
the app terminates mid-job and restarts, the toolpath, execution
progress, and loaded file context are lost. grblHAL retains machine
state (position, alarm/hold status) across sender disconnection but
does not store the job filename or streaming progress — the sender
owns that context.

**Available grblHAL state on reconnect**: The real-time status report
(`?`) provides machine status (`Idle`, `Hold`, `Alarm`), position
(`MPos:`/`WPos:`), and the last-executed line number (`Ln:`) if the
controller was mid-job when the sender disconnected. The `Ln:` value
corresponds to the N-word of the last completed command. No filename,
file hash, or total-line-count fields exist in the grblHAL protocol.

**Design decision — persist to local storage**: The app shall persist
the following to platform local storage (SharedPreferences or
equivalent) whenever a job is actively streaming:

| Field | Source | Purpose |
|-------|--------|---------|
| `lastFilePath` | `FileManagementBloc` | Reload the G-code file on restart |
| `lastFileHash` | SHA-256 of file bytes | Detect if the file changed between sessions |
| `lastLn` | `ProgramRunBloc` `Ln:` updates | Last confirmed executed line number |
| `controllerUrl` | `ConnectionBloc` | Match persistence record to the correct controller |

**Recovery behavior on app restart**: When the app launches and
connects to a controller that reports `Hold` or `Alarm` status:

1. Check local storage for a persistence record matching the
   controller URL.
2. If a record exists and the file at `lastFilePath` still exists
   with a matching `lastFileHash`, offer to reload the file.
3. After reload, highlight `lastLn` in the G-code overlay and
   present the Resume from Line flow (§spec:resume-from-line) pre-populated with
   that line number.
4. If the file is missing or the hash differs, warn the operator
   that the original file cannot be verified. Allow manual file
   selection and resume.

**Why not auto-resume**: Unattended resume after app crash risks
running a CNC machine without operator awareness. The system loads
context and presents the resume option — the operator decides.

**Cleanup**: The persistence record is cleared when a job completes
normally, when the operator cancels, or when a new file is loaded.
Stale records (no matching controller connection within 24 hours)
are garbage-collected on app launch.

### Billboard Labels §spec:billboard-labels

*Status: complete*

The system draws three kinds of text label in the 3D view, each sized
in screen pixels:

- **Viewer-facing**: Always faces the camera, upright on screen, such
  as an axis letter.
- **Coplanar**: Lies flat in a plane and keeps its pixel height when
  viewed along the plane's normal, foreshortening at oblique angles.
  Envelope labels and the loaded model's filename label are coplanar
  edge tabs on the front edge of their box's face.
- **Callout**: A viewer-facing label at the end of a leader line from a
  point in space.

Every label's placement is computed in CNC coordinates under the
scene's convention (§spec:coordinate-system).

#### Callout Label Size §spec:callout-label-size

*Status: complete*

A callout's label shall take the pixel size of its text set in its
label style. Each line of a callout label shall stand as tall on screen
as one line of any other label in the same style, whatever the number
of lines. The machine-position callout's lines shall read at the same
text size as a one-line destination callout beside it.

The machine-position callout shall lay out its work and machine rows as
the DRO does, each axis in one column aligned at its decimal points. The
operator then reads the work and machine value of an axis down one
column, in either place. The callout shall leave out the DRO's axis
legend: its columns follow the DRO's, so the reader carries the axes
over, and the callout stays compact in the view.

**Why one layout**: the callout repeats the DRO beside the tool. Two
layouts drift apart, and a reader who has learned the DRO's columns would
have to read the callout differently.

A label whose text is live keeps the box of its widest possible text
(§spec:live-label-textures), so the box keeps its size between redraws.
The text inside that box shall still draw at its style's size.

A label's texture shall hold a texel for each display pixel the label
covers, so billboard text draws as sharp as the interface text beside
it. When the window moves to a display of another pixel density, every
label shall draw again at that density.

**Why texels follow the display**: a label keeps its size in logical
pixels, so it covers the same area on any display, and only its texture
follows the display's density. A texture with one texel per logical pixel
stretches each texel across four display pixels on a 2× display, and the
filtering that smooths the stretch blurs the text.

**Why the text sets the size**: a label held at a fixed pixel height
shrinks its text to fit as the number of lines grows, so the
machine-position callout's lines would draw at a fraction of the size
of a one-line callout and the two most-read labels in the view would disagree.
The renderer already measures the text in its style to rasterize it,
so the measured size is the size it draws.

**Alternative rejected**: scaling the requested height by the line
count keeps a fixed height for each line, but the scene composer would
then have to count lines and know the style's line height. Measuring
text belongs to the rendering layer, which sets the text in the app's
typeface.

#### Coincident Callouts §spec:coincident-callouts

*Status: complete*

Several callouts can label one point. A program's pause and its home
return can sit at one position, and a named destination can coincide
with a program point. Drawn separately, their labels land on each other
and only the nearest one reads.

Callouts whose anchors lie in the same reference frame and closer
together than the coordinate display's resolution shall draw as one
callout: one leader and one label listing an entry for each. Points
that display the same coordinates are one point to the operator.
The machine-position callout moves with the tool and never joins a
stack.

The order of a stack's entries does not depend on the camera:

1. Entries that are not part of the program (named destinations, work
   origins), in the order the scene lists them.
2. Program entries (§spec:gcode-points-of-interest), in program-line
   order.

A stack shows at most four lines. When its entries need more, it shows
its non-program entries, then as many program entries as fit in the
first three lines, and a last line counting the entries left out
("+5 more").

When a stack elides entries, the program entries it shows follow the
execution cursor (§spec:execution-pacing). With no run in progress, it
shows its first program entries. During a run, it shows the first
program entries whose line is at or after the line the cursor holds, so
entries the run has passed leave it. When the run has passed every
program entry, it shows its last program entries. Such a stack is live
text: it keeps one box sized for every text it can show, and redraws in
place when the cursor crosses one of its entries' lines
(§spec:live-label-textures). A stack that shows every entry never
changes.

Every entry of a stack draws in one label style, its first entry's.
The markers under the stack keep their per-type colors
(§spec:labeled-points), and those colors carry the event type.

**Why same point and not screen overlap**: grouping by shared anchor is
a property of the scene, not of the view, so the stack is composed once
when the scene changes and never reflows as the camera orbits. Callouts
that overlap only from some viewpoints stay separate. Moving them
apart would need a layout that runs every frame against the camera and
keeps its choices stable from frame to frame.

**Why one reference frame**: each frame's category moves by its own
transform when a work offset changes, without a rebuild
(§spec:reference-frame-transforms). Callouts in one frame keep their
relative positions under every offset, so their stacks never split.
A machine-coordinate destination and a program point coincide only
under the current work offset.

**Why the window follows the cursor**: the operator verifies what the
program does next at a point. Entries already run are history, and a
long list of them would push the next pause or tool change out of the
label.

**Why at most four lines**: a callout label sits in the view among the
toolpath. A taller label hides the geometry around the point it names,
and a fixed limit bounds the box a live stack keeps.

**Deferred alternative**: stacking callouts across reference frames
regroups each stack whenever a work offset changes. It applies once
same-frame stacking ships and a coinciding destination and program
point show the need.

### Model Measurements §spec:model-measurements

*Status: complete*

A loaded model sits on a ground plane and carries three dimensions on
its bounding box. The scene learns the model's bounds from its file
(§spec:model-bounds) and composes these elements from them, next to the
box and the filename label. Lengths read in millimeters, the unit of the
scene's world coordinates, because the app has no units setting.

- **Ground plane**: `tech_vis`'s adaptive grid on a circular patch in
  the XY plane at the bounds' lowest Z, centered on the footprint. The
  patch's radius is twice the footprint's half diagonal, so the grid
  reaches one footprint past the model before it fades out. Its minor
  step follows the camera, and each frame passes its step back to hold
  it near a step boundary. An operational machine's work envelope stands
  on a ground plane sized by the same rule, so the envelope's corners
  sit inside the grid's fade.
- **Dimensions**: read from the operator's side, the profile's
  `machineFront` (§spec:camera-front-bias), with the operator's right
  at up × front. Width runs along the front-bottom edge from left to
  right, offset to the front; depth along the right-bottom edge, front
  to back, offset to the right; height up the front-left edge, offset
  to the left. With the default −Y front the width runs along the −Y
  edge from −X to +X. The default views look from the same side, so the
  front edges face the camera in most views, and the values land on
  three sides of the box.
  They follow ISO with the value parallel to its dimension line, the
  reading direction of the coplanar filename label.

Both are sized in screen pixels, so the renderer rebuilds them every
frame from the camera, as it does a callout. A grid's lines lie at
fixed world positions for a given step, so the renderer redraws the
grid only when its step or its style changes, and each redraw releases
the grid before it. The step and the style resolver the grid was drawn
under are the key of the grid drawn (§spec:memoized-derivations). A dimension draws from a fixed pool of unit line segments,
one for each line it can emit, placed each frame. The segments a frame
leaves empty are hidden through their batch's visibility.

The grid draws in `tech_lines`'s line materials with this app's
consumer style, `ground_grid`, which fades each fragment
(§spec:screen-space-line-renderer). `tech_lines` keeps the coverage,
the passes and the depth, so a faded fragment still draws once. Each
line arrives whole and at full opacity from `tech_vis`, which reports
the grid's fade as a `GroundFade`. Two fades multiply the line's alpha,
each `1 − smoothstep` over its range:

- **Radial**: `tech_vis`'s `GroundFade`, from the patch center to its
  radius, or a rectangle's longer half extent. It measures the
  fragment's position within the plane, along the plane's two axes, so
  the depth bias that moves a line toward the camera leaves its fade
  unchanged.
- **Horizon**: this app's, from the depth of the patch center to one
  radius beyond it, along the view. The measure is the fragment's
  distance from the camera less the center's, in patch radii. It stays
  near zero when the camera looks down on the grid, and at a grazing
  view it reaches the far rim, where the radial fade also ends.

The fade works in API-level world space, where the renderer sets the
fade center and axes, because Filament shifts its shading world space
by the camera for precision. `tools/compile-line-styles.sh` builds the
style from `materials/ground_fade.fs` and `materials/ground_grid_style.fs`
with the `compile_style.sh` of the `tech_lines` release the app
resolves.

Under the grid, one quad over the patch draws a faint fill in
`materials/ground_fill.mat`: unlit, transparent, depth-tested, writing
no depth. The fill and the grid style take the fade from one source,
`materials/ground_fade.fs`, so the fill fades out exactly where the
grid does. The fill has render priority 0, so it draws first among
translucent geometry and every line blends over it. Opaque geometry
draws before any translucent geometry, so models and opaque line bodies
stay untouched.

The ground's colors come from the workbench theme, through a
`GroundPalette` on the visualizer theme. The 3D view clears to
transparent over the editor background (`editorBackground`), so each
color steps from that background toward the theme's `foreground`:

| Element | Color |
|---------|-------|
| Minor line | background, 15 % toward foreground |
| Major line | background, 35 % toward foreground |
| Label | `descriptionForeground` |
| Fill | foreground at 6 % opacity |

A theme change redraws the grid and fill at their step. The visualizer
variants recolor toolpaths and line weights and leave the palette as
the workbench sets it.

*Why*: the renderer sees the palette as colors, but the label style
belongs to the rasterizer, which the app restyles before it hands the
renderer the new theme's resolver. The resolver's identity covers both,
so a theme with the same palette and another label style cannot keep
stale labels. *Rejected — the palette's colors as the key*: they leave
the label style out of the key, and saving one redraw per theme change
does not pay for that.

**Why derive the ground from the workbench**: fixed greys read on the
dark default and vanish or glare on a light theme. Steps toward the
foreground keep the grid's contrast against whatever background shows
through. `descriptionForeground` is VS Code's secondary text, the role
a coordinate label plays. The fill sits below the minor step, so it
reads as a surface without competing with the lines on it.

**Why fade per pixel**: a fade stepped per segment shows its steps. A
fade computed per pixel from the world position is smooth at every
zoom. The fade carries this app's horizon rule and patch, so it lives
in the app's consumer style; `tech_lines` holds no ground vocabulary. At a grazing view the far half of the
grid crowds toward the horizon into a band of aliased lines, and the
horizon fade softens it where the radial fade alone leaves it bright.

**Why derive them in the scene**: the bounds are known from the model
file before anything draws it (§spec:model-bounds), so the scene
composes the elements as it composes any other. The elements are scene
vocabulary in `cnc_scene_description`, so a composer that knows a box's
bounds, such as the job envelope's, emits the same elements.

#### Model bounds §spec:model-bounds

*Status: complete*

A model's bounds are a property of its file, not of drawing it. The
scene reads them from the file through an application-layer port, which
an infrastructure adapter implements. The adapter reads the bounds each
glTF position accessor records, carries their corners through the
file's node transforms, and places the result by the model's position
and scale in machine coordinates. It reads no vertex data.

- The asset reader shall own a model file's bounds. They shall reach the
  scene as an input keyed by the model file and its placement, and the
  scene shall discard a result whose key no longer matches the model it
  composes (§spec:memoized-derivations).
- The scene shall compose the model's box, filename label, ground plane
  and dimensions from those bounds as ordinary elements. The framing
  target shall read the same bounds (§spec:framing-target).
- The renderer shall draw the model file and the elements it is handed,
  and shall report no bounds.
- A model whose bounds cannot be read shall draw without its
  annotations, and the framing target shall take its bounds as absent.

*Why read the file at runtime*: it covers any model the app loads, not
only the ones it ships. Generating bounds at build time was rejected,
because it covers only bundled models and needs a check that the
generated values still match the files.

*Why accessor bounds*: glTF 2.0 requires a position accessor to record
its minimum and maximum, so the file's JSON is enough. Reading vertices
was rejected as cost without benefit. A rotated node's transformed
corners give a box slightly larger than its geometry's own, which
frames and annotates the model conservatively.

*Why a port*: reading a file is I/O, which the application layer reaches
only through a port that infrastructure implements
(§spec:layered-design).

### Viewport Overlays §spec:viewport-overlays

*Status: complete*

The 3D view carries one `tech_vis` viewport overlay, drawn as Flutter
painting in a layer above the rendered texture: a navigation cube in the
top-right, at the style's default placement. The DRO shares that
corner, so while the DRO shows, the cube keeps its default distance
below the DRO's bottom edge instead of the view's top. It reads the camera the
latest frame drew with, from the renderer backend, so it turns with the
scene. It is passive and passes input through to the view.

- **Navigation cube**: Top is +Z and Front faces the profile's
  `machineFront`, the operator's side (§spec:camera-front-bias). Right
  is up × front, so with the default −Y front RIGHT faces +X. A top view
  shows FRONT along the bottom edge of TOP. The cube draws in the ground
  grid's palette (§spec:model-measurements): edges in the major-line
  color, labels in the label color, faces in the ground's surface tint
  at 70 % opacity, so grid and cube read as one family on any theme. Faces draw least direct first, each with its
  label mapped onto the face. The view behind the cube's outline is
  blurred with the DRO's backdrop blur, so labels stay legible over a
  busy scene.

*Why no scale bar*: a scale bar is true only at the one depth it
measures, and the view is a perspective camera, so it misreads anything
nearer or farther than the orbit target. The ground grid's labelled
spacing foreshortens with the scene and reads true at every depth.

### Materials & Lighting §spec:materials-lighting

*Status: complete*

Filament materials (`.mat` → `.filamat`) are compiled via `matc`
(`tools/build.sh compile-materials`). Source files live in
`materials/`, compiled outputs in `assets/materials/`. IBL
(Image-Based Lighting) is generated via `cmgen` from HDR environment
maps and stored in `assets/ibl/`. 3D models are `.glb` files in
`assets/models/`, loaded directly by Thermion.

Each material compiles to one blob carrying every backend the app ships
on — Metal for macOS, OpenGL and Vulkan for Linux and Windows. A
per-platform split would be leaner, but it costs about half a megabyte
across the six materials and would need per-platform asset selection at
load time, since a `.filamat` filename carries no record of the backends
inside it.

**Why the compiled blobs are committed**: release builds run
`flutter build --no-pub` and never invoke `matc`, so whatever is in the
repository ships. That makes them a generated artifact under version
control, stale in two ways — an edited `.mat`, or a Filament release
whose material format moved. Neither is visible at build time: a blob
the runtime cannot parse aborts the render thread at startup rather than
reporting an error, because `Material::Builder::build()` panics on a bad
package and Thermion returns its result unchecked.

`tools/ci/materials.sh` closes that gap by recompiling and diffing.
`matc` is deterministic, so a byte comparison is sound; the `matc` it
uses is pinned to the Filament release Thermion bundles
(§spec:toolchain).

The scene uses a three-point directional lighting rig (key, fill, rim)
plus low-intensity IBL for ambient fill. Post-processing is disabled.

#### Material Categories

The system uses two material categories:

- **Unlit materials**: Screen-space line geometry (toolpaths, axes, leader
  lines) and billboard quads. These bypass the lighting pipeline — their
  appearance is resolution-dependent, not light-dependent. Created via
  custom `.mat` files (`ScreenSpaceLine`, `ScreenSpaceLineCore`) or
  Thermion's built-in unlit material instance.

- **Lit (PBR) materials**: Solid geometry that represents physical objects
  in the scene — tool indicators, machine models, fixture geometry. These
  use Filament's physically-based metallic-roughness shading model and
  respond to the scene's directional lights and IBL. Created via custom
  `.mat` files with `shadingModel: lit` and runtime-settable scalar
  parameters (`metallic`, `roughness`, `reflectance`, `baseColorFactor`).

**Why custom `.mat` over ubershader for PBR**: Thermion's ubershader
does not expose `metallic`, `roughness`, or `reflectance` as runtime
scalar parameters — they are baked into material variant keys at
compile time. A custom `.mat` with explicit parameter declarations
gives per-instance control over PBR properties without texture
overhead.

**Why unlit for lines**: Screen-space line geometry has no meaningful
surface normal. Lighting calculations would produce artifacts
(inconsistent shading across line width) with no visual benefit.

### Screen-Space Line Renderer §spec:screen-space-line-renderer

*Status: in progress*

Every toolpath, axis, callout leader, dimension, route and ground-grid
line is a screen-space line: a world-space segment drawn at a constant
width in screen pixels. The same line shall look the same on every
platform and display scale, and its width shall be the width the theme
asks for. On a fractional-scale Linux display the compositor resamples
the finished frame, so thin lines shimmer as the view moves until the
app reports the present scale (§road:line-present-scale).

The `tech_lines` package draws them. Its own SPEC, in
[`repentsinner/tech_lines`](https://github.com/repentsinner/tech_lines),
specifies coverage, the two passes and depth, the present scale and the
platform values it takes, perspective widths, progress and pulses,
segment data, the materials and the pixel test. This section specifies
what the app adds.

#### Package

`tech_lines` lives in its own repository beside `tech_vis` and is pinned
to a commit the same way. It owns the line materials and their compiled
`.filamat` blobs, the buffer packing, and the `.filamat` header check
that the tool-indicator material also uses. It takes segments in world
coordinates and colours as linear RGBA, and carries no CNC vocabulary.
`rove_rendering` maps line categories, toolpaths, callouts, dimensions,
routes and the ground grid onto the package's batches, and keeps colour
resolution and theme widths. The app loads the material
bytes through `rootBundle`.

*Why*: the quad builder existed three times in `rove_rendering`, once
for scene lines, once for callout leaders and once for routes, and each
copy fixed or missed defects on its own. A package with its own tests
gives one place to fix them, and a renderer with no CNC vocabulary also
serves `tech_vis`.

#### Present scale

The app reports the present scale `s` to `tech_lines`. On Linux and
macOS `s` comes from the platform through the pinned Thermion fork:
`wp_fractional_scale_v1` on the toplevel surface on Linux, and the
display mode against the backing scale on macOS. On Windows the 3D
view's rectangle snaps to whole physical pixels, so Flutter copies the
texture 1:1 and `s` is 1. Linux reaches `s = 1` when Flutter's embedder
presents at the fractional scale itself.

#### Validation

`tech_lines`' pixel test measures the shader in a headless capture of
the render target. The app adds a comparison at named display scales of
an in-app capture of the render target with a screenshot of what
reached the panel:

- A defect in the capture is a shader defect.
- A defect in the screenshot alone is a resample.
- Screenshot size over capture size gives `s`.

### Visualization Package Structure §spec:visualization-package-structure

*Status: in progress*

The 3D visualization system spans three package layers, takes its renderer through an engine-neutral interface package, and draws through two Thermion packages:

| Package | Responsibility | Depends on |
|---------|---------------|------------|
| `tech_vis` | Domain-agnostic technical visualization toolkit: typed primitives (line, quad, billboard, marker, mesh) carrying an app key and an opacity, composition factories, leader-line callouts, coordinate frames, screen-space sizing and billboard placement, coordinate conventions, and units. Emits primitives as data and never renders them. Holds no palette. External package. | `vector_math` |
| `cnc_scene_description` | CNC scene model and vocabulary. Owns the CNC scene description and its categories, the primitive keys (`LineCategory`, `ToolpathSegmentKey`), `LabelType` and the `LabelTextResolver` interface, the Z-up `cncConvention` and the scene's millimeter units, display format, and drafting convention, the ground plane and dimensions that frame a model's bounds (`modelMeasurements`), the CNC renderer backend and frame context, CNC layout constants, CNC-specific formatting (`formatCalloutPositionText`), the builder that turns a G-code path into toolpath lines (`GCodeVisualizationService`), and the world axis preset (`AxesFactory`) over `tech_vis`'s coordinate-frame factory. | `tech_vis`, `tech_vis_renderer`, `gcode_core`, `cnc_machine_domain` |
| `tech_vis_renderer` | Engine-neutral renderer interface (§spec:renderer-interface): `SceneRenderer`, the scene categories and elements it takes, the frame context and view camera, and the style resolver with its color and line style. Names no engine and no CNC vocabulary. In-monorepo package. | `tech_vis`, `vector_math` |
| `rove_rendering` | The CNC wrapper of `tech_vis_thermion`'s scene renderer, as `CncSceneRendererBackend`, and the implementation of `LabelTextResolver`. Gives the renderer the CNC scene's space, lights, first camera, line source, tool indicator material and keys, creates its viewer through Thermion's Flutter plugin, measures the idle model's center, and rasterizes label text. | `tech_vis`, `tech_vis_renderer`, `cnc_scene_description`, `tech_lines`, `tech_vis_thermion`, `thermion_flutter` |
| `tech_lines` | Screen-space line rendering into a Thermion scene: line materials, buffers and coverage (§spec:screen-space-line-renderer). Takes world-space segments and linear RGBA, with no CNC vocabulary. | `thermion_dart`. External package. |
| `tech_vis_thermion` | Thermion implementation of `tech_vis` primitives (§spec:renderer-interface). Maps a declared `CoordinateConvention` to Filament (`FilamentSpace`). Draws a billboard's RGBA content, which a caller's `BillboardRasterizer` returns, on a textured quad and places it each frame to face the camera at its pixel height, in the caller's convention and frames. Draws quads, markers and meshes in unlit materials from the sRGB colors a resolver gives. Packs lines into screen-space batches from each primitive and a line data source read by index. Converts a scene category's elements to Filament geometry: line batches, models, ground fills and callout labels, through its line, billboard and ground fill material services. Draws every frame as `ThermionSceneRenderer`, a `SceneRenderer`: category roots, transforms and progress, callout chrome and live text, ground grids, dimensions, movable segments and markers, with the viewer, light and camera setup. Builds program lines on its geometry worker. No Flutter and no CNC vocabulary. In-monorepo package. | `thermion_dart`, `tech_vis`, `tech_vis_renderer`, `tech_lines` |

**Why three layers**: Separating generic scene infrastructure from
CNC-specific vocabulary lets `tech_vis` serve any engineering
visualizer (CAD viewers, robotics, rack elevations), while
`cnc_scene_description` stays focused on CNC domain semantics.

**Boundary test**: if a non-CNC visualizer would need the type, it
belongs in `tech_vis`. If it only makes sense for CNC machines, it
stays in `cnc_scene_description`.

**Renderer boundary test**: if a renderer for `tech_vis` primitives
would need the type whatever its engine, it belongs in the renderer
interface (§spec:renderer-interface). If one engine alone needs it, it
belongs in that engine's implementation. If only CNC needs it, it stays
above the interface.

`tech_vis` lives in its own repository
([`repentsinner/tech_vis`](https://github.com/repentsinner/tech_vis),
BSD-3). Rove shall depend on it as a pub.dev hosted dependency
([pub.dev/packages/tech_vis](https://pub.dev/packages/tech_vis)),
tracked in §spec:package-structure. Until its first release, every
workspace member pins the same `tech_vis` commit as a git dependency on
the package's `dart/` directory. The scene model,
color resolution, unit system, and annotation primitives (ground plane,
scale bar, smart dimensions, color ramp legend, navigation cube) are
specified in the upstream `tech_vis` package SPEC.

#### Scene color resolution

`tech_vis` holds no palette; the app resolves each primitive's color
from its key. `SceneStyleResolver` resolves an opaque key to a color and
a line style. `CncSceneTheme` implements it for the CNC scene's keys, a
`LineCategory` or the move category of a `ToolpathSegmentKey`, and the
visualizer theme implements that with Rove's palette and line
weights. Label text styles stay with the visualizer theme, because the
app rasterizes label text through Flutter. The
composition layer (`GCodeVisualizationService`) resolves per-vertex
colors (violations, through-cuts, feedrate ramp, spindle opacity) and
stores them on each toolpath line's `ToolpathSegmentKey`. The Thermion
backend reads the resolved colors and holds no domain knowledge. The
scene manager composes the toolpath with the visualizer theme the app
shell provides, the same theme the renderer draws batch colors from.
Once a theme is set, every toolpath segment carries a color, its
category color when no encoding applies, so a batch that mixes in
violation colors keeps its other segments' colors. Resolved colors are
sRGB and are packed as linear RGB, as the batch color is.

**Why `cnc_` prefix on domain packages**: Packages with CNC-specific
design intent use the `cnc_` prefix (`cnc_scene_description`,
`cnc_machine_domain`). Generic names like `machine_domain` would
collide on pub.dev. See §spec:brand-identity for the full naming policy.

### Machine-Aware Toolpath Visualization §spec:machine-aware-toolpath-visualization

*Status: in progress*

CNC operators need to understand what the machine will do before it does
it. Static colored lines by move type (rapid, linear, arc) convey
geometry but not machine behavior — feedrate, spindle state, execution
progress, and lookahead are invisible.

The system encodes machine-aware properties onto toolpath line visual
dimensions (color, opacity, thickness, animation) to improve situational
awareness and safety during program execution. The visual encoding ("line
language") applies uniformly to loaded G-code and generative MotionPlans
(ClearanceRoute, test patterns, probe approaches).

**Visual encoding scheme**: Each machine property maps to a distinct
visual dimension. The mapping avoids overloading any single dimension:

| Machine Property | Visual Dimension | Static Phase | Dynamic Phase |
|------------------|------------------|--------------|---------------|
| Move type | Base color (existing) | Yes | Yes |
| Feedrate | Color ramp overlay | Yes | Yes |
| Spindle state | Opacity | Yes | Yes |
| Execution progress | Opacity (dimming) | — | Yes |
| Lookahead window | Thickness / brightness / glow | — | Yes |

**Clamped visual ranges**: All visual dimensions map to bounded,
always-visible ranges. Opacity never reaches 0.0 — the dimmest segment
remains perceptible. Thickness never reaches 0.0 and has a sensible
maximum to prevent occlusion. Color ramps span a perceptually uniform
gradient between defined endpoints.

**Clamped range constants**:

| Property | Min | Max | Unit |
|----------|-----|-----|------|
| Feedrate normalized | 0.1 | 1.0 | ratio (segment F / axis max) |
| Spindle-off opacity | 0.3 | 0.3 | alpha |
| Spindle-on opacity | 0.5 | 1.0 | alpha (maps speed/$30) |
| vertexColorMix | 0.0 | 1.0 | blend factor |

**Two phases**: Static encoding (feedrate color, spindle opacity) applies
when G-code is loaded but not executing. Dynamic encoding (execution
cursor, traveled-path dimming, lookahead window) activates during program
execution and requires real-time status report data.

**Lookahead window**: The lookahead window covers the moves the machine
is estimated to run within the lookahead horizon, a fixed duration
measured from the execution cursor.

- A move's estimated time shall be its time in the execution time
  profile (§spec:execution-time-estimation) divided by the live override
  for its class: the feed override for feed moves, the rapid override
  for rapids.
- The active move shall contribute only its part beyond the cursor's
  interpolated position, so the window end advances with the cursor
  between line reports.
- Where the horizon ends partway through a move, the window end shall
  fall at the matching point inside that move.
- The horizon shall be a named constant.
- The window shall glow past the line's edge, at full strength from the
  cursor and fading over the last tenth of the window. The glow shall
  keep the line's colour and width, and shall take the workbench
  theme's foreground, so it contrasts with the background in a light
  theme as in a dark one.

*Why a glow*: brightening alone separates the window from the rest of
the toolpath by a small step in luminance, which is hard to read on a
dense program. A glow widens the lines' visible footprint without
widening the lines themselves, so the window stands out at any zoom.

The window reads the same timed path ahead of the cursor as the tool's
subject lookahead (§spec:subject-framing) and cuts it at its own horizon.

*Why time rather than a count of moves*: a count weighs a long, slow
move the same as a short, fast one. A long move then lights up at once,
and a dense passage shows a fraction of a second of motion. A time
horizon shows what the machine does next at any pace, and dividing by
the override keeps it true when the operator changes the pace.

**Unified line data model**: G-code segments flow through toolpath line
primitives keyed by `ToolpathSegmentKey`. Route segments currently
bypass the scene elements via a separate `RouteSegmentData` path with
hardcoded styling. Both paths must
converge on a shared segment data model carrying feedrate, move type,
spindle state, and timing metadata — producing identical per-vertex data
for the line materials.

**Per-vertex data layout**: Each line vertex carries:

| Attribute | Channel | Content |
|-----------|---------|---------|
| position | position | This endpoint (Filament world coords) |
| UV0 | uv0 | Side (-1/+1) in .x, end (0 at the start, 1 at the end) in .y |
| CUSTOM0 | custom0 | Other endpoint (.xyz), line width (.w) |
| color | color | Per-vertex RGBA (feedrate→RGB, spindle→A) |
| UV1 | uv1 | Cumulative time (.x), reserved (.y) |

The `color` attribute maps to Filament's built-in vertex color semantic.
The line material blends per-vertex color with the batch's `lineColor`
uniform via `vertexColorMix`:
`finalRGB = mix(lineColor.rgb, vertexColor.rgb, vertexColorMix)`.
Both passes blend alpha the same way, `vertexColor.a` in place of
`lineColor.a`, because a resolved color already carries its theme alpha.
A batch whose segments carry no resolved color draws with
`vertexColorMix = 0`, in its batch color alone. Both passes of a batch
draw from one vertex buffer.

**Per-vertex data pipeline**: Per-segment properties are packed into
per-vertex color attributes and UV1 data channels. The line material
blends per-vertex color with the existing `lineColor` uniform via a mix
factor. When mix = 0, rendering is identical to current behavior.
Cumulative time is packed into UV1 for execution-time features.

**Why per-vertex over per-draw-call**: Batching all segments into minimal
draw calls is critical for 120fps rendering of 120,000+ segment scenes.
Per-draw-call property variation would require one draw call per segment,
destroying batch efficiency. Per-vertex attributes encode variation
within a single batched geometry.

**Intra-segment cursor interpolation**: For linear segments (G0/G1),
each vertex pair encodes a cumulative-time *range* rather than a single
point. Start vertices carry the command's entry progress
(`motionIndex / totalMotionCommands`), end vertices carry exit progress
(`(motionIndex + 1) / totalMotionCommands`). The rasterizer linearly
interpolates this range across the quad. The fragment shader's existing
`step(execProgress, vertProgress)` produces a pixel-accurate dim/bright
boundary within the segment — no shader changes required.

The `executionTime` uniform derives from mPos projection onto the active
segment identified by `Ln:`. For the active command:
`progress = (motionIndex + t) / totalMotionCommands`, where
`t = clamp(dot(mPos − start, end − start) / ‖end − start‖², 0, 1)`.
Completed commands use `Ln:` alone (no projection). Arc segments
(G2/G3) retain per-command atomic transitions until sub-chord range
assignment is implemented.

**Why mPos projection**: grblHAL reports interpolated mPos at a fixed
temporal frequency (status report interval), not just at segment
vertices. On long traverses the tool moves continuously but without
intra-segment interpolation the entire segment stays bright until the
tool reaches the terminal vertex. Projecting mPos onto the active
segment closes this visual gap.

**Envelope and spoilboard violation encoding**: Segments that cross
safety boundaries (machine envelope, spoilboard surface) are a natural
extension of per-vertex color encoding. The line language can tint
violating segments to show *where* the problem is, while AABB state
styling (see [§spec:work-envelope-protection]) shows *that* a problem exists. This requires a
workpiece geometry model (material thickness, spoilboard Z) that does
not yet exist. See [§spec:work-envelope-protection] and [§spec:pre-run-validation] for the domain model and
detection logic; §spec:visualization-package-structure workstreams consume their output.

### Z-Axis Reference Chain and Setup Validity Visualization §spec:z-axis-reference-chain

*Status: in progress*

The Z axis has a unique geometric property that X and Y lack: the
tool's physical length shifts the reachable volume relative to the
machine's mechanical travel. The system models this as a **reference
chain** — a dependency graph of Z-axis reference points — and
visualizes chain completeness as animated degrees of freedom in the
3D scene.

#### Problem

Existing CNC senders treat Z references as implicit state. The
operator must mentally track whether the tool has been measured,
whether the WCS Z origin matches the current tool, and whether the
spoilboard position is still valid. A stale or missing reference
anywhere in the chain causes crashes, spoilboard gouges, or air cuts
— and the sender provides no visual indication that something is
missing.

#### Reference chain model

The Z-axis reference chain tracks the provenance and validity of
each reference point needed for safe operation. The chain forms a
dependency graph: invalidating an upstream node invalidates
everything downstream.

```text
machine_home (Z=0)                 [fixed — homing cycle]
├── machine_envelope_Z_min         [fixed — $132 max travel]
├── TLS_reference_measurement      [per-session — first TLS probe]
│   └── current_tool_TLO           [per-tool-change — TLS differential]
├── WCS_Z_origin (WCO_Z)           [per-job — touch-off on workpiece]
│   └── effective_envelope          [derived — WCO_Z + $132]
└── spoilboard_Z                   [configured — probed or manual]
```

**Invalidation rules**: When a node is invalidated, all downstream
nodes are also invalidated. A tool change invalidates
`current_tool_TLO`. Without a TLS, a tool change also invalidates
`WCS_Z_origin` (the operator must re-touch-off with the new tool).

#### Machine envelope vs effective envelope

The **machine envelope** describes where the Z stage can travel. It
is fixed by the controller's soft limits: on grblHAL by `$132` and the
homing configuration, on LinuxCNC by the Z axis's reported limits
(§spec:work-envelope-protection). It changes only when the controller's
limits, homing configuration or linear units change.

The **effective envelope** describes the available Z travel relative
to the workpiece. Once WCS is established (touch-off sets WCO), the
effective envelope is computable from WCO and max travel alone — no
absolute tool length required:

- Available Z above WCS Z=0: `|WCO_Z|`
- Available Z below WCS Z=0: `max_travel − |WCO_Z|`

WCO encodes the combined effect of spindle-nose position, tool
length, and workpiece position into a single coordinate transform.
The system does not need to decompose these to validate programs or
visualize the effective cutting range.

After a tool change with TLS differential, grblHAL adjusts WCO to
incorporate the TLO. The effective envelope recomputes from the
updated WCO using the same formula.

**Why effective envelope anchors to WCS, not MPos**: The operator
cares about "can I make this cut relative to my workpiece," not
"where is my spindle nose in abstract machine coordinates." The
effective envelope in WCS is the operationally relevant quantity.
It answers: how much Z travel do I have above and below the work
surface?

#### Capability model and graceful degradation

The reference chain's persistence behavior is determined by three
machine capabilities. These are declared in the machine profile and
drive which nodes can survive a power cycle versus which must be
re-established each session. The chain itself is unchanged across
hardware tiers — what differs is how much of it is persistable and
which restoration paths are available.

| Capability axis | Values | Governs |
|---|---|---|
| **Spindle interface** | `repeatable` (tapered: BT, HSK, CAT, ISO, R8, Morse) / `non-repeatable` (ER collet direct into spindle) | Whether tool length can be persistently measured. Non-repeatable interfaces forbid persistent tool length because every loosen-retighten cycle introduces unbounded axial drift. |
| **Tool length sensor** | `none` / `fixed` (stable MPos puck) | Whether TLS differential can maintain WCO across tool changes within a session, and whether the puck position is a persistent geometric fact. Only fixed TLS is modeled — see [§spec:probing-tool-length]. |
| **Workpiece Z probe** | `none` / `paper` (manual shim) / `touchPlate` (conductive) / `touchProbe3D` (kinematic) | Accuracy of `WCS_Z_origin`, which propagates to effective envelope precision and the minimum viable overcut `ε` in [§spec:through-cut-depth-correction]. |

**Why spindle interface is the dominant axis**: It is the only
capability the operator cannot upgrade without changing physical
hardware. TLS pucks and workpiece probes can be bolted on; the
spindle taper cannot. On ER-direct hobby routers (Makita RT0701,
Dewalt 611, H6/H8 spindles), the interface is permanently
non-repeatable and the reference chain must degrade accordingly.
Speccing only for the repeatable case would build affordances that
silently lie on the dominant target hardware.

The profile fields:

```text
spindleInterface:
  type: er20 | er25 | bt30 | hsk63 | r8 | morse2 | iso30 | ...
  # `repeatable` is derived from type — no override.

toolLengthSensor:
  # presence is derived from the well-known destination (§spec:named-destinations);
  # no `fixed` flag — only fixed TLS is modeled.

workpieceZProbe:
  type: none | paper | touchPlate | touchProbe3D

toolClampingEpoch: <int>
  # Monotonic counter incremented on: M6 event, operator-asserted
  # collet disturbance, power cycle (non-repeatable spindles only),
  # $$ change to Z homing parameters. Persisted values that depend
  # on tool length store the epoch under which they were captured
  # and compare it against the current epoch at session start.
```

#### Reference chain regimes

The regime is the cross-product of spindle interface and TLS
capability. The effective envelope (WCS-relative Z travel) is
computable in all regimes once WCS is established. What differs is
tool-change behavior, persistence across power cycles, and whether
the machine envelope's relationship to the effective envelope is
ever knowable.

|  | No TLS | Fixed TLS |
|---|---|---|
| **Non-repeatable spindle** | **A.** Touch off WCS Z every tool change. No persistent tool length. Spoilboard is a session prior ([§spec:through-cut-depth-correction]). | **B.** TLS differential maintains WCO within a session. Collapses to A across power cycles. Spoilboard is a session prior. |
| **Repeatable spindle, uncalibrated** | **C.** Touch off WCS Z every tool change. Tool lengths optionally tracked in a table. | **D.** Within-session differential. Calibration possible but not performed. |
| **Repeatable spindle, calibrated** | — | **E.** Persistent calibration via reference tool. Absolute tool length known across power cycles. Spoilboard `Z_spoil_MPos` is trustable across sessions. |

**The unreachable cell**: Calibrated TLS on a non-repeatable spindle
is impossible — a reference tool presupposes a repeatable interface.
The calibration affordance must not be exposed when
`spindleInterface.type` resolves to non-repeatable. Earlier drafts of
this spec implicitly assumed regime E was reachable from any starting
point; for the dominant target hardware it is not.

**Why uncalibrated TLS is sufficient for job safety**: Program
validation compares the program's Z range against available WCS Z
travel. This requires only WCO + `$132`. The TLS differential
maintains WCO across tool changes. Absolute tool length adds visual
context (the machine envelope's position relative to the effective
envelope) but does not affect safety validation. Regimes B, D, and E
are equally safe within a session; they differ only in what survives
a power cycle.

**Tool change reach validation**: After a tool change, the system
compares the remaining program's deepest Z move against the updated
effective envelope. If the new tool has less available Z travel
(shorter stick-out → WCO shifts → less travel below WCS Z=0), the
system warns before resuming: "tool cannot reach Z={z_min} — only
{available}mm of travel below workpiece."

#### Invalidation events

The chain invalidates in response to observable events. Each event
marks one or more nodes stale; downstream nodes propagate
automatically per the dependency graph. Restoration paths depend on
capability.

| Event | Source | Nodes invalidated | Restoration |
|---|---|---|---|
| Power cycle | Connection loss | `current_tool_TLO`, `TLS_reference_measurement`; `WCS_Z_origin` soft-marked as prior | Homing restores MPos; re-probing restores the rest |
| Homing cycle (`$H`) | grblHAL homed flag (`H:1`) | None — restores `machine_home` | n/a — homing is itself the restoration |
| Tool change (M6) with TLS | grblHAL M6 event | `current_tool_TLO` | Automatic TLS probe sequence ([§spec:probing-tool-length]) |
| Tool change without TLS | grblHAL M6 event | `current_tool_TLO`, `WCS_Z_origin` | Operator re-touch-off |
| Collet disturbed (same tool) | **Operator-asserted** | `current_tool_TLO`, `WCS_Z_origin` (non-repeatable spindles) | Re-probe TLS and/or re-touch-off |
| Spoilboard resurfaced | Operator-asserted | `spoilboard_Z` | Re-probe spoilboard |
| `$132` or homing settings changed | grblHAL `$$` diff | `machine_envelope_Z_min` and all downstream | Re-home, then re-establish chain |
| Long idle (thermal drift) | Time since last probe | Soft-invalidate: nodes marked stale, usable with warning | Optional re-probe |

`machine_home` shall follow the homed state the controller reports
(§spec:machine-state-abstraction) both ways: valid while it reports the
machine homed, and invalidated, with every node measured from it, when
it reports unhomed or the state becomes unknown. *Why*: grblHAL goes
idle unhomed when homing is not required at start-up, and a reset during
motion loses the position.

**Collet disturbance is operator-asserted**: grblHAL cannot detect a
loosen-retighten cycle on the current tool. The UI must provide an
explicit "tool disturbed" affordance on non-repeatable spindles that
invalidates `current_tool_TLO` (and downstream) on demand. Treating
M6 as the only disturbance event is incorrect — operators routinely
break collets to clear chips without initiating a tool change.

#### Graceful degradation principle

Every node in the chain has a designated restoration path per
capability level. The system never silently trusts a stale node.
When a prior exists but cannot be verified as current (because its
captured `toolClampingEpoch` no longer matches the live epoch on a
non-repeatable spindle), the UI presents it as a *prior* — a
re-probe hint, not a trusted value. The DOF animation already
encodes this: stale nodes oscillate until re-probed, even if their
last-known value is still displayed for reference.

#### Spindle assembly model

The scene renders the spindle assembly as three distinct parts:

1. **Spindle nose** — the spindle's reference face, where a holder's
   gauge line seats: the flange face of a taper spindle, or the face the
   collet nut threads onto on an ER spindle. It is modeled as a stubby
   cylinder; the spindle body above it is not modeled. Under a catalog
   collet nut, the nose takes the nut's thread diameter, because on an
   ER spindle the nose is the threaded shaft the nut screws onto. It is always at
   the current MPos, which is always known when connected. The spindle
   nose is the visual anchor from which the holder and tool hang.

2. **Holder** — everything between the spindle nose and the tool: the
   collet and collet nut on an ER spindle, whose collet seats in the
   spindle's own taper; the toolholder body, collet, and nut on a taper
   spindle (BT30, ISO20, ISO30). The holder mesh is generated from a
   `HolderDefinition` by `ToolMeshGenerator`, chosen as Tool selection
   below describes. The holder's **gauge length** runs from its
   gauge line down to the holder base, its lowest point
   (§spec:tool-parameters). The holder is placed with its gauge line on
   the spindle nose face; segments above the gauge line, such as a
   taper or pull stud, sit inside the spindle and are not visible. A
   built-in collet nut is the exception: its body above the gauge line
   wraps the spindle's threaded nose, so it stays drawn
   (§spec:tool-geometry-catalog).

3. **Tool** — the cutting tool geometry, generated from
   `ToolDefinition` by `ToolMeshGenerator` (§spec:fluted-cutters) and
   chosen as Tool selection below describes. The
   tool's physical length is always visible (it is a physical object),
   but its **measured length** (TLO) may be unknown.

**Outline and interior detail**: The holder's outline, from the tool
library or the catalog, is authoritative: it is the envelope CAM checks
for collisions, and it sets the gauge length. The scene shall never
replace it. The collet is interior detail that a Fusion holder does not
carry, because it sits inside the envelope. When the holder's ER collet
size is known, the scene shall draw the collet inside it, its face
recessed into the nut's front bore by the standard's `l9`, without
changing the outline or the gauge line. A catalog nut knows its size; a
library holder's comes from the profile (Tool selection below).

**Translucency**: Every part of the assembly but the tool, meaning the
spindle nose, the holder, and the collet, shall draw at 0.5 opacity, so
the operator sees the assembly while the tool and the toolpath behind it
stay in view. These translucent parts shall draw last among translucent
geometry, at Filament render priority 7, after every line style's
default priority of 4. Filament orders translucent renderables as
wholes, by priority and then distance, not per pixel, so without the
priority a part's order against a long toolpath batch would flip as the
view orbits, and the toolpath would snap between dimmed behind the part
and drawn over it.

While the camera is below the tool tip, the translucent parts shall
instead draw at render priority 1, after the ground fill and before
every line. The toolpath's lines are too thin to reach the opaque pass,
so none writes depth, and priority alone orders them against the
assembly. From below, the toolpath lies between the camera and the
tool, so it draws over the assembly rather than vanishing behind it.
The order flips at the tip's height, a boundary the toolpath near the
tool crosses as a whole, so it never falls to Filament's distance sort.
From below, toolpath above the tip that lies behind the assembly, such
as an earlier pass seen from a low side view, still draws over it. The
spinning tool and the rotation arcs (§spec:tool-activity-glyphs) take
the same two priorities.

**Why separate parts**: The spindle nose is a stable reference — it
moves with the Z stage and its position is always known from MPos. The
tool's relationship to the holder is mechanical (insertion depth), but
its measured relationship to the coordinate system (TLO) requires a
probe cycle. Rendering them separately communicates this distinction:
the spindle nose is always anchored; the tool may be geometrically
present but metrologically uncharacterized.

**Stickout**: Stickout is the tool length below the holder base, the
quantity a Fusion tool library stores as `LB`. It is the one quantity
that places the tool against the holder, and the scene shall derive it
in this order:

1. When absolute tool length is known (TLS calibrated and the current
   tool measured), stickout is the measured gauge-line-to-tip length
   minus the holder gauge length.
2. Otherwise, the tool library's `LB` (length below holder).
3. Otherwise, `LCF + DC`: the flutes, their runout of `DC/2`, and a
   further `DC/2` of plain shank, so a gap shows between the flutes and
   the holder.

The shank above the holder base renders inside the holder.
A new measurement moves the tool relative to the holder, so the
operator sees stickout change.

**Assembly origin and anchoring**: The tool mesh origin is at the
tool tip (Z=0 = tip, Z=overallLength = shank top). The holder base
sits at Z = stickout, and the gauge line and spindle nose face at
Z = stickout + holder gauge length, the length a Fusion tool library
stores as `assemblyGaugeLength`. At MPos Z=0 (home), the spindle nose
shall be at Z=0 and the tool tip at Z = −(stickout + holder gauge
length). The assembly shall be offset so the spindle nose aligns with
the MPos anchor, not the tool tip.

#### Tool selection

The scene draws one tool and one holder, chosen in this order:

1. The entry in the profile's tool library whose `post-process.number`
   equals the selected tool number.
2. Otherwise, the profile's default tool.

The holder is the chosen entry's holder, or the profile's default
holder when the entry carries none or the tool is the default. Fusion
embeds a copy of the holder in each tool entry, with the `guid` of the
library's holder entry, and does not refresh the copy when the library
holder changes. So the scene shall draw the library's holder entry with
that `guid` when the library has one, and the embedded copy otherwise,
as in a library exported without its holders.

The selected tool number depends on what the scene shows. Before a run,
it is the tool active at the program line the viewport shows: the last
`T` word at or before that line. During a run, it is the tool the
controller reports in the spindle. With no program loaded and no tool
reported, no tool is selected, and the default applies.

The profile fields:

```text
tooling:
  library: <path to a Fusion .tools file>   # optional
  defaultTool: builtin:<guid> | library:<guid>
  defaultHolder: builtin:<guid> | library:<guid>
  holderCollets:                            # optional
    <library holder guid>: er11 | er16 | er20 | er25 | er32 | er40 | ...
```

A Fusion holder records no collet system, so `holderCollets` names the
ER size each library holder takes, set on the profile page. With it, a
library holder gets the same collet drawing as a catalog nut; without
it, the holder draws its outline alone.

A new profile starts with the built-in 1/8 in 2-flute flat end mill and
ER16 mini nut (§spec:tool-geometry-catalog). The profile page shall offer
the built-in catalog in both pickers and, when a library is set, the
library's cutters in the tool picker and its holders, embedded or
standalone, in the holder picker. A default refers to an entry by its
`guid`, not its tool number, because a library may leave tool numbers
unset and an operator renumbers tools more often than replacing them.

A Fusion `.tools` file is a zip archive holding one JSON document. The
loader shall unzip it and parse the document with
`FusionToolLibrary.parse`. When the library is unreadable, or a library
default no longer resolves, the scene shall fall back to the built-in
defaults and the profile page shall name the cause. An entry with
`post-process.number` 0 has no tool number and serves only as a default.
When two entries share a number, the scene draws the first, and the
profile page flags the duplicate.

The library is for display only (§req:capability-parity "Tool
recognition"). It shall supply no tool length, offset, feed, or speed.

**Program check**: When a program's header comments list its tools,
and a listed tool's type or diameter disagrees with the library entry
for the same number, Rove shall name the mismatch before the run, so
the operator catches a wrong library entry or a program posted for
another machine.

#### Progressive validity visualization

Unconstrained degrees of freedom animate to signal incompleteness.
Each setup step eliminates a DOF and freezes the corresponding scene
element. The operator's goal during setup is to make everything in
the scene stop moving.

| Element | Floats when | Locks when |
|---------|-------------|------------|
| Machine envelope AABB | Absolute tool length unknown (relative to effective envelope) | TLS calibrated or not shown |
| Spindle nose | Never | Always (at MPos) |
| Effective envelope AABB | WCS Z not set | WCS Z touched off (WCO known) |
| Workpiece AABB (X) | WCS X not set | X probed / touched off |
| Workpiece AABB (Y) | WCS Y not set | Y probed / touched off |
| Workpiece AABB (Z) | WCS Z not set | Z probed / touched off |
| Toolpath (in WCS space) | Any WCS axis not set | All WCS axes set |

The effective envelope is the visual anchor once WCS is established.
The machine envelope — if shown — oscillates relative to it when
absolute tool length is unknown (no TLS calibration). This inversion
reflects the operator's mental model: the workpiece and cutting range
are what matter; the machine's mechanical limits are context.

The animation is a gentle periodic oscillation along the free DOF(s),
not a range indicator. It communicates "this is not pinned down" — it
does not imply a specific uncertainty range.

**Visual encoding**:

| Constraint state | Rendering |
|------------------|-----------|
| Known, current | Solid, full color |
| Known, possibly stale | Solid, desaturated or amber tint |
| Invalidated (upstream dependency changed) | Wireframe, dashed, warning color |
| Unknown / not yet established | Absent or faint ghost |

#### Setup sequence (typical hobbyist router)

1. Power on → machine envelope renders solid. Spindle at unknown
   position. No effective envelope. No workpiece.
2. Home → spindle nose snaps to MPos. Machine envelope solid.
3. Load tool → tool mesh renders below spindle nose.
4. Probe X/Y → workpiece AABB appears, oscillating in Z only.
5. Probe Z (touch-off) → WCO established. Effective envelope locks
   (available Z travel now known). Workpiece AABB locks. Toolpath
   locks. If no TLS calibration, machine envelope oscillates relative
   to effective envelope (absolute tool length unknown — visual
   context only, not a safety concern).
6. Go/no-go is visual: locked toolpath fits inside locked effective
   envelope, above spoilboard.
7. Tool change (with TLS) → TLO differential adjusts WCO. Effective
   envelope recomputes. System validates remaining program Z range
   against updated effective envelope before resuming.
8. Tool change (without TLS) → WCS invalidated. Effective envelope
   and toolpath begin oscillating. Operator must re-touch-off to
   re-establish WCS and re-lock the scene.

**Why animate rather than hide**: Hiding unknown elements leaves the
operator unsure whether the element is absent or not yet configured.
Animation makes the incompleteness visible and salient — the scene
itself communicates what setup steps remain.

### Spindle and Accessory Activity on the Tool §spec:tool-activity-glyphs

*Status: in progress*

An operator watching the viewport cannot tell whether the spindle is
turning, whether coolant is flowing, or whether dust collection is
running. The status panel reports these states (§spec:digital-readout),
but the operator's eyes are on the tool. A spinning cutter is the main
hazard at the machine, and a spindle that is commanded on but still
spinning up is a distinct hazard (§req:capability-parity: run the
spindle and accessories, visualization fidelity).

The scene shall show spindle, coolant and dust-collection activity as
glyphs drawn around the tool assembly (§spec:z-axis-reference-chain),
in the screen-space line language (§spec:screen-space-line-renderer)
and the theme's colors (§spec:theming).

**Reported state, not programmed state**: Every glyph shall follow the
state the controller reports. The toolpath already encodes the state
the program asks for (§spec:machine-aware-toolpath-visualization), and
the glyph exists to show what the machine is doing. When the backend
reports a channel as unknown (`null`), the scene shall draw no glyph
for that channel, and the status panel keeps its "unknown" reading.

**The tool's outline stays clear**: The tool's outline is the extent
the operator judges clearance against, so no glyph shall widen its
silhouette. Glyphs sit outside a clearance band around the assembly's
outline. The tool tip stays unobstructed as it follows the toolpath.

#### Spindle rotation arcs

While the spindle runs, short arcs shall orbit the tool's axis in a
span from partway up the cutting length, below which the tip stays
clear, to the top of the highest part the assembly draws. The span
covers every part of the assembly, measured from the parts the scene
draws: the tool, the holder, the collet and the spindle nose. A taller
holder raises it with no change to the arcs.

At commanded speed, the arcs number about one per 4 mm of the span,
and at least two. Each arc orbits just outside the assembly's outline
at its own height, within about a fifth of the outline's radius, so it
reads as attached to the assembly rather than circling it at a
distance. Arcs around the tool are small, and arcs around the holder are
wide. Each arc spans up to a quarter turn and tapers from a full head
to a faded tail that trails the rotation.

- Arcs come and go: each lives about a second at a random height in the
  span, with a random length, and fades in and out rather than
  appearing or vanishing at once.
- Every arc orbits in the spindle's reported direction, CW for M3 and
  CCW for M4. Each orbits within a quarter of a fixed display rate,
  unrelated to spindle speed.
- The ratio of actual to commanded speed sets the arcs' count, length
  and opacity. While the spindle spins up, the arcs multiply, grow and
  brighten. While it spins down, they thin out, shorten and fade, and
  they vanish at rest.
- An arc's radius is the outline's radius at its height, plus the
  clearance, plus a random share of a further gap, so arcs at one
  height do not share one circle. Spindle speed never sets the radius,
  so the assembly never appears to grow as the spindle speeds up.
- The arcs draw in the theme's foreground color, light on a dark
  background and dark on a light one, as the toolpath's lookahead glow
  does, so they stand out from the background in either theme.
- The arcs draw as translucent as the holder, so they read as part of
  the assembly and leave the toolpath behind it in view.
- The part of an orbit behind the assembly shall draw dimmed rather
  than hidden, so the arcs read as circling the tool in depth. The arcs
  draw at the translucent assembly's render priority, from above and
  from below, so Filament sorts each arc against the holder by distance: the near part draws
  over the holder, and the far part draws under it and is dimmed.
- The arcs' offset and width shall hold a minimum size in screen
  pixels, so the glyph stays legible at overview zoom.
- When the controller runs in laser mode (grblHAL `$32=1`), the spindle
  output drives a laser rather than a rotating tool, and the scene
  shall draw no arcs.

**Why a glyph and not rotation**: A spindle at 18,000 RPM turns 300
times a second, or five turns per 60 Hz frame. Any rotation the scene
drew would alias to an arbitrary apparent speed, and a slow spin reads
as a slow spindle. Filament, which Thermion wraps, offers no motion
blur that could hide the aliasing. Cartoon speed lines are a convention
viewers read as rotation at any zoom, and their tail shows direction
without a legend.

**Why the arcs vary**: Identical arcs locked to one orbit read as a
turning part. Arcs that vary read as motion. The variation is bounded
so it carries no false signal. An arc orbiting the other way would read
as M4, and widely varied rates would read as a spindle hunting under
load.

**Why off the tool**: Streaks drawn on the tool's surface, or a color
change on the tool, would compete with the cutting outline and with
the toolpath's color and opacity encoding. A colored tool on a colored
toolpath reads as neither. Keeping the arcs off the lowest part of the
cutting length keeps the tip, the part nearest the work, unobstructed.

**Why speed never sets the radius**: Mapping speed to the arcs' radius
would make the tool appear to widen as the spindle speeds up, which
misleads the operator's clearance judgment exactly where it matters.

**Why the outline is measured**: The span and each arc's radius come
from the meshes the scene draws for the assembly, not from a list of
its parts. A list has to name every part, and a part it omits leaves
arcs short of the assembly or inside its outline, as a collet tail
standing above its nut did. Measuring along each mesh's edges also
keeps an inner surface, such as a nut's bore, from pulling the outline
in.

#### Spinning tool

While the spindle runs, the tool's fluted length shall draw as a
spinning tool does to the eye: its average over a turn, a soft-edged
solid with the flutes' sheen smeared across the helix. Above the
flutes' runout the tool draws as the still tool does.

- The scene ray-casts the fluted length from the occupancy the tool
  geometry gives (§spec:spinning-tool). Each pixel of the tool's bound
  traces its view ray at 32 rotation angles over one flute pitch, offset
  by a random fraction per pixel so the angles leave fine grain rather
  than steps.
- Every second hit is shaded with the surface's own normal under the
  scene's key, fill and rim lights and a studio environment, and the
  shaded hits are averaged. The share of angles that hit sets the pixel's opacity, so
  the outline softens as a spinning tool's does and the toolpath behind
  the flutes stays in view.
- The tool draws spinning while the arcs' strength is at least half, so
  it follows the same spin-up and spin-down as the arcs, and still
  below that. In laser mode the tool always draws still.
- The spinning tool keeps the still tool's outline radius, and the
  holder, collet and spindle nose draw unchanged.
- The solid core every rotation fills draws opaque, so the toolpath and
  grid behind the tool never show through its middle, from any side and
  whatever order the translucent geometry draws in.

**Why the tool may soften**: The outline stays clear for the glyphs
because the operator judges clearance against it while setting up and
jogging. While the spindle runs, the operator is not judging material
removal from the tool and the path, and the scene has no material
removal simulation to judge it against; that is done in the CAM and its
simulation. A softened outline that reads as spinning is worth more
there than a crisp one that reads as stopped.

**Why a ray cast**: Nested translucent shells step visibly through the
runout and miss the flutes' reflections, because each shell stands for
a band of radii rather than the surface the eye sees. Averaging the
still mesh over 40 rotations matches the eye, but takes 40 passes a
frame and composites them into the scene outside Filament's single
pass, which Thermion does not expose. The ray cast computes the same
average in one draw of one mesh.

**Why the material lights itself**: A lit Filament material evaluates
its lights once per pixel, and a spinning tool's pixel averages up to
32 surfaces with different normals. Fitting them to one highlight loses
the separate glints of the relief and rake faces. The material is
therefore unlit and shades each hit itself, with the scene's light
directions and a fixed studio environment in place of the image-based
light.

#### Coolant and dust-collection streaks

Coolant and dust collection shall draw as short streaks of moving
dashes beside the tool, outside the clearance band. Flow direction
separates the two: coolant flows toward the cut and dust collection
pulls away from it.

- **Flood coolant**: dense streaks flowing down toward the cutting
  length, stopping at the clearance band.
- **Mist coolant**: sparser, fainter streaks along the same direction.
  When flood and mist are both on, both draw.
- **Dust collection**: streaks rising from around the cutting length
  toward the holder.

The streaks are stylized. They do not claim a nozzle position or a dust
shoe, because the machine profile models neither, and an operator
removes the dust shoe at every tool change (§spec:named-destinations).

#### Accessory output roles

Dust collection is rarely a controller state of its own. On hobby
routers it is wired to the spindle relay, to a repurposed coolant
output, or to an auxiliary output. The machine profile shall therefore
assign each accessory output a role: flood coolant, mist coolant, dust
collection, or none. The spindle output may also carry a dust-collection
role, for a collector that follows the spindle relay. Without an
assignment, the flood and mist outputs take their coolant roles.

A glyph follows the role, not the output. When the profile assigns the
flood output to dust collection, an M8 draws dust-collection streaks
and no flood coolant.

A dust-collection role on an output the controller does not report at
status rate shall draw no glyph, and the profile editor shall say why.
grblHAL reports the spindle, flood and mist outputs in every status
report, but reports auxiliary outputs only through a slow query that
pauses while a program streams (§spec:live-introspection). A glyph that
froze during a run would misstate the machine's state.

**Why vacuum hold-down has no role**: Vacuum hold-down holds the
workpiece and is unrelated to dust collection. Its loss is a
cut-quality and part-release risk (§spec:through-cut-depth-correction),
not tool activity, so it never shares the tool's glyphs.

### Camera Control §spec:camera-control

*Status: in progress*

#### Problem

The camera system mixes generic orbit, zoom and follow math with
CNC-specific policy (idle fallback, machine-position targeting) in a
single application service (`CameraControlService`). The
application-layer director (`CameraDirectorService`) passes gestures
through as orbit angles rather than camera intents. No pan (truck)
gesture exists, so the operator cannot move the look-at point to inspect
a region of interest without changing the viewing angle. The camera
receives a point to orbit but no extent, so it frames by a fixed
distance range rather than by what it shows: a large model clips, and a
small one shrinks to a speck.

#### Architecture

A standalone camera package, `camera_rig`, holds the camera system. It
films a subject and the regions it is asked to keep in view, through a
lens, onto a viewport. It knows nothing of machines, programs or
controllers. A host application turns its own state into those inputs.
The package serves games and animation tools as much as Rove: a
third-person game following its character is a host, and so is Rove.

| Layer | Component | Package | Responsibility |
|-------|-----------|---------|----------------|
| **Rig** | `CameraRig` | `camera_rig` | Orbit math: yaw, pitch, distance, orbit target, truck, dolly, damped follow of moving setpoints, fit-to-bounds. |
| **Cinematographer** | `Cinematographer` | `camera_rig` | Shot policy: auto-orbit oscillation, idle timeout, recovery from operator override, subject tracking and lookahead framing (§spec:subject-framing). Drives the rig. |
| **Director** | `CameraDirector` | `camera_rig` | Maps gesture intents (orbit, pan, zoom) to rig operations and hands control between the operator and the cinematographer. |
| **Shot adapter** | `CameraDirectorService` | `rove_application` | Derives the shot from machine state (§spec:framing-target) and the preferred viewing side from the operator's side (§spec:camera-front-bias). The presentation layer forwards gestures to it as intents. |

- `camera_rig` shall depend on `vector_math` alone. It shall not depend
  on Flutter, on a rendering engine or on any Rove package.
- No type, member or comment in `camera_rig` shall name a CNC concept.
  Its vocabulary is subject, region, shot, lens, viewport and intent.
- The package shall take its inputs as plain values: the subject's
  position and lookahead, regions as axis-aligned boxes, a preferred viewing azimuth,
  the lens, the viewport size, and gesture intents in viewport pixels.
  It shall produce the camera pose of each frame.
- The package shall read time only from a clock its host supplies.
- The kind of shot shall be the host's choice, and a host shall be able
  to add kinds of its own, such as a tracking shot that rides with the
  subject. Rove uses the framing shot of §spec:subject-framing alone.
- The package shall build and test with no other monorepo package, so
  it can move to its own repository with no change to its source.

*Why the cinematographer leaves the application*: auto-orbit, idle
recovery and subject tracking describe how to film a moving subject, not
how to run a machine. Held in the application, they absorb CNC facts
such as a controller's feed-rate report, and those facts differ between
backends. The shot adapter is then the one place that knows both
vocabularies.

#### CameraRig capabilities

The rig maintains a spherical orbit model: orbit target (pivot
point), yaw, pitch, distance. All angles in radians.

| Operation | Behavior |
|-----------|----------|
| **Orbit** | Adjust yaw and pitch relative to the orbit target. |
| **Truck / Pan** | Translate the orbit target in the camera's local XY plane (right and up vectors). Distance and angles unchanged. |
| **Dolly** | Adjust distance along the view axis. |
| **Damped follow** | Target, orientation, and distance each converge on a setpoint that may move every frame (§spec:camera-target-responsiveness), with a time constant of their own. |
| **Fit-to-bounds** | Given an axis-aligned box, compute the orbit target and the distance that fit the box within the lens and viewport (§spec:camera-lens). |

The rig exposes a `CameraState` (eye position `Vector3`, target
`Vector3`) each frame. It does not know about coordinate system
conventions — the rendering backend applies CNC→Filament remapping
as it does today.

**Why pan translates the orbit target**: Pan in camera-plane is
the user expectation from Three.js OrbitControls and
camera-controls. Translating the target keeps orbit, dolly, and
pan composable — orbiting after a pan still rotates around the
shifted center.

#### User-override and idle behavior

When the user performs any gesture (orbit, pan, zoom), the
cinematographer pauses. After 8 seconds of no input, the
cinematographer lerps back into its animation cycle from the
current camera state. Pan follows the same timeout behavior as
orbit — no special mode switch.

A pan moves the orbit target off the shot. The target stays where the
operator left it until the idle timeout elapses. When the
cinematographer resumes, the orbit target converges from that point
onto the current shot through the same damped follow that tracks the
subject, so the view drifts back rather than jumping. The shot keeps
updating while the operator holds the camera (§spec:framing-target), so
the camera returns to where the subject is, not where it was.

| Intent | Mouse or trackpad | Touch |
|--------|-------------------|-------|
| Orbit | Primary-button drag | One-finger drag |
| Pan | Secondary-button drag, or primary-button drag with Shift held | Two-finger drag |
| Zoom | Scroll | Pinch |

**Why same timeout for pan**: Pan is a framing adjustment, not a
mode change. The operator expects the same "hands-off → resume
animation" behavior regardless of which gesture they used.

**Why Shift-drag**: a trackpad offers no comfortable secondary-button
drag.

#### Subject framing §spec:subject-framing

*Status: complete*

A shot names what the camera keeps in view: an optional region, and an
optional subject that moves. The subject reports its position and may
report a lookahead: the positions it expects to pass through, each with
its time from now. The cinematographer frames the union of the region
and the subject's reach, fits that frame with the rig, and orbits its
center.

- The subject's reach shall be the bounds of its position and of the
  lookahead positions that fall within the framing horizon, a fixed
  duration the cinematographer owns.
- A subject with no lookahead shall reach only its position.
- A frame smaller than the minimum framing extent shall grow to that
  extent about its center, so a stationary subject or a point region
  still frames at a usable distance.
- The camera distance shall converge on the frame's fit with a longer
  time constant than the orbit target's, so the view does not pulse when
  the subject changes pace.

A slow subject doing fine work covers little ground within the horizon,
so the camera comes in close. A fast one covers much of the scene, so
its reach grows and pushes the camera out.

*Why the host supplies the lookahead*: the host knows where its subject
is going. A machine runs a program, and a game character follows a
route its own logic chose. The camera estimating a path from past
positions would guess at what the host already holds.

*Why times rather than a path*: the horizon turns the lookahead into
the ground the subject will cover next, which is what the frame has to
hold. A path without times would frame a slow subject as widely as a
fast one.

#### Reach orientation §spec:reach-orientation

*Status: complete*

A subject that travels along a line reads best from the side, where the
line lies across the frame. Seen end on, the same travel foreshortens
into a short stroke and the frame's depth hides it. The cinematographer
therefore turns the camera to face the work's dominant direction of
travel side on, within the preferred viewing window. The turn follows
the shape of the work ahead, which changes seldom, and never the
subject's heading, which changes constantly.

- The orientation reach shall be the subject's path through its
  lookahead positions within an orientation horizon, a named constant
  of the cinematographer's style longer than the framing horizon
  (§spec:subject-framing). The framing target (§spec:framing-target)
  shall supply lookahead positions out to the longer of the two
  horizons; framing shall still take only those within the framing
  horizon.
- The orientation reach's direction sum shall add, for each leg of
  that path, the leg's horizontal length times the unit vector at twice
  its heading. Doubling the heading takes each direction without sign.
  The reach's coherence shall be the magnitude of the direction sum
  divided by the legs' total horizontal length, and its axis shall be
  half the angle of the direction sum. A leg shall be the chord from one lookahead
  position to the next, starting from the subject's position.
- The reach shall have an axis only while its coherence exceeds a
  minimum coherence and its total horizontal length exceeds the
  minimum framing extent.
- The goal azimuth shall be the azimuth perpendicular to the axis that
  lies nearer the preferred viewing azimuth, clamped to the window that
  §spec:camera-front-bias allows. While the window center already lies
  nearer the other perpendicular, the goal shall keep that one until
  the first lies nearer the preferred azimuth by more than a side
  margin.
- While the reach has no axis, the goal azimuth shall be the preferred
  viewing azimuth.
- The center of the auto-orbit window shall begin to turn toward a new
  goal only once the goal has differed from the center by more than a
  dead band for a dwell time. It shall then converge on the goal with a
  time constant longer than the camera distance's (§spec:subject-framing),
  and turn no faster than a maximum turn rate.
- The auto orbit's yaw swing shall narrow about the turned center so
  that it stays within the window that §spec:camera-front-bias allows.
- The orientation horizon, minimum coherence, side margin, dead band,
  dwell time, time constant and maximum turn rate shall be named
  constants of the cinematographer's style.

*Why the shape of the work rather than the heading*: a tool cutting a
spiral, a contour pocket or an arc turns its heading continuously. A
camera that faced each heading side on would sweep the front window
with every revolution, which disorients the operator and can make them
motion sick. Over a horizon several times the framing horizon, such
work points every way, its coherence falls toward zero, and the camera
holds the front view while framing keeps the work in frame. A raster
or a facing pass keeps its long rows in one direction, so it stays
coherent over the same horizon.

*Why direction of travel rather than spread of positions*: over a long
horizon a raster's move ends sit in two columns at the row ends, whose
spread barely distinguishes it from a square. Weighting each leg's
direction by its length counts the long rows and discounts the short
stepovers. Doubling the heading makes travel in opposite directions
count alike, so a pass that reverses at every row stays coherent.

*Why side on rather than chasing the subject*: a side view is the same
for travel in either direction along the axis. A raster pass reverses
on every row, and a view that follows the direction of travel would
swing half a turn at each reversal. Facing the axis side on also lays
the work across the image plane, where fit-to-bounds spends the
frame's width on it.

*Why a side margin, a dead band, a dwell and a rate limit*: travel
along an axis perpendicular to the preferred azimuth lies equally near
both sides. A small change in the path would otherwise flip the goal
across the whole window. The margin keeps the side the camera is
on. The dead band and dwell ignore a brief section of other work, such
as a lead-in or a single contour. The rate limit bounds the worst case
to a slow drift the operator can follow.

*Why chords*: the lookahead positions are move ends, so an arc counts
as its chord. A full circle's chord has no length and adds nothing,
which suits it, since a circle has no direction.

#### Auto-framing heuristics

The shot adapter chooses the shot from machine state. The subject is
the tool tip's machine position. While a program runs, its lookahead is
the program's path ahead of the execution cursor, timed by the
program's motion plan at the live overrides. The toolpath's lookahead
window reads the same timed path (§spec:machine-aware-toolpath-visualization).

| State | Region | Subject |
|-------|--------|---------|
| Disconnected | Idle model bounds | None |
| Connected, no program loaded | Machine work envelope | Tool |
| Program loaded, not running | Job envelope | Tool |
| Program running | None | Tool |

A loaded program therefore frames the job and the tool together,
however far apart they are. A running program frames the tool alone,
close for fine work and wide for long cuts and rapids
(§spec:subject-framing). The operator can override at any time; the
idle timeout eventually returns to cinematographer control.

**Why state-dependent framing**: A fixed framing point works for
idle viewing but fails during operation. The operator needs to see
what is about to happen, not the geometric center of a job that may
be mostly complete.

#### Framing target §spec:framing-target

*Status: complete*

The operator relies on the idle and connected views framing what the
scene shows. A target that each code path sets by a call goes wrong on
the path that omits the call. When the idle model's bounds arrive on a
path that sets nothing, the camera keeps looking at the world origin,
and the view shows the base of the model with its top clipped.

The framing target is a derived value (§spec:derived-state). It is a
pure function of scene facts: whether a machine is operational, the
machine position, the machine's work envelope, the loaded program's job
envelope, the run state, the run's cursor, the run time profile
(§spec:execution-time-estimation), the live feed and rapid overrides,
and the idle model's bounds
(§spec:model-bounds). The auto-framing table above states that function.
The target is a shot: the region and the subject that
§spec:subject-framing frames.

- The scene shall recompute the framing target whenever any of its
  facts changes, and shall publish the current target.
- The camera system shall follow the published target. It shall take no
  call that sets a target, and shall hold no copy of a fact the target
  reads.
- A fact that has not arrived shall enter the function as its absent
  value. While the idle model's bounds are unknown, the idle target is
  the world origin, and the target moves once the bounds arrive.
- After any interleaving of lifecycle, machine position, program and
  model-bounds inputs, the published target shall equal the target
  computed fresh from the final facts.

The camera converges on the published target as a moving setpoint
(§spec:camera-target-responsiveness). An operator gesture suspends the
following, not the derivation, so the target is current when the
cinematographer resumes.

*Why a published value*: a stored target with several writers is the
event-kept copy §spec:derived-state removes. A published value is
correct whenever it is read, because it carries no history, so no
path can forget to update it. The memo-versus-fresh comparison checks
every interleaving, including the ones no test author thought of.

*Rejected: notifying the scene when the renderer finishes a category*.
The renderer does not own the facts the target reads. A hook per source
of a late fact needs its own guard against facts that changed while it
waited, such as a machine that became operational while the model
loaded. Each guard is another path to omit.

#### Lens and viewport §spec:camera-lens

*Status: complete*

Fit-to-bounds chooses a distance from the region to frame, the field of
view, and the viewport's aspect ratio, because the horizontal extent
that fits follows from the vertical field of view and the aspect.

- The camera system shall own the lens: the vertical field of view.
- The camera system shall read the viewport's size from the layout of
  the 3D view, which the presentation layer owns.
- From the framing target, the lens, the viewport, the operator's
  gestures and the time, the camera system shall produce the pose of
  each frame.
- The renderer shall receive the pose, the lens and the viewport, and
  shall own none of them.
- Fit-to-bounds shall fit the box's bounding sphere within the narrower
  of the vertical and horizontal fields of view, so the box stays in
  frame at every angle the orbit visits.

Screen-space sizing of billboards, markers, dimensions and the ground
grid's step reads the same lens the framing reads.

The lens is a `camera_rig` value, and the shot adapter chooses it. The
lens and the viewport pass to the renderer with every frame, so the
renderer shall reapply its projection only when either changes
(§spec:frame-budget).

*Why the camera owns the lens*: a field of view held by the renderer is
a camera fact the camera would have to read back from its consumer. One
owner keeps framing and screen-space sizing on the same lens, so a
change to the field of view cannot frame with one value and size labels
with another.

#### Framing-target responsiveness §spec:camera-target-responsiveness

*Status: complete*

The camera's framing target is a damped, elastic point — not the live
machine position pinned to the viewport center. What the auto-framing
heuristics (above) weigh to choose it, and how they smooth it, is their
concern — machine position, upcoming toolpath, and workpiece envelope are
plausible inputs, not a prescribed set. This section governs how the
camera *moves toward* that target, not what the target is or how it is
computed.

Whatever the chosen target, the camera stays responsive while the machine
is in continuous motion: the damped follow keeps converging on the moving
target rather than stalling until motion stops.

**Why responsiveness is a distinct requirement**: a fixed-window eased
transition restarted on every status tick never completes — each tick
resets the easing clock, and an ease that starts slow makes no progress
before the next tick arrives. Under continuous motion (a jog, or a running
program) the camera freezes at its last target and converges only once the
ticks cease — a jog reads as frozen-then-snap, and a reconnect into a
running job holds on its seed point while the tool moves elsewhere. Damping
toward the target must be expressed as convergence on a *moving* setpoint,
not a one-shot transition that restarts per tick.

On connect or reconnect, the framing target is seeded from the current
machine state — including a controller already executing a program — not
from the origin or the idle-model center.

**Why seed from current state**: seeding on the machine-position
availability edge, before the first position is known, frames the origin.
When the machine is already moving (a reconnect into a running job), the
responsiveness rule above is what would otherwise correct it, so a stale
origin seed strands the camera on the origin until motion pauses. Seeding
from the actual state closes the gap.

Manual camera interaction (orbit, pan, zoom) takes precedence: while the
operator interacts, and until the idle timeout elapses, the auto-framing
does not move the target — it must not fight the operator's framing.

**Verify:** Jog the machine continuously — the camera eases with the
motion rather than freezing and snapping only at the end. Reconnect to a
controller already running a job — the camera frames the work immediately,
not the origin. (The framing point follows the auto-framing heuristics —
however they are computed — not a hard position lock.)

#### Default orientation and front bias §spec:camera-front-bias

*Status: in progress*

The operator stands on one side of the machine, which the machine
profile records as `machineFront`: the horizontal axis pointing from
the work area toward the operator, −Y by default. Z is up, and the
operator's right is Z × front, so an operator on the −Y side has +X on
their right. The camera system shall treat that vantage as the canonical
"front" view, and the navigation cube and model dimensions read from it
(§spec:viewport-overlays, §spec:model-measurements). The machine
profile's settings pane offers the four horizontal sides.

| Concern | Behavior |
|---------|----------|
| **Initial pose** | On first frame and on scene reset, the camera sits on the operator's side of the orbit target, looking away from them, elevated above the work surface. |
| **Auto-orbit (cinematographer)** | The auto-orbit animation oscillates azimuth within a window from 90° toward the operator's left to 55° toward their right of the front. The window is wide enough for visual variety but never swings the camera behind the machine. |
| **Manual override** | The operator may orbit to any azimuth, including the back of the machine. Manual mode imposes no azimuth constraint — only elevation and distance are clamped. |
| **Re-entry to auto** | When the idle timeout fires after a manual override, the cinematographer does not snap. It re-centers its azimuth window toward the front over several oscillation cycles, biasing each cycle's center back toward the front. The camera reaches the front-biased window without a single hard swing. |

**Why front-bias instead of a hard constraint**: Operators need to
inspect the back of fixtures, clamps, and stock occasionally. A
hard azimuth clamp would block legitimate manual inspection. The
auto cinematographer is the only component that should care about
"the operator's vantage" — it owns the unattended view.

**Why gradual re-centering**: The previous behavior re-engaged
auto mode by building a fresh oscillation window centered on the
operator's last manual azimuth. When the operator left the camera
behind the machine, the next animation cycle would either stay on
the back (wrong vantage) or hard-swing to the front in a single
transition (jarring). Drifting the window center toward the front over
several cycles resolves both: the vantage corrects itself without
an abrupt cut, and the operator's last framing is honored briefly
before the system reasserts its preferred view.

**Why the front is a profile setting**: machines stand where the shop
puts them, and the CNC convention fixes the axes, not the operator's
side. CNC machine coordinates run X to the operator's right and Y away
from them (§spec:coordinate-system), which puts the operator on the −Y
side, so −Y is the default. A profile holds it, beside the clearance offset, because it
belongs to one installed machine. No controller reports it.

The renderer places the camera where the camera service puts it, in
CNC space, so the side the service orbits is the side the frame shows.
Dragging right turns the camera clockwise seen from above, so the
scene follows the pointer.

**Why front-bias is policy, not a setting (yet)**: Front-bias is the
correct default for the through-cutting sheet-goods workflow Rove
targets. A future setting may let operators disable re-centering
(e.g. for machines installed against a wall where the "front" is
ambiguous, or for operators who deliberately park the auto view
on a specific side). Until that setting exists, front-bias is
unconditional.

### LinuxCNC Render Fidelity §spec:linuxcnc-render-fidelity

*Status: not started*

Rove renders the LinuxCNC toolpath from the program bytes with its own
backend-neutral parser — one renderer for both backends
(§spec:linuxcnc-program-execution). This is faithful for CAM-generated
through-cut programs (straight and arc moves, no control flow), which is
the product's focus. It diverges from what the controller will execute
for programs built on controller-specific constructs — O-word
subroutines, remaps, expression-driven moves — and it does not apply
tool-length offsets, so a multi-tool program's rendered Z does not match
the controller's tool-shifted path.

Faithful rendering of those programs is deferred: consume the
controller's interpreted path — the same canon output the native backplot
draws (§spec:controller-interpreter-validation) — for the constructs
Rove's parser cannot reproduce, and apply tool-length offsets for
multi-tool jobs. It is deferred because through-cut sheet-goods work does
not exercise these paths, and correctness does not depend on it: the
geometric and controller-interpreter validation passes
(§spec:pre-run-validation, §spec:controller-interpreter-validation) guard
the program regardless of render fidelity. The divergence is a display
limitation, not a safety one.

---

## Machine Control §spec:machine-control

*Status: in progress*

### Jogging §spec:jogging

*Status: in progress*

The system provides two jogging modes:

- **Discrete jog**: Fixed-distance step movements driven by
  `DiscreteJogUseCase`. Always dispatched at the per-axis maximum
  rate (`$110` / `$111` / `$112`) — see "Why no rate control on
  discrete jog" below.
- **Continuous jog (button hold)**: Hold-down single-axis movement.
  On press the system dispatches a single `$J=` command whose
  distance reaches the work-envelope edge along the commanded axis
  (computed from current MPos and `$130`/`$131`/`$132`, accounting
  for `$20` soft-limit semantics) at the resolved feed rate. On
  release — pointer-up, pointer-cancel, or leaving the button
  bounds while held — the system sends `0x85` to cancel. A held
  button that leaves the screen or leaves continuous mode counts as
  released. The motion
  is bounded by the dispatched distance, not the operator's release:
  if the operator is incapacitated mid-hold, the machine stops at
  the envelope edge on its own. This is the canonical grblHAL sender
  pattern (cncjs, Candle, UGS) and the only continuous-jog mechanism
  in the open-core edition.

The open edition offers no proportional (joystick or analog) jogging.
`ContinuousJogUseCase` in `rove_application` implements it with short
repeated moves at the input poll rate, apart from the button-hold path
above. §road:strip-proportional-jog removes it.

Both modes validate movements against machine limits before dispatching
commands.

**Clamp direction**: The envelope clamp shall never reverse a jog. On
each axis a hold-jog shall run in the requested direction to the edge it
heads for. A step jog shall run its whole distance or not at all: one the
envelope cannot hold whole is refused. A refusal answers the operator's
gesture, so a warning toast delivers it and History keeps it, with no
task (§spec:event-journal). A step jog's refusal shall name the axis,
the direction and the distance, and the position the jog would end at
and the limit it would pass, in the coordinates the DRO shows.

*Why* refuse a step jog rather than shorten it: the operator counts step
jogs, as when finding an edge or setting a distance before a touch-off.
A step cut short leaves them counting from the wrong place, with nothing
to say so. A hold-jog asks to move until released, so stopping at the
edge is what it asks for.

*Why* never reverse: inside the clamp's margin, or past an envelope end, the room to
the limit has the other sign. Returning it moved the machine away from
where the operator asked.

**Units**: Every grblHAL jog line shall name `G21` (`$J=G21G91…`). The
jog distance and rate are in millimetres.

*Why*: grblHAL runs a jog in the parser's current units unless the line
names its own, and leaves the parser's modes as they were after the jog
(`gcode.c`, `gc_execute_block`). After a program that ends in `G20`,
every jog would otherwise move 25.4 times as far.

**Jog and a feeding run**: a jog and a sender-paced run shall exclude
each other.

- A jog shall start only when the controller reports `canJog`, no
  sender-paced run exists in any phase but not running, ended, or
  interrupted, and the record shows no line of a run unanswered in any
  phase. A run is starting from the moment its start passes the gate,
  before its pacing is known. A second start request in that time shall
  be refused.
- A program shall not start while a jog is active. A jog is active from
  the decision to send its line until a status report written after the
  line's reply shows the controller not jogging. A line the controller
  refuses ends it. A jog line typed in the console counts, and obeys the
  same rule.
- The stop control shall always cancel a jog that is active. With no
  jog active, a jog cancel shall not be sent while a sender-paced run
  has unanswered lines.
- The start controls and the jog controls shall be enabled exactly
  when these rules allow, and a refused request shall be reported.

The link's record of unanswered lines owns the jog's motion and the
run's unanswered lines (§spec:grblhal-message-routing). The jogging bloc
holds a claim from its decision until the send completes. Whether a jog
is active, and the run's phase, are derived from these facts
(§spec:derived-state).

*Why*: grblHAL discards its whole receive buffer at a jog cancel and
answers none of it. A cancel sent while program lines wait there loses
them, and the run waits for replies that never come. A controller-paced
run holds no line in that buffer.

*Why by phase and by unanswered lines*: a run's count of unanswered
lines reads zero before its first line goes, and the run then feeds
behind the jog line. A run that ended in error leaves its lines in the
buffer, and the controller still executes them.

*Why a jog stays active when reports stop*: the jog may still be moving.
A start refused for it says it waits for the controller to report the
jog has stopped, and the stale-transport task says why no report
arrives.

*Why the jog lasts until rest*: the controller reports idle for a moment
after a jog line goes, and a discrete jog moves for seconds after its
line is answered. Neither the controller state nor the jog controls'
state shows the jog for its whole length.

*Why the record owns the counts*: a copy held in a bloc's state lags
the record behind the bloc's event queue, and reads low after a send.

*Why an active jog is always cancelled*: the two rules above keep an
active jog and unanswered program lines apart. If they meet anyway,
stopping the machine outranks keeping the buffered lines. A jog whose
cancel was withheld would run on to the envelope edge.

**Why two continuous-jog mechanisms**: Button-hold input is binary
(held / not held) and reliably reports release events. A single
long `$J=` plus `0x85` cancel matches that input shape — the
firmware does the motion, the operator's release pre-empts it.
Analog input is continuous (variable magnitude per poll) and never
cleanly "releases" — it gradually returns to zero deflection. That
shape requires re-firing short moves each poll cycle, with buffer
management to keep the planner full but not overrun. Forcing the
analog mechanism on button input produces one short move per press
(no continuous motion); forcing the button mechanism on analog
input loses proportionality. They are different control problems
served by different use cases.

**Discrete jog interaction-time cap**: A discrete jog step shall
complete within 5 seconds at the current jog feed rate. The system
shall reject any discrete jog whose computed duration
(`distance ÷ feedRate`) exceeds the cap, before dispatching the
command to the controller. Soft-limit validation against the machine
envelope still applies on top — the duration cap and the envelope
check are independent.

**Why duration, not distance**: Discrete jog is fire-and-forget — the
operator commits a step, watches it execute, then commits the next.
The cap is on duration because risk scales with how long the machine
keeps moving on a single commit. A short step lets the operator see
the whole path clear the workpiece, fixturing, and clamps as it runs;
a long step commits the tool to a trajectory the operator must judge
in full at commit time, where a collision can occur deep in the path
at a point that was hard to foresee — and the longer the move, the
less able the operator is to predict and pre-empt it before contact.
5 seconds approximates the window in which an operator can actively
track a single committed move. Shorter caps (2-3 s) encroach on
normal jog rates — a 2 s cap would disable the 100 mm button at any
feed rate below 3000 mm/min, which is routine on small routers.
Longer caps (10 s and up) stop bounding the trajectory an operator
can realistically track. Continuous jog has no such cap because the
held button is the safety interlock — release equals stop, and
operator engagement is enforced by the input device itself.

A distinct hazard — an operator reaching into the envelope while a
sequence is *paused* and then autonomously resumes (e.g. mid
tool-change) — is not a jog-duration concern; it belongs with the
pause/resume safety in §spec:probing-tool-length.

**Why machine-independent**: A fixed-distance cap (e.g. 1000 mm)
made false promises in both directions: it permitted 15-second runs
on slow machines and rejected legitimate 1.5 m moves on fast ones.
Duration normalises across feed rates and machine sizes. An operator
on a fast router can take longer steps than an operator on a slow
desktop CNC, and both stay within the same interaction window.

**Why no rate control on discrete jog**: Step jog is bounded
motion — the operator commits to "move 1 mm" or "move 50 mm." The
move terminates on its own. There is no streaming concern that
asking the system to run it slower addresses. Slowing a 1 mm step
serves no functional purpose; it only buys the operator time to
abort, which is a workaround for unreliable software, not a feature
requirement. (gSender's variable step-rate slider exists for
exactly this reason — and we choose not to inherit the symptom.)
A correctly-configured `$110`/`$111`/`$112` already encodes "the
fastest rate this axis can sustain reliably"; if max rate is
unsuitable, the machine config is wrong, and the UI should not
paper over it.

**UI implication (continuous-mode rate selector)**: In Continuous
mode the system exposes a percentage rate selector with presets
(e.g. 25% / 50% / 75% / 100%). At dispatch time the per-axis rate
is resolved as `percent × axisMax` where `axisMax` is `$110`,
`$111`, or `$112` for the axis being commanded. This guarantees
no jog exceeds the axis's reported ceiling and avoids the
slowest-axis penalty: a typical router has X/Y at 12000 mm/min
and Z at 800 mm/min, and a single absolute rate either cripples
the fast axes or overruns the slow one. The selector subscribes
to the machine configuration; an info tooltip exposes the
absolute resolved rate per axis. The rate selector is **only
shown in Continuous mode** — Step mode replaces it with the
distance ladder. Landed via the `per-axis-rate-percentage-model`
workstream.

**UI implication (discrete distance ladder)**: The discrete-jog
distance selector shall offer a ladder of short, interactive
steps (0.1 / 1 / 10 / 50 / 100 mm). Each axis section in the UI
(XY pad, Z buttons) reflects the duration cap reactively — for
buttons whose `distance > 5 s × axisMax`, render disabled with a
tooltip naming the minimum axis rate needed. Different axes may
disable different distance buttons because `$110`/`$111` typically
differ from `$112` — for example, on a router with `$112=800`,
the 100 mm Z button is disabled (100 ÷ 800 × 60 = 7.5 s, over the
5 s cap) even though the same 100 mm XY button is enabled. The
ladder ends at 100 mm by design: longer moves are a continuous-jog
concern, where the held button is the safety interlock. The
duration cap is a defence-in-depth backstop inside
`DiscreteJogUseCase` — any programmatic caller that bypasses the
button-disable logic (macros, pendant routing, test
harnesses) still gets rejected. MDI-submitted `$J=` commands
travel a different path and are bounded by grblHAL's own soft-limit
envelope (`$20`, `$130`-`$132`), not the duration cap.

**UI widget (selectors vs. direction pad)**: The jog selectors — the
Step / Continuous mode toggle, the XY and Z distance ladders, and the
Continuous-mode percent selector — are single-select `SegmentedButton`
controls (one choice active, radio semantics), themed by the workbench
chrome (§spec:workbench-chrome-vscode-button). Each `ButtonSegment` supplies the per-segment
enabled/tooltip state the distance cap and the homed-envelope gate need,
and suppresses the default checkmark so the 5-up ladders stay legible in
the sidebar. The XY/Z direction pad stays `FilledButton`: those are
momentary actions (tap-to-step / press-and-hold), not a selection, so a
segmented radio would misrepresent them. **Why segmented, not filled**:
rendering a selector as a `FilledButton` whose selected option fills
with the focus accent conflates "this option is chosen" with "this is
the primary action," and the focus-accent blue competes with the
primary-action blue. The segmented control's neutral selected-segment
fill reads as "chosen" without that collision and carries real radio
accessibility.

**Continuous mode requires a homed envelope**: The button-hold
mechanism dispatches a `$J=` whose distance reaches the work-envelope
edge along the commanded axis. That distance is meaningful only when
the machine has a known coordinate frame. Continuous mode and a
hold-jog shall be refused until the controller reports the machine
homed (§spec:machine-state-abstraction) and its travel limits; the
disabled mode carries a tooltip, and a refused hold-jog a task, that say
why. With homing on and the machine not homed, the reason shall ask for
a home. With homing off, it shall say positions count from power-up and
point to Step mode. Before the homing settings arrive, it shall say the
system waits for them. Step mode remains available on unhomed
machines: a discrete jog on a machine the controller has not reported
homed shall be dispatched without the envelope clamp, bounded by its
distance and the duration cap.

*Why* the controller's homed report and not the travel settings: the
travel settings arrive whether or not homing has run, so they do not
say whether a machine position is where the envelope places it. Before
homing, a machine position is wherever the controller started counting.

*Why* an unclamped step jog and not a refused one: the clamp needs a
frame the unhomed machine does not have, and a clamp against an
invented frame either cuts a safe step short or lets one past the real
edge. Refusing every step jog would leave a machine without homing
switches, which never reports homed, with no jog at all.

**Lower bound**: Discrete jog steps below the controller's reportable
position resolution are rejected as no-ops. The floor is sourced from
machine settings (axis steps/mm, `$100`–`$102`) rather than a hardcoded
constant — sub-step commands cannot move the machine and only
introduce noise.

**Distance value object scope**: The `Distance` value object in
`gcode_core` carries no range policy. Path geometry distances —
segment lengths, motion-plan totals, work-coordinate offsets —
routinely exceed 1 m on production machines (e.g. 1225 mm across a
sheet-goods router) and must compose freely. Jog input validation
belongs in `DiscreteJogUseCase`, alongside the feed-rate context it
needs to evaluate the duration cap.

**Rejected: fixed-distance cap inside `Distance.mm()`**. The original
implementation enforced `maxJogMm = 1000` in the value object
constructor. It leaked jog-input policy into every consumer of
geometric distances and threw `ArgumentError: Distance too large` from
`MotionPlan.distance` during route preview on large machines. It also
encoded a magic number with no rationale beyond "feels like a lot."
Both problems — wrong location and wrong shape — are resolved by
moving to a duration cap evaluated at the jog use-case boundary.

**Rejected: fixed-distance cap with better naming**. Renaming
`maxJogMm` to `maxDiscreteJogMm` and documenting it as an interaction-
time guardrail would have been cheap, but the underlying number
remains arbitrary across machines. A duration cap is the principled
form of the same constraint.

#### Jogging State Machine

Jogging is a feature-level FSM, gated on `canJog` (§spec:system-lifecycle):
`operational` + `featureReady` + mode ∈ {Idle, Check}, with the
controller's configuration loaded. A jog on a homed machine shall be
refused, with a task that says why, when the work envelope it is
clamped to is unknown.

| State | Entry Condition | Allowed Transitions |
|-------|----------------|---------------------|
| Disabled | Not `canJog` (wrong phase, mode, or classification) | → Ready (when `canJog` becomes true) |
| Ready | `canJog` and no active jog | → DiscreteActive, ContinuousActive |
| DiscreteActive | Step jog command issued | → Ready (step completes or cancelled) |
| ContinuousActive | Continuous jog command issued | → Ready (operator releases, cancel, or mode exits Jog) |

All active states are short-lived — every jog move returns to Ready
on completion or cancellation. grblHAL reports `Jog` as the machine
mode while a jog command executes; the FSM tracks its own active state
independently because multiple jog commands can queue.

**Homing is not part of the jogging FSM** — see §spec:homing. Jogging assumes
a known coordinate frame; homing is finding one.

### Program Execution §spec:program-execution

*Status: in progress*

Program execution is a feature-level FSM, gated on `canStartJob`
(§spec:system-lifecycle): `operational` + `featureReady` + Idle, with
the controller's configuration loaded (§spec:system-lifecycle, owed
configuration), **and** no blocking findings in the current pre-run
validation report
(§spec:pre-run-validation, §spec:controller-interpreter-validation).

**Validation is a start precondition, enforced at the bloc.** Cycle-start
is rejected when validation gates it — blocking findings the operator has
not overridden — so every start surface (the guidance "Start Job" task,
the run-job sidebar, the visualizer FAB) is gated identically and reflects
the same decision. A surface that merely disables its own button is not
the gate; the bloc is. *Why enforce at the bloc, not per-widget*: UI-local
gating drifts — a surface that forgets to disable its control bypasses the
check (the guidance "Start Job" did exactly this, offering an un-gated
start beside a blocking error).

**One source for the gate decision.** The validation result and the
operator override are two inputs to a single decision (`startBlocked` =
blocking findings ∧ not overridden), owned by the validation cubit. The
override is reactive state on that cubit — set by the run-job override
control, reset on every new validation result — not widget-local state, so
the sidebar, the FAB, and the status surfaces re-gate together. The start
request carries no validation flag: the bloc reads `startBlocked` from a
neutral holder the cubit publishes to (the cubit depends on the bloc, so
the bloc cannot depend on the cubit) and composes it with lifecycle's
`canStartJob` — it re-derives neither (§spec:system-lifecycle predicate
ownership). The same decision compares the program the verdict names
with the selection the file repository holds (§spec:pre-run-validation).

The system streams G-code programs to the controller with buffer-aware
flow control, tracks execution progress via the program counter, and
provides real-time operator overrides for feed, rapid, and spindle rates.

#### Control surface state sourcing

Program execution carries two independent state machines: the
**program/interpreter** lifecycle (`ProgramRunState`: running,
aborting, completed, error — what the interpreter is doing) and the
**motion executor** (`ActivityState`: executing, holding, idle,
tool-changing — what the machine is physically doing). On LinuxCNC the
interpreter runs ahead of motion by the read-ahead depth, so the two
diverge: an interpreter abort (§spec:linuxcnc-program-execution) does not
stop motion — it drains the already-planned moves (up to ~read-ahead
depth) into the motion system before motion stops.

**Motion-control affordances bind to the motion executor, not the program
FSM.** Pause/feed-hold, Resume, Stop, the run-button mode, the visualizer
FAB, and rate overrides derive their enabled/icon state from
`ActivityState`. Program/interpreter status — the status chip, progress,
abort/error citation, completion — derives from `ProgramRunState`.
The action still dispatches to `ProgramRunBloc`; only the
enable/icon derivation is motion-sourced.

**Why**: during an abort drain motion is still executing, so the operator
must retain feed-hold and stop — the very controls a program-FSM binding
removes the instant the interpreter aborts, stranding live motion with no
control surface. The binding is backend-neutral: grbl `Run`/`Hold` and
LinuxCNC executing/holding both map to `ActivityState`.

**One merge point per derived value.** Each value a surface derives from
the FSMs is computed once by a single pure resolver, and every surface
reads that resolver rather than re-deriving — so surfaces cannot drift as
states are added. Two such merge points exist: `resolveExecutionControls`
(motion-control affordances, read by the run-job sidebar and the FAB) and
`resolveExecutionCursor` (the active line / program lines / motion-index
map, read by both the gcode overlay and the 3D scene). The cursor merge
point is why the two visualizers stay in lockstep on the current line:
they previously each switched on `ProgramRunState` independently and
drifted when one handled the abort-drain state and the other did not.

#### Run Control Routing

`ProgramExecutionPolicy.onStop` and `onResume` route each Stop and Resume
to one of four places (`ControlRoute`): the run in progress, the
controller alone, nowhere because the same request is in flight, or
nowhere because it is refused. `runControlRoutes` applies them to an
execution state and the controller's reported activity. The execution bloc
shall route every request by it, and every run control shall offer Stop
and Resume exactly when it would send them; no surface derives either
from the activity on its own. A Stop with no run in progress shall be
sent only while the controller offers `canAbort`, and a hold shall be
released only while it offers `canResume` (§spec:capability-provenance).

- Stop shall be honoured whenever the machine may move. A run in progress
  shall stop in every phase, a start not yet confirmed and an abort still
  draining included, whatever the controller last reported. With no run in
  progress, a machine the controller reports executing, holding,
  tool-changing, or waiting shall be stopped by the controller (soft reset
  on grblHAL, the abort on LinuxCNC), with no job loaded as well. Stop
  shall be refused only for a machine at rest with no run, where the
  control is not offered.
- A stop shall be in flight (`ProgramRunStopping`) from the moment
  it is written until the controller reports the machine at rest or the
  link closes. A run stopped this way then ends as Stopped; a stop with no
  run returns to the state it was sent from. While a stop is in flight a
  second Stop shall send nothing and Resume shall be refused.
- A stop that the link fails to write shall leave nothing in flight:
  Stop stays available and the failure is reported. A start awaiting the
  controller's confirmation ends either way.
- After two seconds in flight with the controller still reporting motion
  or a hold, the stop shall end as Stopped but unconfirmed, with a task
  saying so. Stop stays available to send again and Resume shall be
  refused, until the controller reports rest, which confirms the stop and
  clears the task.
- Resume shall be refused while the controller reports a hold still
  decelerating (grblHAL `Hold:1`). Otherwise a paused run resumes, a
  running run the controller holds resumes, and with no run in progress a
  hold that has stopped the machine shall be released by the controller.
- A Resume or Stop sent to the controller alone shall be logged as a
  warning with the run and activity it was sent against, because it acts
  on motion Rove did not start.
- A Resume of a hold no run of Rove's owns shall be labelled as a resume
  of the controller, stating that the motion was not started from Rove.

*Why*: a feed hold belongs to the controller and outlives the link that
set it, so the app can connect to a machine held under a run it no longer
owns, and a control that is offered shall act. Offering the controls from
the same routing the bloc obeys removes the windows in which a surface
offered Stop or Resume that would do nothing, or hid a Stop that would be
honoured. grblHAL ignores a cycle start while a hold decelerates, so a
Resume taken then would show done and do nothing. The stop stays in
flight until the controller's report because the write lands long before
the controller acts on it. A stop that times out with the machine still
moving or held may have been missed; a Resume then could release motion
the operator asked to stop, so Resume waits for the controller, and Stop
stays live to try again. A hold from the controller's own button reaches
a sender-paced run only as a report, so the run still reads running and
Resume releases it.

*Why no confirmation for a controller-only Resume*: the label already
names the controller and says the motion was not started from Rove, and
the operator chose the control deliberately. A dialog was rejected because
it delays a Resume on every reconnect to a held machine, and LinuxCNC's own
interfaces resume a paused program without one.

#### Streaming

The system uses character-counting flow control against the
controller's receive buffer.

- The sender shall remove every comment from a line before the line is
  sent: each parenthesised span `(…)`, a parenthesis left open to the end
  of the line, and a semicolon with the rest of the line, a semicolon
  inside parentheses belonging to that comment. The words after a
  parenthesised comment shall be sent. A line left empty shall not be
  sent. The message comments (`(MSG,…)`, `(PRINT,…)`, `(DEBUG,…)`) shall
  be removed too, because Rove depends on none of them reaching the
  controller.
- One function shall define a line's code, the line with its comments
  removed, and every reader of program text shall use it: the sender, the
  pre-run checks, the toolpath parser, the modal-state analysis, the file's
  line count, and the program lints. A move the sender sends is then
  previewed, checked, and counted, and every finding and the execution
  cursor cite the same file line.
- A block-delete `/` shall stay the first character of the line sent, with
  the line number after it, because grblHAL honours `/` only as a block's
  first character and rejects it elsewhere. A line that is `%` alone shall
  be sent as it is, with no line number, because grblHAL reads `%` as a
  program demarcation only when it is the whole block and rejects it after
  a line number.
- A run shall not start when a line holds, outside its comments, a
  refused character (§spec:grblhal-message-routing), and no line of it
  shall be sent. No override lifts this refusal
  (§spec:pre-run-validation).
- The sender shall send the next line only when the bytes of every
  unanswered line on the link, whoever sent it, plus that line fit in the
  controller's receive capacity (§spec:grblhal-message-routing). Bytes
  are counted as encoded on the wire.
- The capacity is the largest availability the controller has reported
  on the open link (the `Bf:` status field). The queue of unanswered
  lines shall own it (§spec:grblhal-message-routing), and a sender shall
  hold no copy. Until the controller reports one, a run shall be held to
  128 bytes.
- An `ok` or `error:N` shall retire the oldest line of the run that sent
  the line it answers. A reply to another subsystem's line, or to an
  earlier run's line, shall retire nothing.
- The sender shall stop feeding in the same call that learns the
  controller restarted or the link closed.
- While another subsystem's line waits for room, the run and the waiting
  lines shall take turns at the room replies free
  (§spec:grblhal-message-routing).
- A line whose reply the queue proves lost shall be retired without a
  reply, and shall not be sent again.
- A line of the run that the link refuses shall end the feed with an
  error, and the run shall end in the Error state at that line with its
  abort task. The progress stream shall stay open, because the program
  was not streamed to its end.
- A line of a sender-paced run that the controller answers with
  `error:N` shall end the feed in the call that retires the line, before
  the room it frees admits another line. The runner shall then stop the
  run as Stop does, by a soft reset, and the run shall end in the Error
  state at that line with its streaming error and its abort task. The
  progress stream shall stay open until the stop.
- The feed ending and the reset shall be decided below the
  `ProgramRunner` seam (§spec:backend-seam). The execution bloc shall
  read only that the feed ended at a line.

*Why a refused line ends the run*: grblHAL answers each G-code line
after a refused one with the same error, unparsed, until a `$` line or
an empty line clears it (§spec:grblhal-message-routing). Any `$` line
reaching it mid-run, such as the queue's lost-reply marker or an
operator's command, would let the program resume past the refused line
with its modal state unset. The lines the controller already holds
cannot be withdrawn, so the reset discards them.

*Why turns*: a run that took the room each reply frees would hold a
waiting query back until the program ends, and waiting lines that always
went first would let a subsystem that keeps offering lines starve the
planner mid-cut.

**Why character-counting**: Short segments at high feed rates execute
faster than the serial round-trip. Simple send-response starves the
motion planner, causing velocity dips at segment boundaries.

Streaming errors are logged with the originating line number and
content. Pre-run validation (see [§spec:pre-run-validation]) reduces
mid-stream errors.

#### Program Counter

The system tracks execution progress via two complementary signals:

1. **`Ln:` field** in real-time status reports — maps the controller's
   reported N-word to the loaded file via `ReportedLines`. Reflects
   the line the stepper ISR is currently executing. Accurate for motion
   commands but absent when no planner block is active (non-motion
   commands like M6, planner drain between segments).

2. **`Bf:` planner-drain inference** — the `Bf:` status field reports
   available planner blocks and RX bytes. For commands like M6, M0,
   and M1, grblHAL parses the command from the RX buffer but holds
   `ok` until execution completes. The command remains in the pending
   queue while the planner drains. When `Bf:` reports full capacity
   (planner empty) and the pending queue is non-empty, the first
   pending command is executing — its `lineIndex` is the execution
   position.

The program counter uses `Ln:` as the primary signal during active
motion. When `Ln:` stalls (no planner block active) and `Bf:` shows
the planner is empty with a pending held-ok command, the counter
advances to that command's file line. This is stateless: no timeout
heuristics, no tracking whether `Ln:` "stopped updating." The `Bf:`
field is the direct evidence that execution caught up to the parser
and is now executing the held command.

**Why not max(Ln:, ack)**: `ok` responses reflect parser acceptance,
not execution. The parser fills the planner buffer (up to 128 commands
/ 1024 bytes) ahead of the stepper. Taking the max of `Ln:` and ack
count makes the program counter track the parser head, running
buffer-depth ahead of actual execution. The G-code overlay and 3D
visualizer both need execution position, not parser position.

**Architecture**: `Bf:`-based inference is grblHAL-specific protocol
knowledge. It lives in the infrastructure layer (streaming service or
a dedicated tracker), not in the application-layer BLoC.
`StreamingProgress` carries a resolved `executingLineIndex` so the
application layer consumes execution position without protocol logic.

**Held line**: a program can hold execution on a command that does not
move the machine, such as a program pause or a tool change, while the
controller still reports the last move as its line. One rule sets the
executing line during a hold for every backend. It runs in the
application layer, which holds the parsed program.

- A backend shall report the executing motion line and whether motion
  has drained with execution held. A backend that knows the held line,
  as grblHAL's planner-drain inference does, shall also report that line.
- When the backend reports the held line, the program counter shall use
  it.
- When the backend reports a hold without the line, the program counter
  shall advance to the first holding command between the executing
  motion line and the next motion line of the parsed program. Holding
  commands are the program pauses (`M0`, `M60`) and the tool change
  (`M6`). An `M1` holds only while optional stop is on, so a backend that
  reports a hold without its line shall report the optional-stop switch
  with it, and the search shall treat an `M1` as holding only while the
  switch is on.
- Without a reported hold, the program counter shall stay on the
  executing motion line, so a feed hold mid-move stays on the move it
  interrupted.

*Why the next motion line bounds the search*: with motion drained,
every move before the hold has run, and no move after it can start
until the hold clears, so a holding command between them is the line
holding execution.

*Why a backend's own held line takes precedence over the search*:
grblHAL's held `ok` names the line exactly for any command that holds
the planner, including a dwell or a settings write, which the search
does not classify. The search serves a backend that runs the program
itself and reports only that it is held.

##### Sparse N-Word Numbering

The sender injects N-words using **1-based original file line numbers**
rather than sequential counters. Only executable lines (not comments
or blanks) receive N-words, but each N-word value equals the line's
position in the original file. The numbering is sparse and
monotonically increasing.

**Why file-line-based**: Sequential N-words create an indirection
layer — the `Ln:` value must be mapped through an offset table to
recover the file line. With sparse numbering, `Ln:` reports
directly identify the file line: `file_line_index = Ln - 1`. The
G-code file view, resume-from-line, and streaming error reports
all consume this mapping. Eliminating the indirection removes a
class of off-by-one bugs between the filtered command domain and
the display domain.

**grblHAL constraints**: grblHAL treats N-words as numeric labels,
not sequential counters. It stores and reports `line_number` as
a plain integer, checking only that the value does not exceed
`MAX_LINE_NUMBER` (10,000,000 in current firmware). Sparse,
non-contiguous values are valid.

**Defensive limit**: When the highest executable file line number
exceeds 10,000,000, the system warns the operator and falls back
to sequential N-word numbering with a sender-side offset table
for that run.

#### Execution State Machine

| State | Entry Condition | Allowed Transitions |
|-------|----------------|---------------------|
| Initial | App start, no program context | → Idle |
| Idle | Program loaded or previous run completed/stopped | → Starting |
| Starting | Start command issued, streaming beginning | → Running, Stopping, Error |
| Running | First command acknowledged, streaming active | → Paused, ToolChange, Stopping, Completed |
| ToolChange | Controller enters Tool state (M6 detected) | → Running, Stopping |
| Paused | Feed hold acknowledged (`Hold:0`) | → Running, Stopping |
| Stopping | Soft reset issued, waiting for confirmation | → Stopped |
| Stopped | Reset confirmed, planner cleared | → Idle |
| Completed | All commands sent and acknowledged, and rest confirmed (Completion rule) | → Idle |

Paused → Stopping and ToolChange → Stopping include external
reconciliation (controller returned to Idle outside the sender).
Starting → Stopping covers the case where the controller resets
before streaming begins.

Feed hold pauses motion (decelerate → `Hold:0`). Cycle start resumes.
Soft reset aborts, clears the planner, and requires re-homing. See
grblHAL real-time command documentation for byte values.

`ProgramRunError` captures alarm-during-execution. Entered when
an alarm fires while the FSM is in Running or Paused. Holds
`alarmCode`. Its outcome shall be published as it is entered, and the
state shall return to Idle in the same step (§spec:derived-state, run
outcomes).

An e-stop (`SafetyEStop`) shall end every run in progress, Starting
included. Its outcome event shall say the run ended on an e-stop. A
controller-paced run shall end through the abort task, which reports the
line the interpreter read and the line the machine stopped at; an abort
that is draining shall finalize. The machine turning off under a run
shall end it the same way, as its own outcome, whose event shall say the
machine turned off. LinuxCNC reports the machine off for a frame on its
way into an e-stop, so a run shall wait out that frame (250 ms) before it
ends as machine off, and an e-stop inside the window shall end it as an
e-stop. The e-stop outcome is an attention
event (§spec:derived-state, run outcomes), so its event task shall not
clear when the e-stop clears, on either backend, and stays until the
operator acknowledges it.

*Why*: an e-stop leaves the machine idle, and an idle machine under a
run reads as a finished program, so the run would pass for complete.
An outcome that cleared with the e-stop would vanish at the release,
before the operator had read where the job stopped.

#### External State Reconciliation

The execution FSM must reconcile with controller state changes that
originate outside the sender — console soft reset (0x18), physical
e-stop, or firmware-initiated reset. These bypass `ProgramRunBloc` event
dispatch: the controller returns to Idle but the bloc remains in
Paused, ToolChange, or Running.

**Why this matters**: Every execution-aware UI element
(`GCodeOverlay`, Run Job sidebar, 3D execution cursor, status bar)
reads from `ProgramRunBloc`. If the bloc stays in a stale
state, these consumers display the old line number and status while
the controller has moved on. The machine position marker (driven by
`MachineCoordinatesCubit` from realtime reports) updates correctly,
creating a visible split between "where the machine is" and "where
the UI thinks the program is."

**Restart rule**: A restart shall be known from the count of start-up
banners the seam has classified, noted when the run starts. The banner,
an alarm, and a report of activity shall each be judged against that
count first, so a reset under a sender-paced run ends it as Stopped in
any arrival order, including when the controller comes up in alarm. The
sender-paced runner shall note the count and make each judgment
(§spec:backend-seam).

**Completion rule**: A sender-paced run shall complete when the
controller has answered every line of the program and the link's record
confirms the machine at rest. The record shall confirm rest on two
consecutive status reports that each show the controller idle, arrive
with no line of any sender unanswered, and, where the report carries the
planner's free blocks, show no fewer than the most the link has reported.
A line sent, a report that fails a condition, a controller restart, and
a closed link shall each end the confirmation. The run shall be judged
when its last line is answered and when the record confirms rest, and
an idle report alone shall not complete it.
*Why*: grblHAL answers a motion line when it has planned it, and starts
planned motion once its input is empty. It writes a status report it
owes in that same pass, before the start, so one idle report after the
last reply can precede all of the run's motion. A line executed in
step, such as `M2`, is answered only at rest, so no change of activity
follows the last reply.

**Reconciliation rule**: When `MachineStateCubit` reports `Idle` and
the execution FSM is in any active state (Running, Paused,
ToolChange, Starting), the FSM transitions to Stopped. The bloc
does not need to distinguish whether the Idle came from a Rove-
initiated stop or an external reset — in both cases the program is
no longer executing and the FSM must reflect that.

**Monotonic line guard**: `_resolveLineIndex` rejects line numbers
that decrease (monotonic guard against out-of-order realtime
reports). After an external reset the controller reports `Ln:0` or
a low value. The guard is correct during normal execution but must
not prevent the Stopped transition — the line index is irrelevant
once the program terminates.

#### Tool Change During Execution

When the controller encounters M6, it enters Tool state and waits
for operator confirmation via `CycleStartCommand`. The program
execution FSM transitions from Running to ToolChange.

**ToolChange is a dedicated state, not a flag on Running.** The
control affordances differ fundamentally from Running: pause is
meaningless (machine is already stationary), jog is refused, and the
primary action is "confirm tool change" rather than "feed hold." A
dedicated sealed class forces every UI consumer to handle the tool
change case explicitly.

`ProgramRunToolChange` carries:

- `targetToolNumber` — T word from the M6 line.
- `preChangePosition` — machine position at M6, for return routing.

**Streaming behavior**: The sender pauses the streaming loop on
entering ToolChange. The controller rejects buffered commands in
Tool state, so queuing commands would fill the RX buffer with
rejected responses. `CycleStartCommand` is a real-time command
and bypasses the buffer.

**No jog during tool change**: Tool stays `featureActive` and carries
no `canJog`, and the jogging bloc makes no exception for it
(§spec:jogging).

*Why*: grblHAL suspends reading its receive buffer in Tool state until
the sender sends the tool-change acknowledgment, which Rove does not
send. A `$J=` line sent then stays unread behind any program lines,
and runs or fails after the operator confirms the change. The
controller still acts on a jog cancel in Tool state, so a release
that sent one would discard the program lines the buffer holds
(§spec:jogging). Rejected: allowing the jog when
`ToolChangeMode` is manual. The controller reads no jog line whatever
the mode. A jog at a tool change needs the acknowledgment, and the
record of unanswered lines then sees the jog's replies arrive ahead of
the buffered program lines' (§spec:grblhal-message-routing).

**FAB behavior**: The feed hold overlay shows a purple play button
with "Confirm Tool Change" tooltip. Purple matches the status bar
color for Tool state. Tapping sends
`ProgramRunToolChangeConfirmed`.

**Stop**: `SoftResetCommand` aborts the job. The operator can
always stop during tool change.

**Full tool change workflow**: See §spec:probing-tool-length for the complete M6 →
dust shoe removal → tool swap → TLO probe → dust shoe replace →
resume sequence. Until that workflow is implemented, ToolChange
provides a cycle start button for manual operator confirmation.

#### Time Estimation §spec:execution-time-estimation

*Status: in progress*

The Current Job pane shows a total estimate and a remaining time, built
when the program is loaded — not deferred to job start — from the program's
geometry: each segment's distance divided by its effective feed rate —
programmed feed for cuts (G1/G2/G3), the machine's rapid rate (slowest
linear axis) for rapids (G0). One estimate serves both backends; Rove holds
the program bytes either way (grbl reads the local folder, LinuxCNC fetched
them to render). The geometry is the parse the scene draws, in the
controller's start modes, so the estimate reads the program's feeds and
distances in the units it will run in. Before start the whole job is ahead, so the pane shows the
remaining time equal to the total.

Remaining time scales the total by remaining progress, not by summing
per-segment cumulative time. The execution cursor is file-line-indexed
while the geometry profile is motion-command-indexed; the fraction-of-total
form is endpoint-correct and independent of that basis mismatch. When the
rapid rate is not yet known, or the program has no motion, the pane falls
back to a naive command-rate projection.

The estimate models motion time at programmed feeds only. Acceleration
(underestimates 5–15% on short-segment programs), tool-change dwell, and
live feed/rapid-override scaling are not modeled; each refines the estimate
and is deferred (§road:execution-time-estimate-fidelity).

#### Real-Time Overrides

The operator adjusts feed rate, rapid rate, and spindle speed during
execution without pausing via grblHAL real-time override commands. The
controller reports current override percentages via the `Ov:` status
field. See grblHAL documentation for override command byte values.

**Why overrides matter**: Feed and spindle overrides are the primary
in-cut safety tool. An operator hearing chatter adjusts feed on the
fly — stopping to edit G-code risks losing position or breaking the
tool.

### Program Library §spec:program-library

*Status: in progress*

Both backends present the operator a browsable **program directory** — a
file tree (the **Explorer** pane) rooted at one configured directory.
Selecting a file loads it as the active program into the 3D view and
G-code overlay (§spec:gcode-file-view); one renderer and one selected file
serve both backends (§spec:program-execution, §spec:linuxcnc-program-execution).

The directory root is resolved per backend — a §spec:backend-seam seam:

- **LinuxCNC**: the controller's `nc_files`, read from `linuxcnc.ini`
  (`[DISPLAY] PROGRAM_PREFIX`) over the python binding. The controller owns
  the files; operators put them there out-of-band (SMB share, USB stick,
  scp). The root is intrinsic to the controller and never operator-unset.
- **grblHAL**: a folder on the operator's machine, configured once and
  persisted on the `MachineProfile` (§spec:profile-readiness) — the Rove
  analog of `PROGRAM_PREFIX`. Rove lists it live; files arrive via the
  operator's CAM tool or file manager, not through Rove.

Selecting a file resolves its bytes per backend: grblHAL reads directly
from the local folder; LinuxCNC fetches over the HTTP data-plane `GET`
(§spec:linuxcnc-program-execution). The fetched bytes are the rendered
bytes, and the transfer checksum makes fetched-equals-stored verifiable, so
the controller-reported line maps onto Rove's rendered toolpath with no
separate sync — the same byte-identity the upload path relied on. The
listing is live on entry to the pane, and directories are trees, not flat
lists (both `nc_files` and CAM output folders nest).

A listing and a fetch shall carry the active profile's program folder and
the link generation they were requested under, and a result that finishes
under another shall be discarded (§spec:memoized-derivations). *Why*: a
profile switch or a reconnect requests a second listing, and the first can
finish last. Shown, it would resolve the controller's open path against the
root of another directory.

A pick shall be refused while a run holds its program, from its start
until it ends (stopped, completed, failed or interrupted), and the
Explorer shall not offer one. The refusal shall tell the operator to stop
the job first. *Why*: on LinuxCNC a pick opens the program on the
controller, and an open while a run is held replaces the held job, so a
paused job would be discarded by a click. On grblHAL the stream runs the
program it started with, so a pick would show one program while another
runs.

**Why a directory browser, not a session pick-list**: the prior flow (OS
file-picker → transient session list) had no persistent source and matched
neither backend's mental model. LinuxCNC operators already manage
`nc_files`; grblHAL operators have a CAM output folder. Browsing *that*
directory matches what the operator already believes about where programs
live, and the two backends converge on one pane.

**Why the root is a seam, not a Rove-managed store**: a Rove-owned library
would add an import/copy step and break the "external authority already
owns these files" symmetry that lets the backends share one pane. Resolving
the root per backend keeps one UI over two ownership models — the
controller's filesystem for LinuxCNC, an operator folder for grblHAL.

**Why persist the grblHAL root on the profile**: the operator selects the
folder once per machine; later sessions populate the Explorer
automatically — parity with LinuxCNC, where the root is intrinsic to the
controller. The field is a single nullable `programDirectory` on the flat
profile, the first profile field meaningful for only one backend. It stays
flat rather than namespaced into a per-backend sub-object; the namespace
earns its place when a second backend-specific field appears, not before.

**When the grblHAL root is unset**: the Explorer shows an empty-list "Open
Folder" placeholder, and the guidance ladder (§spec:guidance) surfaces a
"Program folder set" rung whose action opens a folder picker and writes the
choice to the profile. LinuxCNC never reaches this state — its root
resolves from the controller. The directory is also editable in profile
settings, and a switch-folder action in the Explorer header changes it in
context; all paths write the one profile field. The switch-folder action is
grblHAL-only — it repoints the operator's local folder. The controller-owned
LinuxCNC directory is not repointed from Rove (that would mean editing
`linuxcnc.ini`; operators manage `PROGRAM_PREFIX` out-of-band), so on LinuxCNC
the Explorer header offers refresh only.

**Before a connection**: the backend is detected in-band
(§spec:backend-detection), so before a connection opens there is no
directory root to resolve. The listing shall report that it awaits a
connection rather than fail, and the Explorer shall say to connect. No
file-manager task shall be raised for it; the guidance ladder already
carries the Connect action. *Why*: a disconnected app is an expected state,
not a fault, and a failure task for it duplicates the Connect rung with
an error the operator cannot act on.

**Upload is secondary, and backend-specific**: the read path (browse →
select → load) converges; the write path does not. On LinuxCNC the HTTP
`PUT` data-plane (§spec:linuxcnc-program-execution) can place a file into
`nc_files` as a convenience, but it is not how programs normally arrive. On
grblHAL there is no controller-side store Rove uses — it streams from the
local folder — so "add a file" is the operator dropping it into the folder,
not a Rove upload. The convergence is read-path only.

### Single-Block Step §spec:single-block-step

*Status: not started*

Satisfies §req:capability-parity (cautious-operator step-through).

A cautious operator proving an unproven program — a new setup, a
hand-edited file, a first cut into expensive stock — needs to verify
position and modal state before each move, catching a wrong offset or a
bad plunge *before* it cuts. Continuous execution
(§spec:program-execution) offers only feed hold, which stops mid-move
after the mistake is already in the material.

Single-block step runs a loaded program one executable line at a time:
the system dispatches one line, lets it execute to completion, and halts
at the line boundary with the machine idle until the operator requests
the next line. This is unrelated to jog step mode (§spec:jogging), which
moves an axis a fixed distance — the shared word "step" is coincidental.

**A mode, toggleable mid-run.** Single-block is a mode of the existing
execution feature, not a separate program path. The operator toggles it
while a program is loaded and at any line boundary, including during a
run. *Why mid-run:* stepping every modal and setup line of a long
preamble is tedious and low-value; the operator runs the preamble and
air moves continuously, enables stepping before the first cut, and
returns to continuous running at any boundary.

**Drain, don't buffer.** Continuous streaming keeps the planner full
(character-counting flow control) so motion never starves at segment
boundaries. Single-block does the opposite: it dispatches one line, then
withholds the next until that line has executed to completion — the
planner drains and the machine returns to Idle — before halting. It
reuses the sender's withhold-dispatch gate (the same mechanism that
pauses streaming *without* a feed hold, §spec:program-execution), not
feed hold. *Why not feed hold:* feed hold decelerates and stops
mid-line, wherever the tool happens to be — useless for inspecting at a
known, repeatable boundary. Withholding dispatch lets each line reach
its programmed endpoint and the machine settle. The cost — a velocity
dip and planner drain at every line — is the intent: the operator wants
the machine stationary between lines, and surface finish is irrelevant
while proving a program.

**Per executable line.** The system halts after every line it dispatches
(each N-worded line; comments and blanks carry no N-word and are not
lines). It does not auto-advance through non-motion lines. *Why per
line, not per motion block:* predictability and safety — the operator
presses to execute each command, including spindle start (M3) and
coolant (M8), so no auto-advanced M-code spins the spindle unbidden.
This matches the native single-block semantics of LinuxCNC and
grbl-class controllers. Operators who do not want to step the non-motion
preamble run it continuously and enable stepping later.

**StepHold state.** Single-block extends the execution FSM
(§spec:program-execution) with a StepHold state: step mode active, one
line executed to completion, machine Idle, planner empty, awaiting the
next-line request. StepHold is a dedicated state, not a flag on Paused —
for the same reason ToolChange is (§spec:program-execution): the
affordances differ. At StepHold the machine is Idle, not feed-held
(`Hold:0`); there is no hold to release, and the primary action is
"execute next line," not "resume."

| From | Trigger | To |
|------|---------|-----|
| Running (step mode) | dispatched line executes to completion, lines remain | StepHold |
| Running (step mode) | dispatched line was the last | Completed |
| StepHold | operator requests next line | Running |
| StepHold | operator disables step mode and resumes | Running (continuous) |
| StepHold | operator stops | Stopping |
| Running (step mode) | operator feed-holds mid-line | Paused |

Feed hold and StepHold coexist: Paused is a mid-line feed hold; on
resume the line completes and the FSM returns to StepHold.

**StepHold affordances come from the merge point, not from Idle.**
Motion-control affordances bind to the motion executor
(§spec:program-execution, control surface state sourcing), and at a
boundary the machine is genuinely Idle — so a bare `ActivityState`
reading would grey out Stop and next-line at exactly the moment the
operator is standing at the machine deciding whether to continue. Step
mode is therefore an input to `resolveExecutionControls`, not a bypass
of it: the resolver treats an Idle machine in StepHold as an armed
boundary rather than a finished run, keeping Stop live and offering
next-line in place of Resume. *Why route it through the resolver:* the
one-merge-point rule exists so surfaces cannot drift as states are
added, and StepHold is exactly such an addition — the run-job sidebar
and the visualizer FAB must reach the same conclusion about a boundary
without each re-deriving it.

**StepHold is exempt from Idle-reconciliation.** The continuous-execution
rule transitions any active state to Stopped when the controller reports
Idle (§spec:program-execution, external state reconciliation) — because
Idle during continuous run means an external reset. In step mode Idle is
StepHold's *expected* steady state, so that rule does not apply at a
boundary. The FSM leaves StepHold for Stopped only on an explicit stop
or an external reset/alarm signal (line-number reset, Alarm state), not
on the bare Idle that defines a boundary.

**Cross-backend.** At the operator surface the capability is
backend-neutral; the two execution models realize it differently
(§spec:execution-pacing). On grblHAL Rove is the executor, so StepHold is
local truth: the realization is sender-emulated withhold-next-line with
execution-completion gating, as above. On LinuxCNC the controller is the
executor and exposes native single-block in its task interpreter, so
single-block maps to that backend-native control through the command
translator (§spec:backend-seam) rather than sender emulation.

*Why this is not symmetric:* on a controller-paced backend Rove issues
requests and shall not assert a state the interpreter has not confirmed
(§spec:execution-pacing). Rove therefore requests the mode and the next
line, and enters StepHold only when controller status shows the
interpreter parked at a boundary. A locally asserted StepHold would
reintroduce exactly the divergence that rule exists to prevent — a
refused step latching a boundary the controller never reached. grblHAL is
the realization at launch.

**Composes with resume-from-line.** Step mode and resume-from-line
(§spec:resume-from-line) are orthogonal: the operator can resume from a
line and step from there. Step mode dispatches from the resume offset
one line at a time. Pre-run validation is unaffected — it runs before
streaming regardless of mode.

Observable behavior:

- When the operator enables single-block and starts or resumes a
  program, the system shall execute exactly one line and halt at
  StepHold with the machine idle.
- When the operator requests the next line at StepHold, the system shall
  execute exactly one more line and return to StepHold, or to Completed
  if it was the last line.
- When the operator disables single-block at StepHold and resumes, the
  system shall continue continuous execution from the next line.
- The execution cursor and DRO shall reflect the line executed at each
  boundary, and the operator can stop from any boundary.

The surface is a single-block toggle and a next-line action in the Run
Job controls and the feed-hold overlay; the existing execution cursor
shows the current line.

### Alarm Management §spec:alarm-management

*Status: complete*

The system tracks active alarms from grblHAL. It distinguishes alarm
codes (hard limits, homing failures, etc.) from error codes (invalid
commands, settings violations). Recovery procedures guide the user
through clearing alarms safely.

#### Alarm Context §spec:alarm-context

*Status: complete*

The alarm code comes from the realtime report subcode (`<Alarm:N|...>`)
and from the one-time `ALARM:N` message. grblHAL writes the subcode
only in its complete report (`0x87`) unless `$10` sets the
alarm-substate bit (bit 10, value 1024; `settings.h`, `report.c`).
Rove writes `$10=1535`, which sets that bit (§spec:system-lifecycle),
so a status poll carries the code once the mask holds. The
`[ALARMCODE:N||description]` messages supplement with `$EA`
human-readable descriptions when available.

The grblHAL backend parser shall own the current alarm code. It shall
hold the last code reported, by subcode or by `ALARM:N`, while the
controller stays in alarm, and report it with every plain `Alarm`
status. It shall clear the code when the controller reports a status
other than alarm, when the controller restarts, and when the link
closes. No consumer shall keep its own copy, so the alarm task carries
the code and its recovery actions for the whole alarm. The parser
shall keep the number of a code the alarm table does not know, and
such a code shall read as position-unreliable. After a controller
restart the grblHAL initialization shall request one complete report,
so the code of an alarm the controller starts in is known again.

*Why* hold the code in the parser as well: a poll written before the
mask is confirmed, or under a mask another client changed, carries a
plain `Alarm`. The complete report that carries the code is sent at
connect and after a restart, and an alarm raised later announces its
code once, in `ALARM:N`, so the held code bridges every such poll.

#### Status Subcodes §spec:status-subcodes

*Status: complete*

Alarm, Hold, and Door states carry a numeric subcode in the status
report first field (`State:N`). The parser represents these as a
sealed `StatusSubcode` hierarchy (`AlarmSubcode`, `HoldSubcode`,
`DoorSubcode`) so consumers exhaustively match without conflating
alarm codes with door phases. See §spec:protocol. Subcode values and
semantics per grblHAL core documentation.

#### Code-Aware Recovery §spec:code-aware-recovery

*Status: complete*

The alarm UserTask presents only recovery actions valid for the
specific alarm code: Home (`$H`) for position-lost and homing-failure
codes, Unlock (`$X`) for recoverable codes. `GrblAlarmCode.isHomingRequired`
encodes this classification. When the alarm code is unknown, both
actions appear. `GrblAlarmCode.displayName` provides human-readable
names in UserTask descriptions.

An e-stop (`SafetyEStop`) shall present the e-stop task in place of the
alarm task on both backends. It shall offer no Unlock or Home action
and shall not be dismissible while the e-stop holds. Its default action
shall be the recovery the backend names: Enable
(§spec:machine-enable-power-control) on LinuxCNC, a soft reset on
grblHAL. The task shall tell the operator to release the e-stop switch
only while the controller reports the input asserted. Otherwise, and
when the backend cannot tell, it shall say the machine is in e-stop and
name the action that clears it. When the e-stop clears into an alarm,
the alarm task with its code-aware actions follows.

*Why* the wording follows the input: every LinuxCNC connect starts in a
software e-stop, and a task that told the operator to release a switch
nobody pressed would be wrong at every connect.

*Why* a reset on grblHAL: neither `$X` nor `$H` clears alarm 10, and
grblHAL drops the reset while the switch is held, so the action is
harmless until the release and correct after it
(§spec:machine-state-abstraction).

### Pendant Input §spec:pendant-input

*Status: in progress*

CNC operators stand at the machine, not at a desk. A physical pendant —
hand-held jog wheel with axis selector, feed/spindle overrides, and
cycle control buttons — provides tactile, eyes-on-work control that
mouse/keyboard input cannot match. The pendant is the primary operator
input device for manual operations (jogging, homing, overrides).

**Hardware scope**: XHC xHB04B USB HID pendant via the `mpg_pendant`
package. Native dependency: `hidapi`. macOS requires the
`com.apple.security.device.usb` entitlement.

**Domain abstractions**: Two domain service interfaces decouple pendant
hardware from business logic (see [§spec:layered-design Layered Design]):

- `PendantInputService` — emits a stream of pendant events: jog wheel
  deltas, button presses, axis selection changes.
- `PendantDisplayService` — accepts display updates: coordinates, feed
  rate, spindle speed.

Domain value objects (`PendantJogCommand`, `PendantButtonAction`)
represent pendant actions without depending on `mpg_pendant` types.

**Input mapping**: Pendant controls map to existing machine control
events:

| Pendant Control | System Action |
|-----------------|---------------|
| Jog wheel + axis selector | `JoggingDiscreteRequested` (step mode) or `JoggingContinuousStarted`/`JoggingStopRequested` (continuous) |
| Feed selector positions | `JoggingSettingsUpdated` (distance/feed rate) |
| Stop | Jog cancel + feed hold |
| Start / Pause | Cycle start / feed hold toggle |
| mHome | `JoggingHomingRequested` |
| Feed +/- | Feed override realtime commands (see [§spec:protocol Protocol]) |
| Spindle +/- | Spindle override realtime commands |
| MPG mode toggle | grblHAL MPG mode on connect, off on disconnect |

**Display feedback**: The pendant LCD receives machine/work coordinates
and performance data (feed rate, spindle speed) at a bounded rate
(~10 Hz) to avoid flooding USB. Coordinate space (machine vs. work) is
toggleable.

**Lifecycle**: The pendant is optional. When no pendant is connected,
the system operates normally — the pendant adapter initializes lazily
and behaves as a no-op. On USB disconnect, the system attempts
automatic reconnection. No user action is required to recover from a
transient disconnection.

**Platform constraints**: macOS requires the
`com.apple.security.device.usb` entitlement in both debug and release
entitlement files. The `hidapi` native library is required on all
target platforms.

**Why service abstraction pattern**: The domain defines what pendant input
means (jog commands, button actions) without knowing how the hardware
delivers it. This isolates the `mpg_pendant` and `hidapi` dependencies
to the infrastructure layer, keeps the domain testable with mock
inputs, and allows future pendant hardware support without domain
changes.

### Work Zero Setup §spec:work-zero-setup

*Status: complete*

The operator sets work zero by pressing axis-specific buttons (X, Y, Z,
XYZ) in the session sidebar. The system sends `G10 L20 Pn X0 Y0 Z0`
(where n is the active WCS number) to write the current machine position
as the work origin into the controller's persistent fixture table.

**Why G10 L20 over G92**: `G92` sets a temporary coordinate offset that
is lost on power cycle and stacks unpredictably with WCS offsets. `G10
L20` writes directly to the active fixture table entry (G54–G59) in
controller EEPROM. The offset survives power cycles, applies only to the
specified WCS, and matches the workflow of production CNC senders.

**Active WCS**: The system shall refuse Set Work Zero, with the reason
shown beside the buttons, until the controller has reported the active
WCS (`WCS:` on grblHAL), and shall write the WCS it reported.

*Why*: `G10 L20 Pn` writes the slot it names. A WCS guessed while the
report is missing, such as G54 by default, zeroes the wrong slot on a
machine running in another.

**WCO/WCS data pipeline**: The grblHAL real-time report parser extracts
work coordinate offset (WCO) and active work coordinate system (WCS)
from status reports. The `MachineMessageDistributor` shall forward both
fields through `CoordinatesUpdateResult` to `MachineCoordinatesCubit`,
where they populate cubit state consumed by the DRO, scene manager, and
work zero UI.

**Fixture labels**: The controller's fixture table (G54–G59, and
G59.1–G59.3 where the controller has them) stores raw XYZ offsets with
no metadata. Each code shall have a slot of its own, keyed by the full
code: G59.3 is not G59. Rove maintains a user-defined label
per fixture slot, persisted in the machine profile. The UI presents
labels instead of G-code identifiers wherever possible: the DRO, the
fixture selector, and the 3D scene markers all show the user's name
(e.g., "Front-left vise") with the G5x code available on demand for
users who want it.

A `FixtureSlot` carries `systemNumber` (0=G54, 1=G55, ...), `offset`
(Point, from controller via `$#`), and `label` (String?, from machine
profile). Unlabeled slots display the G-code name as fallback. The
system queries `$#` on connect and after `G10` commands to keep offsets
current.

**DRO integration**: The DRO shall display the fixture label (or G-code
name if unlabeled) alongside the work position label (e.g.,
"WPos (Front-left vise)" or "WPos (G54)").

**Toolpath positioning**: When WCO is available, the scene composer
applies the offset to all G-code toolpath geometry so the loaded program
renders at the work origin in machine space. The job envelope AABB
shifts with the toolpath.

### Labeled Points §spec:labeled-points

*Status: complete*

The 3D scene contains multiple categories of named positions: the
current machine position, work coordinate origins (G54–G59), and
user-defined named destinations. All share a common structure — a point
in machine coordinates with a text label and a semantic role — but
differ in lifecycle, data source, and visual treatment.

**Domain model**: `LabeledPoint` is a value object in `cnc_machine_domain`
carrying a `Point`, a `String` label, and a `LabeledPointCategory` enum.
The category identifies the semantic role; the visualizer maps each
category to visual properties (size, color, opacity, decorations).

| Category | Label example | Source | Notes |
|---|---|---|---|
| `machinePosition` | "MPos" | Real-time status reports | Updated at 125 Hz. Optional tool model overlay. |
| `workOrigin` | "Front-left vise", "G55" | Fixture table / WCO from status | Shows fixture label (or G5x fallback). Active is prominent; inactive muted. |
| `destination` | "Machine Home", "Tool Change", "Tool Setter" | Controller EEPROM (G28/G30) or profile JSON | Well-known destinations identified by `kind` enum; user-created destinations by UUID. See [§spec:named-destinations]. |
| `pointOfInterest` | "M6 Tool Change", "M0 Pause" | Extracted from loaded G-code file | Per-event-type theming. Lifecycle tied to loaded file (see [§spec:gcode-points-of-interest]). |

**Rendering decomposition**: The domain describes what to render (labeled
point + category). The scene composer creates a renderer-agnostic
`tech_vis` marker keyed by the category, whose color the visualizer
theme resolves, and a callout for its label. The marker keeps its
diameter in screen pixels at any distance. The renderer draws geometry. No domain type references
spheres, colors, or geometry — those are visualizer decisions.

**Why unified model**: The codebase had three independent code paths
for positioned markers (machine position indicator, destination
spheres, and WCS origin markers). Each duplicated the pattern of "place
a labeled marker at a 3D position." `LabeledPoint` consolidates the
domain representation; the `tech_vis` marker primitive consolidates the
scene representation. The visualizer theme differentiates categories
visually.

**Migration**: `NamedDestination` composes a `LabeledPoint` (adding id
and favorite). The machine position indicator adopts the same scene
path.

### Named Destinations §spec:named-destinations

*Status: complete*

Operators need saved positions they can navigate to — tool change
locations, probe positions, parking spots. grblHAL provides two
controller-managed positions (G28/G30) stored in EEPROM and accessible
via dedicated G-codes. Operators need more than two, and they need
names that match industry conventions rather than opaque slot numbers.

#### Destination type hierarchy

A sealed `Destination` base carries a label and machine-space
coordinates — enough for 3D visualization and manual "go to"
navigation. Three subtypes cover the three coordinate sources.
Exhaustive switch coverage ensures every destination type is
handled in visualization, navigation, and merge paths.

| Subtype | Identity | Coordinates from | Stored in profile? | Lifecycle |
|---------|----------|------------------|--------------------|-----------|
| `MachineDestination` | enum (`machineHome`, `toolChange`) | Controller EEPROM via `$#` | Label only | Always present, read-only coords |
| `WellKnownDestination` | enum (`toolSetter`, `preflightPause`) | Profile JSON | Yes (coords + enabled + label) | Always present, user-configurable |
| `NamedDestination` | UUID | Profile JSON | Yes (coords + label) | User creates/deletes |

#### Machine destinations (G28, G30)

`MachineDestination` represents controller-managed stored
positions. Coordinates are queried via `$#` (NGC parameter
response, parsed by `FixtureOffsetResult`) on grblHAL and from the
bridge's stored parameters on LinuxCNC (§spec:linuxcnc-backend); writing
uses `G28.1`/`G30.1`. grblHAL stores only raw coordinates — no labels,
no disable mechanism (G28/G30 are NGC params 5161–5166 and
5181–5186, always available).

The sender manages display labels only: "Machine Home" for G28,
"Tool Change" for G30 — labeling by conventional CNC purpose
rather than G-code slot number. Labels persist in the machine
profile. Coordinates do not — they are controller state, read
fresh from `$#`.

`MachineDestinationKind` is an exhaustive enum. The M6 workflow
reads the `toolChange` (G30) position directly by kind.

#### Well-known destinations

`WellKnownDestination` represents sender-managed positions with
fixed enum identity, always present in every machine profile.
Operators configure coordinates and toggle `enabled`, but cannot
create or delete well-known destinations. Automated workflows (M6,
future macros) reference well-known destinations by enum identity —
never by string name.

| Kind | Default label | Notes |
|------|--------------|-------|
| `toolSetter` | "Tool Setter" | Machine coordinates of the fixed TLS probe puck (XY center + Z approach height). When enabled, the M6 workflow includes automatic TLO probing. See [§spec:probing-tool-length] Tool Setter Configuration. |
| `preflightPause` | "Dust Shoe" | Machine coordinates of the pre/post-flight pause location. The M6 workflow routes here before and after the tool change core sequence, prompting the operator each time. Default label is "Dust Shoe" (most common use case), but the operator may rename it — the enum identity is stable regardless of label. |

**`WellKnownDestination` fields**:

| Field | Description |
|-------|-------------|
| `kind` | Enum identity: `toolSetter`, `preflightPause`. Stable across renames. |
| `label` | User-editable display name. Defaults to the kind's conventional label. Persisted in profile JSON. |
| `coordinates` | XYZ in machine coordinates. Nullable — null means "not yet configured." Persisted in profile JSON. |
| `enabled` | Whether automated workflows use this destination. Defaults to disabled. Disabling preserves coordinates — re-enabling restores the previous position without re-entry. |

**Why `preflightPause` not `dustShoe`**: The M6 workflow wraps the
tool change core (route to G30 → swap tool → TLS probe → return)
with a guard pair: route to a location before the swap, prompt the
operator, then return there after the swap. Dust shoe
removal/reinstall is the most common guard, but the same mechanism
serves enclosure doors, coolant nozzles, or any human intervention
that bookends the tool change. Naming the kind after the mechanism
(`preflightPause`) rather than the most common payload (`dustShoe`)
avoids a rename when the operator repurposes the position.

**Why sender-managed**: No G-code standard defines where a TLS or
dust shoe station lives — it varies by machine builder, and hobby
machines use sender config for these positions (cf. Mach3/4, which
stores tool setter position in a settings screen).

The `enabled` toggle replaces the former `hasTls` profile boolean;
`hasTls` is superseded by the Tool Setter well-known destination's
`enabled` field.

**Why not G59.3 for the tool setter**: grblHAL's manual tool change
plugin (`$341` modes 2–3) uses G59.3 as the TLS location — but
this is a grblHAL-specific convention, not an industry standard. On
Fanuc/Haas, G59.3 is an ordinary work coordinate system with no
TLS association. On Mach3/4, the TLS position is a sender config
field. Burning a WCS slot for a fixed machine coordinate is
semantically wrong — G59.x are work offsets that change per job;
the TLS is a permanent machine fixture. A sender-managed well-known
destination is the correct abstraction. At connect time, if
`$341` ≥ 2 and no Tool Setter coordinates are configured, Rove
reads G59.3 from `$#` and offers to import its coordinates. Rove
never writes G59.3.

#### Named destinations

`NamedDestination` represents user-created sender-managed
destinations. Coordinates and names persist in the machine profile
JSON. No limit on count. Example: "Park".

| Field | Description |
|-------|-------------|
| `id` | UUID, generated at creation. |
| `label` | User-defined name. |
| `coordinates` | XYZ in machine coordinates. Required at creation. |

All destinations — machine, well-known, and named — appear in
both the 3D visualizer and the manual navigation UI (session
initialization sidebar). The former `isManual` flag is removed;
it was a visibility filter from when well-known and user-created
destinations shared a flat list and some entries needed to be
hidden from the navigation UI. With the sealed hierarchy, every
destination is navigable by definition.

#### Why a sealed hierarchy

The prior model had a single flat `NamedDestination` class for all
three sources — controller-managed, well-known, and user-created —
differentiated by a `source` enum and string-based name lookup.
Adding a new well-known purpose required a new profile boolean, a
new getter, and a new string to match. The sealed hierarchy makes
each source a distinct type with its own fields and lifecycle.
Exhaustive switch coverage catches missing cases at compile time.
Workflows reference enum identity, not strings. The merge into
`List<Destination>` for visualization is explicit and type-safe.

#### Machine profile storage

The machine profile stores well-known and named destinations
separately:

- **Machine destinations**: not stored in the profile. Coordinates
  come from the controller via `$#`. Only display labels persist
  in the profile.
- **Well-known destinations**: exhaustive collection keyed by
  `WellKnownDestinationKind`. Every profile carries both kinds.
  New profiles initialize with default labels, disabled state,
  and null coordinates.
- **Named destinations**: ordered list of user-created destinations.
  May be empty.

The former `hasTls` boolean is removed. Its semantics are fully
captured by the Tool Setter well-known destination's `enabled`
field.

#### Merge semantics

For visualization and manual navigation, the system merges all
three subtypes into a single `List<Destination>`: machine
destinations first (Machine Home, Tool Change), then enabled
well-known destinations with non-null coordinates, then named
destinations in profile order.

The merged list feeds `SceneManager` for 3D rendering and the
manual navigation UI (session initialization sidebar). Every
destination in the merged list is both visualized and navigable.
Disabled well-known destinations are excluded from the merged list
and from automated workflows, but appear in the settings UI so
operators can configure coordinates before enabling.

#### Visualization

All destinations in the merged list render as `LabeledPoint`
markers with `LabeledPointCategory.destination`. The visualizer
theme may differentiate subtypes visually (e.g., icon shape), but
all configured destinations are present in the scene.

#### Migration

No backward-compatible migration. The profile JSON schema changes
(well-known destinations collection replaces `hasTls` boolean;
flat destination list becomes named-destinations-only). Existing
profile files are incompatible and must be deleted and recreated.

### Homing §spec:homing

*Status: in progress*

Homing establishes the machine's coordinate frame by seeking limit
switches. Position data is meaningless until completion — the DRO
cannot display reliable coordinates and feature FSMs cannot safely
operate.

grblHAL reports `Home` as a machine mode within `operational`. The
machine is reachable and streaming status during homing, but
`Home` is classified as `restricted` (§spec:system-lifecycle) with
`isPositionReliable = false`. Consumers react: the DRO suppresses
stale coordinates (shows "homing..."), the position marker is hidden,
and feature FSMs remain disabled.

**Why homing is not part of jogging**: Jogging assumes a known
coordinate frame — every jog command is relative to a trusted
position. Homing is finding that frame. Mixing both in a single
FSM forces the jogging state machine to carry states
(`JoggingHomingActive`, `JoggingHomingCompleted`) that have nothing
to do with jog moves. Extracting homing into its own workflow keeps
each FSM single-purpose.

**Homing workflow**: Operator requests home → system sends `$H` →
controller enters Home mode → limit switches sought → completion →
Idle mode. If an alarm occurs during homing (missed switch, travel
exceeded), the controller enters Alarm mode and the alarm recovery
workflow (§spec:alarm-management) takes over.

The homing workflow is implemented as its own use case or bloc,
separate from `JoggingBloc`. A domain policy (`HomingPolicy`) derives
the homing phase from the phase it reached, whether the link is open,
the controller's reported safety, activity, and homed fact, and the
controller's answer to the attempt's home command (§spec:derived-state):

| Phase | Next phase |
|---|---|
| idle | homing when the controller reports its homing cycle, whoever started it |
| requested | failed when the controller refuses the home or on an e-stop; homing when the controller reports its cycle; completed when it accepted the home and the machine is idle, with no safety condition and not reported unhomed; failed when it accepted the home and the machine is idle and reported unhomed on a controller whose homed fact does not trail its answer |
| homing | failed when the controller refuses the home, on an alarm, or on an e-stop; completed when the machine is idle with no safety condition and not reported unhomed; failed when the machine is idle and reported unhomed on a controller whose homed fact does not trail its answer |

A closed link returns every phase to idle.

- A request shall stay in progress until the controller reports the
  cycle ended. *Why*: the send returns before the cycle starts, and the
  machine idle at that moment may be homed from an earlier cycle.
- A refused home shall fail the attempt at once, with the controller's
  description of the refusal when it has one. The backend reports the
  answer to a home command as a typed update (`HomeCommandAnswered`),
  so no wire text crosses the seam (§spec:backend-seam).
- An attempt shall take only the answer to the home command it sent. The
  command carries the attempt's number and the answer carries it back
  (§spec:memoized-derivations, long-running derivations). *Why*: the
  controller answers lines in order, so the answer to a home typed at the
  console, or to a home an earlier attempt sent before it timed out, can
  arrive while a later attempt waits for its own.
- An alarm while requested shall not fail the request. *Why*: homing is
  requested from an alarm to clear it, and the controller stands in that
  alarm until the cycle starts.
- After the cycle, the fact that decides an idle machine reported
  unhomed differs per backend:
  - grblHAL answers `$H` when the cycle ends, `ok` for a cycle it ran.
    It writes the homed flag only in a report after the change, so the
    idle and the answer can precede it. The attempt shall wait for the
    homed flag. An `ok` with the machine idle and not reported unhomed
    completes a cycle too short for a status report to show.
  - LinuxCNC's bridge answers an attempt's home once the command has
    finished and no joint is homing, after the snapshot that shows the
    outcome (§spec:bridge-daemon). Its homed joints arrive in that
    snapshot, so the homed fact does not trail the answer. An idle
    machine reported unhomed after the cycle, or after an accepted
    answer, shall read as failed: the controller reports the machine
    not homed. *Why*: a machine already at its switches, or one that
    homes between two snapshots, shows its cycle in no snapshot, and
    the answer is then the only sign the cycle ran.
  - The homing timeout (§spec:operation-timeout) is the last resort for
    an attempt neither fact ends.
- One predicate (`HomingPolicy.canHome`) shall decide whether homing may
  be requested, for the request and for every homing control, the alarm
  tasks' Home action included. It allows homing with no attempt in
  progress when an operational controller offers `canHome`, or while
  initializing in an alarm, because homing is the recovery from the
  alarm that gates initialization. It refuses homing while a pendant
  holds the controller's input, because the controller does not read the
  app's lines then.

### Probing & Tool Length Workflows §spec:probing-tool-length

*Status: in progress*

Operators need to establish work coordinate origins, measure tool
lengths, and verify workpiece geometry before cutting. These workflows
require conditional logic, controller feedback, arithmetic, and error
handling that grblHAL's firmware cannot express — the sender owns the
entire sequence. Each workflow is fully pre-visualized in the 3D view
before execution, giving the operator confidence in what the machine
will do.

**Scope: fixed TLS only**. The system models tool length sensors as
permanent fixtures with stable MPos coordinates, configured via the
`toolSetter` well-known destination ([§spec:named-destinations]). Arbitrary-XY TLS probe
initiation — operator drops a puck at an unknown location, system
discovers it — is out of scope. The interaction model (operator
selects puck location, system validates clearance, etc.) requires
design work the dominant target hardware does not justify, and the
M6 workflow below assumes a scriptable "rapid to known XY, probe
Z" sequence. Operators with ad-hoc Z reference blocks are served by
the manual workpiece Z probe path ([§spec:z-axis-reference-chain] `workpieceZProbe`); the
system makes no claim about tool-length persistence in that case.

**grblHAL M6 modes (`$341`)**: grblHAL's manual tool change plugin
defines four active modes. All modes except 0 require the machine
to be homed. State transitions within the M6 flow use cycle start.

| Mode | Name | Sequence |
|------|------|----------|
| 0 | Manual | Z retracts to home position. Operator jogs, changes tool, manually touches off. |
| 1 | Manual | Rapids to home (or G30 if `tool_change_at_g30` flag set). Operator changes tool, presses cycle start. `$TPW` available for sender-initiated probe. |
| 2 | Manual @ G59.3 | Rapids to home/G30 for tool change. After cycle start, rapids to G59.3 (TLS). `$TPW` triggers probe. |
| 3 | Semi-auto | Rapids to home/G30 for tool change. After cycle start, rapids to G59.3 and auto-probes without `$TPW`. |

`$TPW` (Tool Probe Workpiece) is a real-time command available only
in modes 1–2 while a tool change is pending. It triggers the
two-phase probe cycle: fast seek at `$344` rate, retract 2 mm, slow
probe at `$343` rate. `$342` sets max probe travel distance.

**Why sender-side control**: Firmware-autonomous modes (2, 3) move
to predefined positions and probe without preview, dust shoe
integration, double-tap accuracy, or meaningful error recovery.
Mode 3 auto-probes immediately after cycle start, giving the sender
no opportunity to intervene for dust shoe removal or pre-visualization.

Rove uses **mode 0** (`$341=0`) and manages all M6 motion from the
sender. The sender controls the full sequence: clearance routing to
a dust shoe removal point, routing to the tool change position,
routing to the TLS, probe execution via `G38.2`/`G38.4`, TLO
calculation, and return routing. This gives the operator
pre-visualization of every move and lets the system integrate dust
shoe management as UserTask steps.

If the controller reports `$341` ≥ 1 at connect time, a UserTask
warns the operator that firmware-managed tool change is active and
recommends `$341=0` for full sender-side control. The system
refuses to execute its own M6 workflow while a firmware mode is
active to avoid conflicting motion.

#### Probe Profiles

A probe profile describes the physical geometry of a probing device.
Profiles are data — no executable logic, only dimensions and defaults.

| Field | Description |
|-------|-------------|
| `id` | Stable identifier (UUID). |
| `name` | Human-readable name (e.g., "Carbide 3D BitZero v2"). |
| `type` | `touchPlate` · `corner` · `toolLength` · `stylus` |
| `geometry.zHeight` | Height of the probe surface above its reference plane (mm). All types. |
| `geometry.xThickness` | Body width in X (mm). `corner` and `stylus` types. |
| `geometry.yThickness` | Body width in Y (mm). `corner` and `stylus` types. |
| `defaults.fastFeedRate` | First-touch seek rate (mm/min). |
| `defaults.slowFeedRate` | Second-touch accuracy rate (mm/min). |
| `defaults.standoff` | Approach distance above/beside target (mm). |
| `defaults.retract` | Retract distance between first and second touch (mm). |

**Shipped library**: Common profiles ship in a separate repository
(`rove-probe-library`) included as a submodule or pub package. The
library contains only profile data (JSON/YAML) with a schema — no
executable code. Community contributions add profiles via PR;
maintainers review geometry values. Rove bundles the library at
build time. Users may also create local profiles in their machine
profile without touching the library.

**Why a separate repo**: Probe profile contributions are
high-frequency and low-risk (geometry values only). Separating them
from the main repo reduces review burden and lets the library version
independently. A bad profile produces wrong offsets — the
pre-visualization and verification probe catch this before damage.

#### Probe Routines

Each routine is a sealed class under the `MotionPlan` hierarchy. A
routine takes a probe profile, runtime context (current position,
WCS, clearance height), and routine-specific parameters. It produces
a complete sequence of motion segments for pre-visualization and
step-by-step execution.

| Routine | Description | Profile types |
|---------|-------------|---------------|
| `ZTouchOff` | Single-axis Z probe establishing workpiece top. Writes WCS Z offset via `G10 L20`. | All |
| `SpoilboardProbe` | Z probe establishing spoilboard surface. Writes `Z_spoil` to machine profile (not WCS). Consumed by through-cut depth correction (§spec:through-cut-depth-correction). | `touchPlate`, `toolLength` |
| `CornerFind` | Three-axis corner probe (Z, then X, then Y). Writes WCS XYZ offset. Requires corner orientation parameter. | `corner` |
| `EdgeFind` | Single-axis X or Y edge probe. Writes WCS offset for the probed axis only. | `corner`, `stylus` |
| `ToolLengthMeasure` | Z probe at the Tool Setter destination (§spec:named-destinations). The `toolSetterPosition` field takes the resolved MPos coordinates from the sender-managed destination. Calculates tool length offset relative to a stored reference length. Applies via `G43.1`. | `toolLength` |
| `ToolSetterCalibrate` | First-time setup: operator loads a reference tool, probes the Tool Setter destination, and the result becomes the reference length. All subsequent TLO measurements are relative to this value. | `toolLength` |
| `VerificationProbe` | Re-probe after offset setup. Compares result against expected zero (within tolerance). No offset write — diagnostic only. Reports measured error. | All |
| `SurfaceMap` | Probes a grid of points over a defined XY area, building a height map. The height map adjusts Z in real time during streaming (auto-leveling). Used for PCB milling and engraving on warped substrates. | `touchPlate`, `stylus` |
| `CenterFind` | Multi-point probe sequence to locate the center of a bore, boss, or web. Geometric fitting from 3+ contact points. | `stylus` |
| `ToolChangeWorkflow` | Composite plan for the full sender-managed M6 sequence. Phased list of `ToolChangeMotion` and `ToolChangeOperatorPause` values. See Sender-Managed M6 Workflow below. | `toolLength` |

**Why sealed hierarchy**: Exhaustive switch coverage ensures every
routine is handled in visualization, execution, and error recovery
paths. Adding a routine forces callers to handle it.

#### Double-Tap Protocol

Every G38.x probe touch uses a two-pass sequence:

1. **Fast seek**: `G38.2` at `fastFeedRate`. Finds approximate
   contact point.
2. **Retract**: Pull back `retract` mm from contact.
3. **Slow touch**: `G38.2` at `slowFeedRate`. Precise contact point
   recorded from `PRB` response.

If the fast seek does not trip the probe within the expected travel
distance, the routine aborts, retracts to safe height via
`ClearanceRoute`, and raises a UserTask ("Probe did not make
contact — verify probe connection and positioning").

**Feed rate customization**: Double-tap is always-on. Default feed
rates are profile defaults.

#### Corner Orientation

Corner finding requires knowing which workpiece corner the probe
device is placed on. The operator selects one of four orientations:

| Orientation | Probe X direction | Probe Y direction |
|-------------|-------------------|-------------------|
| Front-left  | −X (leftward)     | −Y (toward front) |
| Front-right | +X (rightward)    | −Y (toward front) |
| Back-left   | −X (leftward)     | +Y (toward back)  |
| Back-right  | +X (rightward)    | +Y (toward back)  |

"Front" is the operator side of the machine (−Y in standard CNC
convention). The UI presents a visual picker showing the workpiece
rectangle with the four corners labeled. Selecting a corner shows
the probe device rendered at that corner in the 3D pre-visualization,
with arrows indicating probe directions.

Z is always probed downward (−Z) from above. The operator does not
select Z direction.

**Why four corners, not axis-by-axis**: Selecting individual axis
directions is error-prone and requires understanding sign conventions.
Corner selection maps to the physical setup — the operator sees the
puck at a corner and picks the matching corner in the UI. The system
derives all probe directions.

#### Tool Setter Configuration

The Tool Setter well-known destination ([§spec:named-destinations]) controls whether
the M6 workflow includes automatic TLO probing. When the Tool
Setter is disabled (or enabled but coordinates are null), M6
workflows skip automatic probing — the operator manually touches
off. When enabled with configured coordinates but the position has
not been calibrated (no reference length stored), a UserTask warns
at connect time: "Tool setter enabled but not calibrated."

The Tool Setter destination stores the machine coordinates of the
TLS probe puck: XY center of the puck plus a Z approach height
above the puck surface. The probe routine handles everything below
that height — rapid to XY at safe Z, descend to approach Z, then
probe downward. `$342` sets the maximum probe travel distance
(default 30 mm) and `$343` sets the slow-probe feed rate (default
25 mm/min).

**G59.3 import**: At connect time, if `$341` ≥ 2 and no Tool
Setter coordinates are configured, Rove reads G59.3 from `$#` and
offers to import its coordinates. This provides a migration path
for operators moving from grblHAL firmware-managed M6 to Rove's
sender-managed workflow. Rove never writes G59.3.

**Why sender-managed, not a G-code slot**: No G-code standard
defines where a TLS lives. On Fanuc/Haas, it is a fixed machine
coordinate accessed via G53 or a macro variable. On Mach3/4, it
is a sender config field. grblHAL's use of G59.3 is a
controller-specific convention that burns a WCS slot for what is
semantically a permanent machine fixture coordinate. A
sender-managed well-known destination is the portable abstraction.

**Tool change integration**: see Sender-Managed M6 Workflow below.

#### Sender-Managed M6 Workflow

When a program hits M6 and the controller is in Manual mode
(`$341=0`), the sender owns every subsequent motion until the
program resumes. The operator sees the full intended motion path
in the 3D view before anything moves, confirms per phase, and the
system advances through clearance routes, tool swap, optional TLO
probe, and return in a single pre-visualizable plan.

**Why sender-managed**: grblHAL's firmware-autonomous modes (2, 3)
rapid to predefined positions and auto-probe without preview, dust
shoe integration, double-tap accuracy, or meaningful error
recovery. Mode 3 auto-probes immediately after cycle start, giving
the sender no opportunity to intervene. Sender control is the only
way to bookend the tool change with dust shoe handling and to show
the operator every move before it happens.

##### Firmware mode precondition

The workflow requires `$341=0`. At connect time, if the controller
reports `$341 ≥ 1`, the system emits a UserTask recommending
`$341=0` and **refuses to orchestrate** its own M6 sequence while
the firmware mode is active — when M6 fires, control falls through
to the controller's firmware-managed sequence and the operator
cycle-starts through it manually. The sender does not mutate
`$341` on the operator's behalf.

**Why refuse rather than override**: If the sender streamed its
own motion while the firmware's manual-tool-change plugin was
also active, the two would race on `Tool` state transitions and
planner reservations. Mode 0 is the only unambiguous contract.

##### Phase model

A tool change is a composite `MotionPlan` — `ToolChangeWorkflow` —
aggregating an ordered list of sealed `ToolChangePhase` values:

| Phase | Contents | Execution |
|-------|----------|-----------|
| `ToolChangeMotion` | Label + `MotionPlan` (a `ClearanceRoute` from `RouteBuilder`, or a `ToolLengthMeasure` probe routine) | Streamed to the controller as G-code |
| `ToolChangeOperatorPause` | Prompt text + `UserTaskId` | Emits a UserTask; awaits operator confirmation; clears the task on confirm |

Because `ToolChangeWorkflow` is itself a `MotionPlan`, its
concatenated motion segments render in the 3D view via the same
pipeline as any other pre-visualization (§spec:probing-tool-length Pre-Visualization
Contract). Operator-pause phases contribute no segments —
pre-viz shows only where the tool will travel.

**Why two phase types, not more**: A TLO probe is a `MotionPlan`
already; it fits inside `ToolChangeMotion` without a dedicated
phase type. The operator-facing distinction is motion vs. wait,
which is the only axis exhaustive switches need to cover.

##### Phase composition

The workflow builds its phase list from well-known destinations
referenced **by `WellKnownDestinationKind`** — never by string
name — and from `MachineDestination(kind: toolChange)` for G30.
Only enabled destinations with non-null coordinates participate;
disabled or unconfigured destinations cause their phases to be
omitted. The sequence, when all options are enabled:

1. **Pre-flight pause (outbound)** — route to `preflightPause`,
   pause (default prompt: "Remove dust shoe"). Skipped if
   `preflightPause` is disabled or unconfigured.
2. **Route to tool change** — route to `MachineDestination(kind:
   toolChange)` (G30). Coordinates come from the controller via
   `$#`; if they are absent the workflow refuses to build and a
   UserTask prompts the operator to set G30.
3. **Tool swap pause** — pause ("Change tool and confirm").
   Target tool number (T-word) is interpolated into the prompt
   when known.
4. **TLO probe** — when `toolSetter` is enabled, configured, and
   calibrated (a reference length is stored), the workflow
   includes a `ToolLengthMeasure` phase: route to the Tool Setter
   XY at clearance Z, `ProbeApproach`, double-tap Z probe, `G43.1`
   offset application. If `toolSetter` is disabled or
   unconfigured, this phase is omitted and a UserTask prompts the
   operator to touch off manually. If `toolSetter` is enabled and
   configured but uncalibrated, the workflow refuses to build and
   the UserTask references Tool Setter Calibrate.
5. **Return** — route from the last motion-phase endpoint back to
   the pre-M6 machine position recorded on entry to Tool state.
6. **Pre-flight pause (inbound)** — route to `preflightPause`,
   pause (default prompt: "Reinstall dust shoe"). Same skip
   condition as step 1. Symmetry is invariant: if the outbound
   pre-flight phase runs, the inbound pre-flight phase runs.

All `ClearanceRoute` legs go through the injected `RouteBuilder`
([§spec:route-construction-service]) — the default builder produces sharp routes. The workflow does not construct routes
directly.

##### Orchestration

A `ToolChangeOrchestrator` use case owns phase-by-phase
execution. On entering Tool state, `ProgramRunBloc` builds
the workflow (reading destinations from the active profile,
`toolChange` coordinates from `$#`, pre-M6 position from its own
state) and hands it to the orchestrator. The orchestrator:

- Streams motion phases through the existing command streaming
  service — the same character-counting flow path used for
  program execution (§spec:program-execution).
- Emits a per-phase UserTask for each `ToolChangeOperatorPause`
  when it becomes active, and clears it on confirmation.
- Advances the phase cursor, reporting progress back to
  `ProgramRunBloc` so the bloc's `ProgramRunToolChange`
  state carries the current phase index for UI consumers.
- Reports workflow completion, at which point the bloc resumes
  program streaming via `CycleStartCommand`.

`ProgramRunToolChange` stays the active FSM state from M6
detection through workflow completion. The bloc does not gain new
states per phase; phase advancement is visible as updates to
`currentPhaseIndex` and the active per-phase UserTask.

**Why a use case, not bloc-internal orchestration**: The bloc
already owns the global execution FSM and per-cycle buffer
accounting. Phase advancement is linear and bounded — a
state-machine-within-a-state that bloats bloc complexity if
inlined. The use case pattern matches `ProgramExecutionUseCase`
and isolates orchestration from FSM bookkeeping.

##### Pre-visualization

The workflow's aggregated motion segments render in the 3D view
**before** the first motion phase executes. The operator inspects
the full path (clearance routes, TLO probe approach, return leg)
and confirms the initial pause. During execution, the standard
execution cursor (§spec:probing-tool-length Pre-Visualization Contract) tracks the
current phase; completed-motion phases dim, the active phase
highlights. Operator-pause phases contribute no visible motion but
do mark progress along the phase cursor.

##### Z-reference chain interaction

When the workflow completes, the `toolClampingEpoch` invariant
from [§spec:z-axis-reference-chain] applies: the epoch increments, `current_tool_TLO`
invalidates, and — absent a calibrated fixed TLS — `WCS_Z_origin`
invalidates (operator must re-touch-off). §spec:probing-tool-length states the
invariant; [§spec:z-axis-reference-chain] owns the mechanism (counter storage, persisted
epoch checks, animated DOF invalidation). On a workflow with a
successful `ToolLengthMeasure` phase, `current_tool_TLO` becomes
valid under the new epoch.

After the workflow completes, the system compares the remaining
program's deepest Z against the updated effective envelope
([§spec:z-axis-reference-chain] tool-change reach validation). If the new tool has
insufficient available travel, a UserTask blocks cycle-start
resumption.

##### Observable behavior

- The controller setting `$341` is queried at connect time.
  When `$341 ≥ 1`, a UserTask is present until `$341=0`.
- When `$341=0` and M6 fires, the 3D view shows the full M6
  motion path before any motion occurs.
- Each `ToolChangeOperatorPause` phase surfaces as a distinct
  UserTask with a phase-specific prompt. Advancing past the pause
  requires confirming that UserTask (via its default action) or
  issuing cycle start.
- Clearance routes between destinations reflect the injected
  `RouteBuilder`, which produces sharp routes by default.
- `ToolChangeWorkflow` executes only when `MachineDestination(kind:
  toolChange)` has controller-reported coordinates. Without them,
  a UserTask blocks M6 execution.
- `ToolChangeWorkflow` includes the TLO probe phase only when
  `toolSetter` is enabled, configured, and calibrated. Each
  missing precondition is surfaced as a distinct UserTask at
  connect time, not at M6 time.
- The pre-flight pause is symmetric: either both outbound and
  inbound pause phases run, or neither does.
- On workflow completion, `toolClampingEpoch` increments and the
  Z-reference chain invalidates per §spec:z-axis-reference-chain.

#### Surface Mapping (Auto-Leveling)

The `SurfaceMap` routine probes a grid of XY points within a
defined area, recording the Z height at each point. The resulting
height map is a 2D array of Z offsets from the expected surface
plane.

During program streaming, the system adjusts Z values in real time
by bilinearly interpolating the height map at each command's XY
position. The Z correction is additive — it shifts the commanded Z
by the local surface deviation, preserving the CAM-intended depth
of cut relative to the actual surface.

**Use cases**: PCB isolation milling (copper thickness is ~35μm —
0.1mm of bow renders the board unusable), sign engraving on warped
wood or acrylic, and any operation where substrate flatness is
below the required Z precision.

**Grid parameters**: The operator specifies the probe area (XY
bounds), grid density (point count or spacing), and probe feed
rates. The system generates the probe grid, visualizes all probe
points and the serpentine travel path in the 3D view, and executes
the grid after operator confirmation. Grid density trades probe
time against interpolation accuracy — the UI shows estimated probe
time for the selected density.

**Height map lifecycle**: The height map is per-job, stored in
memory during the session. It is invalidated if the workpiece is
moved or WCS is changed. The operator may re-probe or manually
invalidate.

**Why bilinear interpolation**: The height map is sparse relative
to the G-code resolution. Bilinear interpolation from the four
surrounding grid points is simple, fast (no matrix operations), and
sufficient for the gradual surface deviations that auto-leveling
targets. Higher-order interpolation (bicubic, spline) adds
complexity without meaningful accuracy gain for typical CNC
substrates.

#### Pre-Visualization Contract

Every probe routine generates a complete `MotionPlan` sequence
before execution. The sequence includes all clearance moves,
approach moves, probe touches (shown as segments terminating at
the expected contact point), retracts, and repositions. The 3D
view renders the full sequence using the standard line-language
visual encoding (§spec:machine-aware-toolpath-visualization), with probe segments distinguished by a
dedicated motion category.

The operator sees exactly where the tool will travel and confirms
before any motion begins. During execution, the 3D view tracks
progress (current segment highlighted, completed segments dimmed)
using the same execution cursor mechanism as program streaming.

For corner finding, the 3D view also renders the probe device at
the selected corner orientation — an L-shaped body (for
corner probes) or a sphere (for stylus probes) — so the operator
can verify the visualization matches their physical setup.

**Probe result display**: After each probe touch, the contact
point renders as a `LabeledPoint` with
`LabeledPointCategory.pointOfInterest`. After the routine
completes, the updated WCS origin marker (or TLO value) appears
in the scene immediately via the existing `FixtureTableCubit` →
DRO → scene pipeline.

### Resume from Line §spec:resume-from-line

*Status: in progress*

When a job is interrupted — alarm, power loss, tool break, operator
stop — the operator needs to restart from an arbitrary line without
re-cutting completed toolpath. The system reconstructs the full
machine state at the target line and streams a preamble that
synchronizes the controller before resuming.

**Why not replay from the top**: Replaying skipped lines through
check mode is fragile (check mode alarms on soft-limit violations,
requires a soft reset to exit, and cannot set spindle/coolant state).
Reconstructing state from a snapshot is deterministic, instant, and
works offline.

#### Machine State Snapshot

The system precomputes a per-line state array at file load time.
Each snapshot captures the full machine state derivable from the
G-code file up to that line:

| Group | Values | Default |
|-------|--------|---------|
| Modal groups | All groups tracked by `GCodeModalState` (§spec:gcode-inlay-hints) | grblHAL power-on defaults |
| Spindle | M3/M4/M5 | M5 (off) |
| Coolant | M7/M8/M9 | M9 (off) |
| Position | X, Y, Z (work coordinates, absolute) | 0, 0, 0 |

`GCodeModalState` already tracks motion mode, distance mode, feed
rate mode, units, plane select, feed rate, spindle speed, and tool
number. Resume-from-line extends it with spindle command state,
coolant state, and computed position — the three groups the inlay
hint tracker omitted because they were not annotation-relevant.
The extended model is shared with implicit state analysis (§spec:implicit-state-analysis).

Position is computed by simulating motion commands in file order,
mirroring the logic in `GCodeParser._parseLine()`. Incremental
distance mode (G91) is resolved to absolute positions. Arc
endpoints are tracked (intermediate arc geometry is not needed —
only the endpoint position matters for state reconstruction).

**Why per-line, not every-N-lines**: `GCodeModalState` is ~64 bytes
per line. Adding position (3 doubles = 24 bytes) and two enums
(~2 bytes) brings the total to ~90 bytes per line — ~900 KB for a
10K-line file. Sparse snapshots (every 1000 lines) save memory but
require replaying up to 999 lines on resume, adding latency and
complexity for negligible savings on modern hardware.

#### Preamble Generation

Given a snapshot at line N, the system generates a G-code preamble
that resets the controller to the snapshotted state. The preamble
is a sequence of G-code commands streamed before the resumed
program lines:

1. Modal group resets: `G90`, `G21`, `G17`, `G94`, etc. — one
   command per modal group whose value at line N differs from
   power-on default. Fields that were never explicitly set by the
   program (implicit assumptions per §spec:implicit-state-analysis) are also emitted at
   their default values to guard against controller state drift.
2. Feed rate and spindle speed: `F<rate>` and `S<speed>`.
3. Tool: `T<number>` (no M6 — tool is assumed already loaded by
   the operator as part of recovery).
4. Spindle start: `M3`/`M4` if spindle was on at line N. The
   operator confirms spindle start via a UserTask before streaming
   begins (safety gate — the operator must verify the tool is
   clear before spinning up).
5. Coolant: `M7`/`M8` if coolant was on at line N.
6. Position move: `G0 X<x> Y<y>` (rapid to XY first), then
   `G0 Z<z>` (plunge Z last). The operator confirms the position
   move via a UserTask. If the machine is already at the target
   position (post-jog), the move commands are omitted.

**Why XY-then-Z ordering**: Moving Z down first risks plunging
into the workpiece. Moving XY first with Z retracted is standard
CNC recovery practice.

**Why no automatic spindle start**: An interrupted job may have
left the tool embedded in the workpiece, or the operator may have
changed the tool. Starting the spindle without confirmation risks
injury or damage.

#### Streaming from Offset

`CommandStreamingService.streamProgram()` accepts the full command
list but begins sending from a specified start index. Commands
before the start index are not sent. N-word injection and the
`ReportedLines` mapping cover only the streamed subset (start
index onward) so that `Ln:` reports map correctly.

The preamble commands are prepended to the streamed command list.
They receive their own N-words but are excluded from progress
percentage calculation (progress tracks only program commands,
not preamble).

#### Operator Workflow

1. Job interrupted (alarm, stop, or power loss).
2. Operator recovers (clears alarm, re-homes if needed).
3. Operator selects "Resume from line" in the UI.
4. System shows the G-code file with the last-known execution
   line highlighted. Operator adjusts the resume line (default:
   last reported `Ln:` value, or operator picks visually).
5. System displays the reconstructed state at the selected line:
   modal groups, position, spindle, coolant. Operator reviews.
6. System prompts: "Move to position X, Y, Z?" — operator
   confirms or jogs manually.
7. System prompts: "Start spindle (M3, S24000)?" — operator
   confirms.
8. System streams preamble + program from the selected line.

**Why operator-in-the-loop**: After an interruption, the machine
state is uncertain. The workpiece may have shifted, the tool may
be broken, or the coordinate system may need re-zeroing. Each
confirmation step lets the operator verify before committing.

#### Job Session Persistence

The operator workflow above assumes the operator manually selects
"Resume from line." Job session persistence adds automatic
detection: after a disconnect, the system recognizes that a job was
in progress and offers to resume.

**Why persistence**: Without it, a disconnect (app crash, network
drop, lunch break) loses all execution context. The operator must
remember the file, estimate the line number, and manually
reconstruct. Persistence makes the common case — clean reconnect
to a paused or idle controller — a one-click recovery.

##### JobSession Entity

The system persists a `JobSession` to local storage on every
execution state transition and periodically during streaming
(debounced — every ~100 acknowledgements or 5 seconds):

| Field | Source | Purpose |
|-------|--------|---------|
| `sessionId` | UUID, generated at stream start | Unique execution identity |
| `controllerId` | Hash of connection URL + build info response | Binds session to a specific controller |
| `filePath` | Selected file | Which program |
| `fileContentHash` | SHA-256 of file content at stream start | Detects file modification between sessions |
| `totalCommands` | Parsed command count | Progress denominator |
| `lastAcknowledgedIndex` | `ok` counting | Last command the controller confirmed |
| `lastReportedLineNumber` | `Ln:` from status reports | Last N-word the controller executed |
| `executionState` | BLoC state | Running, Paused, Alarmed, Stopped |
| `activeWcs` | Parser state (G54–G59) | Which work coordinate system |
| `wcoVector` | WCO from status reports at stream start | Work coordinate offset baseline |
| `g92Active` | Parser state | Whether G92 offset is in play |
| `timestamp` | Wall clock | Staleness detection |

`controllerId` derives from the connection URL (IP:port or serial
path) combined with the build info response (firmware build string
and board identifier). The `init-cache-dollar-i` workstream already
caches build info per controller URL; `controllerId` reuses that
cache. If the response lacks a unique board identifier, the URL
alone is used.

**Why SHA-256 for file content**: The operator may edit feeds,
remove sections, or regenerate the file between sessions. Line
indices are meaningless against a different file. A content hash
detects any modification.

**Why persist WCO at stream start**: G54–G59 offsets survive power
cycles (stored in controller NVS), but G92 offsets are volatile
(RAM only). Comparing persisted WCO against current WCO on
reconnect detects coordinate system drift without requiring the
sender to know which offset mechanism was used.

##### Reconnection Validation

When the application connects to a controller and finds a persisted
`JobSession` for that `controllerId`, it runs a validation sequence
before offering resume:

1. **Controller match**: `controllerId` matches the persisted
   session.
2. **File integrity**: The file at `filePath` exists and its
   SHA-256 matches `fileContentHash`.
3. **Staleness**: `timestamp` is within a configurable threshold
   (default: 4 hours).
4. **Machine state**: The controller is in Idle or Hold — not
   Cycle (another stream is active), not Alarm (requires operator
   recovery first).
5. **Homing**: The controller reports homed axes consistent with
   the machine configuration. An unhomed controller after power
   loss cannot guarantee position accuracy.
6. **WCO integrity**: Current WCO matches persisted `wcoVector`
   within machine epsilon (~0.001 mm). A mismatch indicates the
   work coordinate system changed (re-probed, jogged to new zero,
   or G92 lost after power cycle).
7. **Position**: Current WPos is within a configurable epsilon of
   the expected position at `lastReportedLineNumber`. A delta
   beyond epsilon indicates jogging or workpiece shift.

If all checks pass, the system offers resume with a summary:
file name, progress (line X of Y), and "Resume" / "Discard"
actions. If any check fails, the system reports which check failed
and why, and offers to start from the beginning or enter the
manual resume-from-line workflow.

**Why not auto-resume**: CNC mistakes are expensive (broken bits,
scrapped parts, machine crashes). The operator confirms before the
spindle starts and motion begins. Even when every automated check
passes, the operator sees a summary and explicitly approves.

##### MVP Scope

The initial implementation handles the happy path only: paused or
idle controller, clean reconnect within the same power cycle, no
jogging, no tool change in progress, no G92. Edge cases that the
MVP refuses (with explanation):

| Condition | MVP behavior |
|-----------|-------------|
| Controller in Alarm on reconnect | Refuse — operator must clear alarm and use manual resume |
| WCO mismatch | Refuse — "Work coordinates changed" |
| WPos delta > epsilon | Refuse — "Machine moved since last session" |
| File hash mismatch | Refuse — "File modified since last run" |
| Session older than threshold | Refuse — "Session expired" |
| G92 active | Refuse — "G92 offsets cannot be verified after reconnect" |
| Tool change in progress at disconnect | Refuse — "Tool change was interrupted" |
| Controller unhomed | Refuse — "Machine requires homing" |

Future iterations add re-probe workflows, position recovery, and
G92 restoration for the cases the MVP refuses.

### Route Management §spec:route-management

*Status: complete*

The system manages clearance routes — safe-Z traversals between
machine positions (see [§spec:motionplan-hierarchy], [§spec:clearance-route-optimization]). A route *definition*
describes what path exists between what endpoints. Route definitions
change infrequently: when destinations are added or removed, when
settings change, or when machine configuration changes. The current
machine position (mPos), which changes at controller report rate
(~120 Hz), is not a property of the route definition.

A route shall run only while the controller reports the machine homed,
and the destination controls shall say why while it does not.

*Why*: a route is a run of autonomous `G53` rapids, and grblHAL's soft
limits bound only homed axes, so an unhomed route can run past the end
of travel.

**Why separate definition from position**: `ClearanceRoute` is a
geometric primitive parameterized by `(start, end, clearanceHeight,
machineConfig)`. When the start point is the current machine position,
the route's *structure* (segment count, blend slot count, clearance
plane, destination) remains identical across position ticks — only the
first vertex moves. Recalculating kinematic corner blending at report
rate is wasted work. Consumers that need the live first vertex (e.g.,
the 3D visualizer) resolve it from the machine coordinates stream at
render time.

**Destinations from their owners**: Route destinations and the
clearance offset shall come from the active profile as its owner, the
profile repository, reports it when the routes are recomputed
(§spec:derived-state). No active profile offers no profile destinations
and no profile clearance. The offered destinations shall follow the
profile whether or not a machine position is known; only a route, which
needs a start point, waits for one.

A drive to a destination the active profile no longer holds exactly as
given shall be refused before any motion is sent. The route shall be
built from the profile as its owner holds it and handed to the sender in
the same step. Once handed over, the motion is the controller's, and the
stop controls apply.

*Why*: a destination is a statement about the active profile. A copy
that outlives a deleted, switched, or edited profile offers a position
no profile holds, and a drive to it is an autonomous rapid the operator
did not choose. Refusing after the route is sent was rejected: the
controller already holds the motion, and the stop controls are the
operator's means to end it.

**Route definition ownership**: `RouteManagementCubit` is the authority
on which routes exist and between what points. Its state holds the
offered destinations, which of them a route leads to, the route
settings, and the drive refusal. The state shall not hold route geometry
or the machine position: a consumer reads the geometry from the cubit's
current routes when it draws or drives (§spec:memoized-derivations). The
cubit emits state when:

- Destinations change (added, removed, coordinates updated)
- Route settings change (clearance height, feed rate)
- A route to a destination becomes available or is withdrawn
- The drive refusal changes

It does not emit on position-only changes. A machine configuration
change that leaves the settings unchanged emits nothing either. The
cubit announces each time it builds its routes again, whichever input
changed, and the scene reads the current routes then. A destination is
routed exactly while a route a drive would send leads to it, so its
control arms only then. While no start point is known the cubit builds
no route, and the scene leaves the routes it drew in place.

*Why*: the state is emitted on structural change, so a route or a
position held in it is stale by the next status report. A destination
button once drove the route the state held, which started at the
position of the last structural emission, and the first move made a
lateral detour to it.

**Implicit vs explicit start points**: A route's start point is either:

- *Implicit* (current machine position): resolved by consumers at
  consumption time. The route definition carries no start coordinate;
  consumers read mPos from `MachineCoordinatesCubit`.
- *Explicit* (fixed machine position): baked into the route definition.
  Used when both endpoints are known in advance — e.g., dust shoe
  removal position → tool change position.

Single-destination routes (the common case) have an implicit start.
Multi-segment chains (e.g., M6 tool change workflow) mix one implicit
start with explicit intermediate endpoints:

| Segment | Start | End |
|---------|-------|-----|
| 1 | mPos (implicit) | Dust shoe removal position |
| 2 | Dust shoe removal (explicit) | Tool change position (may default to G30) |
| 3 | Tool change position (explicit) | Tool Setter destination (sender-managed) |
| 4 | Tool Setter (explicit) | M6 resume point |

The first segment's visualization updates at frame rate as the machine
moves. Segments 2–4 are fully determined when the chain is defined.

**Route visual availability**: Clearance routes in the 3D scene
shall render prominently only when jogging is available (Idle with
`canJog` capability). During program execution, active motion,
alarm, or any state where the operator cannot initiate a clearance
move, routes render dimmed (reduced opacity or muted color). This
prevents visual clutter and avoids implying the routes are
actionable.

**Consumer responsibilities**:

| Consumer | Structural changes | Position resolution |
|----------|-------------------|-------------------|
| Scene manager | Creates/destroys route mesh entities | Moves first vertex of implicit-start routes at frame rate via machine coordinates stream |
| Navigation UI | Shows/hides destination buttons, updates route metadata | Reads live mPos for distance display via machine coordinates stream |
| Route executor (future) | Receives the path to follow | Snapshots mPos at execution time for G-code emission |

**Why this separation matters for M6**: The tool change workflow
([§spec:probing-tool-length]) chains four clearance routes into a preview path. All four
segments are structurally determined when M6 fires — only the first
segment's start point tracks the machine's current position. Without
the definition/position split, the cubit would recalculate all four
routes at 120 Hz to update one vertex.

### Route Construction Service §spec:route-construction-service

*Status: complete*

Clearance route construction is abstracted behind a `RouteBuilder`
domain service. `RouteManagementCubit` ([§spec:route-management]) holds a
`RouteBuilder` dependency and delegates every route construction to
it — the cubit is not aware of kinematic optimization, profile
flags, or blend geometry. §spec:route-management owns *when* routes are recalculated;
§spec:route-construction-service owns *what* each route looks like.

**Interface shape**: a single method
`RouteBuilder.build({required Point start, required Point end,
required RouteSettings settings,
MachineConfiguration? machineConfiguration})` returns a
`ClearanceRoute`. Stateless, pure geometry — no I/O, no subscriptions.

**Default implementation**: `DefaultRouteBuilder`
produces sharp routes via `ClearanceRoute.withClearance(...)`. It
ignores `machineConfiguration`. A pro edition can extend this by binding
its own `RouteBuilder`.

**Composition-root binding contract**: `DomainModule` registers only
the concrete `DefaultRouteBuilder` — never the abstract
`RouteBuilder`. Each shell's bootstrap binds the abstract to a
concrete in the composition root, after `getIt.init()` and before
any consumer resolves:

- The open shell (`lib/di/injection.dart`):
  `getIt.registerLazySingleton<RouteBuilder>(() => getIt<DefaultRouteBuilder>());`
- Another shell: the same line, with its own concrete.

This is the canonical pattern for any service whose concrete differs
between editions. It is type-safe (no string-keyed environments), it
avoids registration-order hacks (each shell registers
`RouteBuilder` exactly once), and it makes the binding visible at
the composition root rather than buried in a module annotation.
Modules register concretes; shells bind abstracts.

**Why a domain service over subclassing or a strategy parameter**:

- *Subclass hook* (an edition overrides a protected `buildRoute` on
  `RouteManagementCubit`): rejected. Couples the edition to the cubit's
  class shape; every change to cubit constructor arguments or
  initialization breaks the subclass. Inheritance is rigid where
  the axis of variation is narrow.
- *Strategy parameter threaded through cubit callers*: rejected.
  Forces callers of the cubit to know about route strategies. The
  cubit manages lifecycle, not composition.
- *Injected domain service*: chosen. Matches existing
  service-style interfaces (`SlotRegistry`, `ProfileRepository`,
  `CommunicationRepository`). The shell binds the abstract; the
  cubit is untouched.

**Why the shell binds the abstract, not `DomainModule`**:
`@LazySingleton(as: RouteBuilder)` in a module produces a hard
registration scoped to that module. A second registration of the
same abstract from another module triggers a startup conflict in
GetIt; resolving it requires either string-keyed `injectable`
environments (stringly typed, fragile) or `allowReassignment`
(order-dependent, surprising). Lifting the abstract binding to the
composition root sidesteps both — each shell registers the abstract
exactly once, where it is locally obvious which concrete wins.

**Integration surface**: Route construction is observable through
the Navigation section of the session-initialization sidebar
(destination buttons render route metadata) and through the 3D
scene (route mesh rendering). No new UI. Verify path: the open edition
produces sharp routes unconditionally.

---

## User Interface §spec:user-interface

*Status: in progress*

### Layout §spec:ui-layout

*Status: complete*

The UI follows a VS Code-inspired layout:

- **Activity Bar** (left): Icon navigation through the operator
  job-prep workflow — Session Initialization, Workpiece Setup, Job
  Explorer, Run Job — plus Settings in the bottom zone
  (§spec:activity-workflow)
- **Primary Sidebar**: Context-dependent panels matching the active activity
- **Main View**: 3D visualizer with camera controls (pan, zoom, rotate)
- **Bottom Panel**: Tabbed area — Tasks, History (§spec:event-journal),
  MDI, Status, Configuration, Output
- **Status Bar**: Connection status, machine state, coordinates (DRO)

**Why VS Code layout**: CNC operators familiar with modern IDEs find the
panel-based layout intuitive. The pattern provides clear spatial
organization for the many concurrent information streams (position,
status, logs, file management) without overwhelming the viewport.

**UI labeling principle**: Labels lead with user intent, not protocol
implementation. G-code commands, setting numbers, and protocol bytes
are implementation details — they belong in tooltips or parenthetical
suffixes, never as the primary label. Examples:

- "Unlock", not "$X Unlock"
- "Home Machine", not "$H"
- "Soft Reset", not "0x18"
- "Feed Hold", not "!"

The operator should understand what an action does without knowing
G-code. The parenthetical G-code reference aids experienced users
and supports documentation lookups.

**Layout geometry persistence**: the sidebar width and bottom-panel
height survive an app restart. They persist in `AppPreferences`
(`sidebarWidth`, `panelHeight`); absent until the operator first drags a
sash, in which case the shell's own default applies.

`workbench_shell` owns the live geometry under its seed-plus-commit
resize model: Rove seeds
`WorkbenchLayout.initialSidebarWidth`/`initialPanelHeight` once at
startup and persists the committed value via
`onSidebarWidthChangeEnd`/`onPanelHeightChangeEnd`, which fire once on
sash release (and on a double-click reset), not per drag frame.

**Why seed-plus-commit**: the shell drives the smooth per-frame resize
internally, so the host neither rebuilds per frame nor debounces disk
writes — persistence touches storage once per resize. Because the shell
seeds geometry once and never re-seeds, preferences load before the
first frame (`runApp` awaits `AppPreferencesCubit.loaded`); a
late-arriving load would otherwise be ignored and the layout would open
at the default width.

**View menu — layout customization**: the View menu reaches parity with
the `workbench_shell` example. Beyond the panel/tab focus entries the
shell contributes, it offers: Zen Mode, Centered Layout, Move Primary
Side Bar Left/Right, Show/Hide Primary Side Bar (Cmd/Ctrl+B), Show/Hide
Secondary Side Bar (Cmd/Ctrl+Alt+B), and Show/Hide Status Bar. Each
label reflects current state so the entry reads as a checkable toggle.

Each toggle drives a `WorkbenchLayout` controlled property whose state
the host owns in `AppPreferences` and persists, so the operator's layout
survives restart — unlike the example's transient demo state. The shell
publishes no layout-command vocabulary; Rove defines its own intents and
binds the VS Code shortcuts.

**Secondary side bar**: hosts the Manual Control (jog) pane. The
secondary has no activity bar, so Rove assigns its container directly.
The same pane Workpiece Setup hosts (§spec:activity-workflow) is shared,
not duplicated. Shown by default, diverging from the shell's hidden
default: the operator reaches Manual Control whenever the machine is
idle, so it is a companion surface — as VS Code shows Chat in its
secondary bar. The jog controls stay gated on motion state.

**Why persist layout state**: a CNC operator arranges the workspace once
for their station — sidebar side, panel sizes, what's visible. Resetting
that every launch (the example's behavior) is friction. Persistence
reuses the `AppPreferences` store already holding theme and pin state.

### Activity Workflow §spec:activity-workflow

*Status: complete*

The activity bar's main zone is ordered as the operator's
chronological job-prep workflow, left to right: **Session
Initialization** → **Workpiece Setup** → **Job Explorer** → **Run
Job**. **Settings** sits in the bottom zone, outside the flow. Each
activity owns the controls for one stage; the operator advances left to
right through a job (§req:user-stories).

- **Session Initialization** — bring the machine online: connect to the
  controller, machine power (capability-gated), and homing.
- **Workpiece Setup** — locate the work and set origins: jog, probe, and
  work-coordinate (WCS) zeroing.
- **Job Explorer** — browse the program directory and select the program
  to run (§spec:program-library). Replaces the former generic "Explorer"
  activity label.
- **Run Job** — execute and monitor the selected program.

**Why chronological staging**: the prior layout collapsed connection,
homing, jogging, probing, and WCS into a single Session Initialization
sidebar, mixing machine bring-up with workpiece setup and producing a
deep scroll with no workflow signal. Splitting along the operator's
actual sequence turns the activity bar into a progress indicator and
keeps each sidebar shallow enough to sit in the view-stack without deep
scrolling (§spec:sidebar-section-context).

**Why jog lives in Workpiece Setup**: jogging primarily serves workpiece
positioning — moving over the stock to probe and set origins — so it is
co-located with probe and WCS. Jogging is also cross-cutting (an
operator may jog during bring-up, e.g. to clear a limit switch), so the
same Manual Control pane is shared into the secondary side bar
(§spec:ui-layout), reachable from any activity. The jog pad remains the
`SlotId.jogControls` extension point (§spec:extension-model) in both
hosts.

**Why Settings stays outside the flow**: profile, machine configuration,
and application preferences are entered occasionally, not once per job,
so Settings is not a workflow stage and keeps the bottom activity-bar
zone.

### Digital Readout (DRO) §spec:digital-readout

*Status: in progress*

The DRO displays current machine and work coordinates for all active
axes. Position updates arrive at 125Hz and render at display refresh
rate. The DRO is positioned as a heads-up overlay on the top-right of
the 3D visualizer, freeing the left edge for the program navigation
panel (§spec:program-navigation).

**Feeds & speeds**: Below the coordinate rows, the DRO displays current
feed rate (mm/min) and spindle speed (RPM) from `FeedSpindleStatus`.
When the operator applies a real-time override (§spec:program-execution), the DRO shows
the override percentage inline — e.g. `F: 660 mm/min (110%)`. The
displayed feed rate is the actual rate reported by the controller, not
the programmed value. The override percentage provides context for why
the actual rate differs from the G-code command.

**Spindle speed source**: The DRO shall display the actual spindle
RPM reported by the controller when available (`FS:` third field
populated by spindles that read RPM back from the drive — e.g. ModVFD
querying the VFD's output frequency register). When the active spindle
does not report actual RPM (PWM-only spindles, drives without readback)
the DRO shall fall back to the programmed RPM. The fallback shall be
silent — no UI affordance distinguishes "actual" from "programmed"
sources, because the operator cannot act on the distinction.

**Why prefer actual**: Programmed RPM is already visible in the G-code
overlay (§spec:gcode-file-view) on the active line. Duplicating it in the DRO wastes
glance budget. Actual RPM is the value that confirms machine health:
matching commanded means the spindle is loaded normally; lagging
indicates ramp-up, excessive cut load, or VFD current limit; reading
zero while commanded nonzero indicates a fault the operator must
respond to before tool contact.

**At-speed deviation indicator**: When both programmed and actual RPM
are present and the absolute difference exceeds the controller's
spindle-at-speed tolerance (`$340`), the DRO shall mark the spindle
value as deviating — visually consistent with override badging on the
feed rate row. The threshold is the same value the controller uses to
raise Alarm 14, so the DRO warning and the controller fault share a
single source of truth. When `$340` is zero (deviation checking
disabled at the controller) the DRO shall not display a deviation
indicator regardless of difference. When the active spindle does not
report actual RPM, no deviation indicator is possible and none is
shown.

**Why tie to `$340`**: Hard-coding a deviation threshold in the UI
would drift from controller behavior. Operators tune `$340` per
spindle (a high-frequency router needs tighter tolerance than a belt-
driven mill spindle); the DRO must respect that tuning rather than
impose its own.

**Rejected: side-by-side commanded/actual display**. Some controllers
(LinuxCNC, UCCNC) show both values together — `S: 18000 / 17950`.
Rejected for Rove because (a) the commanded value already appears in
the G-code overlay one glance away, (b) the DRO occupies premium
heads-up real estate where horizontal compactness matters more than
data density, and (c) the deviation indicator captures the only
actionable information (commanded ≠ actual) without spending the
space.

**Rejected: explicit "actual" vs "programmed" badge**. The fallback
to programmed when no readback exists is a property of the active
spindle, not a runtime condition the operator can change. Surfacing
it in the DRO would add a permanent decoration that conveys nothing
the operator can act on. Operators who need to know whether their
spindle reports back can check the spindle plugin's capabilities
once at setup time.

**Why in the DRO, not the status bar**: Feed and spindle are
axis-adjacent operational values — physics the operator monitors while
cutting. They belong in the same visual cluster as position, not with
system-level indicators (connection state, alarms, job progress).

### G-Code File View §spec:gcode-file-view

*Status: in progress*

The G-code file view is a heads-up overlay on the 3D visualizer.
Currently positioned lower-left; will be subsumed by the program
navigation panel (§spec:program-navigation) which occupies the full left edge.
It displays a fixed window of the loaded G-code file around the active
line, with line-snapped scrolling: every update lands on the same pixel
grid, with no sub-line interpolation.

- The window shall hold the same fixed number of lines above the active
  line as below it, one named constant for both. Its height shall not
  depend on the space the overlay is given.
- Each line's opacity shall follow its distance from the active line.
  Lines on both sides stay near the active line's opacity close to it.
  History fades out toward its far end, and lookahead fades only slightly
  at its far end.

*Why as much history as lookahead*: the operator reads the lines that
just ran to place the cursor, as much as the lines that run next. A
history that fades within a line or two leaves the cursor without that
context.

*Why distance from the active line*: the operator reads the overlay for
what just ran and what runs next. A fade keyed to the window's top rows
leaves every other history line at full strength in a tall window, and
the overlay covers the scene with lines that already ran.

*Why a count of lines rather than a time horizon*: the number of lines a
fixed duration spans ranges from one long move to hundreds of short ones.
A text view needs a stable height and a stable cursor row, so the
overlay counts lines while the toolpath's lookahead window counts time
(§spec:machine-aware-toolpath-visualization).

**Layout** (monospace, same font as DRO, left-justified):

```text
  44    G0 Z25           ; rapid(z=25)
  45    ; tool change setup
  46    M6 T2            ; tool_change(2)
  47  > G1 X50 Y30 F1000 ; linear(50, 30, feed=1000)
  48    G0 Z5            ; rapid(z=5)
```

- Left gutter: file line numbers (matching operator's text editor)
- `>` caret on the active (currently executing) line
- Syntax-highlighted G-code text (§spec:theming), preserving original comments
  and blank lines
- `; annotation` comment appended by the formatter (styled as `comment`)

The view preserves the original file content — comments, blank lines,
and operator notes appear in context. The operator sees exactly what
the machine sees, plus a translation.

**Annotation format**: Each executable line receives an inlay hint
annotation (§spec:gcode-inlay-hints) — a virtual `; comment` appended in the display
only, translating the G-code command into human-readable notation.
The annotation style (pseudocode or natural language) and visibility
threshold (which commands get annotated) are user-configurable.
The formatter consumes structured parser output and modal state
from `GCodeModalState` (§spec:gcode-inlay-hints) — it does not reparse raw text.
Non-executable lines (comments, blanks) pass through unannotated.

**Visibility**: The overlay appears when the loaded job is valid and
ready for execution or actively executing. It hides otherwise (no
file loaded, validation failures, idle with no job). This follows the
pattern: show when the operator needs it, hide when it would be noise.

**Points of interest markers**: Lines containing POI events (§spec:gcode-points-of-interest) —
M6, M0/M1, G28/G30 — are visually distinguished (color or gutter
icon) so the operator can scan for critical events without reading
every line.

**Replaces sidebar G-code view**: The current `GCodeFileView` in the
Run Job sidebar is removed once this overlay ships. The overlay
provides the same information in a better location (co-located with
the 3D visualization) with better UX (line-snapped, annotated,
fading history).

### Window Title §spec:window-title

*Status: in progress*

On desktop platforms the application window title names what the operator
is working with: the connected machine and the loaded program. Two pieces
of state drive it — the connected controller (named by the operator's
machine profile) and the program selected in the Explorer, which is also
the act of loading it as the active program (§spec:program-library). Both
move the title in step: connecting and disconnecting, and selecting,
switching, or clearing the program, each retitle the window with no
separate command.

The title is built in two stages — a **subject** from the two state
axes, then a per-platform wrapper:

| Connected | Program | Subject |
|---|---|---|
| no | no | *(empty)* |
| no | yes | `job.ngc` |
| yes | no | `Big Router` |
| yes | yes | `Big Router - job.ngc` |

- **macOS, Linux**: the subject, or `Rove` when empty.
- **Windows**: the subject with the brand appended (`<subject> - Rove`),
  or `Rove` when empty.

The four resulting states:

| State | macOS / Linux | Windows |
|---|---|---|
| disconnected, no program | `Rove` | `Rove` |
| disconnected, program | `job.ngc` | `job.ngc - Rove` |
| connected, no program | `Big Router` | `Big Router - Rove` |
| connected, program | `Big Router - job.ngc` | `Big Router - job.ngc - Rove` |

The controller name is the operator's machine profile name
(§spec:profile-readiness) — what a person calls their machine — shown
only while the controller is fully connected; transient connection
states (connecting, probing, access-verifying) count as disconnected
until the session reaches connected. A connected session with no profile
name falls back to the controller-reported device identity, then the
backend type (grblHAL / LinuxCNC). The program is named by its file's
base name, not its path within the program directory.

On mobile (iOS, Android) there is no window title and the behavior is a
no-op, matching the existing desktop-only window configuration
(§spec:platform-scope). The brand-name window title asserted in
§spec:brand-identity still holds as the no-program state.

A pure composer derives the title from the connection-and-profile state,
the selected file, and the host platform; an app-root listener watches
both the connection state and the Explorer selection and calls the
native title setter (`window_manager`), guarded to desktop. The composer
is platform-parameterized so it is unit-tested without a real OS. The
`window_manager` side-effect lives at the root app, not in the
mobile-targeting `rove_ui` package, which must not depend on it; the
connection state and selection state are shared singletons the root
reads directly, so no title plumbing crosses into `rove_ui`.

**Why controller-first, not document-first**: Rove runs one window per
machine, so the machine is the window's stable identity and the program
is the detail within it. Scanning across windows (Mission Control, the
taskbar), the operator finds the right window by machine, then program —
the stable context leads, the changing detail trails. This inverts the
single-axis case, where the program (the only varying fact) leads or
stands alone; with two axes the more stable one wins the front.

**Why the operator's profile name, not the device identity**: the
profile name is the operator's own word for the machine ("Big Router"),
recognized at a glance; the controller-reported identity ("grblHAL 1.1f")
is accurate but machine-ish, kept only as a fallback when no profile name
exists. Gating on the fully-connected state keeps the title honest — it
names a machine only when Rove is actually talking to one.

**Why the brand appears on Windows but not macOS/Linux**: macOS keeps
app identity in the menu bar (Apple HIG), so repeating "Rove" in the
title spends the most glanceable label on a constant — the macOS and
Linux titles carry only the subject. Windows has no persistent app-name
surface, so its convention appends the app name (`Subject - App`). Rove
conforms to each platform instead of imposing a single format
everywhere.

**Why the base name, not the relative path**: native title bars are
narrow and middle-truncate, so a base name stays legible where a path
would clip. The cost is that two same-named files in different
subfolders (program trees nest — §spec:program-library) produce an
identical title. Accepted: the title is a glance aid, not the authority
on which file is loaded — the Explorer shows the full tree with the
selection highlighted. Revisit if operators report confusion.

**Why a dynamic native title, not a custom chrome title bar**: the
prevailing desktop pattern hides the OS title bar and fills the reclaimed
strip with custom chrome — a command or search control, an integrated
toolbar, or a centered title (VS Code's Command Center is one example).
That is the eventual fit for Rove's `workbench_shell` chrome, but it is a
larger change that must
grow a title region in `workbench_shell` and manage the macOS
traffic-light inset and window-drag regions. Driving the native title
string delivers the operator-facing value now, and the chosen
composition carries forward unchanged when the chrome later owns the
title. The native-bar approach needs no change to `workbench_shell`.

**Scope — Rove views programs, it does not edit them**: programs are
authored in CAM and arrive read-only (§spec:program-library), so the
title carries none of the HIG document-*editor* affordances — no
edited-state dot, no proxy-icon drag, no click-to-rename. The title is
display-only.

### Reusable Scroll Widget Packages §spec:scroll-widget-packages

*Status: complete*

Four scroll primitives are published to pub.dev as one package,
[`flutter_scroll_kit`](https://github.com/repentsinner/flutter_scroll_kit)
(§spec:package-structure). Each primitive is a separate library within
that package. Design rationale, APIs, and algorithms are governed by
the per-library specs in that repository; root SPEC retains only the
integration surface.

| Library | What it provides | Governance |
|---------|------------------|------------|
| `line_snap_scroll_physics` | `ScrollController` and `ScrollPhysics` that quantize scroll offsets to fixed line boundaries | [`doc/line_snap_scroll_physics/SPEC.md`](https://github.com/repentsinner/flutter_scroll_kit/blob/main/doc/line_snap_scroll_physics/SPEC.md) |
| `sticky_hierarchical_scroll` | VS Code–style hierarchical sticky header overlay for flat lists | [`doc/sticky_hierarchical_scroll/SPEC.md`](https://github.com/repentsinner/flutter_scroll_kit/blob/main/doc/sticky_hierarchical_scroll/SPEC.md) |
| `fixed_line_view` | Virtualized fixed-height line view with active-line tracking and auto-scroll | [`doc/fixed_line_view/SPEC.md`](https://github.com/repentsinner/flutter_scroll_kit/blob/main/doc/fixed_line_view/SPEC.md) |
| `repl_view` | Two-level REPL scrollback with sticky input headers and coalesced responses | [`doc/repl_view/SPEC.md`](https://github.com/repentsinner/flutter_scroll_kit/blob/main/doc/repl_view/SPEC.md) |

Rove imports each primitive through its own library, such as
`package:flutter_scroll_kit/repl_view.dart`.

**Rove integration**: three panels consume these libraries today:

- **Machine State panel** (`HierarchicalMachineStateView`): renders
  the live machine-state tree with `sticky_hierarchical_scroll` so
  the current section header pins as the operator scrolls through
  nested status fields. This panel was the pathfinder for extracting
  the sticky-header pattern.
- **Console panel**: composes `repl_view`, with `ConsoleMessage`
  implementing `ConsoleEntry` and `ConsoleMessageService` feeding
  the coalesced entry stream. Error enrichment, command dispatch,
  and coalescing semantics stay in the Rove application layer.
- **Output panel** (`LogOutputPanel`): uses `fixed_line_view` to
  virtualize streaming log output with active-line tracking and
  auto-scroll.

The G-code view will pick up `sticky_hierarchical_scroll` once the
`tool-section-hierarchy-ui` workstream (§spec:program-navigation) lands — tool-change
sections pinned as sticky headers during program navigation.

Rove consumes `flutter_scroll_kit` as a version-pinned pub.dev
dependency (declared in `packages/rove_ui/pubspec.yaml`). The
standalone pub.dev packages of the same four names are discontinued
and shall not be added as dependencies.

### Status Indicator Colors §spec:status-indicator-colors

*Status: complete*

Machine status indicators (status bar icon, future LED-synced
elements) use colors that match the operator's physical feedback.
The color provider is selected based on detected plugins from the
build info response. When `[PLUGIN:SIENCI Indicator Lights*]`
is present, the UI uses the Sienci RGB plugin color scheme. All
other configurations use the default color scheme.

`StatusColorProviders.getProviderForPlugins()` already implements
plugin-name matching and `SienciStatusColorProvider` exists. The
status bar must pass actual plugin names from
`MachineSystemInfoCubit` instead of a hardcoded list.

**Sienci RGB plugin mapping** (from `grblhal-rgb-plugin/rgb.c`):

| State | Color | RGB |
|---|---|---|
| Idle | White | 255, 255, 255 |
| Cycle (Run) / Jog | Green | 0, 255, 0 |
| Homing / Check | Blue | 0, 0, 255 |
| Hold / Door | Yellow | 255, 255, 0 |
| Alarm / EStop | Red | 255, 0, 0 |
| Tool Change | Magenta | 255, 0, 255 |
| Sleep | Grey | 127, 127, 127 |

**Why plugin detection**: The plugin name (`SIENCI Indicator Lights`)
directly identifies the color scheme in use. Board identity is a
proxy — a SuperLongBoard could run different firmware with different
LED behavior. Plugin detection matches the actual indicator
implementation running on the controller.

**Why align with physical LEDs**: Operators learn status colors from
their machine's RGB LEDs. Mismatched UI colors (e.g., blue for
running in the UI vs green on the LEDs) create cognitive friction
during time-critical operations like alarm recovery.

### Theming §spec:theming

*Status: in progress*

The system uses a layered theme architecture inspired by VS Code's own
theming model. Two orthogonal theme axes control the visual appearance:

1. **Color Theme** — workbench chrome colors (backgrounds, foregrounds,
   borders, badges, inputs, buttons, status bar, etc.)
2. **Visualizer Theme** — CNC-specific tokens (G-code path colors,
   axis colors, envelope colors, line weights, label styles, machine
   status indicator colors)

Widgets access all tokens through Flutter's `ThemeExtension` mechanism
via `Theme.of(context)`. No static constants, no hardcoded `Colors.*`,
no ad hoc `.copyWith(fontSize: ...)`.

#### Color Theme

Color themes use the VS Code color theme JSON format: a `colors` object
mapping [VS Code workbench color tokens](https://code.visualstudio.com/api/references/theme-color)
to hex values (`#RRGGBB` or `#RRGGBBAA`). The format is a de facto
standard with thousands of community themes available.

The system ships bundled themes as assets (JSON files):

- **Dark Modern** and **Light Modern** — Microsoft's current VS Code
  defaults (`dark_modern.json`, `light_modern.json`), providing a
  complete ~120-token dark and light baseline.
- **Dark (Visual Studio)** and **Light (Visual Studio)** — the classic
  VS Code themes (`dark_vs.json`, `light_vs.json`), sparse (~30 tokens)
  with defaults computed from the base type.
- A small selection of popular community themes (e.g. One Dark Pro,
  Dracula, Solarized) — bundled under their respective licenses.

At startup, the theme loader parses the active theme JSON, maps VS Code
token names to `RoveColorTheme` properties, and computes defaults for
unspecified tokens based on the base type (`vs-dark` or `vs`). The
result feeds into `ThemeData.extensions`.

**External theme loading**: Users can load any VS Code color theme JSON
from a local directory (`~/.rove/themes/` or platform equivalent). The
app scans this directory at startup and presents discovered themes
alongside bundled themes in the settings UI.

**Future: Open VSX registry browsing**: The [Open VSX registry](https://open-vsx.org)
provides a public REST API (`GET /api/-/search?category=Themes`) with
1,300+ themes. A future settings panel can search, preview, and download
themes directly. Theme extensions are `.vsix` archives (zip) containing
a `package.json` with `contributes.themes` entries pointing to theme
JSON files. The app extracts both the `colors` section (workbench
chrome) and the `tokenColors` section (syntax highlighting).

**Why VS Code theme format**: The format is simple JSON, well-documented,
and backed by the largest theme ecosystem in existence. Adopting it
gives Rove access to thousands of themes without designing a bespoke
format or building a theme editor. The workbench token namespace
(`activityBar.background`, `sideBar.background`, `panel.background`,
`statusBar.background`, etc.) maps directly to Rove's VS Code-style
layout (§spec:ui-layout).

**Token mapping**: Only ~20–30 VS Code workbench tokens map to Rove's
UI areas. Unmapped tokens are ignored. The mapping is explicit — a flat
`Map<String, void Function(Color)>` — not a generic reflection-based
system.

#### Token Semantics: Null and Alpha

VS Code's color registry treats most workbench border tokens as
explicitly nullable. `activityBar.border` and `sideBar.border`
default to `null` in dark and light themes; `panel.border` defaults
to a translucent grey (`#808080` at 35% alpha). Themes override,
omit (inheriting the registry default), or explicitly set a token
to `null`. The canonical defaults live in
`src/vs/workbench/common/theme.ts` in the upstream VS Code repository.

**Null propagation**. When a token resolves to `null` — because the
theme omits it and the registry default is `null`, or because the
theme sets it to `null` explicitly — the `WorkbenchTheme` field is
`null`, and the widget that consumes it skips painting entirely.
This differs from semantic fallback chains (e.g.
`tab.activeForeground → foreground`), which resolve to a concrete
color mid-chain; null propagation applies only at the leaves of the
fallback chain, where the registry itself defines the value as
absent.

**Alpha preservation**. Color tokens expressed as `#RRGGBBAA` retain
their alpha channel from parse through paint. Chrome widgets pass
the translucent color to the rasterizer and let the compositor blend
it against the underlying surface. The loader does not pre-multiply
alpha into an opaque color at theme-load time.

**Why null means skip, not fall back**. Modern VS Code themes —
Dark+, Light+, Dark Modern — rely on pane-background contrast alone
to demarcate adjacent regions and deliberately omit border tokens
where the backgrounds already carry the separation. A fallback to a
neighboring border color (e.g.
`activityBar.border → panel.border`) over-asserts the boundary and
produces flat grey hairlines where the upstream design shows none.
Preserving `null` through to the widget consumer is the only way to
render these themes faithfully.

**Why alpha matters**. The `panel.border` in every modern VS Code
theme is a translucent grey chosen so the separator blends with
whatever sits beneath — the editor background above the panel,
different workbench backgrounds around the edges. Opaque coercion
at theme-load time flattens the intended effect into a solid line
that does not adapt to the underlying surface.

**High-contrast themes are out of scope** for initial support. VS
Code's registry falls back to `contrastBorder` for `hcDark` and
`hcLight` base types, forcing a visible border where standard
themes omit one. The system does not currently ship or parse
`hc-black` / `hc-white` themes; adding support is a future
accessibility workstream and inherits the same upstream semantics
described above.

#### Syntax Token Colors

The theme loader also parses the `tokenColors` array from VS Code theme
JSON. Each entry maps a TextMate scope selector to foreground color and
font style (bold, italic, underline, strikethrough — combinable).

The system resolves styles using VS Code's prefix-matching algorithm:
a rule for `keyword` matches `keyword.control`, and a more specific
rule for `keyword.control` wins. When multiple rules match, each style
property (foreground, fontStyle) resolves independently from whichever
rule is most specific for that property.

The result is a `TokenTheme` that resolves a TextMate scope string to
a `TokenStyle` (foreground `Color`, bold, italic, underline flags).
Widgets that display syntax-highlighted text query `TokenTheme` by
scope name. The `TokenTheme` is part of `RoveColorTheme` and changes
when the color theme changes.

**Why TextMate scopes, not a custom token system**: VS Code's
`tokenColors` use TextMate scope naming conventions — a de facto
standard with thousands of themes already defining colors for scopes
like `keyword.control`, `comment`, `constant.numeric`, and
`variable.parameter`. By assigning standard TextMate scopes to G-code
tokens, every existing VS Code theme produces sensible syntax coloring
without any G-code-specific theme authoring.

#### G-Code Syntax Highlighting

G-code (grblHAL subset) is line-oriented with no nesting, no
expressions, and no macro sublanguage. A regex tokenizer in Dart
handles it completely — no grammar engine or external dependency
required.

The tokenizer splits each line into spans, each tagged with a TextMate
scope string. The scope assignments use well-known scopes that every
VS Code theme already styles:

| G-code token | TextMate scope | Rationale |
|---|---|---|
| G-commands (`G0`, `G1`, `G28`) | `keyword.control` | Motion commands are control flow |
| M-commands (`M3`, `M5`, `M30`) | `support.function` | Machine operations = built-in functions |
| Axis coords (`X`, `Y`, `Z`, `A`, `B`, `C` + value) | `variable.parameter` | Positional arguments to the command |
| Arc params (`I`, `J`, `K` + value) | `variable.other` | Secondary parameters |
| Feed rate (`F` + value) | `constant.other` | Distinct from speed — rate setting |
| Spindle speed (`S` + value) | `constant.numeric` | Numeric machine constant |
| Tool number (`T` + value) | `entity.name.tag` | Named identity — tool selection |
| Line number (`N` + value) | `comment` | Low-importance metadata |
| Numeric values (the value portion) | `constant.numeric` | Standard numeric literal |
| Comments (`;` to EOL, `(...)`) | `comment` | Universal comment scope |
| Program markers (`%`) | `meta.preprocessor` | File-level delimiters |

**Why these scopes**: Each mapping targets a scope in the "universal
set" — scopes defined by virtually every VS Code theme. This
guarantees reasonable coloring out of the box. G-code-specific
sub-scopes (e.g. `keyword.control.rapid.gcode`) would be more
precise but no existing theme would style them; prefix matching would
fall back to the parent scope anyway, adding indirection for zero
visual benefit.

**Why not TextMate grammar format**: The tokenizer is ~8 regex rules.
A `.tmLanguage.json` file would wrap the same regexes in JSON ceremony
and require a grammar engine dependency. The compatibility that matters
is the scope *names* (so themes apply correctly), not the grammar
*format* (which is just a way to define the tokenizer). The existing
`GCodeCommand.parse()` in `gcode_core` already demonstrates the
regex pattern (`([A-Z])([+-]?\d*\.?\d+)`); the syntax tokenizer
applies the same pattern but emits scope-tagged spans instead of
command objects.

**Integration with G-Code File View (§spec:gcode-file-view)**: The overlay widget
receives `List<TextSpan>` per line from the tokenizer, styled by
resolving each span's scope against the active `TokenTheme`. Font
style (bold/italic) from the theme applies in addition to color,
matching the user's VS Code experience.

#### Visualizer Theme

The visualizer theme carries CNC-domain-specific visual tokens that have
no VS Code equivalent:

- **G-code path colors**: per-`LineCategory` colors (rapid, linear,
  clockwise arc, counter-clockwise arc)
- **Axis colors**: X/Y/Z axis colors, with full-color and grayscale
  variants
- **Envelope colors**: work envelope, clearance volume, job envelope
  fill and edge colors with opacity
- **Line weights**: per-category line thicknesses (cutting, rapid, arc,
  axis, grid, boundary, wireframe, etc.)
- **Label styles**: axis labels, envelope labels, callout labels,
  POI labels — all derived from the color theme's base font and
  foreground colors for consistency
- **Machine status colors**: per-`MachineStatus` colors derived from
  the active `StatusColorSpec` (§spec:status-indicator-colors), adjusted for contrast against
  the color theme's status bar background
- **Theme variants**: classic, high-contrast, and colorblind-safe
  palettes for G-code paths and axes

The visualizer theme is a separate `ThemeExtension<RoveVisualizerTheme>`
so it can vary independently of the color theme. A dark color theme
with a classic visualizer theme is a different combination than a dark
color theme with a colorblind-safe visualizer theme.

A change of visualizer theme shall reach every part of the 3D view at
once. The renderer re-resolves the colors of what it draws. Labels are
sized in the theme's text styles, so every scene category that holds a
memo shall key it by the theme, and a new theme composes each labelled
category again (§spec:memoized-derivations). The viewport overlays
follow the theme their provider holds.

**Why separate from color theme**: Color themes are a commodity —
thousands exist, users have strong preferences, and the tokens are
generic UI chrome. Visualizer themes are domain-specific, small in
number (3 variants initially), and tightly coupled to CNC semantics.
Mixing them in one extension would mean every color theme must also
specify G-code path colors, which is nonsensical for a theme designed
for a text editor.

#### Text Styles

Text styles derive from two sources:

- **Font family**: the color theme's base font (Inconsolata via
  `google_fonts` by default). All semantic text styles use the same
  family.
- **Semantic text style tokens**: named `TextStyle` values for each
  UI role (section title, label, body, caption, small, status bar,
  log line, button, sidebar heading). Widgets reference semantic
  names — never raw `fontSize` or `fontWeight`. Missing semantic
  variants are added to the theme, not worked around at the call site
  with `.copyWith(fontSize: ...)`.
- **Font sizes and weights**: defined as part of the `RoveColorTheme`,
  varying with the color theme (a compact theme might use smaller base
  sizes).

#### Layout Tokens

`WorkbenchLayoutConstants` (in `workbench_shell`) carries geometry
values that stay constant regardless of which color theme is active.
See §spec:layout-constants-consolidation for the consolidation rationale. Two token groups beyond
structural dimensions:

- **Spacing scale**: a base-4 progression for padding, margin, and gap
  values. Widgets reference named constants — never raw numeric
  literals. The scale:

  | Token | Value | Purpose |
  |---|---|---|
  | `spacingXxs` | 2 | Micro — label-value pairs, icon-label within one unit |
  | `spacingXs` | 4 | Tight — compound widget interiors, badge padding |
  | `spacingSm` | 8 | Standard — gap between related items, subsection gap |
  | `spacingMd` | 12 | Section interior — container padding, label-to-input |
  | `spacingLg` | 16 | Content — major group separator, container edges |
  | `spacingXl` | 24 | Section break — top-level sidebar section boundaries |

- **Icon sizes**: named constants for icon dimensions. Widgets
  reference semantic sizes — never raw numeric icon size arguments.

  | Token | Value | Purpose |
  |---|---|---|
  | `iconXs` | 12 | Status indicators, log panel badges |
  | `iconSm` | 14 | Inline status icons |
  | `iconMd` | 16 | Standard toolbar/list icons |
  | `iconLg` | 20 | Emphasized actions, settings |
  | `iconXl` | 24 | Activity bar icons |
  | `iconXxl` | 48 | Overlay/modal icons (feed hold) |

- **Border radius**: `containerRadius` (4px) applies to all rounded
  containers. Widgets that need different radii define additional named
  constants — never raw `BorderRadius.circular(N)`.

**Why named spacing, not a function**: A `spacing(int level)` function
invites arbitrary levels (`spacing(3)`, `spacing(7)`) that defeat the
purpose of a constrained scale. Named constants enforce the vocabulary.

#### Semantic Color Modifiers

Some UI states need a theme color at reduced opacity — disabled
controls, subtle backgrounds, muted text. These are pre-mixed as
named `Color` properties on `RoveColorTheme`, not computed at call
sites with `.withValues(alpha: ...)`.

Each semantic modifier combines a base color with a purpose:

| Modifier pattern | Alpha | Purpose |
|---|---|---|
| `*Subtle` | 0.1 | Selection/focus highlight, hover feedback |
| `*Badge` | 0.2 | Status badge/label background |
| `*Muted` | 0.3 | Disabled control, subtle border |
| `*Secondary` | 0.5 | De-emphasized text, placeholder icons |
| `*Prominent` | 0.8 | Enabled/active state, near-full |

Example tokens: `focusBorderSubtle` (0.1), `descriptionMuted` (0.3),
`descriptionSecondary` (0.5), `focusBorderProminent` (0.8),
`errorBorderMuted` (0.3), `warningBackgroundSubtle` (0.1).

**Why pre-mixed**: `.withValues(alpha: 0.3)` at the call site couples
the widget to the opacity value, making global adjustments impossible.
Pre-mixed tokens let the theme control the exact blend per variant.

#### Structural Transparency

`Colors.transparent` used for structural layout purposes (hit test
area enlargement, conditional border visibility, Material divider
suppression) remains inline with a comment explaining the structural
role. These are not cosmetic — they control layout mechanics, not
visual appearance. A semantic token like `hitTestAreaColor` may be
added later if needed for visual debugging.

#### Migration from Statics

`VSCodeTheme` static constants and `VisualizerTheme` static constants
are superseded by `RoveColorTheme` and `RoveVisualizerTheme` tokens.
Widgets that reference `VSCodeTheme.*` or bare `Colors.*` are migrated
to `Theme.of(context).extension<RoveColorTheme>()!`. `VisualizerTheme`
constants that alias `SceneLayoutConstants` are removed — callers
reference `SceneLayoutConstants` directly for geometry, and
`RoveVisualizerTheme` for visual properties.
`ConnectionStatusInfo.statusColor` (string getter returning color names
in the application layer) is removed — color selection is view logic.

### G-Code Inlay Hints §spec:gcode-inlay-hints

*Status: complete*

The system renders virtual inline annotations after each G-code line,
translating commands into human-readable notation without modifying
the file. Modeled on VS Code's inlay hint API — display-only text
that visually recedes via `comment` scope styling (§spec:theming).

**Why**: A bare `X10 Y20` conveys nothing without knowing the active
motion mode, feed rate, and unit system. Annotations surface the
effective command (including implied modal state) so operators can
read a program without cross-referencing a manual.

**Design decisions**:

- Annotations reflect the **effective command** — implied modal
  prefix `(G1)`, active feed rate, active spindle speed — not just
  the literal text.
- Two formatter implementations (pseudocode, natural language) share
  a common interface. Separate classes, not conditional flags —
  each is ~100 lines and independently testable.
- Three familiarity tiers (Common, Moderate, Rare) with a user
  visibility threshold. Annotations appear for commands at the
  selected tier and above. Composes with annotation style.
- `GCodeModalState` (`gcode_core`) tracks modal groups offline from
  the file alone — inlay hints work during file browsing, not just
  execution. Per-line snapshots precomputed at file load time.
- Does not track coordinate system (G54–G59) — the operator sets
  WCS as a setup step; the visualizer renders relative to the
  active WCO (§spec:coordinate-system).
- Settings: annotation style (default: Pseudocode), visibility
  threshold (default: All). Defaults favor novice (§spec:target-users, Brenda).

### UI Rendering Performance §spec:ui-rendering-performance

*Status: complete*

Widget `build()` methods in the overlay and DRO hot paths are
allocation-free for data that does not change between frames. This
section applies the invariant-work rule of §spec:frame-budget to
widget builds.

**Why**: During program execution, `currentLineIndex` updates at the
real-time report rate (~10 Hz default, configurable up to 125 Hz).
Each update triggers overlay rebuilds. Without caching, per-frame
allocations (modal snapshots, theme lookups, syntax spans) produce
GC pressure that causes frame drops on modest hardware.

**Design decisions**:

- Modal state snapshots computed once on file selection in
  `FileManagementBloc`, stored on `FileManagementState`. Widgets
  read the cached list — zero per-frame allocations.
- Theme extension lookups hoisted to one call per `build()`.
  Resolved `RoveColorTheme` passed to helpers by value.
- Syntax spans cached by `GCodeSyntaxSpanCache` keyed on line text.
  Tokenization and scope resolution run once per unique line;
  `baseStyle` applied per frame. Cache invalidates on theme change.
- Backend theme pushes guarded by `identical()` on the
  `RoveVisualizerTheme` reference. `didChangeDependencies()` skips
  serialization when the theme has not changed.

### Console §spec:console

*Status: in progress*

The console is a REPL-style panel in the bottom tab area. It provides
direct command access to the grblHAL controller — G-code, `$` system
commands, and real-time commands.

**Layout**: The console renders as a unified scrollback buffer with
an inline input prompt, modeled on a terminal REPL rather than a
chat-style input bar:

- **Scrollback** — message history (sent commands and controller
  responses), coalesced when repeated
- **Separator** — box-drawing or em-dash characters spanning the
  panel width
- **Input line** — inline prompt, auto-wrapping for long commands;
  Enter submits
- **Separator**
- **Status bar** — console-specific context (e.g. "Tool state —
  commands queued until tool change completes")

The input prompt is part of the scrollback view, not a separate
widget. New messages insert above the upper separator; the prompt
stays pinned at the bottom.

**Why inline prompt**: A separate `TextField` + `ElevatedButton`
input bar wastes vertical space and visually disconnects the command
from its response. An inline prompt co-locates input and output in
a single stream, matching operator expectations from terminal tools.

**Sticky command headers**: The scrollback uses `repl_view` (§spec:scroll-widget-packages),
which layers a two-level REPL hierarchy on top of
`sticky_hierarchical_scroll`. Outbound commands (sent to the
controller) are inputs (`ConsoleEntry.isInput` true) and become
sticky section headers. Inbound responses are leaves within the
surrounding input's scope. The most recent outbound command pins
to the top of the viewport as the operator scrolls, showing which
command produced the visible responses. Matches VS Code terminal
section behavior. Rove's `ConsoleMessage` reaches `ReplView` through
a thin adapter in `rove_ui` — the interface stays Flutter-free so
`cnc_machine_domain` does not depend on a widget package.

**Message origin**: Outbound messages carry an origin: *user* (typed
in the MDI prompt) or *system* (sent by the application — connection
initialization queries, state refresh after MDI commands, probe
routines). Both origins are structurally identical: level 0 sticky
headers that scope subsequent inbound responses. The distinction is
visual only — user-initiated commands render in the accent color;
system-initiated commands render muted with a prefix (e.g. `[sys]`)
to indicate the application sent them on the operator's behalf.

**Why uniform structure**: System-initiated outbound could be
rendered as level 1 leaves to avoid "polluting" sticky headers. But
leaves don't close the preceding command's sticky scope — so a user
command would remain sticky through hundreds of system-initiated
responses (e.g. after a reconnect), misleadingly attributing them
to the user's command. Making all outbound level 0 keeps the scope
rule simple (outbound opens, next outbound closes) and avoids a
class of scope-management edge cases.

**Availability gating**: The console requires a WebSocket connection
and the operator-input capability (`canMdi`, §spec:machine-state-abstraction).
When disconnected, the input is disabled and the connection indicator
shows red. When connected but the active backend cannot accept operator
input, the input is disabled with a busy hint. Availability is
capability-driven; the console never inspects backend or task mode
directly (§spec:mdi-console).

**Why capability, not machine state**: each backend advertises `canMdi`
where operator input is meaningful — grbl whenever not command-blocked
(it buffers text into its RX in Idle, Run, Hold, Jog, and Tool, so the
console stays the operator's escape hatch across those states), and
withholds it in Alarm, Door, Sleep, and Homing where no parser accepts
text; LinuxCNC only when on, enabled, homed, and idle, because MDI runs
through the interpreter. During states like Tool (M6), grbl queues
commands silently until the parser frees; the console-specific status
bar surfaces this context.

**Message coalescing**: Repeated identical responses (e.g. `ok`,
periodic status) coalesce into a single line with a count badge,
preventing scrollback flood during streaming.

---

### Live Introspection §spec:live-introspection

*Status: complete*

The operator can inspect the controller's raw signal layer — every
pin, signal, and I/O port with its current value — without leaving
Rove or dropping to a native tool (AXIS's HAL Show/HAL Meter, a
grblHAL terminal). This is the diagnostic counterpart to the control
surface (§spec:linuxcnc-display-supplant): supplanting AXIS requires
pin visibility, not only the command setters.

**Where it lives — Status, not Configuration**: two axes describe a
machine data surface — *static vs live* and *curated vs raw*. The
axis that maps to a panel is static vs live. Configuration
(§spec:machine-definition-status-split) is the static, persistent, editable *setup*
— grblHAL `$` settings, LinuxCNC INI. Pin state is live, read-only
*observation* — status-shaped by definition. It belongs in the
machine-state surface (the Status panel), not Configuration; filing
live observation under setup misfiles data to dodge a layout problem.
The curated-vs-raw distinction (the small operator HUD vs the
thousand-row firehose) is information design *within* Status, not a
panel boundary: a **Pins & Signals** section, default-collapsed,
below the curated coords/safety/performance sections, in the same
`sticky_hierarchical_scroll` surface (§spec:scroll-widget-packages).

**Backend-neutral surface, asymmetric fill**: the surface is
controller-invariant — both backends populate it, so the tab set
never varies by controller (§spec:backend-seam). The data model is one
node:

| Field | Meaning |
|---|---|
| `name` | dotted path (`joint.0.pos-fb`, `aux.din.0`) — the tree is built client-side by splitting on `.` |
| `kind` | `pin` / `signal` / `param` — a HAL pin (a component terminal), a signal (the wire linking pins), or a parameter (a component knob, not wired). Carried explicitly from the bridge: it enumerates the three via separate `hal` getters, so the kind is known at the source and must not be re-inferred downstream from which other fields are present. grblHAL fills only `pin`. |
| `type` | `bit` / `float` / `s32` / `u32` / `analog` |
| `direction` | `in` / `out` / `io` / `unknown` |
| `value` | typed scalar, **nullable** — absent for static-identity rows that carry no live value |
| `group` | derived (dotted prefix, or function/port group) |

LinuxCNC fills it deep: the whole HAL graph — feedback, computed
internals, I/O — hundreds to low thousands of typed pins. grblHAL
fills it thin but real: limit/probe/door/e-stop/control inputs and
aux digital/analog ports. Thin is not empty — a grblHAL operator sees
live limit and probe state for homing diagnosis. Volume varying by
controller is consistent with any read-only surface (a clean repo's
problem list is short, not absent).

**Fidelity boundary (grblHAL)**: two sources fill grblHAL live values.
The streamed status report's triggered-input field (`Pn:`) is the
display-rate fast-path for the fixed inputs (limits, probe, e-stop,
controls, door). The `$pinstate` query supplies live state for every
pin the controller enumerates — homes, probe, limits, and dedicated
outputs (flood/mist/spindle), not only the aux ports — matched onto its
identity row by aux id (`P<n>`/`E<n>`) or by the role description
grblHAL shares between `$pins` and `$pinstate`. `$pinstate` is a queued
`$` command sharing the control channel, so the poll runs at a few Hz,
only while the section is visible, and pauses while a program streams
(`Run`); `Pn:` keeps the triggered inputs live through the pause. It is
tagged system-origin (§spec:grblhal-message-routing) so its replies do
not surface in the operator console. A pin no source covers (step
outputs, a pin `$pinstate` does not return) renders identity-only
(`value` null). LinuxCNC exposes every pin's live value uniformly; the
model carries the union.

**Row presentation — type and direction**: a Pins & Signals row shows
its value followed by its `type` and `direction` as a subdued trailing
annotation (secondary colour/weight). The operator reads what a signal
*is* — a `float in`, a `bit io` — without leaving the list. HAL exposes
no per-pin description at runtime (only owner / type / direction / value
/ name; prose descriptions live only in external component docs), so the
decoded type/direction is the only in-app meaning available, and it
doubles as a horizontal tracking aid across the key→value gap without
competing with the value. Curated coordinate / safety / performance rows
carry no type/direction and show none.

**Cadence — off the hot path**: the curated HUD rides the existing
display-rate status stream (§spec:bridge-daemon). The Pins & Signals
section does not. It refreshes the whole list with one bulk
enumeration at a slow rate (a few Hz) and only while visible; hidden
or collapsed means zero extra bridge traffic. On LinuxCNC each
enumeration takes the global HAL mutex once, so refreshing at the
display rate would add latency to every other HAL consumer — the slow
rate and visibility gate bound that cost to when the operator is
looking. That bulk enumeration carries the tree *structure* — names,
kinds, types, directions — and a baseline value for every row; the
values the operator explicitly chose to watch refresh at the display
rate on top of it (**Full-rate value sampling** below).

**Full-rate value sampling**: the pinned rows (§spec:pinned-status-items)
— the handful an operator lifts into the watch region during a job or
commissioning — refresh at the display rate (≈125 Hz) on the status
stream (§spec:bridge-daemon); the rest of the list refreshes only at the
slow bulk-walk rate. From the operator's view the values they chose to
watch are live, while the firehose they are scrolling is not and costs
nothing.

The bridge samples the pinned set **by name**: `hal.get_value(name)`
reads any node — pin, signal, or parameter — and the snapshot carries
the resulting `(name, value)` pairs. `get_value` is O(graph), a linear
scan of the HAL object list (~10.5 ns/object on the reference Atom
x6413E), so a watch list costs little — a measured **0.37–0.51 ms per
frame for a representative 20–30-item set** (≈5–6% of the frame, ~16 µs
/name) on the reference machine's live 1579-object graph. Graph size is
config-dependent — axis count, IO interface (Mesa hostmot2 vs EtherCAT),
and optional layers (halui) each move it — from a few hundred objects on
a lean stepper machine to low thousands on a multi-axis or EtherCAT-rich
one; the reference is mid-range (a 3-axis EtherCAT servo config, sized up
by CiA402 drives and halui, not by axis count). The cost scales with set
size and graph together: a 30-item list runs ≈2% of the frame on a lean
config, ≈6% at the reference, into low double digits (~12%) only on the
largest low-thousands graphs — within budget across the range, so this
path is robust to config size. Only the full viewport (≈100 rows, ~20%
of the frame) crosses into watcher territory (below). A watch list
changes rarely, so this is the whole mechanism: no per-frame setup, no
HAL wiring, and it covers every kind including parameters.

This is the same read pattern Axis's own HAL Show uses for its Watch
tab: `halshow.tcl` polls a user-curated subset one name at a time on a
timer (`hal getp`/`hal gets` per item, default 100 ms ≈ 10 Hz), watching
the same three kinds. Rove uses the same by-name read — the proven,
shipped LinuxCNC approach, not a novel mechanism — so it is at least at
HalShow's performance class for an equivalent list, and lighter per
refresh (HalShow re-queries each item's type every cycle; Rove fetches
type once with the structure). Rove refreshes faster (≈125 Hz) behind a
pinned, drag-reorder watch region rather than a Tk treeview, and serves
the list backend-neutrally rather than reusing AXIS's LinuxCNC-only
watch list.

*Scale-up, documented but not built — viewport-wide sampling.* Sampling
the whole visible viewport (≈100 rows, changing every scroll) would push
`get_value`'s per-name O(graph) cost past the frame budget — a measured
1.7 ms (21% of the frame) for 100 names on the reference 1579-object
graph, rising toward half the frame on larger configs, and holding the
global HAL mutex for each scan so adding servo-thread jitter. The escape is a
**watcher HAL component**: link the visible names into the component's
own input pins on viewport change (≈10 Hz), then read them via O(1)
`comp[pin]` shared-memory access each frame — flat ~0.12 ms per frame
for 100 names, graph-independent (measured, same Atom); the O(graph)
cost then survives only in the per-scroll link/unlink (≈2–11 ms against
a 100 ms budget at 10 Hz). It reads only through HAL signals, so
signal-backed pins get the fast path while parameters and unconnected
pins stay on the bulk walk. This is the large-N optimization; it is
unnecessary while only the explicit pinned set is sampled, and is not
built.

**Bridge integration**: introspection is a dedicated request/reply
(`hal_introspect`), not a field on the status snapshot — keeping the
hot snapshot frame lean (§spec:wire-protocol) and letting the two run
at different rates. The bridge reads HAL via the `linuxcnc`-provided
`hal` binding's bulk enumeration and transcribes verbatim;
interpretation (type/direction decoding, tree grouping) lives in the
Dart adapter, per the no-translation rule (§spec:backend-seam).

**Operator favorites**: the operator pins individual rows to a
curated region at the top of the Status panel — the watch list used
during LinuxCNC commissioning to keep a handful of signals in view
while the rest of the HAL graph scrolls away. The browsable list with
slow refresh is the prerequisite (one curates *from* it); the pinning
mechanism itself is general across the whole panel, not pin-specific,
and is specified in §spec:pinned-status-items. It is Rove's own
backend-neutral mechanism, not AXIS's controller-side watch list.

**Why not a new tab or sidebar**: a LinuxCNC-only "HAL Show" tab is
dead weight on grblHAL and breaks the controller-invariant tab set —
the property that makes the surface predictable. Folding pin state
into Configuration was rejected for the same reason it is
status-shaped, not setup. Riding the display-rate status stream with
the *whole* graph was rejected for HAL-mutex pressure and frame bloat —
only the bounded set the operator explicitly pins rides it, sampled by
name (**Full-rate value sampling**). Graph-wide value-pointer caching
stays rejected too: the bulk `hal` enumeration exposes no per-pin
pointer. A watcher component would instead buy an O(1) read by linking
pins into its own memory — affordable only because bounded, not
graph-wide — and is the documented scale-up for the whole viewport, not
a graph-wide cache. Reusing AXIS's
controller-side watch lists was rejected: they are LinuxCNC-only,
whereas the favorites mechanism must be backend-neutral.

---

### Editor-Derived Surfaces §spec:editor-derived-surfaces

*Status: complete*

Rove's bottom panels divide into two typographic families. The
structured-readout panels — MDI, Status, Configuration, Output —
present indented, tabular data operators read like editor text, and
render in the editor (monospace) font. Tasks is chrome: interactive
cards and buttons in the UI sans. Without a stated policy the monospace
was implicit — text rendered mono only where some style happened to
carry the editor family, and a label that merely inherited it flipped
to sans wherever it was reparented.

**Blanket the surface once, at the host**: each monospace panel applies
the editor text style to its whole content subtree at the single point
where the host registers panels (one mono flag per panel id; Tasks is
exempt). Every descendant inherits the editor family — labels, values,
incidental text — without restating it; per-row styles set only the
size, weight, and colour their role needs. This is the single source of
truth for "this panel is monospace." The DRO (§spec:digital-readout) is
the same kind of surface but renders in the visualizer overlay, outside
the panel host, so it declares the family once at its own root rather
than per numeric field.

**Why the blanket is not sufficient alone**: a `DefaultTextStyle` is
inherited, and inheritance is escapable — Flutter reparents widgets into
the app `Overlay` for drag proxies, dialogs, tooltips, and portals,
outside the surface's blanket, where text falls back to the Material
default sans. The pinned region's reorder drag
(§spec:pinned-status-items) is the worked example: a lifted row escapes
the blanket and must re-apply the editor style through a reorder proxy.
Value roles that must stay monospace wherever they render — numeric
values, log lines — therefore keep the editor family on the style itself
as a self-sufficient token, not relying on an ancestor. The blanket
guarantees surface-wide consistency for the long tail of inheriting
text; the explicit family on value roles guarantees escape robustness.
The two layers are complementary, not duplication — removing the
explicit family to "rely on the blanket" would reintroduce the
fall-back-to-sans bug the blanket cannot reach.

---

### Live Value Layout Stability §spec:live-value-layout-stability

*Status: not started*

A readout whose width follows its text makes the interface move for
reasons that carry no information: a status bar that grows when a rate
crosses from 99.9 to 100.0 draws the eye to nothing. The DRO
(§spec:digital-readout) already holds still. This section makes that a
property of every live number (§req:success-criteria, criterion 8).

**Rule**: a number that changes while displayed shall not change the
size or position of anything around it, including its own bounds.

**What a stable readout has**: each of these removes one source of
movement, and a readout needs all of them.

| Property | Movement it removes |
|---|---|
| Fixed-advance digits | A "1" being narrower than an "8" |
| A fixed number of decimal places | The value gaining or losing a digit after the point |
| A reserved width for the widest value in the readout's declared range | Crossing a digit-count boundary |
| A reserved position for the sign | A value passing through zero |
| The unit inside the reserved width | The unit shifting as the number grows |

**Declared range**: every live readout declares the range of values it
lays out for. **Why**: a reserved width needs a widest case, and stating
the range makes that case reviewable instead of implied by whatever
value appeared in testing.

**Out of range**: a value outside the declared range is shown in full,
and its readout may widen. A number is never truncated or abbreviated
to protect layout. **Why**: a wrong-looking layout is recoverable; a
position or rate with a digit missing is not.

**One component**: live numbers render through a single shared
component that takes the value, its format, and its declared range.
**Why**: the properties above are easy to get four-fifths right at each
call site, and the DRO's stability is the product of several fixes made
one at a time. A shared component makes the fifth property the default.

**Fixed-advance digits outside monospace surfaces**: chrome text uses
the interface sans, not the editor family
(§spec:editor-derived-surfaces), so fixed advance there comes from the
font's tabular figures, not from a monospace family. The component
carries that on its own style and does not inherit it. **Why**: tooltips
and other overlays render outside a surface's inherited text style, the
same escape §spec:editor-derived-surfaces records for the editor
family.

**Verification**: for each live readout, a widget test renders the
narrowest and the widest value in its declared range, and a value of
each sign where the range has both, and asserts that the readout's size
and its neighbors' positions are identical. The status bar and the DRO
are the reference surfaces.

**Scope**: numbers. State words, units that change, and icons that
appear while displayed are held to the same standard as a goal, without
a test requirement (§req:quality-attributes).

**Alternatives rejected**:

- *The editor family for all chrome.* It fixes digit advance, but the
  chrome's sans is a deliberate distinction between chrome and
  editor-derived surfaces, and a monospace family alone does not stop a
  digit-count change from widening the text.
- *A fixed-width box at each call site.* It works until a format
  changes and the box does not, which is how readouts drifted out of
  compliance.

### Performance Indicator §spec:performance-indicator

*Status: complete*

The status bar's performance item showed every figure all the time.
On a healthy system those figures are noise, and on a degraded one they
give no direction: the operator sees numbers but not which one matters.
The indicator shows only as much as the operator needs to act
(§req:success-criteria, criterion 9).

**Level**: the indicator's level is the worst of the frame-rate level
and the link level (§spec:link-quality).

**No machine connected**: the link takes no part in the level, and no
link figure appears in the status bar or the hover. Whether a machine
is connected is the session's connection phase
(§spec:connection-lifecycle), not whether reports are arriving. **Why**:
with no link there is nothing to measure, and a rate of zero is the
expected state, not a poor one. Deciding from arrivals instead would
score a link that has just dropped as poor, and show the operator a red
indicator and a zero they can do nothing with, when the connection
status beside it already says the machine is gone.

**A new link starts at its target rate**: when a link opens, its rate
reads as the backend's target until it has been open for one
measurement window. **Why**: a rate cannot be measured until reports
have arrived, and a link that climbs from zero reads as poor through
every connect. A link still silent after one window is measured as it
is, so the benefit of the doubt cannot hide a link that never reports.

**Disclosure by level**:

| Level | Status bar shows | Example |
|---|---|---|
| Healthy | The indicator alone | (gauge) |
| Degraded | The indicator and the one measure that set the level | (gauge) `Link 116 Hz` |
| Poor | The indicator, that measure, and what is wrong with it | (gauge) `Link 104 Hz · stalls 100 ms` |

**Which measure**: the one whose level is worst. When the link and the
frame rate are equally bad, the link is shown. **Why**: control
responsiveness outranks display smoothness (§req:quality-attributes).

**What is wrong**: for the link, the figure that set its level: the
99th-percentile gap as a stall length, or the answered fraction. For
the frame rate, the rate itself is the explanation and nothing is
added.

**Hover**: in every state, hovering the indicator shows the full
figures: frame rate, report rate, the median, 99th-percentile and
maximum report gap, and the answered fraction. **Why in every state**:
an operator checking a healthy link, or comparing before and after a
change, needs the figures without first degrading it.

**Readable without color**: the three levels differ in what the status
bar shows, not only in the indicator's color. No text is healthy, one
figure is degraded, and a figure with an explanation is poor. The
indicator keeps its existing glyph; the icon set has no variants of it
that could carry state (§req:constraints).

**Layout**: the figures in the status bar and in the hover are live
numbers and hold still while they change
(§spec:live-value-layout-stability). The item does change width when
the level changes, because it shows more or less. **Why that is
permitted**: a level change is information, and it is rate-limited by
the link level's own hold (§spec:link-quality), so it cannot flicker.

**Alternatives rejected**:

- *All figures always, laid out stably.* It fixes the movement and
  keeps the noise.
- *Color alone, with details only on hover.* A degraded state would
  then tell the operator that something is wrong but not what, and
  would rely on color to say even that.

### Pinned Status Items §spec:pinned-status-items

*Status: complete*

The Status panel renders one long flat hierarchical list
(§spec:scroll-widget-packages) — curated coordinates, performance,
and safety sections above the raw Pins & Signals section, which on
LinuxCNC alone is hundreds to low thousands of rows
(§spec:live-introspection). The handful of values an operator watches
during a job or commissioning — a feedback pin, an aux input, the
active work coordinate — are scattered through that list and scroll
out of view. The operator cannot keep their own working set in sight.

A **Pinned** region renders at the top of the Status panel, above the
hierarchical list, holding operator-selected rows in an order the
operator controls. When the operator has pinned nothing, the region
is absent (no empty placeholder).

**Pinnable scope — leaf rows only**: any data row (a `label: value`
leaf) is pinnable — a coordinate, a performance or safety value, a
pin or signal. Section headers are not pinnable. A section pin would
mean pinning its whole subtree as a group, and reordering nested
groups inside a flat region has no well-defined meaning; the operator
pins the specific values they watch, not branches. This keeps the
pinned region a flat, fully-reorderable list.

**Pin gesture — hover-revealed icon**: hovering a leaf row in the
main list reveals a pin icon in the row's left gutter; clicking it pins
the row. At rest the rows carry no extra chrome. The Status panel is
a pointer-driven desktop surface, so a hover affordance is
discoverable there without cluttering the dense list; this trades
away touch discoverability, accepted because pinning is a setup-time
curation action, not a shop-floor running control. The icon sits in the
left gutter, not the trailing edge, so it stays with the left-justified
content instead of stranded across the wide panel from its row.

**Pinned rows show live values**: a pinned row displays the same
`label: value` as its counterpart in the tree and updates with each
state tick. The pinned region is an additional view of existing rows,
not a snapshot.

**Pinned rows stay in the tree (duplicate, not move)**: a pinned leaf
also remains in its original hierarchical section. The pin is a
shortcut to a row, not a relocation of it; keeping the row in place
preserves its section context and avoids a row appearing to vanish
from where the operator expects it.

**Reorder and unpin**: the pinned region is manually reorderable —
each pinned row carries a drag handle, and dragging sets the order.
Each pinned row also carries an unpin affordance; unpinning removes
it from the region and returns its source row in the tree to the
hover-to-pin state. Order is the operator's manual arrangement, not
derived from the tree. The drag handle and unpin reveal on hover in the
row's left gutter — the drag leftmost, the unpin vertically aligned with
the tree's pin icon below; the tree reserves an empty leading slot so
keys align across both sections. Desktop-first, with touch left to a
later long-press affordance. A row lifted into the drag overlay keeps
the panel's editor font through a reorder proxy
(§spec:editor-derived-surfaces).

**Identity across rebuilds**: the flat list is rebuilt from controller
state every tick and its rows carry no stable identifier. A pin is
keyed by the leaf's breadcrumb path — section ancestry plus label (for
Pins & Signals, the dotted pin name) — so it survives the rebuild and
re-resolves by key. A pin whose source is absent from the current
snapshot renders identity-only (value `—`) and holds its slot,
refilling when the source returns, rather than disappearing and losing
the operator's arrangement.

**Qualified labels**: a pinned row is labelled by its qualified path —
the breadcrumb minus the top-level panel category, rejoined with dots,
so a HAL pin reads as its canonical `axis.x.pos-cmd` — not the bare
leaf. Same-named leaves under different parents (`axis.x.pos-cmd` vs
`axis.y.pos-cmd`) would otherwise collapse to an indistinguishable
`pos-cmd` in the flat region. The full breadcrumb key remains the
stable identity.

**Row layout — measured key column, full-width hover**: the Status list
is left-justified. Each row places its leading affordance gutter, then
the key in a column padded to the longest key across both the tree and
the pinned region, then the value immediately after — so values land in
one aligned column close to their keys instead of floating at the wide
panel's far edge. The column is measured by character count because the
panel is monospace (§spec:editor-derived-surfaces); the space left of the
value is ragged (bounded by the longest key), accepted as the cost of a
single aligned column shared by both sections. Pinning a longer-named
signal nudges the column — the consequence of measuring across both.
Hovering a row paints a full-width highlight (VS Code's
`list.hoverBackground`) so the eye tracks a wide key→value row; the same
hover reveals the row's affordances. Right-aligning the value to the
panel edge (the original layout) was rejected: the gap was too wide to
associate value with key, and it stranded the affordance far from the
content.

**Persistence — per controller profile**: the ordered list of pin keys
persists per controller profile (keyed by the active profile name) and
survives restart, reusing the app-preferences store
(§spec:machine-definition-status-split provides profile identity).
Per-profile because pin keys name machine-specific signals; a global
set would surface pins that exist on one machine and not another.
Session-only was rejected — the operator would re-pin every launch,
defeating a curation feature.

**Why native reordering, not the sticky-scroll widget**: the pinned
region is a flat, non-hierarchical list with drag-to-reorder and no
sticky headers — Flutter's `ReorderableListView` covers it directly
(already used for the settings destination list). The hierarchical
sticky-scroll widget (§spec:scroll-widget-packages) models scope
nesting and pinned breadcrumb headers, a different concern; bending it
to a flat reorderable region would add machinery for behavior the
framework already provides.

**Deferred — seeded defaults**: pre-populating the pinned region with
backend-appropriate defaults (the earlier recorded intent) is dropped
from this scope. The operator curates manually; seeding a default
working set is speculative until a commissioning workflow shows which
pins every machine of a backend should watch. Revisit when that
workflow exists.

---

### Program Navigation §spec:program-navigation

*Status: in progress*

During job execution, the operator's primary question is not "what
G-code line am I on?" but "when do I need to do something?" The
program navigation panel answers this by restructuring the G-code
view around operator intervention points — tool changes, pauses,
and program end — with estimated time to each.

**Metaphor**: Vehicle turn-by-turn navigation. The driver sees the
current road segment, the next maneuver with distance/time, and
total trip ETA. The CNC operator sees the current tool section, the
next intervention with estimated time, and job completion ETA.

**Layout**: The program navigation panel occupies the full left edge
of the 3D visualizer overlay, replacing the current lower-left
G-code overlay position. The DRO relocates to the top-right of the
visualizer. This gives navigation the vertical space it needs for
tool section hierarchy while keeping the DRO visible.

```text
┌─────────────────────────────────────────────────────────┐
│ [Program Navigation]              [DRO - top right]     │
│                                   X:  120.450           │
│ T1 (1/4" endmill)                 Y:   45.200           │
│  44   G0 Z25         ; rapid      Z:   -3.500           │
│  45   ; roughing pass             F: 1,000 mm/min       │
│  46 > G1 X50 F1000   ; linear     S: 18,000 RPM         │
│  47   G1 Y30         ; linear                           │
│  48   ...                                               │
│  ▸ 847 more lines                                       │
│  ⏱ next: tool change in ~9 min                          │
│ ─────────────────────                                   │
│ T2 (1/8" endmill)                                       │
│  M6 T2 — tool change to tool 2                          │
│  ... 423 lines                                          │
│  ⏱ ~14 min                                              │
│ ─────────────────────                                   │
│ T3 (V-bit)                                              │
│  M6 T3 — tool change to tool 3                          │
│  ... 212 lines                                          │
│                                                         │
│ ⏱ complete at ~6:12 PM (42 min total)                   │
│                                    [3D Visualizer]      │
└─────────────────────────────────────────────────────────┘
```

**Tool sections**: The program is segmented into tool sections at
parse time. A tool section spans from program start (or an M6) to
the next M6 (or program end). Each section is a sticky header group
in the `sticky_hierarchical_scroll` widget (§spec:scroll-widget-packages). The current
tool's header pins to the top; its G-code lines scroll beneath it.
Subsequent tool sections are visible below the current section,
collapsed to header + summary.

**Section headers**: Each tool section header shows the tool number
and, when available, the tool description from the machine profile
or G-code comments (e.g. `T1 (1/4" endmill)`). If the program
uses the same tool consecutively (e.g. `T2 → T2`), the header
indicates the tool change will be skipped by the controller.

**Intervention points**: M6 tool changes, M0/M1 pauses, and
program end are intervention points — moments the operator must
act. Each intervention point appears as a distinct marker in the
navigation with estimated time-to-arrival.

**Time estimation**: Cumulative time per G-code line is already
computed during toolpath parsing for the execution cursor (§spec:machine-aware-toolpath-visualization).
Time-to-next-intervention is the difference between the current
line's cumulative time and the next intervention point's cumulative
time. Total job time and absolute completion time (wall clock)
derive from the same data. During execution, elapsed time refines
the estimate — if the job is running 10% slower than estimated
(due to feed overrides, acceleration limits), the ETA adjusts.

**Why not a separate sidebar**: The navigation panel is a heads-up
display, not a reference document. It co-locates with the 3D
visualization because the operator watches both simultaneously —
the toolpath cursor and the navigation countdown serve the same
situational awareness need. Relegating navigation to a sidebar
tab would force the operator to switch context.

**Relationship to G-code file view (§spec:gcode-file-view)**: The program navigation
panel subsumes the current G-code overlay. The G-code lines within
each tool section use the same rendering: line numbers, syntax
highlighting, inlay hint annotations (§spec:gcode-inlay-hints), and POI markers
(§spec:gcode-points-of-interest). The navigation panel adds the hierarchical tool structure,
time estimation, and intervention awareness on top.

### User Tasks §spec:user-tasks

*Status: in progress*

The User Tasks panel is a bottom-panel tab displaying actionable items
the operator needs to address. It consumes `UserTasksCubit` (aggregated
from all subsystems) and `GuidanceCubit` (§spec:guidance) to determine panel
content and empty-state rendering.

**UserTask entity contract**: Every `UserTask` carries a
`defaultAction` (`UserTaskAction`, required) and zero or more
`additionalActions`. The constructor enforces this at compile time —
omitting `defaultAction` is a compile error. If a condition has no
operator action, it belongs in the status bar, not the UserTasks panel.
Task-specific structured data (line index, alarm code, filename,
violation counts) is carried as a typed `UserTaskPayload` variant
per factory, not as an untyped `Map<String, dynamic>` — see §spec:closed-set-value-typing.

**UserTask types**: The type determines visual styling and sort
priority:

| Type | Styling | Priority | Use |
|---|---|---|---|
| `error` | Red | 3 (highest) | Failures, alarms, broken state |
| `warning` | Yellow | 2 | Needs attention, not broken |
| `guidance` | Neutral (grey/white) | 1 | Readiness ladder steps — normal progression |
| `info` | Muted (info border/foreground) | 0 (lowest) | An event to review — acknowledge, no recovery path |

Error and warning types map to exceptional conditions requiring
recovery. Guidance maps to the readiness ladder (§spec:guidance) — normal
setup steps with an action button. Info is an attention event to
review ("here's what happened"), with acknowledge as its default
action. Status bar counts group guidance and info together.

**Panel states**: The panel has two visual modes:

1. **Has tasks**: Task list sorted by type priority (errors first,
   then warnings, then guidance, then info). Multiple errors/warnings may
   coexist. Exactly one guidance task appears at a time (enforced by
   `GuidanceCubit`). The "Ready to cut" guidance task (rung 10) is
   styled with green accent to signal successful ladder completion.
2. **Empty**: Centered pane with icon and message — similar to Slack's
   "You're all done" catch-up view. Shown when no tasks exist (active
   job running, or genuinely nothing pending).

**Task item layout**: Each task item shows a type-colored icon,
source label, title, description, and action buttons. When the
task carries a `UserTaskPayload`, the item renders the payload's
fields with variant-specific labels in a metadata block beneath
the description; tasks without a payload render no metadata
block. The default action renders as a primary button. Additional
actions render as secondary buttons. The default action is the
keyboard-accessible Enter target when the task has focus.

**Active job behavior**: During execution (rung 11), the guidance
cubit emits no UserTask. The panel shows the empty state. When
operator intervention is needed (tool change approaching, M0 pause),
the responsible subsystem emits a UserTask with an action (e.g.,
"Resume" for tool change). The panel switches from empty to showing
that task. When the operator resolves it, the task clears and the
panel returns to empty. This oscillation continues until job
completion.

**Conditions and events in the panel**: the panel is a projection
(§spec:derived-state, condition tasks and event tasks). `UserTasksCubit`
is a view model in `rove_presentation` that combines the condition
reporters with the unacknowledged attention events in the event journal
(§spec:event-journal). Each task reads as what it is.

- A condition task states a present condition in the present tense, and
  its reporter derives it from current facts, so it clears when the
  machine's state does. A task whose condition the controller's state
  contradicts, such as a homing timeout once the machine reports homed,
  is a defect in its derivation.
- An event task states what happened in the past tense, with the time it
  happened, and stays until the operator acknowledges it. It does not
  claim that its event's condition still holds.
- An event the operator need not act on goes to the journal alone, and
  reads in History and the log.

**Which events reach the panel**: an event is an attention event only
when it has a defined operator response, such as reviewing where a run
stopped, retrying a refused operation, or checking the workpiece after
an E-stop. An event without one goes to History alone. *Why*: a task
that asks nothing of the operator trains them to dismiss tasks unread,
and the one that matters is dismissed with the rest. Alarm management
calls this rationalization (ISA-18.2).

**Task content**:

- An event task shall name its cause and the evidence for it: the line,
  the controller's code and its meaning, the command refused.
- An event task shall offer the next step as an action where one exists,
  such as *Show line* or *Run from here*. *Run from here* is the
  explicit choice of a start line that §spec:derived-state requires.
- Repeats coalesce. Events of one kind and subject that the operator has
  not acknowledged show as one task with a count and the time of the
  latest, not as one task each. The count and the time take a line of
  their own, the same for every task type, and a repeat shall not change
  the task's title.
- A task shall not take focus or open a modal while a run is in
  progress, unless it reports a safety condition or a decision the run
  waits on, such as a tool change.

**Dismissal**: An operator dismisses a task to say "seen", not to say
the condition is gone. The task repository holds one dismissal rule for
every reporter, so a task behaves the same whichever subsystem reports
it (§spec:derived-state).

- Dismissing a task hides that occurrence of it. An occurrence is one
  task id with one content: the same condition with different content,
  such as a changed alarm code, is a different occurrence.
- A dismissed condition task shall return when its condition ends and
  holds again, when its content changes, and when a later connection
  becomes operational.
- A dismissed condition task shall stay hidden while its reporter derives
  the same occurrence again, however often the reporter recomputes.
- Dismissals are not persisted. A restart shows every condition that
  holds.
- An `error` task that describes a condition shall not be dismissible
  while the condition holds. Its actions resolve it; an alarm and a
  tool-change prompt are examples.
- Acknowledging an event task records the acknowledgement in the
  journal, and the task does not return. The event stays in History.

**Why in the repository, not in each reporter**: a reporter that
remembers what it last reported holds a second copy of the task list,
and each reporter then invents its own rule. One reporter re-reports a
dismissed task on its next input change, another on the next
acknowledged line, a third only on recurrence. The repository owns the
list, so it owns what "dismissed" means, and a reporter states only what
holds. **Why not persist**: a dismissal that outlives the session hides a
standing condition from the next operator at the machine.

**Source label**: Guidance tasks display "Guidance" as their source
(not "Session Readiness"). Error/warning tasks display their
originating subsystem name.

### Event Journal §spec:event-journal

*Status: in progress*

The event journal is the single entry point for operator events
(§spec:derived-state, projections and events). It owns the session's
events and the operator's acknowledgements of them, and every surface
that shows an event reads it from the journal.

- The journal shall be a state owner in `rove_application`. An owner, a
  use case or a backend publishes an event to it, and nothing else
  writes an event to a surface.
- An event shall be a value of a closed set of kinds
  (§spec:closed-set-value-typing). It carries its kind, its subject (a
  program, an axis, a setting, a link), its time, its severity, whether
  it is an attention event, and the evidence it states.
- The journal holds the running session's events and acknowledgements.
  Acknowledgements are not persisted, as task dismissals are not
  (§spec:user-tasks).

**Surfaces**: each surface reads the journal for one purpose.

| Surface | Purpose | Reads |
|---|---|---|
| Log (Output panel) | Diagnostics | Every event, as one log line, beside the app's other log records |
| History panel | What happened, for the operator | Every event |
| Tasks panel | What needs the operator now | Unacknowledged attention events, with the condition tasks (§spec:user-tasks) |
| Notification toast | Delivery to the operator's attention | Events marked for delivery; it holds no record of its own |
| Inline feedback | The answer to the gesture at that control | The outcome of the operator's gesture, until their next one at the control |
| Alert sound | Delivery while the window is not in front | Attention events, and the end of a run |

- A toast or an inline message shall not hold the only copy of an
  event. A failure shown in a toast is also an attention event.
- A toast shall carry a confirmation of the operator's own gesture or
  deliver an attention event. It shall not carry a failure alone,
  because it closes on a timer, and an operator watching the machine
  misses it.
- The log line for an event keeps stable wording and puts the kind, the
  subject and the evidence in fields.

**History panel**: a bottom-panel tab that lists the journal's events,
newest first, in the operator's words. Filters select Machine
(controller and link events), Run (run outcomes, holds, tool changes)
and Application (files, profiles, settings). An entry shows the time,
the event and its evidence, and offers the same next-step actions as
its event task. An acknowledged event stays in History.

*Why History beside Output, not one panel*: the log serves a reader who
searches it. Its lines name loggers and levels and include the app's
internals, so a filter by logger still shows internals. A History entry
is a sentence for the operator, with typed evidence and actions. One
panel serving both readers reads poorly to each.

*Why the journal is an owner, not a bus*: an event bus delivers to the
listeners present when it fires, so a panel that is not open misses the
event. The journal holds the event, so every surface reads it whenever
it is built, and the Tasks panel derives from it as from any owner.

### Widget Rebuild Scope §spec:widget-rebuild-scope

*Status: complete*

This section applies the invariant-work rule of §spec:frame-budget to
the widget tree.

**Why**: During program execution, machine coordinates and
performance metrics update at up to 125 Hz. The expensive factor
is not widget count but rebuild breadth — when a panel nests
several `BlocBuilder`s on hot blocs, any single emission rebuilds
the full subtree, dropping frames on modest hardware and wasting
CPU everywhere.

**Design decisions**:

- **Derived view-model cubits**: Hot panels consume a single
  read-only projection of their source blocs
  (`StatusBarViewCubit`, `DROViewCubit`, `RunJobViewCubit`,
  `MachineStatePanelCubit`) instead of composing multiple
  `BlocBuilder`s. Source blocs are not merged; the view-model
  cubit is a projection.
- **Leaf widget extraction with per-slice `BlocSelector`**: Each
  semantically independent section of a hot panel is its own
  `const`-constructor leaf widget with a `BlocSelector` that
  returns only the fields that leaf renders. Flutter's `==` on
  the selected slice suppresses rebuilds when unrelated fields
  change. Helper methods (`_buildX()`) cannot provide rebuild
  boundaries — only widgets can.
- **Provider scope narrowing**: Blocs are provided at the lowest
  common ancestor that consumes them. Feature blocs scope to
  their owning screen (homing / routes to `SessionInitialization`,
  override service to `RunJob`). Only app-wide concerns (theme,
  preferences) live at the root.
- **No side effects in `build()`**: Event dispatch, object
  creation (focus nodes, controllers), and subscription setup
  happen in `initState()` or listener/ticker callbacks — never
  during rebuild.
- **`RepaintBoundary` around the 3D renderer**: Status bar and
  sidebar paints do not force renderer repaints.

**Verify**: Sibling leaves within the status bar, DRO, and
run-job control panel retain element identity across emissions
that do not change their selected slice. See
`packages/rove_ui/test/widgets/rebuild_scope_test.dart`.

### Sidebar Section Context §spec:sidebar-section-context

*Status: in progress*

Problem: sidebar panels (Session, Files, Run Job, Settings) scrolled
section titles out of view when content exceeded the viewport. On a
narrow sidebar (300px default) with several sections, the operator lost
context — which section owns the visible controls? The same
spatial-context problem that sticky scroll solves in the Console
(§spec:console) and Machine State panels.

The `workbench_shell` view-stack (§spec:workbench-shell-ui-primitives)
resolves this structurally. Each activity-bar container declares an
ordered list of view descriptors, rendered as a fixed-height splitview:
every section is a pane with a pinned header band; the container
apportions height among the expanded panes and each pane body scrolls
internally within its allotment. A section header never scrolls away —
the spatial-context guarantee, owned by the shell.

**Why the shell's view-stack, not a Rove sliver sticky-header widget**:
the fix is generic app-shell chrome, not CNC-domain logic. Building it
in `rove_ui` (a `CustomScrollView` with `SliverPersistentHeader`
delegates) would duplicate, in the domain layer, behavior the chrome
package now owns — violating the chrome/domain seam
(§spec:workbench-shell-ui-primitives). Adopting the view container keeps
the seam intact and yields collapse, sash-resize, and header reorder for
free. Order and collapse state are not yet persisted across restarts;
the shell owns them per session.

**Rove pane breakdown** (one descriptor per pane; a multi-pane container
is collapsible and height-apportioned, so every pane fits on screen with
per-pane internal scroll rather than one deep sidebar scroll):

Per-activity pane breakdown (activity ordering and rationale:
§spec:activity-workflow):

- **Session Initialization** → Connection (device connection plus the
  capability-gated Machine Power subsection), Homing.
- **Workpiece Setup** → Manual Control (jog pad + Navigation), Probe,
  Work Coordinates. The jog pad stays slot-overridable with Navigation a
  sibling (§spec:extension-model).
- **Run Job** → Current Job (job card + read-only validation status),
  Job Controls (the validation-override toggle co-located with the
  execution buttons it gates), Runtime Overrides. The former pinned Feed
  Hold footer is removed: it duplicated the persistent visualizer
  feed-hold overlay (§spec:program-execution), now the single canonical
  start/pause/resume/confirm control.
- **App Settings** → Machine Profile, Application.
- **Job Explorer** → a single merged view (no container pane header); the
  folder-named header stays inside the reactive body because its title
  tracks `FileManagementState.directoryName`.

### Workbench Shell UI Primitives §spec:workbench-shell-ui-primitives

*Status: complete*

The workbench chrome (activity bar, sidebar, editor, bottom
panel, status bar, menu bar) and structural primitives
(`WorkbenchViewPane`, `WorkbenchViewContainer`, `WorkbenchSubsection`,
`WorkbenchCard`, `WorkbenchToggleCard`, `WorkbenchEmptyState`) live in the
`workbench_shell` package. Rove depends on `workbench_shell` for all
workbench chrome as a pub.dev hosted dependency
([pub.dev/packages/workbench_shell](https://pub.dev/packages/workbench_shell)),
tracked in §spec:package-structure.

The sidebar follows the VS Code **view-stack** model: a host supplies an
ordered list of typed view descriptors per activity-bar container (not a
free-form body widget), and the shell renders them as a collapsible,
height-apportioned pane stack with pinned headers, per-pane internal
scroll, sash resize, and header drag-reorder. Rove's sidebar pane
breakdown and the rationale for adopting the shell's view-stack over a
domain-side sticky-header widget live in §spec:sidebar-section-context.

The slot registry (`SlotId`, `SlotRegistry`, `SidebarSlot`,
`SidebarZone`) is **not** chrome — it is rove's open-core override
mechanism and lives in `rove_ui` (§spec:extension-model). The chrome's
own same-named slot types are hidden where `rove_ui` re-exports
`workbench_shell`.

Design intent, rationale, form-control re-promotion gate, and
observable behavior live in
the upstream `workbench_shell` package SPEC.

**Seam discipline (bidirectional).** The chrome/domain boundary
holds in both directions. `workbench_shell` imports nothing from
rove or any CNC package — now structurally guaranteed by the
repository boundary: rove symbols are unavailable to the standalone
package. Conversely, `rove_ui` implements no
generic app-shell chrome: it consumes every layout, panel, tab
strip, status bar, menu, theming token, and layout-geometry
constant from `workbench_shell`, adding only CNC-domain UI, the
`RoveDomainTheme` extension, and domain-specific layout tokens.
Generic widgets that could serve any application (form controls)
stay in `rove_ui` only under the explicit re-promotion gate
(package SPEC §spec:gcode-processing) — quarantined, not duplicated. **Why
bidirectional**: the import lint catches chrome→domain coupling but
not domain-side chrome accretion. Extracting `workbench_shell` to
its own repository (§spec:package-structure) makes the forward boundary physical —
rove symbols are simply unavailable to it, leak-proof rather than
lint-discouraged — and stating the inverse criterion keeps
domain-side drift reviewable.

**Rove-specific integration**:

- `rove_ui`'s theme construction site maps `RoveColorTheme` into
  `WorkbenchTheme` so a single theme switch updates chrome and
  domain widgets in the same frame.
- Form controls (text fields, dropdowns, toggles, action buttons)
  live in `rove_ui` per the re-promotion gate documented in the
  package SPEC §spec:gcode-processing.
- Rove's slot registry is rove-owned (`rove_ui`) and bound at each
  shell's composition root, not in `rove_application`
  (§spec:extension-model).

---

### Workbench Theme Ownership §spec:workbench-theme-ownership

*Status: complete*

Theme ownership splits along **chrome vs domain**.
`workbench_shell` owns chrome via `WorkbenchTheme` and the VS
Code theme loader; `rove_ui` owns domain via `RoveDomainTheme`.
Neither reads the other's tokens. The chrome also *applies* its
theme — see §spec:workbench-chrome-theme-application for the `applyWorkbenchChrome` compose-helper that
installs the chrome's Material theming onto a host's base
`ThemeData`, and §spec:workbench-chrome-vscode-button for the VS Code button taxonomy it themes
(`FilledButton` / `FilledButton.tonal` / `TextButton`).

Rationale (why ownership, not UI surface; HCT tonal resolution;
APCA rejection) lives in
the upstream `workbench_shell` package SPEC §spec:visualization.

**Rove-specific integration**: `RoveDomainTheme` declares domain
semantics as HCT tonal palettes resolved against
`WorkbenchTheme.surfaceTone` at read time. The 3D rendering
pipeline stays color-agnostic — HCT resolution happens at the
chrome edge, not inside the render pipeline. No widget in
`rove_ui` or `workbench_shell` reads `RoveColorTheme` directly.

### Icon System: Material Symbols §spec:icon-system

*Status: complete*

The system uses Material Symbols (`package:material_symbols_icons`) as
the sole icon font. Material Symbols expose four continuous
variable-font axes — weight, fill, grade, and optical size — that
Material Icons lack.

**Why migrate**: Material Icons render at a fixed weight 400. In the
IDE-style layout (§spec:ui-layout), weight-400 icons look heavy. VS Code's Codicon
renders at roughly weight 300; matching that density target required a
variable-font icon set. Variable weight also enables future hover/active
state feedback via weight shift.

Default axis values (set in `ThemeData.iconTheme`): weight 300, fill 0,
grade 0, optical size 24. Fill may shift to 1 for selected/active
affordances per widget. `LayoutConstants.icon*` size tokens (§spec:theming) are
unchanged.

All icon references use `Symbols.*_rounded` from the `symbols.dart`
barrel export. `grep -rn 'Icons\.' lib/ packages/ --include='*.dart'`
returns zero matches.

### Layout Constants Consolidation §spec:layout-constants-consolidation

*Status: complete*

`WorkbenchLayoutConstants` in `workbench_shell` is the single
authority for workbench geometry (structural dimensions, spacing,
icon sizes, container radius, button shape). `RoveLayoutConstants`
in `rove_ui` holds Rove-specific layout tokens: panel font metrics.

Rationale (why consolidation, why not theme-driven, why not a
shared `layout_tokens` package) lives in
the upstream `workbench_shell` package SPEC §spec:machine-control.

---

### Notification Center §spec:notification-center

*Status: complete*

`workbench_shell` owns the notification center; design intent,
dismissal policy, and observable behavior live in
the upstream `workbench_shell` package SPEC §spec:geometric-validation.

**Rove-specific integration**:

- A single `NotificationService` lives in the rove DI container
  and is surfaced to the widget tree at `AppIntegrationLayer` via
  `ChangeNotifierProvider<NotificationService>.value` — the
  service is a `ChangeNotifier` so the framework-provided
  `RepositoryProvider` (which asserts against Listenables)
  cannot host it.
- `VSCodeLayout` wraps `WorkbenchLayout` in `NotificationHost`,
  anchoring the toast stack bottom-right inside the workbench
  frame above every workbench surface but below platform modals.
- Every toast is a delivery of an event from the event journal
  (§spec:event-journal). A component publishes the event with
  `deliver` set, and `JournalDelivery` at `AppIntegrationLayer`
  shows it once, as it is published. Its severity is the event's
  task type for a failure, and `success` for an event that asks
  nothing, such as a profile saved, a route driven or log lines
  copied. A failure is an attention event, so its task stays after
  the toast closes.
- No other component calls `NotificationService.show`. The
  derived-state shape count holds that at zero
  (§spec:derived-state-ratchet).

**Why a Provider at the integration layer**: hosting the service
above `MultiRepositoryProvider` lets every descendant — sidebars,
panels, dialogs, transient overlays — reach the same instance
without threading the service through props. The shell-level
`NotificationHost` widget subscribes once, and `JournalDelivery`
is the one caller of `show`.

**Why every toast goes through the journal**: a toast closes on a
timer, so one that held the only copy of an event lost it. Published
first, the event stays in History and the log, and a failure stays a
task until the operator acknowledges it.

---

### Workbench Chrome Theme Application §spec:workbench-chrome-theme-application

*Status: complete*

`workbench_shell` does not merely expose chrome tokens — it
**applies** them. The public `applyWorkbenchChrome(base, chrome)`
helper composes the chrome's Material theming onto a host's base
`ThemeData`: it installs the `WorkbenchTheme` extension (replacing any
stale one, preserving the host's other extensions) and the VS Code
button themes carrying `WorkbenchLayoutConstants.buttonShape` (VS Code's
rectangular 4px corners, not Material 3's pill). Button theming is the
first Material surface owned; input decoration and others extend the
same helper later. `rove`'s `lib/app.dart` and the `workbench_shell`
example both build their `ThemeData` through it — the example renders
the themed buttons, making it a self-contained chrome review surface
runnable without a host.

§spec:workbench-chrome-vscode-button superseded this section's original `Elevated/Outlined/Text`
shape-only button themes: the helper now themes the flat
`FilledButton` / `FilledButton.tonal` / `TextButton` tiers (resting
fill plus shape). The compose-helper and shape-constant rationale below
stand.

**Why apply, not just expose**: a token the package only exposes
leaves every consumer to wire it into `ThemeData` themselves, so
adding `workbench_shell` yields Material 3 pill buttons until each
consumer re-plumbs each token, the example cannot demonstrate the
styling, and "ships VS-Code chrome" (§spec:package-structure) is false. One composable
call makes the chrome's value delivered, not latent.

**Why compose, not replace**: a host owns its color scheme,
brightness, and domain widget themes (`rove`'s `RoveDomainTheme`). A
helper returning a wholesale `ThemeData` would fight the host for
those decisions. Composing onto the host's base — preserving non-
`WorkbenchTheme` extensions — keeps the chrome's scope to chrome and
preserves the §spec:workbench-theme-ownership ownership split.

**Rejected — token-only package**: requiring each host (and the
example) to assemble its own button themes makes the package's
headline capability opt-in boilerplate, leaves the example unable to
review chrome, and perpetuates the false §spec:package-structure claim. The
compose-helper costs a small public API surface; the token-only
approach costs every consumer the same wiring forever.

This refines §spec:workbench-theme-ownership (the chrome owns *and applies* its theme) and
makes the §spec:package-structure "ships VS-Code-correct buttons" statement true.

---

### Workbench Chrome VS Code Button §spec:workbench-chrome-vscode-button

*Status: complete*

The workbench chrome owns the VS Code button look, not just its
corner radius. `applyWorkbenchChrome` themes Material 3's flat,
solid-fill button family to VS Code's three button tiers, all flat at
rest with `WorkbenchLayoutConstants.buttonShape` (4px) corners:

| Tier | Material widget | Resting fill / label |
|---|---|---|
| Primary | `FilledButton` | `buttonBackground` / `buttonForeground` |
| Secondary | `FilledButton.tonal` | `buttonSecondaryBackground` / `buttonSecondaryForeground` |
| Text / link | `TextButton` | `accentForeground` (link) |

All tiers are sized to VS Code's compact
`WorkbenchLayoutConstants.buttonHeight` (~32px — a little roomier than
VS Code's ~28px, since rove is far more button-heavy) with
`MaterialTapTargetSize.shrinkWrap` and the `buttonTextStyle` token, in
place of Material's 40px button in a 48px tap target.

The filled tiers pin elevation to 0 across every state. `FilledButton`'s
default 1dp hover elevation renders the button through a `PhysicalShape`,
which paints a transparent resting fill (the modern themes' secondary
background) as opaque black — a black flash on the un-hover elevation
animation. Flat-always removes it and matches VS Code, which never
elevates buttons. The hover/pressed state-layer *overlay* (the colour
highlight) is kept — not a pixel-perfect VS Code hover recreation.

`WorkbenchTheme` carries `buttonSecondaryBackground` /
`buttonSecondaryForeground`, resolved from `button.secondary*` with VS
Code's own registry fallbacks (`list.hoverBackground` and `foreground`)
when the theme omits them, plus `buttonBorder` from `button.border`
(transparent when absent). The helper applies `buttonBorder` as a
`BorderSide` on both filled tiers.

**Why model `button.border`**: modern themes (Dark Modern, Dark 2026)
set `button.secondaryBackground` to transparent and render the
secondary button as a bordered, transparent-at-rest control that fills
only on hover. A flat `FilledButton.tonal` with no border vanishes
against the surface in those themes. Modeling the border keeps the
secondary tier visible there while staying a no-op in older themes that
omit `button.border` (where the secondary tier is visible via its solid
`list.hoverBackground` fill).

`rove` uses the themed widgets directly, tiered by intent: primary
calls-to-action are `FilledButton`, secondary/cancel actions
`FilledButton.tonal`, inline/link actions `TextButton`. Semantic-status
fills (start accent, pause warning, stop error) remain set per call
site. The jog-control grid is also `FilledButton` — its press-and-hold
behaviour lives in a surrounding `Listener`, so the button widget is
incidental; it supplies its own selectable fill, border, and padding
through `jogButtonStyle` but inherits shape and flat (elevation-0)
rendering from the same `FilledButtonTheme` as every other button. No
`ElevatedButton` remains in the UI, so the chrome installs no
`elevatedButtonTheme` — one button widget, one theme, no parallel
styling to drift out of sync.

**Why drive both fills through color-scheme roles**: a single
`FilledButtonThemeData` styles both `FilledButton` and its `.tonal`
variant, so an explicit `backgroundColor` there collapses the two tiers
to one fill. The helper instead points the `primary` / `onPrimary`
roles at `button.background` (which `FilledButton` reads) and the
`secondaryContainer` / `onSecondaryContainer` roles at
`button.secondaryBackground` (which `FilledButton.tonal` reads); the
shared theme carries only the shape and size both tiers share. Driving
`primary` from the button accent also recolors other primary-keyed
Material controls (switches, sliders, focus rings) — the coherent
mapping for a VS Code chrome, where the button background is the editor
accent.

**Why `FilledButton`, not re-chromed `ElevatedButton`**: VS Code
buttons are flat. `FilledButton` is flat-by-default (0dp at rest,
solid fill); the only delta to VS Code is shape and resting colors.
`ElevatedButton` is elevated in every enabled state — flattening it
fights the widget across four states and still reads as the wrong
semantic widget. The three Material widgets map one-to-one to VS Code's
primary / secondary / text tiers.

**Why migrate `rove`, not dual-theme**: theming both `ElevatedButton`
and `FilledButton` leaves two spellings of the same button and an
ambiguous default — and a parallel theme that drifts out of sync (an
early cut left the jog grid on `ElevatedButton` with a shape-only
`elevatedButtonTheme`, which twice missed chrome updates: the 4px shape
and then the elevation-0 flattening). Canonicalizing on `FilledButton`
gives one button vocabulary and one theme; §spec:workbench-chrome-theme-application's `Elevated` and
`Outlined` button themes both retire.

The chrome also themes the single-select `SegmentedButton` used by the
jog selectors (§spec:jogging) via a `SegmentedButtonThemeData`, inheriting the
same 4px shape, compact `buttonHeight`, and `buttonTextStyle`. Its
selected segment fills with the **neutral** secondary token
(`button.secondaryBackground`), not the primary-action blue
(`button.background`): a selector marks "this option is chosen," which
must not compete with "this is the primary action." There is no
`DropdownButtonThemeData` in Material; `SegmentedButtonThemeData` is the
correct surface. Call sites set `showSelectedIcon: false` — the
checkmark is a widget property, not themeable — so the dense ladders
aren't crowded.

This supersedes §spec:workbench-chrome-theme-application's shape-only button theming. §spec:workbench-chrome-theme-application's shape
constant and compose-helper rationale stand.

---

### Action Button Semantic Roles §spec:action-button-semantic-roles

*Status: complete*

A button's fill encodes its **machine-safety class** — the consequence
of pressing it — not its visual prominence. `semanticButtonStyle` in
`rove_ui` maps each class to a `WorkbenchTheme` token; every action
button routes through it instead of setting fill colours per call site.
The helper is the rove-domain peer of `jogButtonStyle` (which delegates
to the attended-motion role): the role taxonomy is rove-domain, the
chrome owns only the tokens (§spec:workbench-chrome-vscode-button forward-seam).

| Class (`ButtonRole`) | Meaning | Token | Examples |
|---|---|---|---|
| `primaryAction` | dominant action that does **not** start machine motion | accent (`focusBorder`) | Connect, Browse Files, Create Profile |
| `unattendedMotion` | releases the machine into the loaded program's *unbounded* autonomous run — operator commits and steps away | caution fill (solid `warningForeground`) | Start/Resume Job, Confirm Tool Change |
| `repositionMotion` | a *bounded* autonomous reposition the operator watches to completion | caution outline (`warningForeground` border + label, neutral fill) | Home, named-destination routes |
| `attendedMotion` | moves the machine but stays within the tracking window or is hold-interlocked (§spec:jogging) | tonal accent fill (`focusBorderMuted`, no border) | jog direction pad, Probe canned cycle |
| `halt` | stops machine motion abruptly | error fill (`errorForeground`) | Stop |
| `pauseHold` | interrupts/holds motion, resumable | caution fill (solid `warningForeground`) | Pause, Feed Hold |
| `neutral` | selects, toggles, or manages the session; no direct motion | bordered neutral / `SegmentedButton` | distance & mode selectors, Disconnect, work-zero set |

**Why this axis (from §spec:jogging)**: §spec:jogging establishes ~5 s as the window in
which an operator can actively track a committed move. Motion expected
to run beyond it cannot assume active tracking, so its affordance must
demand attention. The class is discrete: a button either starts
autonomous motion or it does not. Within the autonomous band the
outline-vs-slab weight makes one coarse duration cut (bounded vs
unbounded, below); scaling caution *intensity* finely by the
already-computed estimated duration is a deferred refinement.

**Why machine-safety, not action-hierarchy**: the colour answers "what
does this do to the machine," the consequence the operator must not
misread. Which button is the obvious next step is carried by position
and context. So **Home Machine is caution, not primary-blue** — its
colour states that pressing it starts a homing cycle.

**One urgent red**: only the abrupt Stop is `halt` red — the single
unambiguous "stop now" on screen. The resumable Pause / Feed Hold is
`pauseHold` caution (amber), not red, so the one red stays meaningful;
and **Disconnect is neutral, not red** — colouring it as a halt would
train the operator to reach for disconnect as an emergency response,
when Stop (and the hardware E-stop, §spec:geometric-validation) is the correct affordance.

**Caution: outline vs slab (from §spec:jogging)**: amber is the safety hue for
autonomous motion, but autonomous motion is not one thing. §spec:jogging's
duration axis splits it: a *bounded* move the operator watches to
completion (a homing cycle, a rapid to a named destination) versus an
*unbounded* run the operator commits to and steps away from (the loaded
program, or releasing back into it after a tool change). The weight
encodes that difference. The unbounded commit — `unattendedMotion`,
`pauseHold` — wears the solid amber *slab*: it is the singular act-now
control in its context, so the slab never tiles into a wall. The
bounded reposition — `repositionMotion` — wears an amber *outline*:
these recur (Home plus every named-destination route), and a wall of
solid amber would out-shout the actual CTA, so the caution lives in the
border and label, not the fill. Same hue, two weights, grounded in the
same duration axis — and the two read as distinct where they share a
screen.

**Probe is attended motion, not autonomous**: on this machine class a
probe is a manual jog to a rough location plus a short canned cycle —
within the tracking window — so amber stays reserved for genuinely
autonomous extended motion.

**`attendedMotion` treatment**: a single tonal accent fill
(`focusBorderMuted`) with the normal foreground — no role-level border;
it inherits the chrome's neutral `buttonBorder` like every other filled
role. An earlier iteration paired a near-transparent fill
(`focusBorderSubtle`) with an accent border, which made it the only role
reading as *both* a visible tint and a border — stranded between the
filled and outlined families. A fill opaque enough to define its own
edge collapses that to one mechanism: a quiet filled action, below the
primary slab, with hover deepening through the shared state-layer
overlay.

**Status surfaces are not controls**: once `repositionMotion` adopts a
crisp colour-keyed outline, any passive status surface carrying the same
treatment (the validation banner, the job-status chip) reads as a
button. A surface that merely *states a condition* must stay visibly
passive — a soft colour tint with a soft border, never a button's crisp
full-opacity outline or fill — and the colored status surfaces share one
decoration recipe so their borders cannot drift. The status colour is a
theme token, never a raw literal.

### Task-Action Button Roles §spec:task-action-button-roles

*Status: complete*

A user-task card action button wears the §spec:action-button-semantic-roles `ButtonRole` of the action
it performs — so a task-card Start Job reads as the same amber caution
slab as the Run Job button, distinct from a Connect card's accent-blue
primary fill. The role resolves from the action's identity (`roleFor` in
`user_tasks.dart`), never from the card it sits in.

**Why role-by-identity, not by container**: §spec:action-button-semantic-roles makes a button's fill
encode the machine consequence of pressing it. A button that commits the
same action must read the same wherever it appears; a task card is a
location, not a new semantic. Resolving from identity is what restores
the safety signal — the old shared-container treatment rendered every
action identically, erasing it exactly where the operator is being guided
toward a motion command.

The resolver is colocated with the exhaustive dispatch switch the UI
already keys on the same identity, so styling and dispatch share one
source of truth, and the domain never learns about `ButtonRole`. An
action's role matches its usage elsewhere in the UI: Home (`$H`) is
`repositionMotion`; Unlock (`$X`) and soft reset carry no motion and
appear nowhere else as styled buttons, so they read `neutral`.

**Prominence by order, not styling**: a task's default (recommended)
action leads and additional actions follow. Recommendation is carried by
position, consistent with §spec:action-button-semantic-roles's "prominence is position, not colour" —
there is no separate default/additional button styling.

## Geometric Validation and Emergency Stop §spec:geometric-validation

*Status: in progress*

**Safety taxonomy**: The system's safety properties fall into four
categories, each owned by the mechanism best positioned to enforce it:

| Category | Mechanism | Owner | Example |
|---|---|---|---|
| Temporal | System lifecycle state machine | §spec:system-lifecycle `SystemLifecycleCubit` | Can't start job during alarm |
| Procedural | Feature-level FSMs | Feature BLoCs (jogging, execution, toolchange) | Toolchange steps must complete in order |
| Spatial | Geometric validation | This section (§spec:geometric-validation) | Toolpath exceeds machine envelope |
| Firmware | Real-time commands | grblHAL controller | Hardware E-stop halts motion |

Temporal safety — "what operations are valid right now" — is a property
of lifecycle state machine correctness (§spec:system-lifecycle). The lifecycle model
exposes phase and machine mode; feature BLoCs pattern-match on
`SystemLifecycleOperational` to gate activation (§spec:system-lifecycle predicate
ownership rule). Procedural safety — "these steps must happen in this
order" — is a property of feature-level FSMs that enforce transition
preconditions. Neither requires a separate safety layer; they fall out
of correct state machines.

This section owns the two categories that state machines cannot cover:
spatial validation (does the geometry fit?) and firmware-level emergency
stop (halt motion now, regardless of software state).

### Work Envelope Protection §spec:work-envelope-protection

*Status: in progress*

The system shall display the machine's work envelope as a 3D bounding
box in the visualizer. G-code programs shall be validated against the
work envelope before execution. Movements that would exceed machine
limits shall be rejected with a clear error message.

**Workpiece geometry model**: The system shall track workpiece setup
parameters in the current WCS: material top Z, material thickness, and
spoilboard surface Z (material top Z minus material thickness). These
values are operator-supplied during work zero setup. The spoilboard
surface defines the lower Z boundary for safe cutting — any toolpath
segment below this boundary risks spoilboard damage. The workpiece
geometry model is also consumed by the dynamic through-cut depth
correction preprocessor (see [§spec:through-cut-depth-correction]).

**Machine envelope**: The machine envelope shall be the MPos range the
controller's soft limits allow, derived from its settings as grblHAL's
`limits_set_work_envelope` (`machine_limits.c`) derives it. Without
force-origin (`$22` bit 3), every axis shall run from -travel to 0,
whichever way it homes (`$23`). With force-origin, an axis whose `$23`
bit is set shall run from 0 to +travel, and any other from -travel
to 0. Homing leaves an axis at its homed end: the top for an axis that
homes positive, the bottom for one whose `$23` bit is set. While hard
limits are on (`$21` bit 0), the pull-off (`$27`) shall come off the far
end, and off the homed end too without force-origin, for an axis a
homing cycle (`$44`–`$49`) homes. An axis no homing cycle homes shall
have no range, and the envelope shall be unknown while one of its axes
has none (`machine_limits.c`, `limits_set_homing_axes`). A setting the
controller has not reported counts as off. The jog clamp, the route
traversal height, pre-run validation, the scene's envelope, and the
effective envelope's Z (§spec:z-axis-reference-chain) read this one
range, and pre-run validation shall check again when the derived range
changes. It places machine positions only once the controller reports
the machine homed (§spec:jogging).

This derivation is grblHAL's. A controller that reports each axis's
soft-limit range itself shall have that range as the machine envelope,
with no derivation: on LinuxCNC it is each axis's `min_position_limit`
to `max_position_limit` from the status channel, scaled from machine
units to millimetres. The range may lie on either side of zero, so no
consumer shall assume the top of an axis is 0.

*Why*: a range fixed at -travel to 0 lies on the wrong side of zero for
a force-origin axis that homes negative, and with hard limits on, a
route at Z 0 crossed the soft limit by the pull-off. A LinuxCNC axis
configured from 0 to 300 would clamp jogs and validate programs against
-300 to 0.

**Effective envelope**: When WCS is established (WCO known), the
system computes the effective envelope — the available Z travel
relative to the workpiece (see [§spec:z-axis-reference-chain]). Available Z below WCS Z=0
is `max_travel − |WCO_Z|`. After a tool change with TLS, WCO
adjusts by the TLO differential and the effective envelope
recomputes. No absolute tool length is required. Boundary
classification uses the effective envelope for Z-axis checks because
it represents the actual cutting reach relative to the workpiece.

**Boundary classification**: The system shall classify each toolpath
segment against three Z boundaries in WCS:

| Boundary | Source | Violation Meaning |
|----------|--------|-------------------|
| Effective envelope Z-min | `$132` max travel − `\|WCO_Z\|` | Tool tip exceeds available Z travel |
| Machine envelope XY | `$130–$131` max travel + homing | Tool exceeds physical travel limits |
| Spoilboard surface Z | Workpiece setup (material top - thickness) | Tool will gouge spoilboard |

**AABB state styling**: The job envelope AABB shall carry visual state
reflecting the worst violation detected:

| AABB State | Condition | Visual |
|------------|-----------|--------|
| Valid | Toolpath fits within machine envelope, above spoilboard | Neutral wireframe |
| Warning | Toolpath approaches boundary (configurable margin) | Yellow wireframe |
| Violation | Toolpath exceeds machine envelope or crosses spoilboard | Red wireframe |

**Per-segment violation tinting**: When the per-vertex color pipeline
(see [§spec:visualization-package-structure]) is available, segments crossing the spoilboard boundary
or exceeding the machine envelope shall be tinted to identify the
specific violation locations. The AABB shows "there is a problem"; the
line tinting shows "here is where."

**Why spoilboard Z matters**: The most common CNC setup error is
incorrect work Z zero. The operator zeros Z on the material surface,
but if material thickness is wrong or the zero is off, the deepest cuts
gouge the spoilboard. Machine envelope checks alone cannot catch this —
the tool is within machine travel limits but below the material.

#### Segment Entry Violation

Boundary classification currently checks only the destination
endpoint of each segment. A segment whose start point is outside the
envelope but whose end point is inside is not flagged. This misses
the common case of a rapid traverse that begins outside the work
envelope and cuts across the boundary.

The system shall track entry/exit state along the path. When a
segment's start point lies outside a boundary, the full segment is
classified as violating that boundary — regardless of where the
endpoint falls. This ensures that any segment traversing a violation
zone is flagged, not just segments that terminate in one.

**Why entry tracking matters**: A rapid from outside the envelope to
inside the envelope physically traverses the out-of-bounds region.
Checking only the destination misses this — the operator sees no
warning for a move that could crash the machine at its starting end.

### Emergency Stop (Firmware Passthrough) §spec:emergency-stop

*Status: in progress*

The system sends a real-time E-stop command (`SoftResetCommand` or
`SafetyDoorCommand`, depending on configuration) and ceases sending
further commands. Delivery and recovery both ship — abort from a running
program (§spec:program-execution) and post-alarm recovery
(§spec:alarm-management, complete). What remains is reach: the command
is only ever offered from a running program or a raised alarm, so an
operator jogging or at an idle machine with queued motion has no stop
control (§road:global-stop-affordance).

Motion halt is enforced by the firmware, not the application — the app's
role is to deliver the command with minimal latency and then manage
recovery UX.

After an emergency stop, the system shall guide the user through a
recovery procedure with state validation before resuming operation. The
lifecycle model transitions to `Alarm` or `Door` mode; recovery actions
are gated by the lifecycle predicates in §spec:system-lifecycle.

### Pre-Run Validation §spec:pre-run-validation

*Status: in progress*

Before executing a G-code program, the system shall simulate the
toolpath and report: envelope violations, spoilboard boundary
violations, feed rate limit violations, implicit state assumptions,
and estimated run time. Validation consumes the workpiece geometry
model (see [§spec:work-envelope-protection]) and machine envelope limits to classify each
segment.

Every verdict shall name the program it was computed for. The program is
the whole value the selection holds: its name, path and bytes, and the
fields read with them (the checksum, the controller path). Any difference
makes another program, so the same path read again after an edit is
another program. The start gate shall refuse a selected program the
verdict does not name, which holds while the program is read and after a
read that fails. Reading a program shall clear the previous verdict and
its override at once. A program that cannot be read shall leave no
verdict, and a task that offers no dismiss action shall say it could not
be read.

While the selected program is parsed in the controller's start modes, no
verdict shall stand, and the start gate shall refuse the program.

While Stage 2 runs, the verdict a start reads shall be Stage 1's for the
selected program. A Stage 2 result refines that verdict, and a start shall
cancel a Stage 2 run in progress.

*Why*: the selection, the parse and the verdict change at different
moments. A verdict keyed to no program let a start run one program under
the findings, and the override, of another.

Stage 1 shall report a blocking finding for each line that holds,
outside its comments, a refused character (§spec:grblhal-message-routing).
The finding shall cite the file line and the column, counted in
characters as an editor counts them. A carriage return that ends a line
shall not count. The check needs only the file, so it shall run with or
without a controller. No override shall lift the finding, and the
override control shall be offered only when an override would let the
run start. While such a finding stands, Stage 2 shall not run. Refused
characters inside comments shall not be reported, because the sender
removes comments before it sends a line (§spec:program-execution).

Every finding shall cite the file line of the code it concerns. A
check-mode finding shall be mapped from the command it answers to that
command's file line, through the same map the sender uses for line
numbers.

Check mode shall be streamed the lines a run of the same program sends,
and each line shall get a verdict of its own. After a rejected line the
validation shall have the queue send the empty line that clears the held
error (§spec:grblhal-message-routing). The lines it sent after the
rejected line and before the empty line shall be sent again after it,
and their first replies shall be discarded.

*Why*: grblHAL answers every G-code line after a rejected one with the
same error, unparsed, until an empty line clears it. Without the empty
line, every line after the first finding would report that finding's
code.

Every line check mode rejects shall be a blocking finding, whatever its
error code, and an override shall lift it as it lifts any overridable
finding.

*Why*: a sender-paced run ends at its first rejected line
(§spec:program-execution). A program reported ready with a line the
controller rejects stops at that line mid-job.

*Why*: the message plane refuses a line that carries a refused
character, so a run would end at that line mid-job. Reported before
Start, the finding names the character the operator can remove. An
override that let the start through would only move the failure into
the run, so none is offered. The rule holds on both backends: no such
character is valid G-code outside a comment.

**Start position.** The start position is the machine position, in
machine coordinates, at which a run begins.

- A program whose first motion is in incremental distance mode depends
  on its start position. The incremental mode may come from the
  program's own words or from the controller's start modes.
- A program whose moves are all in absolute distance mode shall be
  checked without a start position. An axis no word has named yet holds
  the start position, which lies inside the envelope whenever the
  machine does.

*Why*: absolute endpoints place every segment without the start. The
envelope is a box, so a straight move from any point inside it to an
endpoint inside it stays inside. An incremental move lands wherever the
start puts it.

The validation derivation shall split into two memoized derivations
(§spec:memoized-derivations).

- The **shape** is the program parsed in its start modes. Per axis, it
  records the frame of each position. Its key is the program and the
  start modes.
- The **placement** puts the shape in machine space and runs the
  envelope check. Its key is the shape, the start position, the work
  coordinate offset and the work envelope. The start position is a key
  component only of a shape with an incremental move from a
  start-relative position. An incremental word that moves an axis by
  zero shall not make the shape depend on the start position.

*Why*: the parse reads the whole program, and the start position
changes on every jog. Keying the parse by the start position would
parse again for each jog step. The split keeps the parse fixed while
the operator moves the machine.

*Why a zero word does not count*: the axis stays at the start, and
counting it would check almost every CAM program again on each jog,
because most begin with `G91 G28 Z0`.

The shape shall hold each axis position in one of four frames.

| Frame | An axis enters it | An axis leaves it |
|-------|-------------------|-------------------|
| Start-relative | At the start | On an absolute axis word, a `G53` axis word, or a `G28`, `G30` or probe move |
| Work | On an absolute axis word | On a `G53` axis word, or a `G28`, `G30` or probe move |
| Machine | On a `G53` axis word | On an absolute axis word, or a `G28`, `G30` or probe move |
| Unknown | On a `G28`, `G30` or probe move | On an absolute or `G53` axis word |

An incremental move keeps the axis in the frame it was in.

*Why*: a position an incremental move resolves from the start is
neither a work coordinate nor a machine one. Resolving it from work
zero draws and checks it where the run does not go.

While the machine moves, the scene shall place the start-relative part
of the toolpath at the live machine position
(§spec:reference-frame-transforms). Each frame, the scene shall show
whether the placed toolpath's bounds leave the work envelope, and by
how much on each axis. That test shall offset each frame's bounds by
its transform and compare their union with the envelope box, in
constant time. The per-segment envelope check shall run when the
machine is at rest, and its result is the verdict.

*Why*: the operator jogs to the start point and needs to see, while
jogging, where the toolpath would leave the envelope. A bounds test
answers that within the frame budget (§spec:frame-budget). The
per-segment check also classifies each segment against the workpiece
and the spoilboard (§spec:work-envelope-protection), so the verdict
comes from it.

A start shall be refused unless the machine is at rest and the
verdict's start position equals the machine position. During a run,
the start position shall be held, as the start modes are. The toolpath
shall stay where the run placed it.

The run's owner, `ProgramRunBloc`, shall record the start
position at the start gate and publish it while the state keeps the
run. The scene and validation shall read it there and shall hold no
start position of their own. A run projected from the controller on
reconnect began where no one recorded, so its start position is absent:
the scene places the start-relative part at the machine position, and
validation runs no check from a moving position.

*Why one owner*: the scene and validation each latched a position on a
different event, so they could classify one program from two starts,
and a reconnect into a running job latched a position from the middle
of the run.

*Why*: a verdict computed at another position checked moves the run
does not make. A jog after the check moves every incremental segment
with it. Holding the start position during the run keeps the scene on
the path the controller executes, because the machine position moves
as the program runs.

*Rejected — check from work zero*: the verdict is wrong whenever the
tool starts anywhere else, which is the common case for an incremental
program.

*Rejected — refuse programs that start in `G91`*: incremental programs
are valid work, such as a pocket an operator places by jogging to it.

*Rejected — run the per-segment check every frame*: its cost grows with
the program, and a jog would spend the frame budget on it.

### Controller-Interpreter Validation §spec:controller-interpreter-validation

*Status: in progress*

The geometric simulation above validates the toolpath against the
workpiece and envelope, but Rove parses G-code with its own
backend-neutral parser and so cannot see controller semantics — the tool
table, tool-length offsets, O-word subroutines, remaps, expressions. A
program Rove renders and geometrically validates cleanly can still fault
the controller's interpreter (e.g. an `M6 Tn` whose tool is absent from
the tool table). On LinuxCNC the fault surfaces ~1000 lines into the run
rather than at the offending line, because interpretation is interleaved
with motion read-ahead and there is no pre-validation pass
(§spec:linuxcnc-program-execution).

For the LinuxCNC backend the system validates each program through the
controller's own RS274 interpreter at load, against the live tool table
and parameters — the same surface the native AXIS GUI validates when it
generates its backplot preview. When validation fails the system blocks
Start and reports the fault at the interpreter line; a clean program
loads and runs normally.

The bridge realizes this through a `validate` control-plane command: it
runs standalone `rs274` (batch mode) over the resident program against
the INI's tool table and parameter file, and answers with the
interpreter's verdict — the offending line's text and number on a fault.
The command is request/reply on the WebSocket control channel, distinct
from the non-blocking NML command dispatch. Rove runs it as the
controller-interpreter stage of pre-run validation
(§spec:pre-run-validation) when connected to LinuxCNC and the loaded file
is controller-resident; a fault is a blocking [ValidationError]
(`ValidationStage.interpreter`) that the same surface gates Start on as
an envelope or parser violation. A validation that cannot run (bridge
unreachable) does not block Start — an inconclusive check is not a fault.

A controller with no work envelope shall still be asked whether it
accepts the program. Its findings are reported as any controller
finding. With none, the program stays not validated, because no
envelope was checked (§spec:pre-run-validation).

*Why*: grblHAL bounds only the axes its homing cycles home, so a machine
without homing on every axis has no envelope, and its operator would
otherwise learn of a refused line only when the run stops at it.

A controller-level verdict reads the controller's settings as well as
the inputs of the Stage 1 result it refines. A change to any setting
shall discard the verdict, or end the validation in progress, and the
validation shall run again. While a validation that moves nothing runs,
as check mode does, the start position and the start modes it began
from shall hold, and no start shall be offered.

*Why*: a setting outside the envelope can still decide what the
controller accepts, such as the tool change mode for `M6`. The
controller reports no rest in check mode, and leaving it resets the
modal state, so reading either one live would discard the verdict the
validation was about to give. A run fed to a controller in check mode
executes nothing, and leaving check mode resets the controller under
the run.

A validate request carries a key the client chooses, and the bridge
copies the key into the verdict or the refusal that answers the request
(§spec:memoized-derivations, long-running derivations). The verdict also
carries the checksum of the program bytes the interpreter read.

- The client shall take a reply only when its key matches the request
  that waits on it, and shall discard every other reply.
- A request in flight shall end as inconclusive when its link closes.
- A verdict whose checksum differs from the checksum of the fetched
  program shall be inconclusive, because the file changed on the
  controller after the fetch.
- A verdict with no key shall be inconclusive. A bridge that predates the
  key sends one, and nothing says which request it answers. While that
  is the last validation outcome on the link, a condition task shall
  tell the operator that the bridge on the controller needs an update
  (§spec:derived-state). The same program is not validated again on that
  link, because the bridge would answer the same way.
- An error that carries no key field comes from a bridge that predates
  the key, because a bridge that knows the key prints the field on every
  error. Such an error shall fail the request in flight, with the
  bridge's reason, when exactly one request is in flight, and shall be
  discarded otherwise.
- The checksums shall be compared without regard to the case of their
  hex digits.

*Why*: every request shares one control channel, and the interpreter may
run for 30 s. A verdict can arrive after its request was given up and the
next was sent, and arrival order would then attach one program's verdict
to another, which gates Start on a program the interpreter never read.

**Why validate on every load, not behind an operator gate**: the native
front-ends interpret the whole file on every load to draw the backplot,
so load-time validation is the controller's established behavior. The
cost is interpretation only — a few seconds for a 10K-line program — and
the expensive step those GUIs gate (drawing the path) Rove already pays
in its own renderer. Validation is therefore unconditional. Memoizing the
result by a hash of the file and the tool table plus parameters, and
pre-computing it for the program library (§spec:program-library) while
the controller is idle, are scaling paths for when load latency or
library size warrants them — optimizations of this behavior, not
preconditions for it.

**Why validation is separate from rendering**: LinuxCNC front-ends share
one engine for both — the RS274 interpreter drives a canon backend
(`emccanon` for motion, a preview canon for the backplot) — so their
preview *is* the controller's interpreter and validation falls out of
drawing. Rove keeps the two concerns separate: it renders the toolpath
with its own parser so a single renderer serves both backends
(§spec:visualization), and validates through the controller interpreter
as a distinct pass. Merging them would fork the renderer per backend —
grbl has no such engine — for fidelity that through-cut CAM work does not
need. The residual rendering gap is tracked separately
(§spec:linuxcnc-render-fidelity), not as a validation concern.

**Why a runtime-fault class still remains**: load-time validation cannot
catch faults that depend on live machine state — a soft limit reached
only under the active work offset, a following error, an `M66` input
timeout. These surface during the run as the aborting-phase program abort
(§spec:linuxcnc-program-execution), not at load. Pre-run validation
narrows the abort path to genuinely run-time faults; it does not replace
it.

### Implicit State Analysis §spec:implicit-state-analysis

*Status: complete*

Programs omit preamble commands (G90, G21, G54, M6) that establish
machine state before first motion. The system detects these implicit
assumptions and warns the operator.

**Why risk-based triage**: Flagging everything equally trains
operators to ignore warnings. Risk classification (critical /
moderate / low) keeps attention on what matters — G91 from a prior
program causes catastrophic relative moves; an implicit G17 rarely
causes harm. The system cannot know at file-load time whether the
operator reset between jobs, so it surfaces the assumption for
human verification.

**Validation behavior**: Implicit state produces yellow warnings
(not blocking errors) because omitting preamble commands is common
and usually safe. When connected, comparing against `$G` parser
state downgrades confirmed assumptions to informational and
escalates conflicts to blocking errors.

**Shared model with Resume from Line**: `GCodeModalState` provenance
tracking (`explicitlySetFields`) serves both implicit state analysis
and preamble generation (§spec:resume-from-line). The preamble generator emits
power-on defaults explicitly for fields the program never set,
guarding against controller state drift.

**Why a shared model**: Implicit state analysis and resume preamble
generation solve the same problem from opposite ends. Analysis
asks "what does the program assume?" Preamble generation asks
"what must I set to match what the program assumed?" Maintaining
two separate state-tracking systems guarantees divergence.

## Apple Dependency Management §spec:apple-dependency-management

*Status: complete*

Flutter resolves a plugin's native code on Apple platforms through either
Swift Package Manager or CocoaPods. The choice is not per-plugin: if any
plugin in the graph lacks an SPM manifest, Flutter falls back to CocoaPods
for the entire application and writes a `Podfile` into the platform
directory. A project is therefore SPM-only or it is not.

Rove links through Swift Package Manager on both Apple platforms.
Neither platform directory contains a `Podfile`, and the toolchain
installs no Ruby.

**Why SPM**: CocoaPods is a Ruby application. Supporting it meant the
project-local toolchain carried a Ruby runtime and the native libraries
Ruby itself needs — gmp, openssl, readline and yaml, compiled from source
— 626 MB, then the largest single component of `toolchain/`, existing for
no other purpose. SPM ships with Xcode, so an SPM-only project needs none
of it. Apple's own tooling is also where Flutter's plugin ecosystem is
moving; the dependency that blocked macOS resolved itself by a plugin
becoming a plain Dart package with native assets, not by adding a podspec.

**Why this is fragile without a check**: the fallback is silent. A
dependency that drops SPM support, or a new dependency that never had it,
reintroduces CocoaPods on the next build with no error — the build
succeeds and a `Podfile` appears. The absence of that file is the
observable property worth asserting, and both Apple rows of the
`platform-build` matrix assert it after a real build.

**Why the iOS row builds for the simulator**: a device build needs a
signing identity the project does not hold in CI, and Thermion's device
archive is stamped for the simulator upstream, so it cannot link at all.
Neither limits what this job exists to prove — the CocoaPods fallback is
app-wide, so the simulator build catches a regression just as well.
Thermion ships a thin arm64 simulator archive, so the build excludes the
x86_64 simulator slice; an Intel Mac cannot host it regardless.

The system shall link Apple-platform plugins through Swift Package
Manager. When a build completes, no `Podfile` shall be present in a
platform directory; its presence means a dependency has regressed to
CocoaPods and the fallback has taken the whole application with it.

**Alternatives considered**:

- *Keep CocoaPods.* Rejected: it is the sole reason the toolchain carries
  Ruby, and iOS is a primary target (§spec:platform-scope,
  §req:user-stories), so the cost is paid on the platform that matters
  most rather than a peripheral one.
- *Fork non-SPM plugins to add a manifest.* Rejected as a standing
  policy: it converts an upstream gap into a maintenance obligation on a
  fork, which the project has already paid for once elsewhere. Preferred
  order is to wait for upstream, then substitute the dependency, and only
  then fork.

**Tradeoff accepted**: the project cannot adopt a dependency that lacks
an SPM manifest without either forcing every Apple build back onto
CocoaPods or carrying a fork. This narrows dependency choice in exchange
for deleting an entire language runtime from the toolchain.

## Toolchain §spec:toolchain

*Status: complete*

Development tooling falls into three tiers, and which tier a tool
belongs to decides where it lives and whether its version is enforced.

**Owned** — the build or test path invokes it and its version changes
output. Its version is pinned and that pin is enforced rather than
assumed: `cmake`, `matc`, `cmgen`, `buf`, `markdownlint-cli2`. The
Flutter SDK is owned too, managed by fvm and pinned in `.fvmrc`; the
Python interpreter is owned, managed by uv and pinned in
`bridge/linuxcnc_ws/.python-version`.

Most owned tools install into `toolchain/`, but installation is not what
makes a tool owned — enforcement is. `markdownlint-cli2` is the case that
separates the two: `npx <pkg>@<version>` resolves the exact pinned version
on demand, so the pin alone is sufficient and a vendored copy would add
nothing. Invoked without a version it resolved to whatever npm called
latest, which let the governance contract the gate enforces change with no
commit to this repository.

**Bootstrap** — needed before `toolchain/` can exist, so it cannot live
there: `git`, `fvm` itself, `uv`, and Node, which supplies the `npx` that
resolves `markdownlint-cli2`. Supplied by the developer or the CI image.
The project pins what it invokes, not the runtime that reaches it — the
same reason `git`'s version is nobody's business here.

`fvm` and `uv` are the version managers, and both are installed once per
user under `~/.local` — never system-wide, and never per project. What
they manage is cached per user too: fvm's SDKs, and uv's interpreters and
package cache, shared across every project rather than duplicated into
each `toolchain/`. The setup scripts install either one when it is
missing. uv's version still matters, because it writes `uv.lock`, so
`required-version` in `bridge/linuxcnc_ws/pyproject.toml` sets a floor
that uv itself enforces: a stale uv refuses to run against the project.

**Why per-user managers**: a version manager installed per project
duplicates every SDK it manages into every project and every fresh
setup. Its pins already live in the repository (`.fvmrc`,
`.python-version`, `required-version`), so the manager can be shared
without the project losing control of what it resolves.

**Convenience** — nothing in the build or test path invokes it: `gh`,
`ripgrep`, `lcov`. Coverage is the instructive case — `flutter test
--coverage` emits the lcov *format* natively and the reports are
combined with shell, so the lcov *tool* is never invoked; sharing a
name with a file format is not the same as being a dependency.

The toolchain installs owned tools. It does not install convenience
tools: a contributor who wants `gh` installs `gh`, and the project has
no opinion about which copy they use. `tools/setup-verification.sh`
reports whether they are present so a new contributor learns what is
worth having, and nothing fails when they are not.

**Why the project stops carrying them**: a convenience tool installed
by the project is a second copy of something the developer already has,
pinned to a version nothing verifies and nothing consumes. It costs
disk, it costs a download on every fresh setup, and it invites the
assumption that the build depends on it. `gh` is the worked example —
34 MB installed, never invoked by any script, while CI uses the runner's
copy and the developer uses their own.

**Why the tiers matter**: an earlier rule said no system-wide
installation is used at all. That was never true — `git` cannot be
vendored by the tooling that needs it to clone the repository — and
stating it that way gave no guidance about tools like `gh`, which the
project installs but never calls. Sorting by whether the build depends
on the tool makes the enforcement obligation follow: an owned tool's
version is checked, a convenience tool's is not.

The `tools/build.sh` script handles all build, test, and diagnostic
operations. The `tools/activate-env.{sh,fish}` scripts configure the
shell environment. Direct Flutter invocations go through fvm
(`fvm flutter …`); a bare `flutter` resolves to whatever is on the
system path and bypasses the pinned SDK.

`tools/build.sh ci` runs the subscripts under `tools/ci/` in sequence,
the ones GitHub Actions runs as parallel jobs
(§spec:ci-pipeline-architecture). **Why the same subscripts**: divergent
checks train contributors to ignore local results.

Toolchain configuration rules:

- Config files are source-controlled, never generated by scripts.
- `tools/versions.yaml` is the source of truth for version pins that
  nothing else owns; scripts parse it rather than duplicating values.
- A pin another project already publishes is derived, not restated.
  `matc` and `cmgen` must match the Filament release Thermion bundles,
  so `tools/resolve-filament-version.sh` reads that version from
  Thermion and the setup scripts prefer it; `versions.yaml` holds a
  bootstrap fallback for a tree whose dependencies are unresolved.
  A restated pin drifted for months and the mismatch surfaced only as a
  render-thread abort at startup (§spec:materials-lighting).
- An owned tool's pin is enforced where the tool is used. Resolving one
  from the developer's environment is permitted — that keeps a
  contributor who already has it from installing a second copy — but a
  resolver that accepts any version silently is a pin in name only.
  Where the resolved version differs from the pin, the system shall say
  so.
- Each setup script has one responsibility; environment activation
  lives only in `tools/activate-env.{sh,fish}`.

**Why DRY tooling**: duplicated version pins and generated configs
drift silently; the divergence surfaces as unreproducible builds.

The activation scripts shall activate the toolchain correctly when
sourced from bash, zsh, or fish. The macOS system default shell is zsh,
contributors run fish, and the agent harness executes shell commands
under zsh — bash is rarely the interactive shell in practice. The
POSIX (`.sh`) variant therefore resolves its own location without
bash-only constructs, falling back from `${BASH_SOURCE[0]}` to zsh's
`${(%):-%x}` and then `$0`; the `.fish` variant covers fish. **Why**: a
shell-specific path-resolution bug points the toolchain root at the
wrong directory and silently drops the asdf/CocoaPods shims, so
`pod`/`ruby` vanish and `flutter run` fails on macOS — a failure mode
invisible to whichever shell the author happens to use.

---

## Testing Strategy §spec:testing-strategy

*Status: in progress*

The test pyramid:

- **Unit tests** (`test/unit/`): Domain services, value objects, BLoCs,
  use cases, renderers, scene composition. ~140 test files.
- **Widget tests** (`test/widget/`): UI component behavior.
- **Integration tests** (`test/integration/`): End-to-end flows.

Performance targets:

- <50ms end-to-end latency (command → state update → UI)
- <30ms input → machine motion (jog keypress to motion start, all
  backends; §req:quality-attributes)
- 120fps rendering sustained (§spec:frame-budget)
- Sub-second application startup

Thermion renders via its own Filament surface; no special Flutter test
flags are required.

### Frame Budget Ratchet §spec:frame-budget-ratchet

*Status: in progress*

CI gates frame cost the way it gates line coverage. A committed
baseline records each budget, and a change may lower a figure but
shall not raise it beyond the budget's tolerance. A change that lowers
a figure lowers the baseline in the same commit (§spec:frame-budget).

The gate has two tiers:

- **Count budgets** run on every CI build. They count work rather than
  time: widget rebuilds per widget type while simulated status reports
  arrive at 125 Hz and a simulated program streams, and the renderables
  and vertices produced for a reference program. A count above its
  baseline fails the build.
- **Timing budgets** run on a dedicated machine with a GPU. A
  profile-mode integration test orbits the 3D view during a simulated
  program run on the reference program. It records Flutter's frame
  build and raster times and the renderer's GPU frame time at the 90th
  and 99th percentiles after warm-up, as the median of several runs. A
  figure above its baseline by more than the tolerance fails the run.

**Why counts on hosted CI**: hosted runners have no GPU, so Filament
renders in software there and GPU timings measure the emulation rather
than Rove. Shared runners also make timings noisy. Counts are exact on
any machine, and they catch the regressions behind most jank: a rebuild
scope that widened, or geometry that rebuilds instead of moving.

**Why the renderer's own timing**: the 3D view renders on its own
thread into a texture, so Flutter's frame timings exclude its GPU
work. Filament reports GPU frame duration for each frame. Thermion
does not expose that report, so the Thermion fork the project pins
adds the binding.

**Why the timing machine keeps its display awake**: on macOS the 3D
view renders on display-link ticks, which stop while the display
sleeps. Flutter keeps drawing, so a run on a sleeping display records
Flutter's frames but no GPU frames. The timing script holds the display
awake for each run.

### Spec Traceability §spec:spec-traceability

*Status: in progress*

Every test group or individual test traces to a SPEC.md section via a
`@spec` doc comment:

```dart
/// @spec §spec:jogging — Jogging validates movements against machine limits
group('Z-Proximity Speed Cap', () { ... });
```

The format is `/// @spec §spec:<slug> — description`, placed on the
`group()` or `test()` call that exercises the requirement. The slug is
a heading's `§spec:` suffix in SPEC.md. `tools/spec-coverage.sh`
reports which spec sections have test coverage and which lack it.

The script searches all test directories — root `test/` and every
`packages/*/test/` — so that domain packages' spec tags are counted.
CI gates on spec-trace coverage: every spec section with status
`in progress` or `complete` shall have at least one `@spec` tag in
the test suite.

**Why traceability tags**: When a spec requirement changes, grep for
`@spec §spec:<slug>` to find every test that validates it. Without
tags, the only way to find relevant tests is to guess from file names.

**Why slug addressing, not section numbers**: Numbered references
break silently when sections are inserted, removed, or reordered;
slugs survive restructuring and are greppable across code, tests, and
governance docs. Every `##` heading in SPEC.md, ROADMAP.md, and
REQUIREMENTS.md carries a `§spec:`/`§road:`/`§req:` slug suffix;
deeper headings carry one when they are referenced. References use
the same token. Enforced locally by
`tools/heading-addressing-lint.sh`, which mirrors the notation
governance contract.

### Test Quality Standards §spec:test-quality-standards

*Status: in progress*

Tests assert observable behavior: given specific inputs, the system
produces specific outputs or side effects. A valid test fails when the
behavior it describes breaks. A test that cannot fail — or that passes
regardless of implementation correctness — has no value.

**Behavioral assertions over type checks**: `isA<T>()` alone proves the
compiler assigned the right type. Pair it with `.having()` to verify
the state's content:

```dart
// Good: verifies behavior
expect(state, isA<JoggingReady>()
    .having((s) => s.settings.mode, 'mode', JogMode.discrete));

// Bad: proves nothing about correctness
expect(state, isA<JoggingReady>());
```

**Concrete expected values**: Tests compare against known values, not
against the absence of failure:

```dart
// Good: verifiable outcome
expect(result.alarmCode, 1);
expect(display.y, -20);

// Bad: unfalsifiable
expect(true, isTrue);
expect(result, isNotNull);
```

**Mock verification with captured arguments**: When testing side effects,
capture arguments and assert on their content:

```dart
final captured = verify(() => mock.execute(captureAny())).captured;
expect((captured.last as Request).feedRate.mmPerMin, 1000.0);
```

**Mocking stack**: Test doubles use `mocktail`; BLoC state-transition
tests use `bloc_test`. The suite has no generated mocks —
`mockito`/`@GenerateMocks` and mock codegen are not used. **Why**:
hand-written mocktail doubles avoid a `build_runner` step per test
change and keep pure-Dart packages free of codegen.

**Layer-scoped mocking**: Domain packages are pure Dart and are tested
with real instances — stateless services need no mocks; stateful ones
get fresh instances per test. Application-layer BLoC tests mock their
use-case/service dependencies. Infrastructure tests mock the external
system (WebSocket, file system), never the domain interface. **Why**:
mocking a domain interface in a domain test makes the test circular;
mocking externals isolates adapter conformance.

### Anti-Patterns §spec:test-anti-patterns

*Status: in progress*

The following patterns are rejected during review:

- **Print-only tests**: A `test()` body that calls `print()` but has no
  `expect()`. Prints are invisible to the test runner.
- **Tautological assertions**: `expect(true, isTrue)`,
  `expect(1, equals(1))`, or any assertion where the expected value is
  a literal that does not derive from the system under test.
- **Bare `isA<T>()`**: Type-checking without follow-up property
  assertions. The compiler already enforces types; tests must go further.
- **`returnsNormally` on void methods**: `expect(() => doThing(),
  returnsNormally)` passes as long as the method does not throw. It
  asserts nothing about what the method did. Acceptable only when the
  test's purpose is specifically to verify no-throw behavior (e.g.,
  dependency graph integrity).
- **Missing tearDown**: BLoCs and stream controllers opened in `setUp`
  must be closed in `tearDown`. Leaked resources cause flaky tests.
- **Bare `isRegistered` checks**: `getIt.isRegistered<T>()` alone is a
  type check. DI registration tests pair it with a behavioral
  assertion on the resolved instance.
- **Overly broad matchers**: `greaterThan(0)` when the exact count is
  known. Prefer `equals(N)` when the expected count is deterministic.

### Seam Correctness Testing §spec:seam-correctness-testing

*Status: in progress*

Example-based tests pin the cases someone thought of. Two properties
of the architecture make stronger tests cheap, and the failures they
catch are the expensive ones: a sender that overruns the controller's
receive buffer mid-job, a command one backend silently does not
translate, a run reported complete that aborted
(§req:quality-attributes machine safety; §req:success-criteria
controller parity). Every backend port has two implementations
(§spec:backend-seam), and the execution rules are pure functions over
a small input space (§spec:program-execution).

Five kinds of test complement the example-based pyramid. Each states
a rule over a space of inputs instead of a list of cases.

**Port contracts.** Each backend port has one contract suite, and
every backend's implementation runs it. The suite states what callers
above the seam may rely on, in terms of the port alone.

- When a backend implements a port, the port's contract suite shall
  run against that implementation.
- Every `MachineCommand` subtype shall be checked against every
  backend's translator. A command a backend does not translate shall
  appear in that backend's declared list of unsupported commands, and
  a subtype in neither set shall fail the suite.
- Every command shall reach its caller with an outcome: accepted, or
  refused with the controller's reason. The contract suite shall check
  it on every backend. *Why*: grblHAL answers every line, but LinuxCNC
  reports a refusal only on its error channel, so a caller that treats
  sent as done waits out a timeout or reports a move that never ran.
- A behavior that only one backend has is tested in that backend's
  own suite, not in the contract.

**Why contracts, not parallel suites**: separately written suites per
backend drift, and nothing then defines what "uniform above the seam"
means. A contract is also the acceptance test for a third backend.

**Exhaustive decision tables.** A pure decision whose inputs are
enumerable is checked over its whole input space against stated
invariants.

- No input to the execution policy shall yield completion unless the
  machine is idle.
- No input shall complete a controller-paced run that the controller
  has not read to the end of the program.
- Every input shall yield exactly one verdict, and enumeration shall
  cover every value of every input.

**Why exhaustive, not sampled**: the space is a few hundred points, so
enumeration costs milliseconds and leaves no untested corner. Adding
an input that makes the space unenumerable is a signal to split the
decision.

**Model-based sender tests.** The sender-paced feed is tested against
a model controller with a finite receive buffer and planner, under
generated programs and generated reply timing.

- Bytes in flight shall never exceed the model's receive buffer, apart
  from a line longer than the buffer sent while the buffer is empty and
  the controller is reading it (§spec:grblhal-message-routing).
- Every line sent shall be matched to exactly one reply, in order.
- A run shall end: every generated program either completes or stops
  with an error, within a bounded number of steps.
- A failing case shall be reported as a minimal reproduction and shall
  be replayable from a recorded seed.

**Why a model, not more examples**: flow-control defects depend on
interleavings of line length, buffer size, and reply timing that
hand-written cases do not reach. **Why not hardware alone**: a live
controller exercises one timing, and a buffer overrun there costs a
workpiece.

**Parser totality.** Each backend parser is total over its input.

- For any input string, a backend parser shall return a result and
  shall not throw.
- Input the parser does not recognize shall surface as an
  unrecognized-message result, not as a dropped message.

**Fault injection at the message plane.** The message plane
(§spec:grblhal-message-routing) is the one point every message
crosses, so a test injects transport faults on the stream that feeds
it. The plane maps each message to exactly one message, so a fault
that loses or adds a message cannot be injected inside it.

- Under dropped, duplicated, reordered, and truncated messages, the
  connection and execution state shall reach a defined state: a
  recovered session, a reported error, or a clean disconnect.
- No injected fault shall leave a reply attributed to a command that
  did not cause it once the faulted exchange has settled. Acknowledgments
  that arrive out of order are outside this rule on a controller whose
  replies carry no line identity, because nothing on the wire says which
  line an `error` belongs to.

**Recorded sessions.** A session recorded from a live controller
(§spec:hardware-testing) replays through its backend parser and the
execution policy as a fixture, with the recorded outcome as the
expected result. The live suites write the recordings on request. A
recording starts after the connection handshake, so it carries no
controller or network identity, and it carries no personal or site
data.

**Why replay, not only live runs**: hardware tests run on one machine,
on request. A recording runs on every change.

**Alternatives rejected.** Formal verification of the execution state
machine: the rules are small enough that exhaustive enumeration gives
the same assurance without a second specification language.
End-to-end tests against a simulated grblHAL: the grblHAL Simulator
project is experimental, and how faithfully it reproduces flow control
is unmeasured. The model controller states the assumed behavior
explicitly, and the live suites check the assumption against the bench
and the grblHAL sim (§spec:simulator-journeys).

### Hardware Testing §spec:hardware-testing

*Status: in progress*

Hardware tests exercise the communication layer against a live
controller of each supported backend. They complement the in-memory
pyramid (§spec:spec-traceability–12.3) by validating what mocks cannot
reproduce: timing-sensitive handshakes, controller state machines, and
transport-layer edge cases.

Rove ships two backends under one app (§req:constraints), so live
coverage spans both. A backend with only mocked coverage cannot
demonstrate §req:success-criteria — no grblHAL regression, and controller parity —
on a real machine.

#### Coverage Per Backend

Each backend's live suite owns the behavior that only its own
controller can exercise. Parity is by concern, not by file count —
some grblHAL suites have no LinuxCNC counterpart because another
section already covers the concern better.

| Concern | grblHAL | LinuxCNC |
|---|---|---|
| Connect in each machine state | live suite | live suite |
| Connection lifecycle and reconnect | live suite | live suite |
| Controller introspection | live suite (`$I`, `$ES`) | live suite (§spec:live-introspection) |
| Poll rate under load | live suite | live suite, real machine only |
| Sender-paced program run | live suite | not applicable (controller-paced) |
| Controller-paced program run | not applicable (sender-paced) | live suite |
| Wire-schema conformance | live suite | §spec:binding-conformance |

Wire-schema conformance is not duplicated for LinuxCNC.
§spec:binding-conformance already grounds the schema against a running
binding in CI, including a protocol round-trip over a real WebSocket.
A second live assertion of the same contract would add cost without
adding evidence.

grblHAL's live suites run against the bench and, in CI, against the
grblHAL sim (§spec:simulator-journeys), less the tests the sim cannot
reproduce.

#### Test Targets

The LinuxCNC suite runs the same assertions against either the
dev-mode sim (§spec:sim-development-loop) or a real machine, selected
by address. The sim is a real LinuxCNC and a real bridge; it differs
from a shop machine in configuration and in the absence of physical
motion. Running one body against both makes a sim-to-machine
divergence a test failure rather than a coverage gap.

The suite therefore reads machine-specific values — envelope extents,
axis and joint counts, homing order — from the connection. Asserting
constants would pin the suite to one target and defeat the arrangement.

Poll-rate benchmarking is exempt: it asserts timing, and container CPU
measured roughly thirty times faster than the reference machine's Atom
during §spec:live-introspection work. Timing assertions run against
real hardware only.

#### Test Environment Configuration

Live tests read one address per backend from `.env.test` (not checked
in; `.env.test.example` documents the keys). The build passes the file
via `--dart-define-from-file`.

- `GRBLHAL_URL` — a grblHAL controller.
- `LINUXCNC_URL` — a LinuxCNC machine running the bridge. When absent,
  the LinuxCNC suite targets the dev-mode sim.

A missing key skips that backend's suite. Keys are per-backend and
symmetric: a single `CONTROLLER_URL` encoded the assumption that
grblHAL is *the* controller, which is the assumption two-backend
support removes.

Suites carry a per-backend tag (`hardware-grblhal`, `linuxcnc`)
configured in `dart_test.yaml`. `flutter test` excludes tagged suites
by default.

#### Reset Protocol

Each suite begins with a deterministic reset that leaves the machine in
a known state regardless of how the previous test or a manual operation
left it. The reset lives in a shared per-backend fixture, not in
individual tests.

**grblHAL** drives its reset through the realtime and system-command
surface:

1. Soft reset.
2. Await the welcome banner.
3. Unlock.
4. Home.
5. Confirm `Idle`.

**LinuxCNC** has no soft-reset primitive. Its task-state machine is the
equivalent surface, and the reset walks it:

1. Abort, cancelling any program or motion in flight.
2. E-stop, then e-stop reset, forcing the task state through a known
   floor rather than assuming the state found on connect.
3. Machine on.
4. Un-home all joints, then home all joints.
5. Confirm homed, and the machine idle and out of e-stop.

Un-homing precedes homing because homing persistence across e-stop is
INI-configurable per joint (`VOLATILE_HOME`). The sequence cannot
assume either setting, so it clears homing explicitly and re-homes.
The postcondition then holds on any machine configuration.

The two sequences share a postcondition — idle, homed, no fault — and
share nothing else. The spec records both because each is the shortest
deterministic path through a different controller's state machine.

#### Concurrency

One suite at a time runs against a given controller. Suites for
different backends address different machines and are independent.

The serialization requirement has a different cause on each backend:

- **grblHAL** accepts a single WebSocket stream. Concurrent access
  produces missed welcome banners, interleaved responses, and phantom
  timeouts. A fixture that yields the port to the code under test is
  the only way both can connect.
- **LinuxCNC** accepts concurrent clients — peaceful coexistence with a
  native GUI is a product requirement (§req:success-criteria). Its
  suites serialize because they share the machine and bridge state,
  not the socket: task state, homing, and the tool-change latch the
  bridge clears on handshake are all global.

Dart's test runner sets concurrency per run, not per tag, so each suite
is invoked with `--concurrency=1` explicitly. The tag documents the
requirement; it cannot enforce it.

#### Transient State Connection Tests

The connection handshake FSM (§spec:connection-lifecycle) detects the
controller's state at connect time. Both backends validate this by
establishing a target state out of band, confirming it, then connecting
through `ConnectionBloc` and asserting the detected state.

For grblHAL, states that block buffered command parsing (Hold, Alarm,
Home, Door, Sleep) shortcut the handshake — the FSM skips build-info
verification and enters `connected` directly. States in which the
controller reads lines (Idle, Run, Jog, Check, Tool) proceed through the
full handshake. The build-info query needs no idle machine, so it is
answered in Run.

For LinuxCNC the equivalent axis is task state and interpreter state:
e-stopped, machine off, idle, program running, and program paused. The
e-stopped case also asserts that e-stop presents as distinct from alarm
(§spec:machine-state-abstraction), the state distinction
§req:success-criteria names.

#### CI Gating

CI runners reach neither a controller nor a machine. Suites detect the
absent key, or an unreachable target, and skip. CI never fails for
absent hardware. The simulator journeys are the exception: CI boots the
simulator itself, so a journey that cannot reach it fails
(§spec:simulator-journeys).

This makes absent hardware indistinguishable from passing hardware in a
CI summary, so live suites gate nothing on their own. They are run
locally against the hardware in reach, and their result is reported
explicitly rather than inferred from a green CI run.

### Live Application Testing §spec:live-application-testing

*Status: in progress*

Unit and widget tests validate logic in isolation. Certain behaviors
require a running application connected to a live grblHAL controller:
transport-layer timing, UI state transitions across reconnect, alarm
presentation, destination rendering, and program execution lifecycle.

The developer workstation has a grblHAL controller available on the
local network. The Dart MCP server provides `launch_app`, `hot_reload`,
`get_runtime_errors`, and `get_app_logs` tools for programmatic
interaction with the running application.

#### Launch Protocol

1. Build and launch: `tools/build.sh run` (auto-detects desktop
   platform) or Dart MCP `launch_app`.
2. Connect to the controller from the app's connection UI.
3. Verify the status bar shows `Idle` and coordinates populate.

#### Regression Checklist

After batch merges or transport-layer changes, the orchestrator
prompts the operator to verify the following categories. Each category
lists observable behaviors — not code paths. An item the LinuxCNC
simulator can answer runs in CI as a journey
(§spec:simulator-journeys), and the prompt covers what remains.

**Connection lifecycle:**

- App connects to controller on first attempt.
- Status bar shows machine state (Idle after homing).
- DRO overlay shows machine and work positions updating.
- Disconnect button works; reconnect succeeds without restart.
- Second connect attempt to an already-claimed controller fails
  gracefully (timeout, error message — not indefinite hang).

**Coordinate display:**

- DRO shows machine and work positions updating at display refresh.
- WCO offsets reflect the active work coordinate system.

**Alarm recovery:**

- Triggering an alarm (e.g., power cycle without homing) shows a
  UserTask with the correct recovery action.
- Homing-required alarms offer Home ($H). Other alarms offer
  Unlock ($X). Unknown codes offer both.
- Executing the recovery action clears the alarm and returns to Idle.

**Named destinations:**

- G28/G30 positions appear in the destination list after connect
  (labels: "Machine Home"/"Tool Change" by default).
- Running `G28.1` on the controller updates the G28 destination
  coordinates reactively.
- Sender-created destinations coexist with controller destinations.

**Reconnect stability:**

- Disconnect and reconnect. Destination markers in the 3D visualizer
  do not flash off and back on (no flicker).
- Loaded G-code file and toolpath visualization survive reconnect.

**Program execution:**

- Load a G-code file, start a job, verify Ln: tracking and progress.
- Stop mid-job. Verify Stopped state shows summary.
- Reset. Verify line index and progress clear (no stale carryover).
- Start a new run. Verify it begins from line 0.

**Visualization:**

- Toolpath renders with feedrate color ramp and spindle opacity.
- Machine envelope AABB wireframe displays at correct dimensions.
- Orbit, pan, zoom respond without frame drops.

#### When to Run

Live testing is required before merging any batch that includes:

- Transport-layer changes (WebSocket, message distribution).
- Alarm or machine state handling.
- Destination or route management.
- Program execution lifecycle.
- Visualization rendering pipeline.

Config-only changes (lint rules, docs, CI) do not require live testing.

### Simulator Journeys §spec:simulator-journeys

*Status: in progress*

Bring-up against LinuxCNC found defects that no test reached. Picking a
program never opened it on the controller, so the controller's open
program replaced the pick. Home after a jog was refused, because the
bridge never left teleop. A refused command never reached the request
waiting on it, so homing waited out its timeout and a route reported
success without moving. Each one lies in a sequence of operations, and
in a rule the real controller enforces that the scripted peers do not
model. The tests checked the app against our own model of the
controller, and the regression checklist that names these journeys is
run by hand.

A **journey** drives the composed application through an operator task
against a simulated controller in CI, and checks the outcome against
what the simulator reports.

- CI shall run the journeys against the pinned LinuxCNC simulator and a
  real bridge, booted as §spec:binding-conformance boots them.
- A journey shall drive the application through the operations the
  interface calls, in the order an operator makes them.
- A journey shall check its outcome against the simulator's own reported
  state: the joints it reports homed, the program it reports open, its
  position, its mode, and its error channel. *Why*: a check against the
  app's view tests the app against itself again.
- A journey shall wait on a condition with a bound, and shall not wait a
  fixed time. A journey that fails intermittently is a defect, and is
  diagnosed before it is retried.
- A failing journey shall fail the build.

The journeys cover at least:

- connect, then home every joint;
- jog, then home;
- select a program, run it, then select another, and the controller
  opens the second;
- start a run on an idle, homed machine, and the controller runs it;
- drive to a destination, and the controller reaches it;
- send a command the controller refuses, and the request that sent it
  ends with the controller's reason;
- disconnect and reconnect during a run.

A regression checklist item the simulator can answer
(§spec:live-application-testing) runs as a journey. The checklist keeps
the items that need real hardware or a person's eyes. A defect found
against the simulator or a machine lands with a journey that fails
before the fix. A refusal or precondition that a journey observes is
added to the scripted peer, so the composed replays
(§spec:derived-state) inherit what the simulator showed.

*Why the simulator*: it runs LinuxCNC's own interpreter, task, and
motion layers, so it enforces the controller's modes, preconditions,
and refusals. It also puts the bridge in the loop. It is the one oracle
the project did not write.

**Scope.** The simulator is an oracle for controller semantics at the
pinned LinuxCNC version. It does not reproduce servo timing, limit
switches, spindle behavior, or the network to a machine. Those stay
with the live suites (§spec:hardware-testing).

**grblHAL.** CI shall run the grblHAL live suite against the grblHAL
sim: grblHAL/Simulator, built at a pinned commit and served over
WebSocket (sim/grblhal). A test that needs a capability a target may
lack shall carry a tag naming the capability (`needs-homing-switches`),
and each target's CI job shall exclude the capabilities that target
lacks. A test the sim does not reproduce for a defect of its own shall
carry the `grblhal-sim-gap` tag, which CI excludes and the bench does
not. A sim defect that a step can repair without changing what the
journey checks shall instead be declared by the sim's target, with its
reason, and repaired there, so the journey still runs on the sim: the
sim's manual homing does not survive a reset, so the app homes the sim
again before a run that follows a restart.
A tag shall be removed in the change that makes its test pass.
A simulator that exits during the run, or a test that finds no
controller, shall fail the run. The job shall gate the build, as the
LinuxCNC sim's job does.

*Why tags*: the sim has no homing switches and reads a jog line before
a cancel can reach it, so the homing tests and the jog-cancel test
cannot pass on it. A capability tag names what the test needs, so a
target that gains the capability runs the test with no change to it.
Excluding those by name keeps every other test running on
each change, and the tag list is the measure of what remains on the
bench alone. An intermittent failure carries no tag: it is a defect
to diagnose, and a tag would hide it.

*Rejected — journeys against the scripted peers alone*: the peers
encode the project's assumptions, so a journey against them agrees with
those assumptions. They remain the fast test of each component.

*Rejected — the checklist run by hand*: it runs when someone remembers,
and its result lives outside CI.

*Tradeoff accepted*: booting the simulator and running the journeys
takes minutes. The journeys run in a job parallel to the main one, and
only when the backends, the bridge, the protocol, or the application
layer change.

### Backend-Agnostic Journeys §spec:backend-agnostic-journeys

*Status: in progress*

The live suites test the app through one backend each. Much of what the
grblHAL suite checks lies above the backend seam (§spec:backend-seam): a
homing stays in progress until the controller reports it done, a link
lost mid-run ends a sender-paced run as interrupted, joining a moving machine
claims no run, a start is checked against the envelope from where the
machine rests, and a change made while the app was away shows on
connect. Those tests reach grblHAL alone, and the LinuxCNC suite covers
a few of the same scenarios with tests of its own. Controller parity
(§req:success-criteria) has no test that one behavior holds on both.

A journey (§spec:simulator-journeys) is written once and runs against
every **target**: the grblHAL sim, the LinuxCNC sim, a grblHAL machine,
and a LinuxCNC machine.

- The app under a journey shall be composed as the app composes it, and
  shall detect the backend at connect (§spec:backend-detection).
- Each backend shall supply an **operator** and an **oracle** behind one
  interface. The operator acts on the controller behind the app's back:
  it moves, homes, pauses, stops, and changes an offset. The oracle
  reads the controller's own report: homed joints, position, run state,
  safety state, active offsets, and errors.
- On LinuxCNC, the operator and the oracle shall use a second bridge
  session. On grblHAL, the oracle shall read the controller's output on
  the app's link and parse it apart from the app, and the operator shall
  act while the app is disconnected or at a point the journey names on
  the app's link.
- A journey shall state its operator task and its end state in terms
  both backends share, such as "an interrupted homing leaves the machine
  unhomed and the app offers Home". The operator shall produce the
  scenario each backend's own way: a reset during homing on grblHAL, an
  abort on LinuxCNC. When the end states differ in kind, the test stays
  with its backend. A journey may branch its expected run outcome on the
  target's declared program pacing (§spec:execution-pacing) when each
  branch is the outcome that section specifies for its pacing, and shall
  assert the parts both pacings share outside the branch.
- A journey that needs a capability a target can lack shall carry a tag
  naming it (`needs-homing-switches`). Each target shall declare the
  capabilities it has, and its CI job shall exclude the rest.
- A capability that Rove's backend lacks, not the controller, shall be
  declared as a parity gap. The change that closes the gap shall lift
  the exclusion, and the journey is its acceptance test.
- A hoisted test shall replace its grblHAL original. The backend suites
  shall keep the tests of a backend's own protocol, settings, firmware
  semantics, and flow control.
- A machine target shall be selected by its backend's address key
  (§spec:hardware-testing), and shall run the same journeys as its sim.

*Why one journey per behavior*: parity is a claim about the app's
behavior on both backends. A test per backend lets the second backend's
copy lag or go unwritten, and the two copies drift in what they check.
One body run against both turns a divergence into a failing journey.

*Why the app as composed*: the grblHAL suite builds its stack by hand,
so its stack can drift from the app's composition and bypasses backend
detection. The LinuxCNC app tests compose the app through its own
dependency setup, and show that the composed app runs under test.

*Why the grblHAL oracle reads the app's link*: a grblHAL controller
serves one WebSocket stream, and a second client contends for it
(§spec:hardware-testing). The oracle reads the controller's own lines,
so its check is independent of the app's derived state.

*Why a static capability list*: a journey that detects a missing
capability at run time and skips reads as a pass in a CI summary, as
does a suite that finds no controller. A declared list fails the
journey when a target loses a capability it claims.

*Rejected — a test per backend for each behavior*: the arrangement that
exists, and the one that leaves parity untested.

*Rejected — a second monitor port on the grblHAL sim*: a machine has no
shim, so the oracle would differ between the sim and the machine, and
journeys must run on both.

*Tradeoff accepted*: the grblHAL oracle parses with the protocol package
the app uses, so a parser defect agrees with itself. The protocol
conformance suite tests the parser against the controller's grammar.

### CI Coverage Gates §spec:ci-coverage-gates

*Status: in progress*

CI enforces quantitative quality gates beyond pass/fail analysis and
tests:

**Spec-trace coverage**: `tools/spec-coverage.sh` searches root
`test/` and all `packages/*/test/` directories for
`@spec §spec:<slug>` tags. Tags on a subsection slug count toward the
subsection's parent `##` section. Every spec section with status
`in progress` or `complete` shall have at least one matching tag.
CI invokes the gate via `tools/ci/governance.sh`
(`tools/spec-coverage.sh --gate`); prose-only sections are exempted
by slug in the script.

**Line coverage threshold**: `tools/aggregate-coverage.sh` merges
lcov from the root package and all `packages/*/` test suites into
`coverage/combined-lcov.info`. In CI's full mode the coverage run is
the test run: each suite runs once, with coverage, and a failing suite
fails CI. **Why one run**: a separate pass without coverage ran every
suite a second time and added about 6 minutes to each run on `main`. CI enforces a minimum overall line
coverage percentage (`.coverage-threshold`). The threshold ratchets
— it can increase but never decrease. A line counts once however many
suites report it, and is covered when any suite executes it, because
the root suite reports on the workspace packages that their own suites
also report on.

**Per-package line coverage floor**: the pure packages
(`rove_domain`, `cnc_machine_domain`, `gcode_core`) each carry their
own floor in `.coverage-floors`, which `tools/coverage-threshold.sh`
checks alongside the overall threshold. Each floor ratchets like the
overall threshold, and a listed package with no coverage data fails
the gate. **Why per package**: one overall figure lets well-covered
pure code mask uncovered orchestration, and pure code has no external
system to excuse a gap.

**Mutation gate**: the pure policy code (§spec:seam-correctness-testing)
is mutation tested, and CI fails when the count of surviving mutants
rises. The count ratchets down. **Why mutation testing, and why only
there**: line coverage shows a rule was executed, not that a wrong
rule would be caught. Mutation testing measures the second, and it is
affordable only where tests are fast and deterministic, which is the
pure code.

`tools/ci/mutation.sh` runs `mutation_test` once for each package that
carries a `mutation_test.xml`. Each config names its own files and its
own test command, and each package has its own count on its line of
`.mutation-baseline`:

- `rove_domain`: `lib/src/services/`, with that code's tests
  (`test/services/`) as the test command.
- `rove_application`: the files, listed by name, that hold the pure
  decisions whose verdict is a holder's own state
  (§spec:layered-design), with those decisions' tests as the test
  command. A listed file shall hold no BLoC, Cubit or subscription.
- `cnc_machine_domain`: `lib/src/services/`, with the package's tests as
  the test command. A mutant they miss also runs `rove_domain`'s
  `test/services/`. **Why a second package's tests**: the safety, timing
  and coordinate services are tested beside their callers.
- `rove_backend_grblhal`: the files, listed by name, that decide what a
  streamer sends and how a controller line is read, with the package's
  tests as the test command.
- `rove_backend_linuxcnc`: `lib/src/`, with the package's tests as the
  test command.

Every gate applies one rule set, `tools/ci/mutation_rules.xml`: the
tool's builtin mutation rules without the tool's builtin exclusions.
Each config states its own exclusions, and each exclusion shall end
within the statement or loop it excludes. **Why not the builtin set**:
the tool applies its builtin exclusions to every file whatever a config
says, and two of them run past their own statement, so an import with a
`show` clause, or a collection `for`, hid the code after it from every
mutant.

The script compares each package's surviving-mutant count against that
package's line, and fails for a package that carries a config and has
no line. Each package's gate runs alone when only that package's gated
paths change. The config is the list of record for those paths, and the
lint run fails when the workflow's path filter for a package does not
cover them. **Why a count per package**: one shared count would let a
mutant killed in one package pay for a survivor in another. The tool
runs the test command on the unmodified sources first and stops when it
fails, because a suite that already fails reads every mutant as detected. A
mutant whose test command times out counts as detected, and a run
with any timeout fails the gate with a message of its own. **Why not
a survivor**: a test that hangs only under load would raise the count
on a slow host and not on a fast one, while the hang itself is a
defect of the test.

In CI each package's gate runs as a job of its own, in parallel with the
other checks, and only when the mutated code, its tests, the tool's
config, the baseline or the gate script change. The workflow starts a job
only for a package whose path filter matched. A local full run of
`tools/ci.sh` runs every gate. **Why a job each, and why only then**: a
gate costs one run of its tests per mutant, so the `rove_domain` gate
takes about half an hour on a hosted runner, and a pull request waits for
the slowest gate rather than for the sum.
A change elsewhere leaves the surviving-mutant count as it was, unless
it changes what the services' tests exercise through their
dependencies.

A gate's path filter names the files the gate mutates and their tests.
A change to code a gated file calls, whether in a dependency or in
another file of its own package, does not run that package's gate, so
a count can move without the gate having run.

**Roadmap lint**: A CI check validates that:

- Every roadmap workstream references a valid spec section
  (`[§N.M]` exists in SPEC.md).
- No roadmap entry references a spec section marked `complete`
  unless the roadmap entry itself documents remaining work against
  that section.
- Completed workstreams are absent (presence means stale).

**Why gate, not report**: Advisory checks accumulate ignored
violations. A gate that fails CI forces immediate attention. The
cost of a false positive (fixing a stale tag) is minutes; the cost
of an uncovered spec section is a silent regression path.

### CI Pipeline Architecture §spec:ci-pipeline-architecture

*Status: in progress*

CI decides what may merge, and a check outside the ruleset's view
decides nothing. A merge gate that runs part of the suite on a pull
request and the rest later lets a change merge with failures nobody saw
until after it landed. The pipeline therefore runs every check that
gates a merge on the pull request itself, as jobs the ruleset's summary
checks depend on.

**The workflow orchestrates; each check is one command**: the quality
workflow decides which checks run, which gate a merge, and what they run
against, through its jobs, matrices, path filters and caches. Each job
runs one check, or a group of short ones, and each is one command a
developer runs the same way locally: `tools/ci/run.sh` with the names of
the subscripts under `tools/ci/`. A failing job names that command, so reproducing a failure
is one command, not a whole pipeline.

**What gates every pull request**: formatting, analysis with infos
fatal, the dart_code_linter rules, the import and dependency lints, the
`dart fix` gate, the spec coverage gate, the tests, the coverage
threshold, and the integration tests. Checks whose subject is a
generated artifact or a platform (the wire schema, the bridge daemon,
generated DI, the materials, LinuxCNC conformance and the platform
builds) run on every pull request that touches their sources, and skip
otherwise, which counts as passing. A wire-schema change that breaks the
other side therefore fails the pull request, as the single-source wire
contract requires (§req:constraints).

**Which packages a pull request tests**: every package, and the app. A
change reaches the code that consumes it, so a package whose own sources
are untouched can still break, and testing only the changed package
misses it. The coverage threshold also needs every suite's result.

**After merge**: a push to main runs the whole suite, with the checks a
pull request skips by path. The mutation gate alone keeps its path filter
(§spec:ci-coverage-gates). That run is a detection net, not a gate: anything it alone
catches has already merged, and it shall report the failure for an
immediate fix rather than wait for the next pull request.

**Why no quick and full tiers**: the full tier ran only in a merge queue,
which this repository has none of, so its checks ran only after merge
and gated nothing. The cheap checks among them take seconds and now gate
every pull request. The expensive ones run as parallel jobs, which costs
runner minutes but not the time a pull request waits.

**Nightly simulator soak**: a scheduled workflow repeats each simulator
suite several times a night and gates nothing. **Why repeat them**: the
suites time a real controller, so a fault can show in one run of many,
and a pull request makes one run. A failure there is a defect to
diagnose, in the app, the test or the simulator.

**Why the coverage run is the test run**: a second pass without coverage
runs every suite twice and finds nothing more.

**Governance has one implementation**: `quality / governance`, from
symphonize's governance lint, checks the governance documents' markdown,
heading addresses and SPEC status lines. The pipeline runs no second
copy of those checks. The changelog is Flywheel's output, so no lint
checks its shape.

**Local reproducibility comes from pins**: the Flutter SDK comes from
`.fvmrc`, dependencies resolve from the committed `pubspec.lock` with
the lockfile enforced, and each tool runs at a pinned version, so a
check run locally on Linux reproduces the same check in CI. `act` can
rehearse the workflow's Linux jobs before a push; it is not a parity
mechanism, and it cannot run the macOS and Windows builds.

**Why not one orchestrating script**: a script that decides which checks
run hides that decision from the ruleset. GitHub saw one job calling one
script, so a check the script skipped on pull requests left no trace in
the required checks. Moving orchestration into the workflow makes every
gating decision a job the summary checks depend on. `tools/build.sh ci`
remains a local convenience that runs the same subscripts in sequence;
CI never calls it, so it decides nothing.

**Rejected: a container for local runs.** `tools/ci-docker.sh` ran the
checks in an Ubuntu container to catch library differences macOS
development masked. Development on Linux and pinned toolchains remove
that gap, and a second environment definition would drift from the
runner image.

**Failure reporting**: each check names its failures where a reader
starts: the file and line for a format or lint finding, the test name
and assertion for a test failure. Each job writes them to its step
summary, so a failure is readable on the pull request's checks page
without opening the log. An agent fixing CI then fixes every reported
failure in one pass, instead of searching thousands of log lines and
pushing once per failure it finds.

**Cache strategy**: The thermion_dart native asset build (~5 min
cold, 62 MB cached) is the dominant CI cost. The cache key uses
the thermion_dart version from `pubspec.lock`, not the full
lockfile hash. Unrelated dependency changes (lint tools, test
utilities) do not invalidate the native build cache. The Filament
download cache uses the same key.

**Why the thermion version, not lockfile hash**: `pubspec.lock`
changes on every dependency add/upgrade. The native build depends
only on thermion_dart's source code, which changes only when its
published version changes. Keying on the version (~1 change per
month) vs the full lockfile (~5 changes per week) reduces cold
rebuilds from weekly to monthly.

**Release auto-merge**: Flywheel classifies each pull request by its
conventional-commit type and enables GitHub auto-merge for the types
listed under `auto_merge` in `.flywheel.yml`: `fix`, `chore` and `docs`.
`feat` and breaking changes are absent from that list, so they gate on
human review. The required checks are the gate for the auto-merged types.

**Why flywheel over release-please**: release-please accumulates
commits into a release PR, which suits monorepos needing linked
versions across packages. Rove publishes one versioned artifact, so the
release PR was pure latency — every release cost a second CI round
trip. Flywheel releases on push to the managed branch instead, and its
per-PR classification replaces the release PR's auto-merge gate.
release-please also chained its release job to a `workflow_run` gate on
CI, so any non-success on main — including a run cancelled by the job
timeout — silently starved releases.

**Required status checks**: the review ruleset requires
`flywheel/conventional-commit`, `quality / governance` and
`quality / correctness`, the check names the bug-free-happiness ruleset
template fixes for every adopting repository. Each `quality / <class>`
check is a summary job: it depends on every job in its class, always
runs, and fails when any of them failed or was cancelled. The jobs
behind a summary can be added, split or renamed without touching the
ruleset.

`quality / correctness` depends on every job that gates a merge, the
platform builds and LinuxCNC conformance among them, so a broken native
build blocks a merge rather than surfacing on a release tag. The
path-filtered jobs skip on unrelated pull requests, and a skipped job
counts as passing, so those pull requests do not pay for them. The path
filters run once, in the `classify` job that every other job waits for.
*Why*: a job that filters its own paths has already started its runner,
and a hosted runner bills at least a minute once it starts. Documentation
counts as unrelated wherever it lives in the tree. Only *required* checks gate
auto-merge; a workflow that merely runs on `pull_request` casts no vote.

**Why summary jobs, not job names**: a ruleset keyed to job names drifts
with every rename, matrix entry or reusable-workflow change, and a
required name that no job emits blocks every PR with no error. A check
that is not required casts no vote, which is how the Windows build sat
broken for six releases while every PR merged.

### CD Pipeline §spec:cd-pipeline

*Status: in progress*

CD produces unsigned artifacts for Linux, Windows, and macOS on
tag push via `cd.yml`. The workflow builds platform-specific
binaries and uploads them as release assets.

**Why the tag push, not the release event**: Flywheel creates the
release as a draft so assets can be attached before GitHub's immutable
releases freezes them. GitHub does not fire `release` events for
drafts, so the tag push is the only signal a draft-aware pipeline can
key off. `cd.yml` publishes the draft as its final step, and that
publish is what makes the release immutable.

Remaining work is signing, packaging, and distribution:

- **macOS signing**: Apple Developer ID codesigning and
  notarization. Blocked — requires Apple Developer account ($99/yr)
  and repository secrets for certificate and notarization
  credentials.
- **Flatpak packaging**: Flatpak manifest and Flathub submission
  via `flatpak-flutter`. Blocked — requires stable release cadence.

**Why unsigned first**: Unsigned builds validate the build matrix
and artifact pipeline without the cost and complexity of signing
infrastructure. macOS Gatekeeper warns on unsigned apps but does
not prevent execution for developer-mode users.

### Test Organization §spec:test-organization

*Status: complete*

Tests live under the owning package's `test/` directory. Root `test/`
holds only tests that require the full-app DI container, Flutter
widget bindings, or cross-package integration (hardware tests,
widget tests, integration tests).

**Import discipline**: Tests shall not import package internals via
`src/` paths from a different package. Root tests that need internal
types import `package:rove_application/testing.dart` instead of
`src/` paths directly. Single-package tests belong under the owning
package's `test/` directory.

**Test helper barrel**: `package:rove_application/testing.dart`
exports internal types (connection bloc, use cases, internal
services) for root-level integration tests without expanding the
production barrel.

---

## Planned Features (Not Started) §spec:planned-features

*Status: not started*

These features are documented in the product vision but have no
implementation yet:

- **Adaptive learning system** (Phase 3): Skill assessment, progressive
  UI complexity, expert mode. The interface adapts its detail level based
  on tracked user competency.
- **Touch-first interface** (Phase 3): Tablet-optimized controls, gesture
  navigation, high-contrast workshop display.
- **Configuration management** (Phase 3): JSON settings with GUI overlay,
  import/export for sharing.
- **Operation mode differentiation**: Through-cutting sheet goods mode,
  surface operations mode, production batch mode — each with
  mode-specific coordinate system defaults and validation rules.
- **ML collision prediction** (Phase 2+): Analyze toolpath patterns for
  collision risks, learn from near-miss events.
- **Intelligent error recovery** (Phase 2+): Context-aware diagnosis,
  automatic recovery procedures, learning from successful patterns.

---

## Code Quality & Static Analysis §spec:code-quality-static-analysis

*Status: in progress*

The codebase passes static analysis with strict settings across all
Dart analyzer modes and third-party quality tools. Rule sets target
the ~90th percentile of available checks — aggressive enough to catch
real bugs and enforce consistency, permissive enough to avoid
false-positive churn.

Every extracted package carries its own analysis configuration. CI
enforces all checks as blocking — no advisory-only gates that
accumulate ignored violations.

**Bloc surface**: CI shall run the recommended rules of `bloc_lint` on
every package that holds a bloc or a cubit. A bloc's public surface is
its events and its state. A query that another part reads
synchronously, such as the start refusal, may stay a member of the bloc
under an `ignore:` comment that names the rule, so each one is a visible
exception and a further one fails the build.

**Code conventions** (review-enforced where no lint exists):

- **Imports**: package imports (`package:<name>/…`) for cross-package
  and cross-layer dependencies, test files, and paths deeper than
  three levels of `../`; relative imports within a package for
  same-layer navigation and tightly coupled files (BLoC event/state
  pairs, related widgets).
- **Logging**: `package:logging`
  (`final _log = Logger('Name')`) — never `print`. `avoid_print` is
  promoted to error at the application root; packages inherit the
  convention by review pending package-level promotion.
- **DI access**: `context.read<T>()` inside Flutter widget code,
  `GetIt` everywhere else. Widgets resolving through `GetIt` bypass
  the widget tree's scoping and break testability.

All extracted packages carry analysis configurations at parity with
the root app: strict casts, strict inference, strict raw types, the
full lint rule set (including `avoid_dynamic_calls`,
`always_declare_return_types`, `cancel_subscriptions`, complexity
metrics), and `dart_code_linter` with matching rules and thresholds.
Flutter packages additionally enforce Flutter-specific lints
(`use_colored_box`, `use_decorated_box`, `sized_box_shrink_expand`,
`always-remove-listener`, `use-setstate-synchronously`).
`TransportService.errorStream` emits typed `TransportFailure`
objects — no `Stream<dynamic>` remains in the communication path.

**Why aggressive analysis**: CNC control software runs physical
machinery. Bugs that slip past analysis — untyped catches masking
protocol errors, null assertions in control logic, leaked stream
subscriptions — risk real-world damage. The cost of fixing a lint
violation is minutes; the cost of a masked bug at the spindle is
material and safety.

**Null-safety policy**: Non-null assertions (`!`) are forbidden in
production code paths except when preceded by explicit initialization
guards. Initialization order requirements must be encoded in APIs and
enforced with actionable runtime errors, not implicit crashes.

**Domain discriminators**: Domain entities use enums or sealed
hierarchies for state/type classification. Stringly typed discriminators
are disallowed in domain models; external string inputs must map to a
typed representation with explicit unknown handling.

**Error stream typing**: Domain error streams shall carry typed failure
objects, not `dynamic`. `TransportService.errorStream` currently
exposes `Stream<dynamic>`; infrastructure stores
`StreamSubscription<dynamic>` for transport/protocol coordination.
The target type is `Stream<CommunicationFailure>` (the sealed failure
hierarchy already exists in `cnc_machine_domain`). `dynamic` error
streams bypass `avoid_dynamic_calls` and hide failure structure from
consumers. See roadmap `type-error-streams`.

**Parsing resilience**: Parsers for external inputs (controller
messages, extended lines, file metadata) must be total and non-throwing.
Malformed inputs return null or a structured error result; they never
crash the process.

**Immutability enforcement**: Domain entities, value objects, BLoC
states, and BLoC events are immutable. All fields are `final`, all
constructors are `const`, and equality is value-based via `Equatable`.
State transitions produce new instances via `copyWith` — never field
mutation. Classes annotated `@immutable` so the analyzer flags
non-final fields. Collection parameters defensively wrapped with
`List.unmodifiable()` / `Map.unmodifiable()` in constructors to
prevent callers from mutating contents through a retained reference.

**Why**: FSMs in CNC control must have deterministic state transitions.
A mutable field on a BLoC state silently breaks equality checks,
`distinct` deduplication, and replay/undo semantics. A leaked mutable
list allows state corruption without any state transition. The
`@immutable` annotation and unmodifiable collections make these errors
compile-time or immediate-runtime failures rather than latent bugs
that surface under load at the spindle.

**Sealed class policy**: All closed type hierarchies — BLoC states,
BLoC events, domain result types, protocol message types — use
`sealed` classes. `abstract` base classes are reserved for genuinely
open extension points (repository interfaces, service contracts).
Sealed hierarchies enable exhaustive `switch` expressions checked by
the compiler. `default:` and wildcard (`_ =>`) cases are forbidden on
sealed and enum switches to preserve exhaustiveness guarantees.

**Why**: An `abstract` class permits subclassing anywhere — a new
subtype added outside the defining library silently passes through
every `switch` that lacks a `default`. `sealed` restricts subtypes to
the same library and makes the compiler verify every `switch` covers
all variants. In FSM code, a missed state is a missed transition —
the machine does nothing when it should act, or acts when it should
block.

**Equatable completeness**: Every `Equatable` subclass lists all
semantically relevant fields in `props`. The
`list-all-equatable-fields` DCL rule enforces this. A forgotten field
means two semantically different states compare as equal — BLoC
`distinct` deduplication drops the second emission, and the UI never
sees the change. An earlier decision (ADR-013, 2025) excluded
timestamps from `props` to avoid spurious emissions; it is superseded
— silently dropping semantically distinct states is a worse failure
mode than extra emissions. Timestamp fields
(`MachineAlarm.detectedAt`, `ProgramRunning.lastUpdate`) are
in `props` deliberately: they distinguish occurrences.

**Analysis rule coverage**: The analysis configuration targets
regression prevention — rules lock in invariants the codebase already
satisfies so that future changes cannot silently violate them.

Core Dart lint rules enforced at error level:

- `exhaustive_cases` — switch on enum-like class missing constants.
- `no_default_cases` — `default:` hiding missing enum/sealed cases.
- `cast_nullable_to_non_nullable` — `x as String` where `x` is
  `String?`.
- `parameter_assignments` — reassigning function parameters.
- `avoid_void_async` — `async void` swallows errors.
- `unnecessary_late` — redundant `late` on statics.
- `prefer_const_constructors` — missing `const` where available.
- `prefer_asserts_with_message` — `assert()` without diagnostic
  message.

DCL rules added:

- `list-all-equatable-fields` — `Equatable` subclass omitting a field
  from `props`.
- `avoid-missing-enum-constant-in-map` — enum-keyed map missing a
  variant.
- `no-magic-number` — unnamed numeric literals in logic.
- `avoid-unnecessary-conditionals` — `condition ? true : false`.
- `avoid-ignoring-return-values` — discarding return values that
  likely matter.

**Analyzer plugin**: the code rules that read Dart syntax run in a
first-party analyzer plugin, `packages/rove_analyzer_plugin`, built on
`analysis_server_plugin`. The root analysis options and each workspace
package's options declare it under `plugins:`, so a violation shows in
the editor and fails the root `flutter analyze --fatal-infos` in
`tools/ci/analyze.sh`.

- The analysis server takes plugins only from the options at the
  workspace root, so the root analysis shall cover every workspace
  package's `lib/`. A plugin started from one package analyzes the whole
  workspace, so the package analysis runs pass `--no-plugins`.
- The plugin package shall not be a workspace member. It pins
  `analysis_server_plugin` and `analyzer` exactly, because their API
  changes with each Dart release, and a member's pins would bind every
  workspace package. The root analysis
  excludes the plugin package, because a second context without the
  plugin lets the server report analysis finished before the plugin's
  diagnostics arrive.
- Each rule reads syntax only and decides from the file's path which
  files it checks. Rules that read pubspecs, the file layout or the
  package graph stay in scripts (`tools/lint-boundary.sh`,
  `dependency_validator`, the DI-module rule of
  `tools/lint-seam-boundary.sh`).

*Why the scripts stay beside the plugin*: a plugin that fails to compile
or to resolve reports nothing, and the analysis still passes. The
scripts keep each rule failing CI until a check fails when the plugin
does not run.

**Dependency minimization**: Third-party dependencies used for a single
feature that Dart's stdlib covers are removed. `BehaviorSubject`
(replay-last-value semantics) is replaced by `Stream.multi()` with a
cached current value, eliminating the `rxdart` dependency entirely.

### Package Boundary Enforcement §spec:package-boundary-enforcement

*Status: complete*

Package isolation enables independent testability. When boundaries
drift, packages accumulate hidden coupling that prevents extraction
and focused testing. The `sticky_hierarchical_scroll` extraction
demonstrated this: edge-case regressions only surfaced when the
package could be tested in isolation with its own example app.
Automated enforcement preserves the isolation that makes focused
testing possible.

CI shall validate that each monorepo package imports only its
declared monorepo dependencies. When a `.dart` file under a
package's `lib/` directory contains an `import` of a monorepo
package not listed in that package's allowed dependencies, CI shall
fail with a structured error identifying the file, line, and
disallowed import.

The check runs in `tools/ci/lint.sh` alongside existing domain
purity and restricted import checks. The allowed dependency graph
is encoded as a CI gate — not as prose convention or review-time
judgment.

**Boundary scope**: Three complementary mechanisms enforce package
boundaries at different granularities:

| Mechanism | Scope | Catches |
|-----------|-------|---------|
| Boundary lint (this section) | Inter-package monorepo imports | Wrong monorepo dependency added to pubspec and used |
| `dependency_validator` | Declared vs actual deps | Undeclared transitive imports, phantom deps |
| `avoid_relative_lib_imports` | Intra-package `src/` privacy | Direct `src/` path imports from outside |

**Why a repo-level script over per-package tests**: Boundary
enforcement is a repo-level concern. A script runs even when
package tests are broken, changes to the allowed graph require
editing one file (not N test files), and the mechanism is
consistent with existing `lint-restricted-imports.sh` and domain
purity checks. See [§spec:package-structure] for the package dependency graph.

### Layer Purity Enforcement §spec:layer-purity-enforcement

*Status: complete*

Four properties that the layering depends on are stated as lints, so
they hold by construction and not by review
(§spec:layered-design).

- A domain package (`cnc_machine_domain`, `rove_domain`) shall not read
  the wall clock or create a timer. Time enters a domain function as
  an argument, or through a port the caller supplies.
- A widget shall not resolve a dependency from the service locator.
  Only the integration layer (`AppIntegrationLayer`) resolves from it,
  and widgets read what it provides from their context.
- A component shall create a `StreamController` only to publish a fact
  or a sequence it owns. The infrastructure and backend packages may
  create one. In the domain packages and `rove_application`, only a
  file the lint's allowlist names shall create one. The presentation,
  UI and every other package shall create none.
- Only `rove_ui` shall call `setState`.

Each rule is enforced twice. The analyzer plugin
(§spec:code-quality-static-analysis) reports a violation in the editor
and fails the root analysis, and `tools/lint-restricted-imports.sh`
fails the same lint run as a restricted import
(§spec:package-boundary-enforcement). Both scan `lib/` only, because
tests legitimately drive fake time, seed the locator and feed streams.

**Why**: a domain function that reads the clock cannot be tested as a
table and cannot be replayed (§spec:seam-correctness-testing). A
widget that reaches into the locator hides its dependencies from its
constructor and from its tests, which then mutate global state to
supply them. A stream is how a component publishes what it owns, so a
stream kept current from another component's state is the copy
§spec:derived-state forbids; naming each publisher in the inner layers
makes a new one a decision. A widget's own state stays in the widget
layer, and state another layer holds lives in that layer's bloc or
view model.

### Derived State Ratchet §spec:derived-state-ratchet

*Status: complete*

The derived-state rules (§spec:derived-state,
§spec:memoized-derivations, §spec:event-journal) hold only where each
component follows them, and a review checks one change at a time. A
survey of the whole tree against them found about twenty copies kept
current by events.
Each was in tested code, and each failed only when two components ran
together. The status panel showed a closed link's position as live,
and a second controller showed the first controller's pins. A survey
finds only the copies present when it runs. Two
rules keep the count of copies falling: a lint that refuses new ones,
and a composed test with every fix.

**Shape count.** A lint counts the code shapes that keep a copy by
events, in the application, infrastructure, presentation and UI packages:

- a field assigned inside a stream subscription's callback;
- a call that clears or resets another component's state;
- a build method that reads a provided value's state without subscribing to it;
- a rebuild filter that ignores the states it is given;
- a request a component handles by returning its own state to its
  resting value, such as a reset, clear or acknowledge request, outside
  the event journal;
- a state field that holds an operation's outcome or message, such as a
  field named for an error, a message, a result or the last attempt;
- a write of an event task or a toast by a path other than the event
  journal (§spec:event-journal).

Each count is checked against a committed baseline. A change may lower
a count and shall not raise it, and a change that lowers a count lowers
the baseline in the same commit, as the frame budget does
(§spec:frame-budget-ratchet). A component that owns the value it
assigns marks the site with the fact it owns, in a `// owns:` comment on
the site's line or the line above, and the mark does not count. Review
checks each mark. The counts live in `.count-baseline` beside the frame
budget's.

The analyzer plugin (§spec:code-quality-static-analysis) and the count
test, `test/lint/derived_state_shape_count_test.dart`, read the sites
from one library, `packages/rove_lint_shapes`, so the editor and the
count find the same sites. The count test shall fail unless each count
equals its baseline. The plugin shall count each shape across the
scanned packages and, while the count is above the shape's budget,
report every unmarked site of that shape. A shape within its budget
reports nothing.

*Why every site*: one file cannot tell which of a shape's sites is the
new one, so the plugin names them all and the change that raised the
count is among them.

*Why a count*: the tree holds known matches that the roadmap queues for
repair. A ban would wait for all of them, and an allowlist of files
never shrinks. A count lets CI refuse the next copy now, and each repair
lowers it. The lint matches code shapes, so it misses a copy written
another way, and a mark is a claim that review checks.

**Composed scenarios.** A fix for a defect that crosses two components
shall land with a failing scenario in the composed replay
(§spec:derived-state).

- The scenario drives the composed application, with only the link
  scripted, through the case the defect needs. Examples are a setting
  written by another sender, offsets changed by another sender, a
  controller restart over an open link, and a command the controller
  refuses.
- The scripted controller answers from state the scenario sets, so a
  scenario can change a setting, an offset, or the controller's
  power-on state.
- After the case, the application shall show the state a freshly
  composed application shows on connecting to a controller in the same
  state with the same operator facts. The comparison covers the state
  the reconnect check of §spec:derived-state compares.
- The scenario stays in the replay suite after the fix lands.

*Why*: a unit test of the repaired component passes while the copy's
source goes untested, and only the composed application shows which
component kept a copy. A fresh application holds no copy, so equality
with it checks every holder the comparison names, including those the
fix did not touch. Each fix adds a case, so the suite grows from defects that
happened.

*Why both*: a scenario finds a stale value whatever its shape, but only
on the path it drives. The lint covers widgets, which the replay does
not compose, and paths no scenario drives.

*Rejected — generated event sequences checked at every step*: stateful
property testing, as Hypothesis does it, needs a controller model per
backend, a generator, a shrinker, and simulated time. Nothing yet shows
it finds what scenarios miss. It is reconsidered when defects reported
from the bench or the simulator keep escaping a growing scenario suite.

*Rejected — dependency-tracked keys*: a memo whose key records the
inputs its function reads cannot miss one, as signals libraries do. It
changes how every owner exposes its state, and an input read around the
tracker escapes it, so a lint would still be needed.

*Rejected — a periodic survey*: it costs a full review of the tree each
time, and nothing holds between surveys.

### Closed-Set Value Typing §spec:closed-set-value-typing

*Status: in progress*

The "Domain discriminators" rule above is enforced concretely:
every closed semantic set in the codebase is represented in the
domain by a typed Dart enum or sealed class. String form exists
only at the persistence or wire boundary, with explicit handling
of unknown inputs at the conversion point.

**Why**: stringly-typed closed sets allow drift between producer
and consumer to compile cleanly, then fail at runtime on the
unhappy path that nobody tested. CNC control surfaces this as
silent fallback (a corrupt persisted variant resets the
visualizer without notice), as comparison bugs (a job session
whose `activeCoordinateSystem: "g54"` lower-case slips past
`==` against `"G54"`), and as opaque UI rendering (the User
Tasks panel printing `lineIndex: 12, errorCode: 22` instead of
formatted fields).

**Boundary discipline**: each closed set has exactly one
serialization point. The domain layer manipulates the typed
value; only the repository, mapper, or wire-protocol parser
touches the string form, and each is responsible for explicit
fallback when a string does not resolve to a known variant.

**Closed sets in scope**:

| Set | Domain type | String boundary | Unknown-input policy |
|---|---|---|---|
| Visualizer theme variant | `rove_ui.VisualizerThemeVariant` | `AppPreferencesRepository` (SharedPreferences) | Log and use the default variant (`classic`); persist the corrected value on next save |
| Active work coordinate system | `cnc_machine_domain.WorkCoordinateSystem` over nine systems, G54 to G59.3 (carried by `CoordinateUpdate`, `MachinePosition`, `JobSession`) | grblHAL and LinuxCNC backend status parsers; `JobSession.toJson` / `fromJson` through `WorkCoordinateSystem.gCodeName` / `fromGCodeName` | A status parser drops a value that names no system, so the update carries none and the last reported system stands; `JobSession.fromJson` throws a `FormatException` naming the value, and the repository logs it, clears the stored session, and loads none |
| VS Code theme base type | `workbench_shell.VscodeBaseType` (`{light, dark}`) | `VscodeColorThemeLoader.parse` | Inferred from `type`/`uiTheme`/name; high-contrast (`hc-black`, `hc-light`) themes classify by inferred lightness with a parse-log entry — first-class hc support is out of scope |
| User task structured data | sealed `UserTaskPayload` per `UserTaskFactory` variant; `ProgramError.details` removed | None — payloads stay in-memory only | n/a |

**UserTask payload variants**: each `UserTaskFactory` constructor
that today passes a `metadata` map carries a typed payload field
instead. The payload is a sealed hierarchy (`UserTaskPayload`)
with one variant per factory that needs structured data —
`StreamingErrorPayload(lineIndex, errorCode, commandText, errorDescription?)`,
`AlarmPayload(alarmCode)`, `FileFailurePayload(filename, reason)`,
`ValidationCountPayload(blockingCount, warningCount)`,
`PortAdvisoryPayload(connectedPort, configuredPort)`, and so on.
Factories that today pass no metadata stay payload-less.
`ProgramError.details` is removed — call sites that need
structured context construct the `UserTask` payload directly
when reporting the failure, since the payload is the only
consumer of `details` today.

**Panel rendering**: `UserTaskItem` switches exhaustively on the
`UserTaskPayload` variant to format task-specific fields with
appropriate labels, replacing the current generic `key: value`
join. Tasks without a payload render no metadata block.

**Alternatives considered**:

- **Make `UserTask` itself sealed (one subtype per factory).**
  Rejected: bigger change with no observable benefit. Existing
  consumers (`UserTasksRepository`, `UserTaskItem`, the status
  bar aggregator) discriminate by `UserTaskType` (severity) and
  `UserTask.id`. A sealed `UserTask` would force pattern
  matching across ~40 variants where the existing
  severity-and-id discrimination is sufficient. A sealed
  payload field captures the structured-data contract without
  fragmenting the entity.
- **Reuse `gcode_core.GCodeWCS` for the active work coordinate
  system.** Rejected: the live path carries nine systems, G54 to
  G59.3, and `GCodeWCS` names six, so it cannot hold G59.1, G59.2,
  or G59.3.
- **Extend `VscodeBaseType` with `highContrastDark` and
  `highContrastLight`.** Rejected for now: no consumer treats
  `hc-*` themes specially today, and the lightness-inference
  fallback produces a usable result. A future spec section can
  promote `hc-*` to first-class support by widening the enum
  without changing the §spec:closed-set-value-typing contract.

---

## Opencore Architecture §spec:opencore-architecture

*Status: in progress*

The architecture supports multiple editions built from a shared
codebase. The **open edition** (this repository, BSD-3-Clause) is a
fully functional CNC sender. A pro edition can extend this by importing
the open packages and registering functionality through the extension
model described below.

### Brand Identity §spec:brand-identity

*Status: in progress*

The project name is **Rove**. The Flutter application, window title,
and all user-facing strings use this name.

The platform bundle identifier is `com.rovecnc.rove`.

**Package naming policy**: The prefix tracks *design intent*, not repo
location. The test: could someone use this package without knowing Rove
exists? If yes, no prefix.

| Prefix | Design intent | Examples |
|--------|---------------|---------|
| `rove_` | Shaped by Rove's app requirements | `rove_domain`, `rove_ui`, `rove_app` |
| `cnc_` | CNC-domain-specific but not Rove-specific | `cnc_machine_domain`, `cnc_scene_description` |
| *(none)* | General-purpose wrapper or library | `gcode_core`, `grblhal_protocol`, `hidapi`, `tech_vis` |

Unprefixed packages wrap an external standard, protocol, or library —
their design decisions are driven by the thing being wrapped, not by
any consuming application. Moving an unprefixed package into the
monorepo for build convenience does not add a prefix; monorepo
membership is orthogonal to naming. All packages regardless of prefix
may set `publish_to: none` if they have no independent pub.dev use
case.

### Package Structure §spec:package-structure

*Status: in progress*

The monorepo extracts application logic into packages so that a pro
edition can depend on them without forking.

| Package | Contents | Flutter dependency? |
|---------|----------|---------------------|
| `camera_rig` | Orbit camera: rig, cinematographer and director; films a subject through a lens | No |
| `gcode_core` | G-code parser, path model, motion plan | No |
| `grblhal_protocol` | grblHAL wire protocol, parser, commands | No |
| `cnc_machine_domain` | Machine state, alarms, coordinates, config | No |
| `cnc_scene_description` | CNC scene types, visual encoders, G-code and axes scene builders | No |
| `tool_geometry` | Procedural CNC tool mesh generation | No |
| `rove_domain` | App domain: entities, repositories (abstract), services | No |
| `rove_application` | BLoCs, cubits, use cases, app services | No |
| `rove_presentation` | View-model cubits that combine and shape application state for the UI | No |
| `rove_infrastructure` | Transport, repository impls, and the composition root that registers the backends | Yes (shared_preferences, path_provider) |
| `rove_backend_grblhal` | grblHAL's implementations of the backend seam | No |
| `rove_backend_linuxcnc` | LinuxCNC's implementations of the backend seam | No |
| `tech_vis_renderer` | Engine-neutral renderer interface and the scene element types it takes | No |
| `rove_rendering` | Thermion scene renderer backend, visualizer theme | Yes (thermion_flutter) |
| `tech_vis_thermion` | Thermion drawing of `tech_vis` primitives: the convention mapping, billboard textures, quads, markers, meshes, their materials and per-frame placement, and line packing | No |
| `rove_ui` | Shared Flutter widgets, views, layouts, theming | Yes |
| `libusb` | Dart FFI wrapper for libusb (control transfers) | No |
| `dfuse` | DfuSe protocol, Intel HEX parser over libusb | No |

**The rendering package**: `rove_rendering` holds the Thermion
implementation of `CncSceneRendererBackend` and the visualizer theme
factory. It depends on `cnc_scene_description`, `tech_vis_renderer` and `tech_vis_thermion`, and on no other
monorepo package, and `rove_infrastructure` does not depend on it, so
transport and persistence code builds and tests without the rendering
engine. The app shell binds the backend at its composition root.

The root `lib/` retains only the open-edition app shell: `main.dart`,
`app.dart`, and DI module registration that wires all open packages.

**The two domain packages**: `cnc_machine_domain` holds what any CNC
sender needs to model a machine and the backend seam: machine state,
commands, configuration, safety and envelope rules, and the ports the
backends implement. `rove_domain` holds what Rove the application
adds on top: preferences, job sessions, program running and
validation, and performance monitoring. The boundary test is whether
the type describes the machine or describes the application's use of
it. `rove_domain` re-exports
`cnc_machine_domain`, so application code has one domain import and
the machine domain stays free of application concepts. A backend
package describes a machine, so it shall depend on `cnc_machine_domain`
and not on `rove_domain`, and the boundary lint refuses the import.

Scroll widget packages (`line_snap_scroll_physics`,
`sticky_hierarchical_scroll`, `fixed_line_view`, `repl_view`) publish
to pub.dev from an external monorepo. Rove consumes them as
version-pinned pub dependencies.

Generic and CNC-domain packages (`tool_geometry`, `tech_vis`,
`grblhal_protocol`, `gcode_core`) publish to pub.dev. Packages
currently in-monorepo retain `packages/` with `path:` overrides in
the workspace `pubspec.yaml` so local development sees source
changes immediately. `publish_to:` is
removed; pub.dev metadata (`description`, `homepage`, `repository`,
`issue_tracker`, `topics`) is added.

**Publishing lifecycle**: Generic packages start in-monorepo and
graduate to external repos once their APIs stabilise and external
contributors materialise. CNC-domain packages may publish but
remain in-monorepo — they share test fixtures and development
velocity with Rove and have no natural external-contributor base.

| Track | Packages | Repo | Versioning |
|-------|----------|------|------------|
| External standalone | `flutter_scroll_kit`, `tech_vis`, `workbench_shell` | `flutter_scroll_kit`, `tech_vis`, `workbench_shell` | Independent semver |
| In-monorepo | `tool_geometry`, `grblhal_protocol`, `gcode_core`, `tech_vis_renderer`, `tech_vis_thermion` | Rove monorepo | Independent per-package semver |

The scroll primitives share consumers and testing patterns, so they
ship as one package under one version. `tech_vis` is
a general-purpose technical visualization toolkit (annotated 3D,
dimensioning, leader-line callouts, labeled AABBs) with an audience
beyond CNC — architecture, wiring diagrams, rack elevations — and
warrants its own identity and repo. `workbench_shell` is generic
workbench chrome (VS Code-style layout, theme loader, structural
primitives) with appeal to any Flutter desktop application. It has
graduated to its own repository
([`repentsinner/workbench_shell`](https://github.com/repentsinner/workbench_shell),
BSD-3) because it is reused by an unrelated application outside the
Rove project. Two forces drove the split: depending on a
standalone BSD-3 package is cleaner — legally and organizationally —
than vendoring chrome out of a CNC-domain monorepo; and the
physical repo boundary makes chrome→domain coupling structurally
impossible (rove symbols are unavailable to the package) rather
than only lint-discouraged, closing the gap the import lint cannot
see (e.g. host-name string literals). The accepted tradeoff is
cross-repo coordination cost on seam-crossing changes. Rove
consumes the extracted package as a version-pinned git dependency,
swapping to pub.dev hosted constraints once published — the same
track as `flutter_scroll_kit` (§spec:scroll-widget-packages). Form controls are
deliberately out of scope — see [§spec:workbench-shell-ui-primitives] for the re-promotion gate.

**Publish prerequisites**: Each package must have (1) no `src/` exports
consumed by other packages (clean public API), (2) LICENSE file (BSD-3),
(3) README with usage example, (4) `dart pub publish --dry-run` clean,
(5) CI coverage (analyze + test) in the publishing repo.

**Graduation cleanup**: A package's detailed rationale lives where
the code lives. When a package accumulates enough design rationale
to warrant package-local governance, it acquires its own SPEC.md
and the corresponding sections in root SPEC.md prune to integration
notes — which package version Rove pins, which Rove-specific
constraints govern the integration, and which bridge code lives in
the Rove application layer. This cleanup is a prerequisite for
publishing: a public API commits to stable docs, and stable docs
cannot be split across two sources of truth. The same principle
applies to a package's later move from in-monorepo to its own
external repo — root SPEC retains only the integration note.

**Boundary cleanup before publishing**: Two packages required boundary
work before they can publish:

- `tech_vis`: The package boundary is defined by a domain test: if
  a non-CNC visualizer would need the type, it belongs in `tech_vis`.
  Completed: `SceneLayoutConstants` split (CNC values moved to
  `CncLayoutConstants`), leader-line geometry and callout opacity
  moved to `tech_vis`, coordinate frame descriptors added,
  `BoundingBox` moved from `gcode_core` (`gcode_core` re-exports for
  backward compat), and `BoundingBoxFactory`, `EnvelopeLabelFactory`,
  and `FilledRectangleFactory` moved to `tech_vis`. `tech_vis` then
  replaced its scene graph, theme, and backend interfaces with typed
  primitives, so the scene model — description, categories, elements,
  keys, frame context, and `CncSceneRendererBackend` — lives in
  `cnc_scene_description` (§spec:visualization-package-structure).

- `gcode_core`: Decoupled from `grblhal_protocol` via the
  `MachineKinematics` interface. Controller-specific config enters
  through this generic interface; the application layer adapts domain
  `MachineConfiguration` to `MachineKinematics` at the boundary.

**Status panel ownership**: `rove_application` shall own the pin key
format, and the Status view shall map its section titles onto it, so
the status poll chooses HAL pins without reading view wording. The
Status tree shall have one view model, `MachineStatePanelCubit`, which
combines the owner states the tree reads.

`SlotId`, `SlotRegistry`, `SidebarSlot`, and `SidebarZone` are
rove-owned UI extension points in `rove_ui`. They briefly lived in
`workbench_shell`, but the chrome never consumed them, so they returned
to rove; `rove_application` no longer references a slot type or depends
on the chrome. Each shell binds its registry at its composition root
(§spec:extension-model).

None of these relocations affect external consumers. All are
internal boundary hygiene that reduces coupling between
application and UI layers.

**Boundary enforcement**: The allowed inter-package dependency graph
is enforced by CI as described in [§spec:package-boundary-enforcement]. This prevents boundary
drift after extraction work completes.

**SDK constraint policy**: Two tiers. Publishable packages
(`gcode_core`, `grblhal_protocol`, `tool_geometry`, and the
scroll widget packages) target `^3.10.0` — the language feature floor
for dot shorthands — to maximize downstream compatibility. Internal
packages (`rove_domain`, `rove_application`, `rove_presentation`,
`rove_infrastructure`, `rove_backend_grblhal`, `rove_backend_linuxcnc`,
`rove_rendering`, `rove_ui`) and the root app target current stable (currently
`^3.11.0`) to leverage the latest SDK.

Formatting consistency is enforced by CI running `dart format` from
the workspace root, which applies the workspace's SDK version
regardless of per-package constraints.

### Extension Model §spec:extension-model

*Status: complete*

The architecture is extensible at two levels: services and UI.

**Service extension**: The app shell uses `injectable` + `GetIt`. DI
modules (`BlocModule`, `DomainModule`, `InfrastructureModule`) live in
`rove_application` so that any app shell can discover them via
`@InjectableInit`. The open shell calls `configureOpenDependencies()`.
A pro edition can extend this with its own shell, whose
`@InjectableInit` names the open modules and its own, and registers
additional or replacement services. The edition is determined by which app shell is
built — no conditional compilation or feature flags.

For services whose concrete differs between editions, modules
register only the concrete type and the shell's composition root
binds the abstract — see [§spec:route-construction-service] for the canonical pattern and
rationale.

**UI extension**: The open UI defines named extension slots —
placeholder regions in layouts where additional widgets can be
inserted. Slot content is registered via DI during app initialization.
Unregistered slots render empty or with default content.

The slot registry is **rove-owned**: `SlotId`, `SlotRegistry`,
`SidebarSlot`, and `SidebarZone` live in `rove_ui`, not in the
`workbench_shell` chrome. The chrome never consumed them — its only
extension seam is the `sidebarBuilder` callback the host hands
`WorkbenchLayout`. Each shell binds its `SlotRegistry` at its
composition root, following the edition-differing pattern
(§spec:route-construction-service): the open shell binds an empty
registry (`lib/di/injection.dart`), so `rove_application` references no
slot type and does not depend on the chrome; a pro edition can extend
this by binding a populated registry. `rove_ui`
feeds the chrome's `sidebarBuilder` from whichever registry is bound.

**Sidebar slot**: A sidebar slot adds a full activity section to
the activity bar — icon, label, and content widget. Each slot
declares a `zone` (`SidebarZone.main` or `SidebarZone.bottom`) and a
numeric `sortOrder`. The activity bar has two visual zones: main
(top) and bottom (separated by expanding space). Built-in sections
occupy fixed sort values — Session Init = 100, Explorer = 200,
Run Job = 300 in the main zone; Settings = 900 in the bottom zone.
Registered slots interleave by sort order within their zone; default
sort order is 250 (between Explorer and Run Job in the main
zone). When selected, the primary sidebar displays the slot's content
widget. The open edition registers no sidebar slots; the activity bar
renders identically to today. `SlotRegistry` carries sidebar
registrations as structured objects (icon, label, zone, sort order,
content builder), not bare widget builders.

Why zone + sort order over anchor-based positioning: anchors couple to
built-in section identifiers — adding or renaming a section breaks
existing registrations. Numeric sort is stable and composable across
independent extensions that do not coordinate with each other.

**Content replacement slot**: A content replacement slot identifies a
site in the UI where registered content replaces the default widget.
`SlotId.jogControls` marks the jog control region in the session
sidebar. When populated, the registered widget replaces the default
discrete jog controls. When empty, the default controls render.
Content replacement slots are one-to-one: only one registration per
slot ID is valid.

**Discrete jog widgets**: The default jog controls — directional
d-pad, distance selector, feed rate selector, Z axis controls — are
standalone importable widgets in `rove_ui`. Both the open edition
(default jog controls) and extension editions (composed alongside
additional input methods) use these widgets as building blocks. They
accept machine state and emit jog commands through their public API
without assuming a specific layout or parent context.

**Why slots over conditional imports**: Conditional imports couple the
open codebase to extension package existence at compile time. Slots
keep the open edition self-contained — it compiles and runs with zero
knowledge of extension packages.

---

## Firmware Update §spec:firmware-update

*Status: not started*

Operators need to update grblHAL controller firmware. Today this
requires bench tooling (`dfu-util`, STM32CubeProgrammer) or
gSender's fragmented workflow (manually type `$DFU` in console,
wait for connection drop, switch to flash dialog, select synthetic
DFU port — no recovery if interrupted).

**Workaround**: `dfu-util -a 0 -s 0x08000000 -D firmware.hex`
after entering DFU mode via `$DFU` in any grblHAL console.

**Planned approach**: A standalone `dfuse` Dart package (CLI +
library) that flashes any DfuSe-compatible STM32 device. Not a
sender feature — DfuSe is not CNC-specific. Two packages, same
shape as `hidapi` / `mpg_pendant`:

- **`libusb`** — Dart FFI wrapper (build hook, `@Native`
  bindings). Only control-transfer surface (~8 functions).
- **`dfuse`** — DfuSe protocol + Intel HEX parser over libusb.
  Ships `bin/dfuse.dart` CLI: `dart run dfuse flash firmware.hex`.

Rove integration is thin deferred glue: send `$DFU` over WebSocket,
hand off to `dfuse`, detect DFU-mode devices at launch for recovery.
Deferred until core sender features are solid.

**Why standalone-first**: Bolting peripheral features onto a sender
before the core ships well is how projects end up with a dozen
half-finished capabilities. The `dfuse` package can ship and be
useful independently.

**Why `$DFU` is not universal**: The command is a Sienci Labs
bootloader plugin (`boot_ent_plugin.c`), not grblHAL core. Other
boards use SD card bootloaders (copy `firmware.bin`, power cycle)
or UF2 (USB mass storage drag-and-drop). Both are idempotent and
crash-safe — preferred long-term over stateful USB DFU. Board
capability detection via `$Commands` determines what is available.

---

## LinuxCNC Backend §spec:linuxcnc-backend

*Status: in progress*

LinuxCNC machines have no modern remote sender; the reference
machine (a Shapeoko 5 Pro retrofit running LinuxCNC 2.9 with
EtherCAT servos) cannot connect to Rove. The system supports
LinuxCNC as a second controller backend alongside grblHAL.
(REQUIREMENTS §req:problem-statement, §req:constraints.)

The domain is millimetres throughout; LinuxCNC reports every length and
rate in the machine units its INI configures (`[TRAJ] LINEAR_UNITS`). The
backend shall convert at the seam in both directions, with one scale: the
`linear_units` (machine units per millimetre) of the latest snapshot on the
open link.

- Inbound, the parser shall scale positions, the G5x, G92 and tool offsets,
  the envelope limits, the live feed, and the INI velocities to millimetres.
- Outbound, a jog's distance and rate shall convert to machine units.
- A G-code line the app generates shall go as written: a line that carries
  a length or a feed rate names `G21` itself (§spec:motionplan-hierarchy),
  so the backend shall not add a units word. An operator's console line
  shall go as typed (§spec:mdi-console). `G10 L20` work zeroing, the home
  stores, `G92.1` and the override scales carry no units and pass
  unchanged.
- The units are unknown before a link's first snapshot and whenever a
  snapshot's `linear_units` is missing (0, the proto3 default), negative, or
  not finite. While they are unknown the parser shall carry no length from
  the snapshot, the backend shall refuse a jog, and a sanity task shall say
  so. The backend shall not assume millimetres.

*Why*: `linear_units` rides every snapshot, so the controller is the source
of truth for its units and nothing above the seam needs to know them.
Rejected: a units setting on the profile, which can disagree with the INI.
The interpreter reads an MDI line in its modal units (`G20`/`G21`), not in
the machine units, and the snapshot does not report them, so no scale
converts a G-code line honestly; `G21` on the line does, at the cost of
leaving the interpreter in millimetres afterwards. Assuming millimetres for
unknown units would move an inch machine 25.4 times too far.

**Stored parameters.** The status channel carries the active work system's
offset alone (`g5x_offset`). The interpreter holds every work offset and
the stored G28 and G30 positions as persistent numbered parameters: 5221 to
5390 for G54 to G59.3, ten to a system with the XY rotation last, and 5161
to 5169 and 5181 to 5189 for G28 and G30, in machine coordinates and machine
units. It writes them to the parameter file the INI names
(`[RS274NGC] PARAMETER_FILE`) when it synchronises with task, not when a
`G10` or `G30.1` runs.

- The bridge shall answer a parameters request with every work offset and
  the stored G28 and G30 positions, read from the parameter file. When the
  interpreter is idle outside auto mode the bridge shall ask task to
  synchronise first (`task_plan_synch`); in auto mode, and while the
  interpreter reads, waits, or is paused, it shall read the file as last
  written. Task refuses the synchronisation in auto mode with the
  interpreter idle, where a program leaves it, and reports the refusal as
  an error. A file it cannot read gives an answer with no values.
- Every status snapshot shall carry a parameter epoch, one per bridge, that
  moves when the echoed command serial, the task state or mode, or the
  interpreter or executor state changes, or the parameter file is written.
  The bridge's own synchronisation shall not move it.
- The LinuxCNC backend shall translate the offsets query to the parameters
  request, map the answer to the fixture-offset updates of `$#` (G54 to
  G59.3, G28, G30) in millimetres, and report the query answered after
  them. A moved epoch shall name the offsets stale; a link's first snapshot
  names nothing, because the bridge's hello owes them.
- The distributor shall deliver a query's answer after every update the
  message that carried it set, so a consumer that reads the offsets on the
  answer finds all of them.

A change becomes visible to the app at the first snapshot at rest after the
interpreter has run it: the epoch moves while the line runs, the refresh
holds its query until the controller is at rest, and the bridge's synch
then writes the line's effect. A `G10` or `G30.1` from the app, from
another client, or from the native GUI shows the same way, because each
reaches task as a command.

*Why synchronise, not read the file alone*: the file lags the interpreter by
every line run since the last synch, so a `G10` or `G30.1` run in MDI mode
reads as the old value until the next MDI line, mode change, or abort.
LinuxCNC documents the synch as updating the file with live values from the
interpreter. *Why not synchronise during a run*: task refuses the synch
while a program reads, with an operator error, and a synch while an MDI
line runs re-reads the interpreter's world model in the middle of the line. *Why an epoch,
not the values in every snapshot*: the values are current only after a
synch, and a synch per poll would rewrite the parameter file at display
rate. *Residual*: a command from another process whose serial equals the
last one echoed, between two polls, with no change of mode, state or file,
moves nothing; the next command that does moves the epoch.

### Backend Seam §spec:backend-seam

*Status: complete*

The domain model is controller-neutral (§spec:machine-state-abstraction): position, safety,
activity, and capability types carry no protocol flavor. Each
backend supplies parallel implementations at the same seams:

- a protocol package (wire parsing; peer of `grblhal_protocol`),
- a protocol service (framing and polling; peer of
  `GrblProtocolService`),
- a fingerprint that identifies the backend's controller on a new
  link, and the handshake its session completes
  (§spec:backend-detection),
- an initializer that brings a connected controller to an operable
  state (`ControllerInitializer`),
- a message parser mapping wire messages to domain updates,
- a program pacing (`ProgramPacing`): who holds a running program
  and decides when its next line executes,
- a state adapter mapping native state to
  `(SafetyState, ActivityState, Set<MachineCapability>)` (§spec:machine-state-abstraction),
- a command translator from domain commands to wire commands,
- link traits: which text a line can carry, which line commands a jog,
  and whether the homed report can trail the answer to a home command,
- a message plane: how a message is typed and attributed as it
  crosses the command seam (§spec:grblhal-message-routing),
- a configuration adapter populating `MachineConfiguration`
  (machine envelope, rates).

The domain packages define each seam as an interface.
`cnc_machine_domain` exports the contracts that only a backend
implements (the driver, the command translator and its wire forms, the
message plane, and the link traits) from a library of their own, `backend_seam.dart`, apart from
its main library. The layers above the seam shall not import
`backend_seam.dart`, and the seam lint refuses the import. Each backend's
implementations live in its own package, `rove_backend_grblhal` or
`rove_backend_linuxcnc`, and neither backend package depends on the
other. A backend package's library exports one driver; everything else
in it is internal. The driver holds what the app knows of a backend
before a link exists: the backend's identification prompt, its
fingerprint, and the interval its status is polled at
(§spec:protocol). For a link its backend identified, the driver builds
that link's session (§spec:backend-detection). The session supplies its
backend's implementation of every seam shared code reaches.

- The DI module of `rove_infrastructure` shall be the one place in the
  app that names a backend. It shall construct each driver once and hold the
  drivers in one registry.
- The registry shall hold exactly one driver for every backend, and
  shall refuse to be built otherwise.
- Shared infrastructure shall reach a backend only through the session
  of the open link, and shall hold no branch on the backend.
- A seam that some backends do not implement shall be an optional
  member of the session. The DI module shall register no backend's
  implementation of such a seam on its own. Code that needs the seam
  shall ask the open link's session, and shall handle its absence.
- The library code of `rove_infrastructure` shall not import a protocol
  package.
- No layer above the seam and no shared infrastructure shall name a
  backend. A connected state shall carry the backend that claimed its
  link, and shall assume none by default.

The application layer holds the interfaces only: it depends on neither
protocol package for these seams and carries no per-backend branch for
connection, initialization, or message parsing.

*Why*: an interface alone does not stop shared code from importing a
backend's own files and bypassing it. Behind a package boundary that
import needs a dependency the package does not declare, and the
boundary lint refuses it.

*Why optional members*: a service registered from one backend's driver
exists on every link, the other backend's included. Only the caller's
care then keeps a sender-paced service off a controller-paced link. A
member the session lacks cannot be reached there.

**Program pacing selects the run mechanism**: a sender-paced
backend (grblHAL) has no file and no program counter, so the app
feeds it the program line by line under buffer-aware flow control and
acts on both the feed and the controller to pause, resume, or stop.
A controller-paced backend (LinuxCNC) holds and runs the file itself,
so the app opens and starts it and then observes. One `ProgramRunner`
exists per pacing. The program execution use case selects the runner
by the connected backend's pacing and delegates; it names no backend.
Each runner owns the status of its run and reports it without naming a
pacing, so the execution state above the seam is one projection of that
status (§spec:execution-pacing). Its plan carries how to read the line
numbers the controller reports, as the file's own lines or as the numbers
the lines were sent with, so nothing above the seam infers the reading.

- The caller shall give every runner each report of the machine's
  safety and activity, and each report of a closed link, and shall
  withhold none.
- A runner shall judge a halt of the machine (an alarm, an e-stop, or
  the machine turned off), a restart of the controller, and a closed
  link by the rules of its pacing, and shall report a run it ends as run
  status (§spec:program-execution, §spec:derived-state).
- The sender-paced runner shall follow the controller's start-up banner
  and the transport's published staleness itself, and shall hold its
  feed while the transport is stale (§spec:streaming-flow-hold).
- The execution state above the seam shall carry no pacing. A rule
  above the seam that depends on who paces the run, as whether the run
  excludes a jog does (§spec:jogging), shall be asked of the run's
  runner.

The runners are written against domain ports only, so they live in
`rove_domain`; the flow-control engine a sender-paced run streams
through is grblHAL's and lives in its backend. The sender-paced
runner follows the controller's buffer reports itself and sizes flow
control from them, so no layer above it assembles sender telemetry.

**The message plane is per backend**: LinuxCNC's bridge separates
operator traffic from system traffic, so its messages cross the seam
untouched. grblHAL multiplexes both over one channel, so its plane
tracks what was sent and decides which replies the operator sees.
The communication repository and the coordination service are shared
by both backends and hold neither behaviour: the repository hands
every inbound and outbound message to the plane, and the coordination
service relays raw protocol messages.

**Initialization tasks belong to the backend that raises them**: the
user tasks for a controller that does not identify as grblHAL, that
is gated in a command-blocked state, or that listens on a port other
than its configured one describe grblHAL's own failure modes. The
grblHAL backend builds them beside the sequence that raises them.

**Controller-level validation follows pacing**: asking the
controller whether it accepts a program is, like running it, decided
by who paces the program. A sender-paced controller is streamed the
program in check mode; a controller-paced one opens the resident file
with its own interpreter (§spec:controller-interpreter-validation). One
`ControllerProgramValidator` exists per pacing, and the pre-run
validation cubit selects by the connected backend's pacing. A
controller with no validator, or nothing to validate the file against,
settles on the offline report. Leaving check mode puts the controller
through a soft reset, which returns its parser to its power-on modal
state. A check-mode validation shall leave the controller's modal state
as it found it: it shall read the parser state before it enters check
mode, and after the reset that leaving check mode performs it shall send
back the work coordinate system (G54 to G59.3), the lathe diameter mode
(G7, G8), the plane (G17 to G19), the units (G20, G21), the distance
mode (G90, G91), the feed mode (G93 to G95) and the retract mode (G98,
G99). It shall send nothing back after a restart it did not make.

*Why*: the program was checked in the modal state the controller held,
and a run streams it in whatever the controller holds when it starts. A
program that names no units would otherwise run in millimetres after a
check in inches, every move 25.4 times longer.

The motion mode, the spindle, coolant and program flow are a run's, and
stay as the reset leaves them. So do cutter compensation, which takes a
lead-in move, a tool length offset, which takes an H word or a value,
and scaling, which takes its factors: none is set by its word alone.

A check-mode validation shall be keyed by the link record's epoch when
it starts (§spec:memoized-derivations). When the epoch changes, or the
validation is cancelled, the validation shall end at once with no
report. It shall send the toggle that leaves check mode only while the
epoch is the one it started with.

*Why*: a restart or a closed link leaves check mode, so a toggle sent
after one would put the controller into check mode with no validation
to take it out.

From the toggle that leaves check mode until the start-up banner that
follows it, the link record shall refuse every other text line, whoever
sends it, and shall send none of its own. A line that waits for room
ahead of the toggle shall still go before it. If the toggle is not
sent, or no banner follows it in time, the link record shall take lines
again.

*Why*: the reset that leaving check mode performs empties the
controller's receive buffer. It cuts a line sent behind the toggle, and
the controller answers what is left of that line with an error after its
banner. A validation of a short program ends before the first status
report shows check mode, so a sender that waits for the machine to be at
rest still reads it at rest then.

**Status polling is the application's**: a controller reports state
only when asked, so a timer asks while a connection is live. The
timer belongs to the application, which starts it through the
`StatusPoller` port when the link opens and stops it when the link
closes. A backend's initialization does not drive it.

**Why initialization is a backend seam**: what "ready" takes differs
by controller. grblHAL needs a query sequence for settings, metadata,
and build info, gated on the controller accepting commands. LinuxCNC
learns all of it from its status snapshots and is ready on connect.
The application owns the lifecycle around initialization (start,
completion, status polling, teardown) and the backend owns the
sequence.

The WebSocket transport (§spec:transport), message distribution, cubits,
scene management, and rendering are shared — a backend lights up
the existing pipeline by emitting the same domain types.

**Generated G-code crosses the seam as written**: a G-code line the
app generates (a route, a probe move, a test pattern, a home store) is
the same RS-274 on every backend, so it crosses the seam as G-code. The
generator owns the line's text, including its units and distance-mode
words (§spec:motionplan-hierarchy). A translator shall frame and deliver
the line and shall not change its text.

*Why*: both controllers accept the same G-code for these moves, so the
dialect differences are in delivery, not in the line: grblHAL streams it
under flow control, and LinuxCNC wraps it in an MDI frame. A translator
that also rewrites a line gives one rule two owners, and neither sees
the other: the plan and the LinuxCNC translator each added `G21`, and
the interpreter refused every route line for naming two units words.
Rejected: a typed motion command that each backend renders to G-code.
It would duplicate a representation G-code already provides, to produce
the same lines on both backends.

**Why all semantics in Dart**: state mapping is exhaustively
testable in the app's own test suite and versioned with the app.
The machine-side bridge (§spec:bridge-daemon) stays free of interpretation so it
rarely changes. (§req:constraints: thin machine-side component.)

### Generated Motion Verdict §spec:generated-motion-verdict

*Status: not started*

A generated motion sequence is a run of lines the app builds and sends
on the operator's behalf: a route drive, a probe approach and its probe
line, a rapid test, a cutting test. When the controller refused every
line of a route, the drive still reported the route complete, and the
machine stayed where it was. A sent frame is not an accepted line, so
the app reported what it sent instead of what the controller did
(§req:capability-parity).

- A sequence shall report success only when the controller accepted
  every line of it.
- When the controller refuses a line, the sequence shall report it
  refused with the controller's reason, and the operator event for the
  action shall say so.
- After a refusal, the sequence shall send none of its later lines.
- When the link closes, or no verdict arrives in a bounded time, the
  sequence shall report the line unconfirmed and send none of its later
  lines.
- Accepted means the controller took the line to execute. Arrival is
  not part of the verdict; the reported position shows it.

*Why* no line after a refusal: the lines of a sequence depend on each
other. A route's traverse assumes its lift ran, so a traverse sent
after a refused lift crosses the work at the starting height.

**The verdict is per backend**: each controller reports a line's fate
differently, so each backend derives the verdict below the seam, and a
use case reads only accepted, refused or unconfirmed. grblHAL answers
every line with `ok` or an error, and its message plane attributes the
answer to the line it answers (§spec:grblhal-message-routing).
LinuxCNC acknowledges only the dispatch, so its verdict comes from what
it reports later: the command serial echoed in a status snapshot, the
state of that command, and the error channel. The home command's answer
follows the same split (§spec:homing).

*Why* only generated sequences: a status poll or a fact query has its
own answer path, and an operator's console line shows its reply in the
console (§spec:mdi-console). Rejected: making every send wait for a
verdict, which changes the contract for every caller to serve the
callers that move the machine.

### Bridge Daemon §spec:bridge-daemon

*Status: in progress*

LinuxCNC exposes machine state only on the machine itself — the
status, command, and error channels are local shared-memory NML
buffers, read by polling; no push primitive exists, and remote NML
is unmaintained upstream (verified 2026-06, LinuxCNC 2.9.8). A
bridge daemon on the LinuxCNC host exposes these channels over
WebSocket. It uses the same Python `linuxcnc` binding as every
native GUI, so it observes exactly what AXIS observes (see the
LinuxCNC Python Interface documentation — not re-specified here).

Observable behavior:

- When a status query arrives, the bridge shall reply with a full
  state snapshot: positions, work offsets, task/interpreter/
  execution state, per-axis position limits, homed flags,
  overrides, and current program line.
- Queued operator and error messages are drained into status
  replies — the bridge holds no message queue of its own.
- When a parameters query arrives, the bridge shall reply with every
  work offset and the stored G28 and G30 positions
  (§spec:linuxcnc-backend). The parameter epoch the snapshots carry is the
  bridge's one observation held across requests, shared by every
  connection.
- A parameters read shall leave the epoch unmoved only for what its own
  synchronisation changed. It shall advance the epoch for a command that
  reached the controller before the read or after its synchronisation,
  and for values no earlier reply carried.
  *Why*: every connection shares the epoch, and one connection's read
  writes the file. A read that took everything it saw as its own would
  hide a stored offset from every other connection.
- Commands are dispatched without blocking; the reply carries the
  command serial, and completion is observed via the echoed serial
  in subsequent snapshots.
- A home whose request carries a key shall also be answered when it
  completes (§spec:homing). Once the echoed serial shows the command
  finished and no joint has been homing for a settle window, the bridge
  shall send a completion ack with the key, right after the status reply
  built from that stat. A home the controller refuses shall be answered
  with an error that carries the key and the controller's error text.
  *Why*: the answer follows the snapshot that shows the outcome, so a
  client judges it without waiting for another report. A client that
  sends no key reads no frame it did not ask for.
- The bridge shall leave teleop for joint mode before a home, and wait
  for the switch. *Why*: motion refuses a home in teleop while task
  reports the command done, so the home would neither run nor fail.
- The bridge holds no per-session state that outlives the connection.
  A reconnecting client loses nothing: an answer still pending answers
  an attempt the closed link already ended.
- Request processing is isolated. A slow operation serving one
  request — an rs274 validation pass (§spec:controller-interpreter-validation),
  a command settle-wait, a status poll — shall not delay snapshot
  delivery or command dispatch for any concurrent request. A
  malformed or failing client message is contained to its own
  connection: it never crashes the daemon nor leaves a half-open
  socket.
- The bridge runs as an ordinary userspace process on housekeeping
  cores. A bridge crash or disconnect leaves realtime motion and
  local control unaffected. (§req:quality-attributes: machine
  safety isolation.)

**Why client-paced polling** (Rove polls through the bridge, not
bridge-push): mirrors the grblHAL polling model (§spec:protocol), so Rove's
existing poll machinery is reused; the bridge needs no timer,
subscription registry, or diff state; request/response pacing gives
natural backpressure when the network stalls. A LinuxCNC status
poll is a shared-memory copy — cheap at display-rate frequencies.

**Freshness target**: polling follows the §spec:protocol display-rate
principle — one snapshot per display frame, 120Hz target. Effective
freshness is bounded server-side by how often LinuxCNC task
publishes status (`[TASK]CYCLE_TIME`, typically 10ms); polling
faster yields harmless duplicate snapshots, the same tolerance as
§spec:protocol's lost responses. Task cycle tuning and poll-rate headroom are
benchmarked on the reference machine, paralleling the §spec:protocol
controller-headroom note. The <30ms input-to-motion target (§spec:testing-strategy)
applies to this backend unchanged. (§req:quality-attributes.)

**Why full snapshots, not diffs**: a snapshot is small at LAN
rates; diffing would add bridge-side state for no measurable
benefit.

**Why it lives in this repository**: the wire protocol is shared
between the Python bridge and the Dart protocol package. One
repository makes protocol changes atomic — both sides plus contract
tests in one PR. Extraction to a standalone repository is deferred
until the protocol stabilizes. The reference machine's config
scopes senders out; the bridge belongs with its only
consumer.

**Concurrency** (per LinuxCNC's documented channel semantics): the
status channel is multi-reader — the bridge coexists with a native
GUI running on the machine. The error channel is destructive-read,
so operator messages may surface in either UI but not both. Mode
ownership is cooperative; the bridge re-asserts the required mode
before dispatching commands.

**Why off-loop blocking work**: the `linuxcnc` binding and rs274
validation are synchronous and can run for seconds; the file
data-plane (§spec:linuxcnc-program-execution), status polling, and
command dispatch share the daemon's single request-serving loop.
Run inline, one blocking call stalls every request queued behind it
— an e-stop acknowledgment included. Blocking NML and subprocess
work therefore runs off the serving loop, and a failure serving one
request is caught and contained rather than allowed to unwind the
loop. This is the responsiveness-and-containment half of the
§spec:linuxcnc-display-supplant reliability bar; the fault-escape,
NML-rebind, and clean-exit half is §road:display-process-hardening.
It applies in `[APPLICATIONS]` too: even a single client's
validation pass must not freeze its own status stream.

### Display Supplant §spec:linuxcnc-display-supplant

*Status: in progress*

The end state for the LinuxCNC backend (§spec:linuxcnc-backend): Rove is
the operator's interface to the machine, and the native GUI (AXIS) is not
required to run it. On a production install the bridge (§spec:bridge-daemon)
runs as the configured display program; the operator powers, homes, jogs,
sets offsets, runs programs, overrides feeds, and changes tools entirely
through Rove. Coexistence with AXIS is a transition posture, not the goal.

**Why supplant, not coexist**: LinuxCNC machines have no modern operator
UX (§spec:linuxcnc-backend); Rove's value is one operator surface across
both backends (§spec:backend-seam). Two surfaces is a steady-state cost —
mode contention (§spec:bridge-daemon cooperative mode), divergent
interpreter state, and effort spent matching AXIS rather than replacing it.
Investing in AXIS interop (e.g. rendering a program AXIS opened) invests in
the surface being removed.

Runtime integration has two modes, a deliberate fork:

- **`[APPLICATIONS]`** — the bridge runs alongside a display (possibly
  AXIS). A bridge crash leaves motion and local control untouched
  (§spec:bridge-daemon crash-isolation). The transition and fallback
  posture.
- **`[DISPLAY]`** — the bridge *is* the session: LinuxCNC's launcher execs
  it in the foreground once task/io/motion are up and tears the stack down
  when it exits. The end-state posture. It trades the crash-isolation
  property for sole ownership, which removes mode contention and the
  divergent-state class entirely.

**Why `[DISPLAY]` despite trading crash-isolation**: as sole owner nothing
else loads programs or switches modes, so the interpreter's state is always
the state Rove commanded — the class of bugs where Rove's view diverges
from the machine disappears rather than being defended against. The cost is
a reliability bar, not a permanent compromise: as session owner the bridge
shall not let an unhandled fault escape its serve loop, shall rebind NML
across transient errors, and shall tear down with a clean exit code. Until
that bar is met, `[APPLICATIONS]` is the supported posture.

**Sufficiency**: the operator runs the machine through Rove without AXIS
only once the control surface is complete — machine power and e-stop,
homing, jogging, MDI, program run/pause/resume/stop, feed/rapid/spindle
overrides, manual spindle and coolant, limit-override recovery, and manual
tool-change acknowledgment. The control surface is complete: the bridge
command table sets the overrides (`c.feedrate`/`rapidrate`/`spindleoverride`,
resolved absolute from the reported current value), clears a limit inhibit
(`c.override_limits`), and starts the spindle and coolant manually
(`c.spindle`/`flood`/`mist`); the wire carries coolant state and a pending
tool change. Rove's run-control overrides, a limit-recovery affordance, and
manual spindle/coolant controls bind to those, and a manual M6 advances
through the existing Confirm Tool Change surface — the bridge owns the io
`tool-change`/`tool-changed` HAL handshake (an injected component, inert
where HAL is absent) so the change completes headless. The remaining gap is
deployment, not control (§road:linuxcnc-bridge-deployment).

**Deployment**: the `linuxcnc` binding is provided by the host LinuxCNC
install — a version-coupled C extension, not redistributable — so the
bridge consumes it from the system rather than bundling it, and its version
must match the host. Distribution targets LinuxCNC's own platform: a native
Debian package that declares a dependency on the LinuxCNC package, so the
package manager resolves the binding coupling at install time, and bundles
the bridge's remaining Python dependencies (Debian's are too old to satisfy
them). The hello's `linuxcnc_version` is checked at connect so a residual
mismatch fails loudly, extending the §spec:wire-protocol versioned-hello
principle to the binding dimension (§road:linuxcnc-bridge-deployment).

**Configuration takeover** (phase 2, out of current scope): the end state
also has Rove own machine *configuration* — generating the INI and HAL that
StepConf/PnCConf produce today from a machine description — so AXIS's
ecosystem is unneeded for setup as well as operation. Recorded as design
intent; the runtime supplant above is its prerequisite.

Rejected: permanent AXIS coexistence (leaves two operator surfaces and
divergent interpreter state as steady state); PyPI distribution of the
bridge (the `linuxcnc` binding is a non-redistributable system extension
and PyPI cannot express the host-LinuxCNC version dependency — LinuxCNC
hosts are Debian, so a native package is the fit).

### Wire Protocol §spec:wire-protocol

*Status: complete*

The bridge wire protocol derives from a single protobuf schema
(`proto/`). Code generation produces the message
types on both sides — Python (daemon) and Dart (`linuxcnc_protocol`)
— and `buf breaking` (WIRE_JSON rule category) gates CI: a schema
change that breaks the deployed wire or either generated side fails
the build. Hand-written message types exist on neither side.
(§req:constraints: single-source wire contract.)

Messages travel as ProtoJSON text frames over WebSocket. The hello
carries server identity, LinuxCNC version, and supported protocol
versions; the client's first message selects a version. Version
mismatch fails at handshake, not mid-session.

Snapshot fields mirror LinuxCNC's native status structure — the
bridge does not translate to Rove's domain vocabulary (§spec:backend-seam). The
schema file is the wire documentation. Cross-language serializer
conformance is pinned by canonical message vectors (one per message
type), regenerated from the daemon's production serializer and
drift-checked in CI; the Dart suite parses them with typed-equality
assertions. This guards the one interop surface schemas cannot —
serializer option choices (field-name handling, default emission).
Machine-state scenarios (idle, running, e-stop, unhomed, on-limit,
drained errors) are typed builders in `linuxcnc_protocol`'s testing
library, the inputs for §spec:first-vertical-slice state-adapter tests. No hand-maintained
wire JSON exists.

**Why schema-first, not golden examples**: example fixtures pin
points in the message space, not the space — optionality,
unknown-field handling, and value ranges stay unenforced. With
both ends owned and typed, debugging happens at the typed boundary
("trust the wire; dump anomalies at either side"), so the schema
carries the contract and breaking-change detection turns one-sided
mutation into a CI failure instead of a review-time catch.

**Why protobuf, not JSON Schema**: codegen is first-party on both
sides (upstream Python, protoc Dart plugin); JSON Schema's Dart
codegen edge is weak. buf supplies lint and the breaking gate.

**Why ProtoJSON frames, not gRPC transport**: ProtoJSON keeps the
wire as `{`-prefixed text, so the §spec:transport WebSocket transport and
§spec:backend-detection first-message detection are unchanged. gRPC transport was
evaluated and rejected at this stage: it bypasses the shared
transport seam, moves backend detection to a per-protocol port,
and replaces a small handler table with an HTTP/2 server — weight
without capability for one machine and one client. The protocol
is RPC-shaped either way (typed request/reply with correlation);
gRPC's envelope (deadlines, cancellation, streaming) is the reason
to revisit, with the versioned hello as the migration hinge.
ProtoJSON's known constraints (field renames break the wire, no
unknown-field tolerance) are exactly what the WIRE_JSON breaking
rules police.

**Why a versioned hello**: bridge and app deploy independently;
skew must fail loudly at connect time.

### Backend Detection §spec:backend-detection

*Status: complete*

Both backends identify themselves on connect, and the system routes
on the first identifying message (server-first identification, as
in SSH and SMTP):

- grblHAL welcome banner or status report → grblHAL handshake
  (§spec:connection-lifecycle).
- Bridge hello → LinuxCNC handshake (§spec:wire-protocol).
- Silence → single connection timeout; no per-backend retry chain.

A controller that is already running may stay silent until asked.
Each backend may prompt for identification when the transport opens.
The probe sends every backend's prompt and nothing of its own. grblHAL prompts with
the `0x87` complete-report request, because it sends its banner only
after a reset. The bridge speaks first and ignores binary frames,
which keeps its protocol free of grblHAL bytes. A prompt reaches
whichever controller is connected, so a backend shall prompt only
with something the other backends ignore.

**A link has two stages.** The probe owns a link from the moment its
transport opens until a backend identifies the peer. The session of
that backend owns the link from then until it closes.

- The probe shall give everything it reads to the fingerprint of each
  driver (§spec:backend-seam). Each fingerprint shall frame what it is
  given by its own protocol, and the probe shall hold no framing.
- When a fingerprint identifies the peer, its driver shall build a
  session for the link. The session shall receive the identifying
  message and everything the link carries after it.
- When more than one fingerprint identifies the same message, the probe
  shall build no session and shall end the connection in error.
- A session shall hold every object of its backend whose state belongs
  to one link: the framer, the message plane, the parser, the command
  translator, the initializer and the backend's own services.
- The session shall complete its backend's handshake. A session whose
  handshake fails shall be disposed, and the connection shall end in
  error.
- When the link closes, the system shall dispose its session. The next
  link shall get a session of its own, and shall read no state a
  disposed session held.
- The ports the layers above the seam hold shall outlive every link.
  Each shall delegate to the open link's session. While no session
  exists, each shall behave as on a closed link: it shall refuse
  commands and deliver no message.
- While the probe owns a link, no backend shall receive its traffic,
  and the probe shall send nothing but the prompts.

The session is the record of which backend holds the link. A connected
state carries its session's backend, and no component keeps a copy
beside it (§spec:derived-state).

*Why a session per link*: a backend object that outlives its link
carries that link's state into the next one, unless each such object is
reset by hand. A reset that is missed shows as a fault on reconnect. A
session that ends with its link leaves nothing to reset.

*Why the probe holds no backend*: choosing among backends built at
startup takes a record of the choice beside the connection state, and a
rule for routing what arrives before the choice. A session built after
identification needs neither.

The user never selects a controller type (§req:success-criteria 1).
Machine profiles record the detected backend as informational
display data, not a connection selector; feature availability is
gated by capability sets (§spec:machine-state-abstraction), not the profile field.

**Why not WebSocket subprotocol negotiation**: grblHAL's WebSocket
daemon echoes back the first offered subprotocol even when
unrecognized (verified against Plugin_networking source, 2026-06),
so an offered subprotocol cannot discriminate backends; the
`arduino` subprotocol also silently switches framing. In-band
identification is the mechanism both backends actually support.

### First Vertical Slice: Connect and Visualize §spec:first-vertical-slice

*Status: complete*

When a user connects to a LinuxCNC machine, the system shall render
live machine state with no controller-type configuration
(§req:success-criteria 1–4):

- the machine envelope at correct dimensions, derived from per-axis
  position limits reported by the machine — no INI file access;
- the tool indicator at the live machine position, updating at the
  §spec:bridge-daemon display-rate freshness target (§req:success-criteria 5);
- DRO machine and work coordinates with the active coordinate
  system;
- run state, with e-stop presented distinct from alarm — the first
  backend to exercise the §spec:machine-state-abstraction `SafetyEStop` distinction — and
  homed status (machine-level: all joints homed);
- all existing grblHAL functionality unchanged (regression gate).

### Deferred Scope §spec:deferred-scope

*Status: not started*

Deliberately excluded from the first slice (§req:priorities,
§req:constraints):

- **Joint/axis model**: the reference machine is 4-joint/3-axis
  (tandem-Y gantry); the domain models axes only. Per-joint homing
  and limit display land with control parity.
- **Program execution**: graduated to §spec:linuxcnc-program-execution — the controller-owns-
  program slice (single-file, browse-and-fetch over the HTTP file
  data-plane, §spec:program-library). Multi-file/subroutine cursor
  mapping remains deferred there.
- **Control parity**: jog and Home-All graduated to
  §spec:linuxcnc-jog-control, the first control slice; program run to
  §spec:linuxcnc-program-execution; work-offset to §spec:work-coordinate-control;
  MDI console send to §spec:mdi-console; feed/rapid/spindle overrides,
  limit-override recovery, and manual spindle/coolant to
  §spec:linuxcnc-display-supplant.
- **M6 operator-confirm surface**: the manual tool-change handshake
  graduated to §spec:linuxcnc-display-supplant. (Automatic tool changers
  remain out of scope.)
- **Telemetry extras** (drive status, VFD data, EtherCAT health),
  TLO probing flow, configuration monitoring, and backend-specific
  per-profile configuration beyond the grblHAL program directory
  (§spec:program-library), which ships with the Explorer.

### Binding Conformance §spec:binding-conformance

*Status: complete*

The wire schema is validated against the live LinuxCNC binding, not
only against its documentation. A CI job runs a pinned LinuxCNC
(uspace, headless sim config) in a Linux container and:

- introspects the running `linuxcnc.stat` channel, asserting every
  schema field exists on the binding with a compatible type;
- asserts the live surface minus the schema equals a source-controlled
  omissions manifest — under-inclusion is the silent failure
  direction, so every omitted field is a reviewed decision and a new
  field on a version-pin bump fails until triaged;
- runs the bridge daemon against the sim and exercises the protocol
  round-trip (hello, version select, status snapshot, command ack)
  over a real WebSocket connection.

**Why**: unit tests mock the binding, so mock and daemon can share
one wrong assumption — a documented-bool stat field typed as int
passed CI green and would have raised on first contact with a real
machine (caught by documentation review 2026-06; fixed in the
transcription layer). Grounding against the running artifact closes
that class mechanically.

**Why not generate the schema from LinuxCNC source**: the contract
is a curated subset whose authority is Rove's need (§spec:wire-protocol), and
source is not runtime truth — version and build skew. Vendoring
LinuxCNC to parse its binding source was rejected; the conformance
job validates against the pinned, running artifact instead.

The job replaces manual live-machine verification for protocol
changes. Reference-machine checks remain for behavior a sim cannot
exercise (homing hardware, EtherCAT I/O).

### Sim Development Loop §spec:sim-development-loop

*Status: in progress*

Slice development runs against a local LinuxCNC sim, not the
reference machine: a dev mode of the §spec:binding-conformance conformance container
boots the sim plus the bridge daemon and stays up with the
WebSocket port published. Rove connects to a real binding and real
protocol at a localhost address with no machine powered. Hardware
remains the acceptance surface (§spec:first-vertical-slice).

- **The sim is shaped like the reference machine**: `trivkins` YYXZ, four joints /
  three axes, the reference machine's envelope and homing sequence.
  This exercises the joint/axis asymmetry a generic XYZ sim hides —
  all-joints-homed derived over four joints against a three-axis
  envelope. Sim homing uses zero search velocity (instant), and the
  gantry squaring sequence runs in sim.
- **One config, two modes**: pytest (conformance) and dev share the
  machine config via INI `#INCLUDE`; only the `[DISPLAY]` program
  differs (conformance runner vs stay-up daemon). Two thin variants
  over a shared base — not script-generated config (toolchain rule)
  and not duplicated sections.
- **The dev sim changes tools by hand**: in dev mode an `M6` waits on
  the bridge's tool-change handshake (§spec:linuxcnc-display-supplant)
  until the operator confirms it, as on a manual-change machine. The
  shared HAL loops `tool-change` back to `tool-changed`, because the
  conformance mode runs no bridge component to wire to, so the dev
  `[DISPLAY]` program replaces that loop once the bridge's component is
  up.
- **Container runtime**: podman by default, docker as fallback,
  resolved by the conformance script. Podman ships on GitHub's
  Ubuntu runners and on the development host — one runtime
  everywhere beats a per-environment split. The existing CI rounds
  validated docker; the first podman run re-proves the job (rootless
  uid mapping and IPC are the known-sensitive surface), which the
  conformance job verifies by construction.
- **Machine memory is sized by the launcher, not the host**: the
  realtime sim plus the bridge daemon OOM-kill the container under
  podman's ~3.8 GiB default VM (exit 137, hours into a run), so the
  launcher raises a VM-backed podman machine to a 6 GiB floor before
  boot. A host-local `podman machine set` was rejected — it is
  undiscoverable state outside version control that every developer
  reproduces by hand. Native-Linux podman and docker use host RAM and
  have no machine to resize, so the check is a no-op there.
- **CI runs the app against the sim**: a CI job boots a dev-mode sim of
  its own and runs every `linuxcnc-sim` test, the protocol tests and
  app-level tests that compose the whole app over the sim's WebSocket
  and HTTP data plane. The tests share one sim, so they run one file at a
  time. The sim seeds the programs the tests run at the top of its
  program directory, where an operator's own files sit.

**Why the sim config is sourced from the machine config (end state)**:
the machine's own config is the source of truth for what the machine is,
and a hand-maintained copy here drifts as it changes. The machine config
grows a sim variant with loopback HAL in place of EtherCAT, and this
repository's container consumes it at a **pinned ref**, bumped
deliberately like the LinuxCNC version pin (§spec:binding-conformance).
Unpinned tracking was rejected, because a change to the machine config
would fail this repository's CI. Transforming the hardware config into a
sim by script was rejected: it is a fragile transpiler over a large
EtherCAT HAL, and generated config violates the toolchain rule. Until
the variant exists, a hand-written config of the same shape is the
explicit stopgap.

**Planned inversion — sim base image**: config consumption stops
sufficing the first time sim work needs the machine's custom HAL
components, for example for M6 parity. At that trigger the machine
config publishes a sim base image, with LinuxCNC pinned to what the
machine runs and its config and components installed. This repository's
container becomes a thin harness layer on top (venv, entrypoints), with
the image tag pinned as the config ref is today.

### Jog Control §spec:linuxcnc-jog-control

*Status: complete*

The first slice (§spec:first-vertical-slice) connects to a LinuxCNC machine and renders
its state, but every control is inert. Jog and Home-All are the first
controls returned: an operator moves and homes a connected LinuxCNC
machine from Rove's existing controls, the same pad they use on
grblHAL. (§req:success-criteria 7.)

Observable behavior:

- When a LinuxCNC machine is on, enabled, and idle, the Home-All
  control enables; once homed, the jog controls enable too. The
  operator jogs each axis discretely (fixed step) and continuously
  (press-and-hold to the envelope edge, release to stop). Releasing —
  or any safety event — stops motion promptly.
- The jog pad, distance/rate selectors, and continuous/step toggle
  are the existing controls (§spec:jogging); nothing LinuxCNC-specific
  appears. A grblHAL machine jogs and homes exactly as before.
- A Home-All action homes the machine (machine-level homed, §spec:first-vertical-slice);
  per-joint homing display remains deferred (§spec:deferred-scope).

**Why discrete jog needs a sourced rate**: discrete jog resolves its
dispatch feed from the per-axis maximum rate. That value lives in the
grblHAL `$11x` register on one backend and the INI on the other; the
LinuxCNC status channel does not carry it. The bridge reports it as a
machine-definition payload separate from the live status (a sibling of
`stat`, sent once per connection — definition, not live state, §spec:machine-definition-status-split),
and the configuration adapter resolves the dispatch feed from it. The
full neutral `MachineDefinition` is §spec:machine-definition-status-split; this slice carries only
the two velocities jog needs.

**Why typed jog commands** (the central decision): the control
stack above infrastructure is already protocol-neutral — UI,
`JoggingBloc`, the jog use cases, and the `MovementRepository`
interface all speak `executeDiscreteJog(axis, distance, rate)`. But
the shared `MovementRepositoryImpl` builds the grbl `$J=` string
itself and ships it through the raw-passthrough
`SystemCommand(String)` escape hatch — jog has no typed domain
representation. That hatch is invisible to a second backend: a
LinuxCNC jog arrives as a grbl `$J=` string its translator would
have to *parse back* into axis/distance/rate. Typing jog (discrete
with axis/distance/rate; continuous with axis/direction/rate;
cancel) relocates wire construction out of the shared repo into the
per-backend translators — grbl rebuilds the identical `$J=` string
(construction moves, behavior preserved and regression-covered),
LinuxCNC builds a bridge command. `SystemCommand` stops being the
jog vehicle. Jog is the *control-path* leak this slice must close to
ship; it is **not** the last grbl leak above the seam — re-sync and
info queries and grbl type imports remain (§spec:residual-grblhal-leakage). Rejected: a
LinuxCnc-side grbl-string parser (fragile, re-introduces the leak)
and per-backend movement repositories (the use cases and repo
interface are already backend-agnostic — only wire construction is
backend-specific).

**Why a `BackendCommandTranslator` interface**: command translation
is the one seam that never received the abstraction its siblings
have — the connection handshake (§spec:backend-detection) and the backend message
parser (§spec:backend-seam) are interfaces with per-backend implementations
selected at connect, but command translation is still a static
grbl-named `CommandTranslator.toGrbl` plus a bolt-on
`LinuxCncCommandTranslator.toBridgeRequest`, dispatched by a
hand-written per-backend branch in `CommunicationRepositoryImpl`.
The generic name is a fiction — that class is entirely grbl. This
slice makes the seam consistent: a `BackendCommandTranslator`
interface, implemented by `GrblCommandTranslator` and
`LinuxCncCommandTranslator` as named peers, with the active
translator selected at connect like the other backend seams — the
per-backend branch in `CommunicationRepositoryImpl` disappears. The
backends' wire outputs differ in kind (grbl emits realtime bytes or
buffered text; LinuxCNC emits a JSON frame), so the interface
returns a backend-neutral wire form (text-or-binary frame) the
transport already distinguishes — grbl serialization moves into the
grbl translator rather than living downstream. Rejected: renaming
without the interface (leaves the dispatch branch and the
no-shared-contract asymmetry) and a single translator with internal
backend dispatch (re-centralizes what the §spec:backend-seam seam deliberately
splits per backend).

**Why hold-to-edge maps to native continuous jog**: grblHAL has no
continuous-jog primitive, so Rove emulates press-and-hold as a
single `$J=` to the computed envelope edge plus a realtime cancel
on release. LinuxCNC *has* a continuous-jog primitive (start on
press, stop on release). The LinuxCNC backend uses it directly
rather than replicating the edge-distance emulation — the operator
gesture is identical, the wire semantics are each backend's native
idiom, and motion stops on the controller's own stop rather than a
distance the sender guessed.

**Why capability-gated, not mode-forced**: `LinuxCncStateAdapter`
advertises `canHome` when the machine is on, enabled, and idle, and
`canJog` when it is additionally homed; the existing UI gate (§spec:jogging)
greys each control otherwise. The capability set is the single source
of truth for control availability (§spec:machine-state-abstraction) — the UI never inspects
backend or task-mode directly. Home-All is the action that *reaches*
the homed state, so it is offered before homing; jog needs the
envelope, so it is offered only once homed. Pre-home joint jogging is
part of the deferred joint/axis model (§spec:deferred-scope).
A jog runs with the interpreter idle, so the adapter reads it from the
motion planners: in manual mode, a non-zero axis or joint velocity is
jog activity. While a jog runs, the adapter keeps `canJog` and withholds
the run, MDI, homing and manual-output capabilities, because the task
layer takes a jog command in manual mode while another jog runs.

**Mode ownership**: `task_mode` (and teleop, for axis jogging) is
global and cooperative — a native GUI or pendant can change it under
Rove (§spec:bridge-daemon). The bridge re-asserts the required mode and teleop
immediately before a jog rather than assuming they persist; a mode
changed underneath is corrected on the next command, not treated as
an error. Because those switches are asynchronous NML messages, the
bridge waits for each to settle before issuing the jog — a jog
dispatched mid-switch is silently dropped by the motion controller —
and re-asserts teleop only when the machine is not already in it, so
a steady-state jog perturbs nothing. Unit
translation (Rove's mm and mm/min ↔ LinuxCNC's machine units and
machine-units/sec) is the seam's concern, owned in Dart with the rest of
the wire mapping and scaled by the snapshot's `linear_units`
(§spec:linuxcnc-backend, §spec:backend-seam).

**Why Home-All is a typed command, not a `$H` string**: homing
shared the grbl `$H` string for every backend — the use case asked
the domain g-code service for it and shipped it as a raw
`SystemCommand`, the §spec:residual-grblhal-leakage control-path leak for homing. Home-All
now emits the typed `HomingCommand`, translated per backend like jog:
grbl rebuilds the byte-identical `$H` (regression-covered), LinuxCNC
builds an all-joints `home` frame. This drains the homing entry from
the §spec:residual-grblhal-leakage inventory and the seam allowlist.

**Scope**: jog and Home-All only. MDI, program execution
(upload-then-run), overrides, and the M6 surface land in their own later
slices (§spec:mdi-console, §spec:linuxcnc-program-execution,
§spec:linuxcnc-display-supplant). Jog and Home-All are first because
they are the thinnest controls with immediate visible motion, and
they build the typed-command and capability-gating machinery the rest
reuse.

### Work Coordinate Control §spec:work-coordinate-control

*Status: complete*

The operator sets a work-coordinate offset ("zero the workpiece") and
selects the active work coordinate system (G54–G59) from the Work
Coordinates UI on both backends. This is the control-parity slice
(§req:success-criteria, §req:priorities — jog/MDI first as a
commissioning aid) after jog and Home-All, and the first MDI-dispatched
one (the MDI vehicle §spec:linuxcnc-jog-control deferred).

Setting work zero gates program execution on a machine whose envelope
lies in negative coordinate space (the LinuxCNC reference machine). A
program authored in work coordinates places its origin at the machine
origin until an offset shifts it; the pre-run envelope check
(§spec:work-envelope-protection) then reports every move as a
violation. The offset moves the program into the reachable envelope —
without it, no LinuxCNC program runs.

Work-zero and WCS selection are typed domain commands translated per
backend, following the jog/Home-All precedent (§spec:linuxcnc-jog-control):

- `SetWorkZeroCommand(axes, wcs)` — zero the named axes in the given WCS.
- `SelectWorkCoordinateSystemCommand(wcs)` — make a WCS active.

`GrblCommandTranslator` renders these to grbl text;
`LinuxCncCommandTranslator` renders them to a bridge MDI frame the
bridge executes in its MDI task mode (§spec:bridge-daemon),
re-asserting the mode before dispatch as it does for every
mode-dependent command. The G-code itself (`G10 L20`, standard RS274)
is common to both backends; only the dispatch vehicle differs — grbl's
unified text channel versus LinuxCNC's interpreter.

After an offset is set, the new value reaches the app through live
status, not a follow-up query: grblHAL's `WCO:` status field
(§spec:protocol) and LinuxCNC's polled `g5x_offset`
(§spec:linuxcnc-backend) each carry it on the next cycle, and the DRO
and envelope check consume that live offset.

The Work Coordinates UI is capability-gated, not backend-gated. The
state adapters advertise `MachineCapability.canSetWorkOffset` — grbl
when idle; `LinuxCncStateAdapter` when on, enabled, homed, and idle —
and the UI gate (§spec:machine-state-abstraction) greys the controls
otherwise. The UI never inspects backend or task mode directly.
Homed-and-idle is required for LinuxCNC because MDI executes through the
interpreter, which LinuxCNC permits only from a homed, idle machine.

**Why typed, not a raw `SystemCommand` string**: the Work Coordinates
UI constructed grbl wire syntax — `G10 L20`, `G54`, and a follow-up
`$#` fixture-table re-query — above the §spec:backend-seam seam and
shipped it through the `SystemCommand(String)` passthrough, the same
control-path leak jog and homing closed. A second backend receiving
that string would have to parse grbl back out. Typing the commands
relocates wire construction into the per-backend translators and drains
the entry from the §spec:residual-grblhal-leakage inventory. This slice
advances the protocol-layer-enforcement invariant — no grbl `$`-literal
above the seam — by one user-facing capability.

**Why the UI's `$#` re-query is removed, not relocated**: the query
refreshed a stored fixture-table slot the UI does not display — the DRO
shows the active WCS *label* (from the machine profile) and the live
work position (from the status report's offset), never the stored table
value. Setting a WCS offset changes neither the home positions
(G28/G30) nor G92 that the connect-time sanity check (§spec:guidance)
reads, so no re-check is owed. The general state-mutating-MDI refresh,
for commands whose result no live report carries, is
§spec:mdi-state-refresh — a protocol-layer concern, not the UI's.

**Why MDI on LinuxCNC, not a dedicated offset call**: LinuxCNC sets
work offsets by executing `G10 L20` through the interpreter; there is no
separate offset channel. Routing only the typed offset/WCS commands to
MDI — not the raw `SystemCommand` firehose — keeps grbl `$`-queries
(`$#`, `$$`, `$G`) off the interpreter, which would reject them. MDI is
also the dispatch path future G-code-bearing controls (probing, manual
G-code entry) reuse.

**Scope**: work-zero and WCS select. The general MDI-refresh classifier
(§spec:mdi-state-refresh), a LinuxCNC MDI console (§spec:mdi-console),
and probing remain their own slices (§spec:deferred-scope).

### MDI Console §spec:mdi-console

*Status: complete*

The console panel accepts free-text operator input and shows controller
responses on both backends. On grblHAL it sends a raw protocol line
(G-code or a `$`-command) and renders the controller's text replies. On
LinuxCNC it sends a G-code line through MDI and renders the
interpreter's responses and operator/error messages. This is the
control-parity slice (§req:success-criteria, §req:priorities — MDI as a
commissioning aid) that makes the existing console a working tool on
LinuxCNC; it drains the two console-related grbl leaks in the
§spec:residual-grblhal-leakage inventory.

Operator input crosses the §spec:backend-seam seam as the existing
raw-line command; each backend's translator renders it. grbl passes the
line to its text channel — the firmware interprets `$`-commands and
G-code alike. LinuxCNC wraps it in a bridge MDI frame
(§spec:work-coordinate-control). No layer above the seam inspects the
line for `$`-syntax: `$`-command knowledge lives only in grbl, where the
firmware owns it. A grbl `$`-command typed at a LinuxCNC machine is not
special-cased — the interpreter rejects it and the rejection surfaces in
the console like any other invalid line.

Controller responses reach the console through a backend-neutral message
stream. The console renders sent lines, controller replies, and errors
without depending on grbl message types; grbl error enrichment
(`$EE`-sourced descriptions) is one backend's contribution to the
neutral stream, not the stream's shape. On LinuxCNC, interpreter and
operator messages drained from the bridge error channel render as
console errors — a rejected MDI line shows feedback rather than
vanishing.

State re-sync after connect is a per-backend protocol concern, not an
app-layer command. The grbl re-sync (`$#`, `$G`) is owned by the grbl
seam; LinuxCNC re-syncs through its whole-state poll and emits no query.
This removes the hardcoded `$`-strings the lifecycle layer fired on
every backend — the leak that made a backend-neutral MDI route unsafe
(a `$#`/`$G` sent into a LinuxCNC interpreter would error on every
connect).

The console is available when the active backend can accept operator
input: grbl when not command-blocked; LinuxCNC when on, enabled, homed,
and idle, because MDI executes through the interpreter. Capability
gating (§spec:machine-state-abstraction) drives availability; the
console never inspects backend or task mode directly.

**Why route the raw line, not parse it above the seam**: classifying a
line as G-code versus a `$`-command is grbl-protocol knowledge. A
classifier above the seam — in the console or a shared layer — would
re-encode grbl syntax in backend-neutral code, the same leak in reverse.
Routing the unparsed line lets each backend apply its own protocol:
grbl's firmware classifies, LinuxCNC's interpreter validates. The
console stays protocol-agnostic.

**Why a neutral message stream, not a grbl adapter**: the console
previously consumed `GrblMessageResult` directly and enriched grbl error
codes. A LinuxCNC adapter forging `GrblMessageResult` values would
couple LinuxCNC to grbl's wire vocabulary — a contract grounded against
the wrong artifact. A neutral console-message type, fed by each
backend's parser, lets both render natively: grbl contributes `$EE`
enrichment, LinuxCNC contributes error-channel messages.

**Scope**: the console as an operator command surface. Program
execution, probing, and the work-offset/WCS controls remain their own
surfaces (§spec:work-coordinate-control), reusing the same typed-command
and capability machinery.

### grblHAL Message-Plane Separation §spec:grblhal-message-routing

*Status: complete*

grblHAL multiplexes every exchange over one channel: operator-typed
lines, the UI's automated polls (`?` status, `$pinstate`, `$G`), the
controller's push reports, and `ok`/`error` acknowledgements all share
one stream. LinuxCNC separates these planes natively — a structured
`stat` poll distinct from the command channel (§spec:mdi-console).
grblHAL does not, so background polling floods the operator console, and
an operator's *explicit* query (`$pinstate` typed in the console) is
indistinguishable on the wire from a background poll: the reply bytes
are identical. Rove reconstructs the planes logically over the one
channel.

**Inbound classification by form**: self-identifying messages route by
shape, never by content. Real-time status reports (`<…>`) feed the
status plane (DRO, machine state); push reports (`[…]` — `[PINSTATE:…]`,
`[GC:…]`, `[MSG:…]`) route to their consumer. These update the UI models
regardless of who triggered them — a fresh snapshot is current data
whatever asked for it.

**Origin attribution by order**: `ok`/`error` carry no marker and no
sequence number, so they are attributed by order. grblHAL processes the
line stream strictly in order and acknowledges in that same order, so an
`ok`/`error` belongs to the head of a FIFO queue of in-flight
line-commands. Each line is tagged at the send site with its origin
(operator console, system traffic, or a line a sender feeds as part of a
run) and with the bytes it takes in the receive buffer.
Real-time commands (`?`, `!`, `~`, single-byte)
bypass the queue — they are unacknowledged.

Every line shall end with exactly one line feed, so that each line draws
exactly one `ok` or `error`. After any rejected line, grblHAL answers
each later G-code line with the same error, unparsed, until a `$` line
or an empty line clears it.

- When an error reply leaves no line unanswered and no run holds the
  link, the queue shall send one empty line. The empty line shall be
  admitted, held, and retired as any line is, ahead of the lines that
  wait, and its `ok` shall echo to no one.
- While a run holds the link, the queue shall send no empty line, so a
  run executes none of its lines after its first rejected line. A run
  holds the link from its start until its sender ends it.
- When a run ends with an error held and no line unanswered, the queue
  shall send one empty line, as for an error reply. A run's rejected line
  can be the last line unanswered, and then no later reply settles it.
- A sender that goes on past a rejected line shall ask the queue for the
  empty line in the call that retires the rejected line. The queue shall
  then send it ahead of the lines that wait, held and retired as above.
  A check-mode validation is such a sender (§spec:pre-run-validation).

*Why an empty line*: an operator who mistypes a line expects the next
line to run, and the controller would refuse it with the earlier error.
The controller holds the status of the last line it answered, so a
refused `$` line and a refusal for the machine state hold an error too.
A line still unanswered is answered after the error, so the queue waits
for its reply rather than send behind it.

*Why one line feed*: grblHAL ends a line at either CR or LF and skips the
second character of a CR/LF pair, except after a G-code line it rejects.
There it parses the second character as an empty line and answers `ok`
again. Its critical-alarm and sleep loops skip no pair. An extra `ok`
retires the next unanswered line before the controller reads it.

The queue is the one record of unanswered lines (§spec:derived-state).
A reply to a run's line is handed to the run that sent it and to no
other. A reply to any other line tells a feeding run only that room was
freed. The queue is emptied, and its epoch advances, when the controller
prints its start-up banner or the link closes. A line is a start-up
banner when it opens with the firmware's name, in any letter case; the
seam and the parser use the same test.

*Why one record*: a sender that counts every `ok` on the link as its
own believes the receive buffer has room the controller has not freed
whenever another subsystem's command is answered during a run. The
controller then rejects a line mid-job.

**Admission**: a line of any origin shall reach the wire only when the
bytes of every unanswered line plus that line fit in the controller's
receive capacity (§spec:program-execution), less the room kept for
markers (Lost replies, below). The queue shall own the
capacity. A line that does not fit shall wait, and shall be sent in the
order offered when a reply frees room or a status report shows a larger
capacity.

- A waiting line shall be dropped unsent, and its caller told, after
  2 seconds, when the queue is emptied, and at once when 32 lines already
  wait.
- A line longer than the room left shall be sent when no line is
  unanswered and it fits beside the bytes of any retired marker held.
- A line that commands motion or a state change shall be sent at once or
  refused, and shall never wait: a jog, a homing cycle, an unlock, and a
  line of a run.
- A real-time command shall be sent at once and counted nowhere,
  including a lone `?`, `!`, or `~` typed in the console.
- Every line shall be sent at once until the controller has reported its
  capacity.
- While lines wait and a run feeds, the two shall take turns: at most one
  waiting line between two lines of the run, and at most one line of the
  run between two waiting lines. The side whose turn it is shall keep the
  freed room until its line fits.

*Why*: a poll or a console line sent while a run keeps the buffer full
overruns it, and the controller then rejects or corrupts a line mid-job.

*Why a line longer than the capacity goes alone*: grblHAL reads its
receive buffer byte by byte while it waits for a line, so a line that
arrives with nothing unanswered streams through a buffer shorter than
itself. The receive capacity is therefore no limit on line length, and
a run holding such a line shall feed it alone rather than refuse the
program. The controller's limit is its line buffer, which it does not
report. A line longer than that draws an error reply, which the run
records as it does any error reply. Rejected: refusing the program at
start against the receive capacity, which refuses lines the controller
runs.

*Why now or never*: a jog released from the queue after the operator let
go would move the machine with the jog cancel already spent.

*Why a deadline*: the controller withholds replies through a feed hold or
a tool change, and a line released after one would act long after its
caller asked.

**Wire bytes**: a text line of any origin shall reach the wire only when
it holds no refused character: a control character other than the tab,
one of `?`, `!` and `~`, DEL, or any character outside ASCII, which puts
bytes at or above 0x80 on the wire. The message plane shall refuse such a
line unsent and tell its caller, at the one point every text line
crosses, so no sender can bypass the rule. One predicate shall define the
refused characters, and the message plane, the pre-run character check
(§spec:pre-run-validation), the sender, and the setting editor shall all
use it. Byte counts shall stay those of the UTF-8 encoding, which for the
lines the plane sends equal the character counts.

*Why*: grblHAL's receive handler hands every byte to its real-time
command handler before the byte enters the line buffer, wherever the
byte falls in a line. Every byte from 0x80 to 0xBF is a real-time code or
reserved for one: jog cancel, safety door, feed hold, cycle start, the
overrides, spindle stop, soft e-stop, the coolant toggles, and the plugin
macros. A byte above 0xBF is dropped from the line. Every byte of a
character outside ASCII is at or above 0x80, so a `°` sent as UTF-8
arrives as 0xC2, dropped, and 0xB0, a macro trigger, and the line loses
both. Control bytes act the same way (0x18 resets the controller), `?`,
`!` and `~` report status, hold the feed, and start the cycle, and the
line assembler reads DEL as a backspace that deletes the character
before it. The tab is allowed because the controller drops it without
acting on it, and G-code needs no space between words.

**Lost replies**: the queue shall retire a line without a reply only on
proof that the reply was lost. A parser-state query (`$G`) is answered by
a `[GC:…]` report followed at once by its acknowledgement. When that pair
arrives, every line ahead of the oldest parser-state query in the queue
shall be retired, and the run that sent it told. A `[GC:…]` report that
answers a real-time request, or that no acknowledgement follows at once,
shall prove nothing.

The queue shall send one parser-state query of its own, the marker, at a
status report that shows the controller idle with its receive buffer
entirely free. It shall do so when a line other than a marker is
unanswered, no marker is unanswered, no line has been sent for 1 second,
and the marker fits beside every byte the queue holds, retired markers
included. Otherwise a later such report shall send it. The queue shall
keep room for two markers: a line other than a marker shall reach the
wire only when it fits beside the unanswered lines and that room.

At such a report, an unanswered marker shall be retired, so the next
marker can go, unless a retired marker is already held. Then the
unanswered marker shall stay, and no marker shall be sent until a reply
frees one. A retired marker shall keep its place and its bytes until a
reply is taken for its answer, the controller restarts, a pendant takes
or releases the controller's input, or the link closes.

A reply shall be taken for the oldest retired marker's when that marker
was sent before the line the reply would otherwise answer, or when the
queue holds no such line. For a parser-state report and acknowledgement,
that line is the oldest parser-state query in the queue. For a lone
acknowledgement, it is the oldest line in the queue. An `error` shall go
to a line, because the controller answers a parser-state query with `ok`
alone. A reply taken for a retired marker shall retire only the lines
sent before that marker.

At a status report that shows the controller idle with its receive
buffer entirely free, the queue shall send an empty line when all of
these hold:

- a line waits for room, or the run that feeds was refused room;
- a retired marker is held;
- the queue holds no line but markers and empty lines of its own;
- fewer empty lines than markers are unanswered;
- the empty line fits beside every byte the queue holds.

This empty line is the one that clears a held error. An empty line sent
for either purpose clears the error and counts toward the markers it
frees. The controller answers it with `ok` alone. Its reply goes by the
rule above: to the oldest retired marker when that marker was sent
first, and otherwise to the queue head, which is an unanswered marker or,
once the markers' own answers have come, the empty line itself. A later
marker's answer retires an empty line whose reply was taken for a
marker's.

Two kinds of line can leave a marker no room: one longer than the room
left, which goes alone, and one sent before the controller reported its
capacity. If such a line's reply is lost and no marker fits beside it,
the run that sent it shall wait until the operator stops it.

*Why a marker*: the controller answers lines strictly in order, so the
answer to a later line proves every earlier line was answered. Rejected:
inferring the loss from a status report. The controller reports idle with
both buffers empty while it withholds a line's reply through a dwell, so
a report cannot tell a slow line from a lost reply, and a line retired on
that evidence would be counted done while it still runs.

*Why a retired marker is remembered*: a status report shows the
controller as it was when it read the request that drew it, and it reads
that request after every byte written before it. A report that arrives a
second after the last line may have been requested before that line and
the marker, on a slow link or a controller that reads slower than the
link delivers. Such a report cannot show the marker lost. A marker
forgotten on it hands its late answer to a newer query, and every line
ahead of that query is retired while the controller has still to read
it, so the sender overfeeds the receive buffer.

*Why an unplaced reply is the marker's*: a reply names no line, so one
the queue cannot place may be a retired marker's or the next line's.
Taken for the marker's, it leaves the line held and the controller with
room to spare, and a later marker proves the line answered. Taken for
the line's, it frees room the controller may still be using, and the
next line overruns the buffer.

*Why an empty line*: a marker's answer is taken for an older marker's,
so a marker never frees the room the markers hold. A lone acknowledgement
frees one. The controller answers an empty line with `ok` alone; its
only effect is to clear a held error, as the marker does. It goes only at
the reports that draw a marker, because the controller delays its reply
through a hold, a program pause, a tool change and executing motion.

*Why the marker fits*: a report that predates the lines cannot show the
buffer empty, so a marker sent beside lines that fill the buffer
overruns it. The room kept for markers lets one go whenever the lines
were sent against that room. A line that took that room leaves nothing
to prove its reply lost, so the run stalls rather than overrun.

**Console echo gated on origin**: a reply echoes to the operator console
only when the command it answers was operator-origin. A `$pinstate` the
operator types renders its `[PINSTATE:…]` lines and `ok` in the console
*and* updates the pin model; the identical `$pinstate` a poller sends
updates the model silently. Same bytes — destination decided by the
queue-head command's origin.

**Real-time query echo**: `?` has no queue slot, and its `<…>` is
indistinguishable from the continuous poll stream. An operator-typed `?`
sets a one-shot flag to echo the *next* status report — functionally
correct because status snapshots are interchangeable.

**Why order, not IDs**: grblHAL emits no sequence numbers, so
request/response cannot be paired by identity. Its in-order
process-and-acknowledge contract makes order a sufficient correlator —
the same model every robust grbl sender uses for flow control. A
correlation ID synthesized above the seam would re-encode a guarantee
the firmware already provides.

**Three outbound send paths, one router**: every line Rove sends is
tagged. The operator console (operator-origin) and the background pollers
(`?`, `$pinstate`, `$G` — system-origin) tag at the command seam. The
connect-time handshake is the third path: it sends its `$I` build-info
probe directly over the transport, before the connection is established,
to verify buffered-command access (§spec:connection-lifecycle). It tags
that probe system-origin through the same shared router, so its
`[VER:]`/`[OPT:]`/`[NEWOPT:]` reply is attributed to a system command and
stays out of the console — like the connect-time re-sync queries
(`$$`/`$#`/`$G`, §spec:state-synchronization) the seam already tags.
Anything Rove sends is routed; anything grblHAL emits unsolicited (the
welcome banner, the `[SIGNALS:…]`/`[DRIVER:…]`/`[PLUGIN:…]` startup pushes)
has no in-flight command and falls through to the console as device info.

**Why at the seam, not in the console**: the console is a render
surface, not a router (§spec:mdi-console). Origin tracking lives at the
send/receive seam where command identity is known, which keeps the
console protocol-agnostic and lets the same machinery gate any
background query. The router is a shared singleton so the handshake,
which sends outside the seam, tags through the same in-flight FIFO.

**Why it matters**: this is the prerequisite for polling grblHAL live
pin state (`$pinstate`, §spec:live-introspection) without flooding the
console — and the general fix for grblHAL's single channel leaking
system traffic into operator surfaces (§spec:residual-grblhal-leakage).
It brings grblHAL to the plane separation Rove already assumes from
LinuxCNC.

### Residual grblHAL Leakage §spec:residual-grblhal-leakage

*Status: complete*

The §spec:backend-seam seam confines grblHAL knowledge to `grblhal_protocol` and
the grblHAL backend package, `rove_backend_grblhal`. grblHAL needs more
logic than LinuxCNC — an initialization sequence, a settings model,
sender-side flow control — and that logic belongs to its backend, not
to the backend-neutral layers (domain, application, UI).

**Invariant**: a backend-neutral layer shall not import a protocol
package and shall not construct a grbl `$`-command wire string. A
controller-specific need above the seam is met by a typed domain
command translated per backend (§spec:linuxcnc-jog-control), or by a domain port each
backend implements (§spec:backend-seam).

**Enforcement**: `tools/lint-seam-boundary.sh` runs in the CI lint
step and fails on any violation. It carries no allowlist. The analyzer
plugin (§spec:code-quality-static-analysis) reports the import,
wire-string and backend-name rules in the editor and in the root
analysis. The package
boundary lint (§spec:package-boundary-enforcement) backs it: `rove_application` declares
neither protocol package as a dependency.

The operator console's raw `SystemCommand` line is not a leak. It
carries no fixed grbl syntax — it is whatever the operator types — and
routes per backend (grbl's text channel, LinuxCNC's bridge `mdi`
frame, §spec:mdi-console).

**How settings cross the seam**: the grblHAL backend attaches to each
setting the two facts only it knows — the operator-facing token
(`$110`) and whether a write needs an idle machine. The application
joins setting metadata to current values and writes a setting with a
typed `SettingUpdateCommand`; it derives neither fact.

Infrastructure shared by both backends (transport, coordination,
repositories, the session ports, rendering) holds to the import rule too.
Only the backend packages import a protocol package, and the same lint
enforces it.

**What stays grblHAL-shaped by design**: the domain's command
vocabulary includes commands only grblHAL acts on (unlock, check
mode, the extension queries). They are typed, carry no wire syntax,
and are unsupported on LinuxCNC by omission from its translator
(§spec:deferred-scope). System traffic sharing grblHAL's one channel
with operator input is handled by origin-tagged routing inside the
grblHAL message plane (§spec:grblhal-message-routing).

**Why a distinct section**: the leaks this section drained clustered
by mechanism — untyped `$`-command passthrough, grblHAL types in
neutral state, per-backend branches — and the fix was the same seam
move applied uniformly. Keeping the invariant and its enforcement in
one place keeps the seam contract auditable.

### Machine Definition and the Status/Definition Split §spec:machine-definition-status-split

*Status: complete*

Machine *definition* (max rates, travel, acceleration, kinematics)
is backend-neutral and semantic, modelled separately from live
*state*. The domain entity is `MachineDefinition` (per-axis
`axisMaxRate`/`axisMaxTravel`/`axisAcceleration` accessors plus a
neutral `DefinitionEntry` list); it is distinct from the unrelated
saved-machine `MachineProfile` entity (destinations, fixtures).

Observable behavior:

- Live state and definition are two panels: a read-only Status panel
  (position, modes, feed/spindle, overrides, safety) that updates
  continuously, and a Configuration panel (per-axis rates, travel,
  acceleration, and the rest) that is stationary per connection.
- The Configuration panel is read-only for a LinuxCNC machine and editable
  for a grblHAL machine; a grblHAL setting edited there takes effect
  and persists. Both backends render through the same panel; nothing
  backend-specific appears in it. Acceleration is absent (null) for a
  LinuxCNC machine — it is on no LinuxCNC wire and is never faked.
- A connected machine jogs each axis: the dispatch rate resolves from
  `MachineDefinition.axisMaxRate()`, for both backends.

**State versus definition is intrinsic, and already split on both
wires.** Every backend distinguishes live *state* (streamed, never
cached) from static *definition* (read once per connection). The
domain models these as two backend-neutral objects of different
cadence and nullability. Rejected: one merged object — jog's original
failure was precisely a definition-absent-while-state-flows mismatch,
and merging worsens that class of error rather than removing it.

**The definition is semantic; the register map lives below the seam.**
`MachineDefinition` exposes definition by meaning, not by grbl setting
number. Each backend's configuration adapter populates it: grblHAL
from its `$`-settings, LinuxCNC from its INI velocity payload and the
status channel's position limits. The grbl `$`-register map is grbl's
native wire format and stays inside the grbl backend/seam adapter, no
longer the domain's representation of configuration. Rejected: the
prior arrangement — a domain configuration keyed by grbl setting
numbers with LinuxCNC synthesizing fake entries (correctness depended
on each consumer happening to need a faked key); and mirroring
LinuxCNC's own status/INI boundary in the domain (swaps a grbl-shaped
leak for a LinuxCNC-shaped one).

**Definition is read-mostly; live reconfiguration is grblHAL-only.**
grblHAL settings are live, writable, and persistent. LinuxCNC machine
definition is static startup configuration (INI and HAL); there is no
live persistent write. The Configuration-panel edit affordance is therefore
offered only for grblHAL entries (the per-entry `editable` flag);
grbl edits route to the existing settings use case (`$n=v`, bounds-
and critical-setting-validated — no new write path). Write capability,
like the register map, is grbl-backend-local.

**Definition is self-describing on grblHAL and catalog-described on
LinuxCNC.** grblHAL settings carry their own `$ES` metadata; LinuxCNC's
INI is metadata-poor (a path and a raw value), so Rove ships a curated
catalog keyed by INI path, with a raw path/value fallback. The
asymmetry is carried as per-entry data on `DefinitionEntry` (value,
unit, type, bounds, `editable`), not as forked UI: the Configuration panel
is one renderer over neutral entries, branching on the flags, never on
the backend.

**Why the panel splits in two.** The prior panel emitted live status
and the grbl settings tree under one "Machine State" label, conflating
two interaction models. A status row updates many times per second and
is never edited; a definition row is stationary and, on grblHAL,
editable. Splitting them matches the domain's state/definition objects
to two panels and confines the grbl-only edit affordance to the
Configuration panel.

This section closed the definition-side of the §spec:residual-grblhal-leakage inventory: the
grbl `$`-register map and the `$<n>` setting-label leak in the Status
hierarchy builder demoted below the §spec:backend-seam seam — surfaced upward only
as the neutral `MachineDefinition` and the Configuration panel's entries.
The `$`-token now originates only in the grbl configuration seam
adapter (`grblhal_configuration_adapter.dart`). Cross-references: §spec:linuxcnc-jog-control
(control-path leak), §spec:residual-grblhal-leakage (seam inventory and the boundary lint),
§spec:machine-state-abstraction (neutral state model).

### Machine Enable / Power Control §spec:machine-enable-power-control

*Status: complete*

A LinuxCNC machine boots in E-stop or powered-off. Until it reaches
the powered-on (`ON`) state every control is capability-gated off —
including Home, which §spec:linuxcnc-jog-control gates on `task_state == on`. Rove renders
the machine but offers no affordance to power it on, so a connected
machine that nobody enabled through a native GUI or pendant is inert
with no recovery path. The §spec:linuxcnc-jog-control jog/home slice is unreachable on
such a machine. grblHAL has no separate machine-power state (power-on
is implicit; the alarm-lock is cleared by the existing `$X` "Unlock"
UserTask), so this is the first place the two backends' operator
surfaces diverge.

A single **Machine Power** control in the Session Initialization panel,
above Home, brings the machine to its operable state and back.

Observable behavior:

- The control appears whenever the capability set includes a machine-
  power capability (`canPowerOn` or `canPowerOff`). A LinuxCNC machine
  advertises exactly one at all times; a grblHAL machine advertises
  neither, so the control never renders for it. The UI does not test
  backend type (§spec:machine-state-abstraction, §spec:linuxcnc-jog-control).
- The control reflects the live power state in three modes:
  - **Enable** (machine off / E-stop cleared): activating it brings the
    machine to operable — clearing the software E-stop if set, then
    powering on. Home enables afterward per §spec:linuxcnc-jog-control.
  - **Disable** (machine on): activating it de-energizes the drives
    (LinuxCNC `OFF`) without asserting E-stop — the routine disable,
    e.g. before reaching into the envelope. Home and jog disable.
  - **E-stop engaged**: the control attempts to clear and enable; when a
    physical E-stop holds the machine in E-stop, the control reports
    that the operator must release the hardware E-stop rather than
    failing silently.
- Enabling is a single operator gesture even though LinuxCNC's power-up
  is a two-step state sequence (E-stop reset, then machine-on): a
  Dart-side cubit drives both steps — reset, observe the live status
  stream until E-stop clears, then power on — and reports against the
  resulting live state. A timeout waiting for the clear *is* the
  hardware-E-stop-blocked condition (a latched physical E-stop never
  clears), surfaced as the E-stop report rather than failing silently.
  The bridge owns the task-state machine; the gesture sequencing does
  not (§spec:bridge-daemon).
- Power is cooperative: a native GUI or pendant may change it under
  Rove (§spec:bridge-daemon). The control always reflects the live `task_state`,
  never a value assumed from the last command sent (mirrors §spec:linuxcnc-jog-control mode
  ownership).

**Why a capability, not a backend check**: control availability is the
capability set, the single source of truth (§spec:machine-state-abstraction); the UI never names a
backend (§spec:linuxcnc-jog-control). The grblHAL adapter never advertises a power
capability, so the control stays dark there without a backend branch.
This adds zero new backend-sniffing — it advances, not regresses, the
§spec:residual-grblhal-leakage end state. `canPowerOn`/`canPowerOff` follow the existing
"available now" capability semantics: which one is present encodes both
that the control exists (either present) and which transition it offers
(direction). In E-stop the adapter advertises `canPowerOn` — the
operator may attempt power-on; the machine arbitrates, and a hardware-
latched E-stop is reported as live state, not gated as a missing
capability.

**Why a single control, not Axis's two** (the central UX decision):
LinuxCNC's task-state machine has three operator-relevant resting states
(E-stop, off, on); generic GUIs (Axis, gmoccapy) expose two toggles —
E-stop (F1) and machine power (F2). Rove collapses them to one because,
for its operators, E-stop is a *precondition* of being operable, not an
independent mode they manage: the only reason to clear the software
E-stop is to power on, so E-stop-reset folds transparently into Enable.
The reverse — asserting a software E-stop from the GUI — is omitted, not
collapsed: the machine's hardware E-stop owns emergency stop, Rove's
existing abort / feed-hold surface owns stopping a running job, and
Disable de-energizes the drives for reach-in without it. This is the
simplification of the Axis approach the single-object surface buys, and
it holds as long as E-stop stays a reported precondition. A future
requirement for operator-driven software E-stop assertion splits the
control into two; the capability and command shapes here do not preclude
that.

**Why Disable powers off rather than E-stops**: a routine disable should
de-energize the drives and stay reversible without re-clearing E-stop.
LinuxCNC `OFF` disables the amplifiers while leaving the E-stop chain
intact, so re-enabling is one gesture. This matches LinuxCNC's own
division — machine on/off is the everyday power control, E-stop is the
emergency/fault state. Asserting E-stop for a daily disable would force
an extra reset step and conflate routine with emergency. `OFF`
de-energizes the drives but is not a lockout guarantee — a brakeless
gravity axis or a running spindle is the operator's hardware E-stop and
guarding to manage, outside Rove's software reach.

**Why typed commands**: machine-power transitions are typed domain
commands translated per backend (§spec:linuxcnc-jog-control, §spec:residual-grblhal-leakage) — LinuxCNC to the
bridge's machine-state command frames, grblHAL unsupported by omission
(no capability, never dispatched). No `SystemCommand(String)`
passthrough; one more entry drained from the §spec:residual-grblhal-leakage inventory. The
bridge already implements the full state machine (§spec:wire-protocol), so this slice
is Dart and UI only — no bridge work.

**Why above Home**: power-on is the precondition for homing (§spec:linuxcnc-jog-control gates
`canHome` on `task_state == on`), so the control that reaches the
operable state sits above the control that depends on it, matching the
panel's top-to-bottom session bring-up order (connect → power → home →
jog → …).

**Scope**: machine enable/disable and the E-stop-cleared precondition
surface only. Software E-stop assertion, per-joint power/fault display
(§spec:deferred-scope joint model), and drive/VFD health telemetry (§spec:deferred-scope) remain
deferred. grblHAL is unchanged — it advertises no power capability and
renders no control.

### Execution pacing & state projection §spec:execution-pacing

*Status: complete*

Rove drives two execution models behind one program-execution surface
(§spec:program-execution, §spec:linuxcnc-program-execution). On grblHAL Rove
is the executor: it streams the file and owns the run, so the execution
state is local truth. On LinuxCNC the controller is the executor: its
interpreter reads and paces the file while Rove issues requests and
observes. For a controller-paced backend the execution and selection state
the operator sees is a **projection of controller status** — the
interpreter state (`interp_state`) and the open program (`stat.file`) — not
a local assertion.

Why: a command the bridge accepts has not necessarily taken effect on the
interpreter. When Rove transitions its own state on command-accepted rather
than on observed controller status, it can show a state the controller
never entered — a refused cycle-start that latches "Running" at line 0, a
pause the controller ignored — and it cannot reconcile when the connection
drops and returns. Deriving controller-paced state from status collapses
"the controller confirmed the start," "the operator reconnected mid-run,"
and "the controller refused the command" into one path: Rove reflects what
the interpreter is doing rather than asserting what it asked for. The
interpreter-abort wedge, the externally-opened program, and reconnect
adoption (§spec:linuxcnc-program-execution) all reduce to this rule.

Sender-paced grblHAL keeps its local execution state by design: Rove is the
executor, so its state is the truth, not a projection. The two models live
behind a single program-executor seam (§spec:backend-seam) so everything
above treats program execution uniformly.

Observable behavior:

- On a controller-paced backend, the program-execution state shall reflect
  the controller's interpreter state; the command surface (start, pause,
  resume, stop, file open) shall issue requests and shall not assert a state
  the controller has not confirmed.
- The loaded program on a controller-paced backend shall be the program the
  controller reports open (`stat.file`): selecting a program is the request
  (`program_open`), the open program is the fact (§spec:program-library).
- The backend shall project `stat.file` on every snapshot, an empty path
  meaning no program open. A program the native GUI or a pendant closes, or
  one a controller restart drops, shall stop gating the projection, so MDI
  motion is never shown as a run of the program last open. A run the
  controller paced shall end as stopped when its program closes on an open
  link.
- A controller-paced run shall be projected only onto the bytes of the
  program the controller reports open: the program Rove opened there, or a
  selection fetched for that path. When Rove holds no such bytes (the
  program lies outside the root, its fetch failed, or it is still
  fetching), the run shall show the program's name with no toolpath, the
  cursor shall show the controller's line alone, and an Idle with no
  drained error shall end the run as complete, because no last line exists
  to judge it against.
- The run's program data shall be derived from the open path, the program
  Rove holds for it, and the link (§spec:memoized-derivations), and read
  again on every controller report. A run first shown without its bytes
  shall take them on the report after Rove holds them, and shall keep its
  start time and position.
- Opening a program and running it are distinct: `program_open` loads the
  file and leaves the machine idle; running it is a separate request.
- On disconnect, controller-sourced execution and selection state clears; on
  connect it re-derives from the controller snapshot
  (§spec:linuxcnc-program-execution).

*Why*: a controller fact projected only while present latches its last
value once the controller stops reporting it. The link stays open across a
program closed elsewhere, so clearing on disconnect alone leaves the
projection gate open for as long as the link lasts. Projecting the absence
as an explicit value makes the controller the source of truth for both
states.

### Program Execution §spec:linuxcnc-program-execution

*Status: in progress*

grblHAL and LinuxCNC invert the program-execution model, and Rove must
run a job, render its toolpath, track the live cursor, and pause/resume
identically on both. On grblHAL Rove **owns and paces** the program: it
streams the file into the controller's buffer with buffer-aware flow
control, and the status report's `Ln:` field confirms the executing line
(§spec:program-execution). On LinuxCNC the **controller owns and paces** the program: its
interpreter reads a file from the controller's own filesystem and
executes it, while Rove starts, pauses, and observes rather than streams.
The native LinuxCNC GUI is co-located on the controller and renders by
parsing that file off local disk with a second interpreter instance;
Rove runs across the bridge with no filesystem access, so that model
cannot be copied.

Scope of this slice: **single-file programs, browse-and-fetch.** The
operator browses the controller's `nc_files` in the Explorer
(§spec:program-library), selects a file, and runs it; Rove fetches the
bytes to render and opens the file at its existing controller path. The
HTTP `PUT` upload path remains as a secondary "add a file" convenience
(§spec:program-library), not the primary route. Overrides and the M6
surface graduated to §spec:linuxcnc-display-supplant; multi-file/subroutine
cursor mapping remains deferred (below).

Observable behavior:

- The operator selects a G-code file from the Explorer
  (§spec:program-library) and runs it against either backend from the same
  controls. On grblHAL the file is read from the local program folder and
  streams as today. On LinuxCNC, Rove fetches the file's bytes from the
  controller, opens the file at its `nc_files` path, and starts it; the
  controller's interpreter executes from its own copy.
- The 3D view renders the toolpath from the fetched (LinuxCNC) or
  locally-read (grblHAL) bytes — one renderer for both backends — and a
  live execution cursor tracks the
  executing line reported in the status snapshot (grbl `Ln:`; LinuxCNC's
  interpreter line, §spec:machine-definition-status-split). The interpreter runs ahead of motion on both
  (grbl planner depth; LinuxCNC read-ahead); the cursor tracks what is
  executing, not what is queued.
- A start that uploads shall send the open and the run only on the link
  the upload began on (§spec:memoized-derivations). When the link changed
  in between, the start shall be refused and the operator told why.
  *Why*: the link can drop and open to another controller while the
  upload is in flight, and that controller did not receive the program.
- Pause, resume, and stop present identically to the operator on both
  backends; the mechanism differs (grbl realtime hold/resume vs LinuxCNC
  pause/resume of the running program).
- A controller-paced (LinuxCNC) run is complete only when its program
  reaches end-of-file. The controller returning to Idle is necessary but
  not sufficient: an Idle reached while the interpreter has not consumed
  the whole program is an **abort**, not completion — the interpreter
  terminated early (a G-code or tool-table error). Rove distinguishes the
  two by the interpreter's read position, and on an abort surfaces the
  controller's error message rather than reporting success. A
  sender-paced (grbl) run completes when streaming finishes and the
  planner drains.
- Two distinct line pointers exist and are never conflated: the
  **interpreter read frontier** (LinuxCNC `read_line`) is the *error
  location* — where the interpreter faulted, ahead of motion by the
  read-ahead depth — while the **executing line** (`motion_line`/`Ln:`) is
  the *cut position*, and the line at which it comes to rest is the *resume
  point*. An abort surfaces both: the abort task names the interpreter fault
  line and, once the machine stops, the resting line. Through the abort the
  live cursor tracks the executing line — following the machine forward as
  committed motion drains, not freezing at the fault and not jumping to the
  frontier or zero — and the Status panel lists "Executing line" always and
  "Interpreter line" only when the backend reports a frontier (LinuxCNC;
  null on grblHAL).
- A LinuxCNC program opened outside Rove (native GUI or pendant) reports
  its loaded-file path in the status; Rove fetches those bytes from
  `nc_files` and renders the toolpath, tracking the live cursor — the same
  fetch path as a Rove-initiated selection. Byte-identity holds because the
  rendered bytes are fetched from the file the interpreter opened.
  (Multi-file programs remain deferred — see below.)
- The loaded program is a projection of the controller's reported open-
  file path (`stat.file`), not of Rove's own selection. Selecting a file is
  a command that opens it on the controller; the loaded-program state, its
  rendered toolpath, and the Resume/Stop affordances follow the
  controller's confirmation, never the act of selecting. A connection
  re-established mid-job — after a transport gap, or a fresh launch onto a
  controller already holding a job — re-derives the loaded program from the
  next snapshot and re-presents Resume/Stop against the controller's paused
  state, with no separate adoption step. A program the controller is
  holding is resumable from Rove whether or not this Rove session started
  it. Loaded-file identity and execution state are distinct projections of
  the same snapshot — the file from `stat.file`, hold/resume eligibility
  from `interp_state`/`exec_state`/`motion_line` — and neither is gated on
  the other.
- The executing line (`motion_line`) and the read frontier (`read_line`)
  shall reach the application on every snapshot, a non-positive value
  meaning none. The reported line and the reconnect seed shall follow the
  controller to none. A run's own cursor and read frontier shall keep the
  furthest line reached.

*Why*: LinuxCNC reports `read_line` 0 at the Idle that ends a run, so a run
frontier that followed it to none would erase the end-of-file evidence the
completion rule reads. The reported line has no such role and follows the
controller, so a cursor the controller dropped does not seed a later
projection.

**Why a neutral execution surface, not the streaming service
generalized**: grblHAL execution *is* streaming — fill the buffer, watch
acks, pace by flow control. LinuxCNC has no stream: open-then-run hands
the whole job to the controller, which paces itself. The existing
`CommandStreamingService` (§spec:program-execution) models the grbl mechanism and has no
meaning on LinuxCNC. The neutral surface is the operator's intent — run /
pause / resume / stop / report-progress — with two implementations
beneath it: grbl streams; LinuxCNC opens-runs-observes the controller-
resident file (fetch-to-render; upload secondary). The
control stack above infrastructure (the run controls, `ProgramExecution`
bloc) stays backend-neutral; only the execution mechanism is per-backend,
selected at connect like the other §spec:backend-seam seams. Rejected: forcing
LinuxCNC through the streaming abstraction (it would fake a buffer it does
not have — the §spec:linuxcnc-jog-control anti-pattern) and a per-backend run UI (the
operator's intent is identical).

**Why browse-and-fetch, and why Rove renders from the fetched copy**: the
LinuxCNC interpreter reads from the controller's filesystem; Rove, across
the bridge, cannot. Operators already populate `nc_files` out-of-band (SMB
share, USB stick, scp), so the primary flow browses what is already
there (§spec:program-library): Rove fetches the selected file's bytes over
the HTTP `GET` data-plane to render, and opens the file at its existing
controller path — no upload on the run path. The fetched bytes are the
rendered bytes, and the transfer checksum proves fetched-equals-stored, so
the controller-reported line maps directly onto Rove's rendered toolpath
with no separate sync step. `PUT` upload is retained as a secondary
convenience for placing a file into `nc_files`, not the primary route —
earlier slices shipped upload-then-run first, and that plumbing stays;
only its role demotes. Rejected: making upload the primary path (it fought
the operator's existing `nc_files` workflow and could not render an
externally-opened program).

**Why the loaded program is a projection of `stat.file`, not of Rove's
selection**: a controller-paced job lives on the controller, so the
controller's status — not Rove's last action — is the authority for what is
loaded. The selection is *intent* (a `program_open` command); the loaded
program is *fact* (`stat.file`, the path the interpreter has open). Rove
binds its loaded-program state, toolpath render, and run controls to the
fact and treats the selection as a fire-and-forget command that the
snapshot confirms. This makes the loaded state reactive to the controller
rather than to Rove's UI, with two consequences the alternative could not
give for free. (1) The externally-opened case (above) and the
Rove-initiated case become one path — both are "`stat.file` changed,
resolve and render" — rather than two. (2) Reconnect recovery falls out of
the model, not a dedicated code path: re-deriving the projection from the
next snapshot restores a mid-job hold, so Resume/Stop are presented against
a controller Rove never streamed to. `stat.file` is a path, not bytes, so
the projection resolves it through the same `GET` fetch
(§spec:program-library) and rebuilds the scene only when the *path*
changes — a status tick that does not move the path is inert, so the render
does not thrash. Rove matches `stat.file` against the controller-absolute
path it holds (from the selection's `FileUploadResult` or fetch) to tell
its own open from a foreign one, and a `program_open` in flight shows an
optimistic "opening" transient that the snapshot reconciles — the same
command-then-reconcile shape as machine power
(§spec:machine-enable-power-control), so the surface is never dead during
the round-trip nor wedged if the open is refused. Rejected: binding
loaded-program state and the
Resume/Stop affordances to Rove's session-owned selection. It desynchronizes
on reconnect — the controller holds a resumable job while Rove, having no
selection this session, offers no way to resume or stop it — and cannot
represent a program loaded by any client but this one.

**Why an HTTP data-plane for file transfer, not gRPC or bytes-on-
WebSocket**: the control plane — status and commands — stays ProtoJSON
over WebSocket (§spec:wire-protocol). File bytes are a different traffic class: bulk,
request/response, not realtime. They ride a sibling HTTP surface on the
bridge — `PUT` to upload, `GET` to fetch or list — for three reasons.
(1) File bytes are binary, but the control wire is ProtoJSON *text* and
§spec:backend-detection backend-detection keys on it; carrying bytes there forces base64
bloat or a binary side-frame that breaks the text invariant. HTTP keeps
binary off the control protocol entirely. (2) HTTP supplies content
length, streaming bodies, a content checksum (the upload-to-render sync
proof), and resumable transfer as native semantics; carrying files over
the WebSocket would hand-roll all of them. (3) It is far lighter than
gRPC — no HTTP/2 server, no second RPC codegen path — and does not
reopen the §spec:wire-protocol gRPC rejection, whose reasons hold: file transfer needs
none of gRPC's envelope (deadlines, cancellation, streaming). The HTTP
routes multiplex on the **same port** as the control WebSocket,
advertised through the existing versioned hello, so the transport stays
one seam with one discovery point — a data-plane sibling, not the
per-protocol-port fragmentation §spec:wire-protocol rejected. Structured payloads
(directory listings, the upload result with its checksum and controller
path) remain ProtoJSON bodies under the §spec:wire-protocol schema; only raw program
bytes are octet-stream. Rejected: file transfer over the WebSocket
(binary-on-text; reinvents HTTP) and gRPC (over-tooled for `PUT`/`GET`;
its real draw is the control plane's future, tracked in §spec:wire-protocol).

**Why the cursor field is settled by instrumentation, not assumed**: the
LinuxCNC status reports more than one line counter — `motion_line` (the
line motion is executing) and `current_line` (the interpreter read-ahead)
— and their relation to the physically-cutting segment is not crisply
documented upstream. The cursor sources `motion_line`, isolated behind a
single field accessor (`LinuxCncBackendParser._cursorField`) so the
motion-vs-read-ahead choice is one edit. Confirming it during motion against the dev sim
(§spec:sim-development-loop) remains open; a conformance fake cannot answer it. grbl's `Ln:` is
unambiguous and already consumed (§spec:program-execution).

**Cursor at a program pause**: `motion_line` advances only on motion. At
a program pause (`M0`, `M1` with optional stop on, `M60`), the dev sim
holds `motion_line` and `current_line` on the last move before the pause,
with the interpreter paused and the motion queue empty. A cursor on that
move reads as a machine stopped mid-motion.

The LinuxCNC backend shall report a hold when the motion queue is empty
and either the interpreter reports paused or a manual tool change is
pending. LinuxCNC runs the program itself
and names no held line, so the program counter's held-line search sets
the cursor (§spec:program-execution). The bridge's status snapshot
carries LinuxCNC's optional-stop switch (`optional_stop`), and the
backend reports it with the hold, so the cursor lands on an `M1` that
held. An `M6` waits on iocontrol with the interpreter waiting rather
than paused, so the pending tool change is the only signal that an `M6`
holds. A tool change that never goes pending, such as one an automatic
changer completes, reports no hold, and the cursor stays on the move
before it.

**Why completion is an end-of-file test, not an Idle test**: a LinuxCNC
abort — a G-code error, or an `M6 Tn` whose tool is absent from the
controller's tool table — resets the interpreter to Idle exactly as a
clean finish does, so Idle alone cannot tell success from failure. The
interpreter also runs ahead of motion by a bounded read-ahead depth, so
at the moment of an abort the executing line lags the faulting line by
that depth: a tool error a thousand lines downstream halts motion
mid-program and, read naively off the executing line, looks like a clean
completion a thousand lines early. Completion therefore requires the
interpreter to have reached end-of-file; an Idle short of it is an abort,
and the controller's queued error — already carried on the status wire —
is surfaced instead of a false "complete." This is why the interpreter
read frontier and the planner-queue depth are observable, not only the
executing line.

**Why an aborting phase, not an instant halt**: a controller-paced run does
not stop when the interpreter faults. The interpreter stops and discards its
un-issued buffer, but motion already committed to the planner drains to rest —
a fault a thousand lines ahead of the cut leaves the machine cutting for
seconds more. Rove surfaces the fault immediately (citing the interpreter
read frontier, the error location), yet keeps tracking the executing line
through the drain: the live cursor and the look-ahead window follow the
machine to its resting line rather than freezing at the fault. The abort
finalizes only at Idle — when motion has stopped — capturing the resting line
(the executing line at Idle) as the true halt position. The abort report then
cites both the interpreter fault line and the resting line. The resting line
is the resume point consumed by §spec:resume-from-line. Capturing it at Idle,
not at the fault, is what makes it correct: at the fault the executing line is
still draining and is not yet the stopping position.

**Why single-file first**: a LinuxCNC program may call subroutines from
separate files; the executing-file path can change mid-run and the
reported line then refers to the subroutine, not the operator's file.
Mapping the cursor across files requires following calls during rendering,
as the native GUI's preview interpreter does. This slice scopes to
single-file programs — one rendered file, one cursor mapping — and defers
multi-file/subroutine support.

**Bridge work — unlike machine power (§spec:machine-enable-power-control), this slice extends the
bridge**: program commands (open, run-optionally-from-a-line, pause,
resume, stop, interpreter reset) are typed domain commands translated per
backend (§spec:linuxcnc-jog-control) — LinuxCNC to its task/auto commands, grbl to its
streaming and realtime controls where an equivalent exists, unsupported by
omission where it does not. The HTTP data-plane (the framework added
alongside the WebSocket control endpoint on the same port) carries `GET`
list/fetch — enumerating `nc_files` and returning a selected file's bytes
— as the primary file operation, with `PUT` upload retained as a secondary
convenience that writes a program into the directory and returns its path
and checksum. Conformance (§spec:binding-conformance) carries a file round-trip vector
(bytes fetched equal bytes stored, checksum matches) and the
directory-listing and `FileUploadResult` serializer vectors.

**Deferred** (each its own later slice):

- **Multi-file / subroutine cursor mapping.**
- **Program overrides** (feed, rapid, spindle during a run) — a
  sibling control slice; LinuxCNC already carries feed and rapid rates in
  its status (§spec:machine-definition-status-split). (MDI console send
  shipped in §spec:mdi-console.) The M6 tool-change surface remains under
  the §spec:probing-tool-length M6 work.

This graduates "program execution" from §spec:deferred-scope's deferred scope.

### Status Panel Parity §spec:linuxcnc-status-panel

*Status: complete*

The Status panel renders the same machine-state categories on both
backends: core machine state, a safety-systems projection, system
information, and — when a program is not advancing — the reason the
controller is waiting. The panel reads backend-neutral domain state
(§spec:machine-state-abstraction), so a category is blank only when the
live machine genuinely lacks that data, never because a backend failed to
populate it. Core machine state flows from the operational lifecycle
state (the safety and activity decomposition), already live before this
section.

**Safety systems** — the panel surfaces a backend-neutral safety
projection (`SafetyProjectionUpdate`): limit-switch, probe, and door
state, and spindle/coolant activity. Each backend feeds it from its
native source — grblHAL from the status report's pin and accessory
fields, LinuxCNC from the equivalent `stat` fields — and the panel renders
the projection, not either backend's raw fields. Each field is tri-state:
a category a backend does not report renders as unknown, never a false
"OK".

The projection shall follow every grblHAL status report. grblHAL writes
`Pn:` only while a pin is active and the report mask (`$10`) includes
the pin state, and `A:` when an accessory changes and with each `Ov:`
refresh while one is on (`report.c`, `report_realtime_status`). A
report without `Pn:` shall set every pin category to at rest only while
the configuration's `$10` includes the pin state, and to unknown
otherwise: an open door shall never read as closed. A report with `Ov:`
and without `A:` shall set every accessory category to off. A report with neither `A:`
nor `Ov:` says nothing about the accessories, and the panel shall keep
the categories the last report set.

*Why*: a projection emitted only while a field is present latches. A
released door, limit, or probe and a stopped spindle or coolant kept
showing until some later report named them again.

*Why a neutral projection, not the grblHAL pin model*: the panel
previously expected grblHAL `PinSignals`/`AccessoryStatus`, which nothing
fed — the safety category showed the disconnected placeholder on **both**
backends. grblHAL reports discrete input pins; LinuxCNC reports the same
conditions through different `stat` fields. A neutral projection lets one
panel serve both, and removed the dead grblHAL `updateSafety`/
`updatePinSignals` wiring rather than duplicating it for LinuxCNC.

**System information** — the panel surfaces controller identity: version
and build, and machine identity where the bridge reports it. grblHAL
sources this from its firmware welcome and `$I` build-info
(§spec:residual-grblhal-leakage); LinuxCNC sources it from the bridge
hello/version handshake (§spec:wire-protocol). Absent fields are omitted,
not shown as placeholders.

*Why from the existing handshake, not a new query*: the bridge already
sends version on hello, which the LinuxCNC backend parser maps into the
same `SystemInfoUpdate`/`FirmwareWelcomeUpdate` streams the cubit already
consumes; system info is a projection of state Rove holds, so it needs no
new wire surface.

**Execution wait-reason** — when a program is open but the cursor is not
advancing, the panel names why: paused, or waiting for motion, I/O,
spindle, dwell, or a system command. LinuxCNC distinguishes a deliberate
pause (`interp_state` paused → `ActivityHolding`) from a controller wait
(`exec_state` waiting-for-* → `ActivityWaiting` carrying a neutral
`WaitReason`), and the panel surfaces the distinction so a stalled job is
explained rather than silent.

A wait for motion is not a stall. LinuxCNC drains its motion queue
before a command it stops for (`M0`, `M1`, `M6`) and reports the wait
while the move before it runs, so the machine is moving. The run
controls shall offer Pause during a wait for motion, as while executing.
The other waits stall on a condition that a cycle-start does not
satisfy, so the controls shall offer Stop and not Pause.

*Why surface exec_state*: the activity decomposition
(§spec:machine-state-abstraction) collapses to executing/holding/idle,
which cannot distinguish "paused, resume will continue" from "waiting on
an unsatisfied condition, resume does nothing." A program that stops mid-
run with no M-code at the cursor is otherwise indistinguishable from a
hang. The wait-reason is observable state the operator needs to decide
whether resume is the right action. grblHAL has no equivalent multi-state
wait — its hold is binary — so it never produces an `ActivityWaiting` and
the category is not-applicable there.
