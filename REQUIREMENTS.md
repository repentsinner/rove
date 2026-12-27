# Requirements

Problem-space requirements for Rove.

## Problem statement §req:problem-statement

Desktop CNC operators lack a modern, safe, cross-platform G-code
sender combining low-latency control with high-quality 3D toolpath
visualization. Existing senders poll the controller 4 to 10 times a
second by default (§req:capability-parity), are platform-locked, or
lack safety-first design for hobbyist operators.

Rove solves this for grblHAL machines. The reference machine
(a Shapeoko 5 Pro 4×4 retrofit) has since been converted
to LinuxCNC with EtherCAT servos — and Rove cannot connect to it.
The gap generalizes: LinuxCNC has no modern remote sender. Its
native GUIs (AXIS, GMOCCAPY, QtDragon) are local desktop apps;
remote operation today means desktop streaming (Sunshine/Moonlight),
a stopgap that forwards pixels, not machine state. LinuxCNC
operators who want Rove's visualization and pendant-class control
from a tablet have no option.

This is an *and* requirement: Rove serves both controller families.
grblHAL support is not dropped or degraded.

Rove competes in two mature fields: LinuxCNC operator GUIs (Axis,
Gmoccapy, Touchy, QtDragon, Probe Basic) and grblHAL senders
(gSender, ioSender, UGS, CNCjs, bCNC). Both define a baseline of
operator capability — read position, jog, touch off a job origin,
run a program, override mid-cut, see the path, stop in an emergency —
that an operator expects from any control surface, regardless of
controller. Rove must meet that baseline to be credible as a primary
control surface, and lead on the axes the field neglects:
visualization fidelity, touch-first remote operation, and
material-aware safety. §req:capability-parity catalogs the baseline
Rove must match and the axes on which it leads.

Rove tells the operator how fast the machine link is, but not how well
it is behaving. The link rate it shows is an average over a couple of
seconds, and an average hides the failure that matters: a link that goes
silent for a tenth of a second several times a second reports nearly the
same rate as a steady one, while position display stutters and jog input
arrives unevenly. In the session that prompted this, a laptop's wireless
radio left the network for about 100 ms twice a second while a
peer-to-peer sharing feature was listening. The link rate fell from 125 Hz
to about 104 Hz, and nothing in Rove said why or that anything was wrong
beyond a lower number. The operator had to leave the app and measure the
network to find out.

The same readout showed a second problem. As its numbers changed, the
status bar grew and shrank around them. Rove already holds the DRO still
while its digits change; other live readouts do not, so the interface
shifts under the operator's eye for reasons that carry no information.

Rove has also told the operator things that were not so. Run against a
simulator of each controller, it reported a homing as timed out after
the machine had homed, showed a program complete before the machine had
begun to move, named a line the machine had not reached as the place a
stopped program rested, and showed millimetres on a controller the
operator had set to inches. None of these was a wrong reading from the
controller. In each, Rove showed its own earlier note of the machine's
state after the controller had moved on. An operator who catches the
interface out once checks it against the machine from then on, and a
control surface the operator has to check is not one.

Most of these appeared on one controller family and not the other. Rove
is one interface over two controllers that differ in who holds the
program, how each reports what it is doing, and what each accepts in a
given state. Where that difference reached the operator as different
behavior from the same control, or where work for one controller changed
what the other did, the operator met it as a fault.

## Success criteria §req:success-criteria

Listed in delivery order. Criteria 1–4 define the first vertical
slice; the rest define controller parity.

1. **Connect without configuration.** A user enters a LinuxCNC
   machine's address (or picks a discovered machine) and Rove
   connects. The user never selects a controller type; Rove
   detects it and routes accordingly. A mismatch or unreachable
   host produces a clear error, not a hang.
2. **Live machine visualization.** Once connected to a LinuxCNC
   machine, the 3D view shows the machine envelope at correct
   dimensions and the tool indicator at the live machine position.
   The DRO shows machine/work coordinates and active WCS.
3. **Accurate machine state.** Run state (idle/running/paused),
   e-stop, and homed status display correctly and update live.
   E-stop is presented as distinct from alarm.
4. **No grblHAL regression.** All existing grblHAL functionality
   works unchanged. Existing machine profiles connect as before.
5. **Display-rate tracking.** Tool position in the 3D view updates
   as close to the display refresh rate as the controller allows
   (120Hz on a 120Hz display) and tracks machine motion smoothly
   over shop LAN.
6. **Peaceful coexistence.** Connecting Rove while a native GUI
   (AXIS) runs on the machine disturbs neither: both show live
   state; the machine keeps running.
7. **Controller parity (staged, post-slice).** Jogging, MDI,
   program execution, feed/spindle overrides, homing, and the M6
   tool-change flow work on LinuxCNC machines with the same Rove
   UI as grblHAL, gated by what each machine reports it can do.

Criteria 8–11 define operator feedback quality. They apply on both
controller families.

8. **Steady readouts.** A number that changes while it is displayed
   moves nothing around it. With a readout crossing a digit-count
   boundary (99.9 to 100.0), changing sign, or cycling through narrow and
   wide digits, its neighbors and its own bounds stay where they are.
   The status bar and the DRO are the reference surfaces.
9. **Link health at a glance.** While the machine link is healthy, the
   status bar shows one unobtrusive indicator and no figures; hovering
   it shows the frame rate, the link rate, and how evenly status reports
   arrive. When the link degrades, the indicator shows the one measure
   that degraded. When it is poor, the indicator also says what is
   wrong with that measure. An operator who cannot tell the indicator's
   colors apart can still tell the three states apart.
10. **Stalls are reported.** A link that stalls briefly and regularly is
    shown as degraded even when its average rate barely moves. The
    reproduction is a Mac on Wi-Fi with AirDrop set to receive from
    everyone: the indicator leaves its healthy state within a couple of
    seconds, and returns to it some seconds after AirDrop is turned off.
11. **One place for what needs attention.** A degraded link is reported
    where Rove already reports conditions that need the operator's
    attention before and during a run, and counts toward Rove's existing
    judgment of whether the machine is ready. Starting a program raises
    no separate link prompt.

Criteria 12 and 13 define whether the operator can trust what Rove
says. They apply on both controller families.

12. **What Rove shows is what the controller reports.** Position, run
    state, the line a program is on, units and offsets, and whether the
    machine is homed are what the controller last reported. When Rove
    has no current report, it shows that it has none, not the last
    value as if it were current. A control is offered only while the
    controller would take its command. How an operation ended is stated
    once, when it ended, and stays in the record after the machine has
    moved on. Joining a controller that is already moving, holding, or
    partway through a program shows that state, and claims nothing Rove
    did not start.
13. **One interface, two controllers.** An operator who knows Rove on
    one controller family finds each control doing the same thing on
    the other. A difference between the controllers reaches the
    operator in one way only: something a controller cannot do is not
    offered on it. A change made for one controller family changes
    nothing on the other, and every change is run against both before
    it ships.

## Operator capability parity §req:capability-parity

The field defines a baseline. An operator switching to Rove from any
LinuxCNC GUI or grblHAL sender expects the capabilities below; their
absence makes Rove not credible as a primary control surface, however
good its visualization. Each entry is a problem-space outcome — what
the operator can do from Rove's surface — paired with the market
evidence for why it is expected. Tiers feed §req:priorities; tracing
each to its SPEC section and current status is the gap analysis that
follows this document.

**Table-stakes (must) — universal across both fields:**

- **Establish position.** An operator reads machine and work position
  (DRO) with the active work coordinate system (G54–G59) and sets a
  work origin by touching off or probing each axis. Manual touch-off
  ships (§spec:work-coordinate-control); probing does not, so the
  operator sets an origin today by jogging to it and eyeballing the
  contact.
- **Move by hand.** An operator jogs continuously (hold-to-move) and
  incrementally (fixed step) on every axis.
- **Type a command.** An operator enters MDI / console commands and
  reads the controller's response.
- **Run a job safely.** An operator loads a program and runs, pauses,
  resumes, and stops it — and **steps single-block** into it and
  **resumes from a line** after an interruption, without re-cutting
  completed moves. Step-through and run-from-line are universal in the
  field and central to the cautious-operator persona.
- **Tune mid-cut.** An operator adjusts feed, spindle, and rapid
  overrides in real time and sees the active percentages.
- **See the path.** An operator previews the loaded toolpath and
  watches an execution cursor track live motion.
- **Find home.** An operator homes all or individual axes and sees
  homed and limit status; soft and hard limits are respected.
- **Run the spindle and accessories.** An operator controls spindle
  on/off and speed, coolant, and digital IO.
- **Stop and recover.** The controller's hardware E-stop button (SLB,
  Carbide) is the emergency stop — a directly-acting device that still
  works when the app, network, or controller comms have failed. A
  software button over the network cannot meet that bar (ISO 13850), and
  Rove does not present one as if it could. From the UI the operator
  aborts a running job and is guided through recovery after any halt —
  both already shipped. A global software stop available outside a
  running job is a non-safety convenience, valued mainly for
  remote/tablet operation where the hardware button is out of reach.
- **Understand faults.** Alarm and error codes are decoded into
  operator-readable cause and recovery, not raw numbers.
- **Probe.** An operator runs Z touch-off, corner/edge finding, and
  tool-length measurement. Even the baseline GUI (Axis) ships
  touch-off; the flagships (Probe Basic, QtDragon, bCNC) ship full
  routines.
- **See and change machine settings.** An operator reads and edits
  controller settings (grblHAL `$`, LinuxCNC config exposure).

**Differentiators (the wedge) — where Rove leads the field:**

- **Display-rate response.** The primary differentiator. Rove polls
  machine state at 125 Hz and targets 60 to 120 frames per second while
  the machine moves (§req:quality-attributes). Default status intervals
  in the field are 250 ms (gSender, CNCjs), 200 ms (UGS, ioSender),
  125 ms (bCNC), and 100 ms (ncSender, and the common LinuxCNC
  `[DISPLAY]CYCLE_TIME`). (Verified 2026-12 in each project's source
  or documentation.)
- **Immediate commands.** Rove sends a held jog on the press and its
  cancel on the release, with no hold threshold. gSender waits 250 ms by
  default before a held jog starts, and UGS Platform 500 ms. gSender
  also publishes controller state on a 250 ms timer ahead of the query
  that refreshes it, so its interface trails the controller by one to
  two intervals. (Verified 2026-12 in each project's source.)
- **Visualization fidelity.** GPU-batched 3D (Filament/Thermion) at
  display rate with machine-aware encoding (feedrate, spindle,
  execution progress) and pre-visualized generated motion (clearance
  routes, M6, probing) — a tier above the OpenGL backplots the field
  ships.
- **Touch-first remote operation.** A tablet-native control surface
  over the shop network, speaking machine state rather than streaming
  a remote desktop. Remote operation alone does not distinguish Rove:
  CNCjs, gSender, and ncSender serve a browser interface to other
  devices, and community web front ends exist for LinuxCNC. The lead is
  a native client at display rate.
- **Material-aware safety.** Through-cut Z-clamping against a probed
  spoilboard reference protects the work surface on variable-thickness
  sheet goods — adjacent to bCNC's auto-leveling but aimed at the
  wood-routing failure mode.
- **Plugin state surfacing.** VFD/Modbus spindle telemetry and Sienci
  RGB indicator state surfaced in the UI — grblHAL extension territory
  the senders ignore. The generic surface ships
  (§spec:live-introspection, §spec:pinned-status-items); per-plugin
  decoding does not (§spec:vfd-telemetry), which is what priority 9
  defers.
- **Interaction-bounded jogging.** Jogging is bounded by
  operator-tracking time, not arbitrary distance. Discrete steps that
  would run longer than an operator can track (a 5 s duration cap,
  machine-independent) are rejected before dispatch, with per-axis
  buttons disabling reactively; continuous jog dispatches a single move
  to the envelope edge with release-to-stop, so an incapacitated
  operator's machine stops itself. The cap is defence-in-depth at the
  use-case boundary — macros and pendant routing inherit it, not just
  the UI. This is ahead of the field: gSender's variable step-rate
  slider patches the symptom (slow the move so you can abort); Rove
  treats an unsuitable max rate as a config error, not a UI workaround.
- **One app, both controllers.** grblHAL and LinuxCNC behind one
  surface with server-first auto-detection; no competitor spans both.
  The operator it serves is one moving from grblHAL to LinuxCNC, whose
  interface stays the same while the controller changes.

**Scoped by decision:**

- **Tool-length store (should).** An operator's per-tool length
  offsets persist across changes to keep the M6/TLS reference chain
  valid. Not a full diameter/description tool library — the router
  workflow with operator-in-the-loop M6 needs the length-offset chain,
  not a library.
- **Physical pendant (should — wire-through).** An operator jogs and
  overrides from an XHC xHB04B MPG pendant. The HID driver already
  exists (`cnc_machine_domain` pendant services); the gap is wiring it
  to the jog mechanism, not building it. Shop operators expect a
  physical wheel alongside the tablet.
- **Macros (deferred — differentiator-in-waiting).** Operators expect
  saved command sequences (NGCGUI, gSender macros). Rove defers not
  because the need is low but because every existing implementation
  edits raw G-code opcodes and is awful to use. The intended version
  builds on the g-code overlay so operators compose macros in human
  language, not opcodes. Console MDI covers ad-hoc needs until then.
- **Tool recognition (should — display only).** An operator confirms
  from the viewport that the tool in the spindle is the one the program
  calls for, in the right collet nut. Each machine profile names a
  default tool and holder and may point at a Fusion tool library, and
  Rove draws the library entry for the selected tool number. The
  library is display only. It supplies no offsets, feeds, or speeds, so
  the tool-length store decision above stands.

## User stories §req:user-stories

- As a LinuxCNC operator, I want to connect Rove from my iPad to the
  LinuxCNC machine over the shop network and watch live position in
  the 3D view, so that I can monitor the machine without standing
  at the console or streaming its desktop. (→ criteria 1–3, 5)
- As an operator moving from grblHAL to LinuxCNC, I want profiles for
  both in the same machine list and the same interface on each, so that
  I change controllers without relearning how to run the machine.
  (→ criteria 1, 4)
- As a cautious operator, I want to open Rove alongside AXIS during
  commissioning and see the same positions in both, so that I can
  trust Rove before retiring the local GUI. (→ criterion 6)
- As a LinuxCNC operator, I want to confirm tool-change steps from
  Rove during M6, so that the operator-in-the-loop ATC sequence
  doesn't require a separate panel. (→ criterion 7; post-slice)
- As an operator, I want to jog and run programs on the LinuxCNC
  machine from the same Rove controls I use on grblHAL, so that
  muscle memory transfers. (→ criterion 7; post-slice)
- As an operator jogging over Wi-Fi, I want Rove to tell me when the
  link to the controller is stalling, so that I know uneven response is
  the network and not the machine. (→ criteria 9, 10)
- As an operator whose link has degraded, I want Rove to say what it
  measured and, where the cause is known, what to try, so that I can fix
  it without leaving the app to diagnose the network. (→ criteria 9–11)
- As an operator glancing at a running machine, I want the readouts to
  hold still while their numbers change, so that movement on screen
  means something changed that I should look at. (→ criterion 8)

## Quality attributes §req:quality-attributes

- **Freshness**: position updates target the display refresh rate —
  the grblHAL path polls at 125Hz to feed 120fps displays, and
  LinuxCNC targets the same perceived smoothness, as close to
  display rate as the controller permits.
- **Video-game responsiveness**: round-trip latency from operator
  input to machine movement is minimized end to end, on both
  backends. The reference machine was specified at <30ms
  keypress-to-motion for remote operation; Rove jogging is judged
  against the same bar. Rove's own share of it, from the operator's
  input event to the command on the socket, shall fit in one display
  frame: 16 ms at 60 Hz.
- **Machine safety isolation**: nothing Rove or its machine-side
  components do may disturb realtime motion control. A crash or
  disconnect of the integration leaves the machine running and
  controllable locally.
- **Simple machine-side setup**: whatever runs on the LinuxCNC box
  installs with one documented step on stock Debian and starts
  automatically with the machine config.
- **Security posture**: shop-LAN trust model, matching the existing
  grblHAL posture (unauthenticated local network). No internet
  exposure is designed for.
- **State honesty**: the controller holds the truth about the machine,
  and Rove reports it. Rove states nothing about the machine that the
  controller has not reported, keeps showing nothing the controller has
  since contradicted, and offers no command the controller would refuse.
  Where Rove and the controller disagree, the controller is right and
  the disagreement is a defect. Saying that something is not known is
  honest; showing an old value as current is not. This ranks beside
  machine safety isolation: a wrong line, wrong units or a wrong run
  state leads an operator to a wrong action at the machine.
- **Controller independence**: what is particular to one controller
  family stays out of the interface the operator uses and out of the
  other family's way. Supporting a controller is a matter of saying what
  it reports and what it accepts, so a defect or a change on one family
  cannot alter behavior on the other. Both families are held to the same
  checks on every change, against a simulator where no machine is to
  hand, because a difference found only at the machine is found late.
- **Layout stability**: a number that changes while displayed does not
  change the size or position of anything around it, on any surface.
  State words, units, and icons that change live are held to the same
  standard as a stated goal, not yet as a requirement.
- **Link-health honesty**: the indicator warns within a second or two of
  a link degrading and clears only after the link has stayed healthy for
  longer than that, so it does not flicker. What degrades matters in this
  order: real-time control responsiveness, then display smoothness.
  Program streaming is buffered on the controller and is at risk only
  from stalls longer than those buffers absorb.
- **Symptom before cause**: Rove reports what it measured. It names a
  specific cause or remedy only where the correlation between the
  measured pattern and that cause has been established, and words it as
  likely, not as a diagnosis. The peer-to-peer radio pattern on a Mac
  over Wi-Fi is established; other patterns are reported as symptoms
  until they are.

## Constraints §req:constraints

- **Both backends, one app**: grblHAL support continues unchanged;
  LinuxCNC is additive. (User mandate.)
- **WebSocket transport**: communication with LinuxCNC machines
  uses WebSocket, preserving Rove's existing transport machinery
  and network posture. (User mandate.)
- **LinuxCNC's interface is local and poll-based**: machine state
  is exposed only on the machine itself (shared-memory NML; remote
  NML is abandoned upstream) and only by polling — no push
  primitive exists. Any network access requires a component on the
  LinuxCNC box. (Verified 2026-06: LinuxCNC 2.9.8 docs/source.)
- **Machine-side component stays thin**: protocol semantics live in
  Rove, not in machine-side code; the machine-side component is
  small enough to rarely change. (User mandate.)
- **Single-source wire contract**: the bridge wire protocol derives
  from one schema artifact; both language sides are generated from
  it, and a change that breaks the other side or wire compatibility
  fails CI rather than reaching review. Example-only contracts
  (golden files) are insufficient — they pin instances, not the
  message space. (User mandate.)
- **Reference machine**: LinuxCNC 2.9.8 uspace on Debian 13
  PREEMPT_RT. 4 joints / 3 axes (tandem-Y gantry) —
  the joint/axis distinction must be representable. Spindle via
  Modbus VFD; ATC via pneumatics with operator-in-the-loop M6.
- **Program execution model differs**: LinuxCNC runs programs from
  files on the controller's filesystem; grblHAL is stream-fed.
  Parity-stage job execution must accommodate upload-then-run.
- **Machine config scope boundary**: the machine config exposes standard
  LinuxCNC interfaces only; sender-side integration code is out of
  scope there and lives with Rove.
- **First slice excludes**: full LinuxCNC configuration monitoring,
  HAL telemetry extras (drive faults, VFD telemetry, EtherCAT
  health), TLO probing flow (deferred on the reference machine too), and
  backend-specific per-profile configuration.
- **The link is observable from one side only**: Rove sees the requests
  it sends and the reports that come back. A controller answers a burst
  of status requests with one report, so Rove cannot tell a lost reply
  from a coalesced one, and status reports carry nothing that pairs them
  with a request. (Measured 2026-11 against grblHAL 1.1f.)
- **The cause is outside Rove's reach**: Rove cannot observe the
  operating system's radio behavior with confidence, and cannot change
  it. On macOS the peer-to-peer interface stays up whether or not it is
  disturbing the link, so its presence is not evidence. Remedies are the
  operator's to apply. (Measured 2026-11 on macOS 27.)
- **No new icon design**: the status bar's performance indicator keeps
  its existing glyph. The icon set in use has no variants of it that
  could carry state. (User mandate.)

## Priorities §req:priorities

Two tracks run in parallel: the LinuxCNC multi-controller slice
(unblocks the reference machine) and cross-backend operator-capability
parity (§req:capability-parity, closes gaps against the field).

State honesty and controller independence (§req:quality-attributes,
criteria 12 and 13) are not a third track and are not ordered against
the items below. They are a standing condition on all of them. A
capability that moves the machine with less of the operator's attention,
such as a tool change, a resume from a line, or a pendant, is built only
on state Rove reports honestly on both controllers. Where it would not
be, that work comes first.

**LinuxCNC slice**

1. **Must — vertical slice 1**: detect-and-connect plus live
   visualization (criteria 1–4). Proves the seam end-to-end with
   zero grblHAL regression.
2. **Should — control parity**: jog, MDI, program run, overrides,
   homing (criterion 7). Ordered by operator value: jog/MDI first
   (commissioning aid), program execution next.
3. **Should — M6 confirm surface**: the reference machine's ATC needs two
   operator-confirm gestures currently homeless ("two pyvcp
   buttons"); Rove is their natural home.

**Operator-capability parity (cross-backend)**

4. **Must — execution safety**: single-block step and run-from-line
   recovery. Safety-first table-stakes; the cautious-operator persona
   steps into programs and recovers after a crash without re-cutting.
5. **Must — probing**: Z touch-off, corner/edge find, tool-length
   measure. Manual touch-off already sets an origin
   (§spec:work-coordinate-control), so this is not about whether an
   origin can be set — it is accuracy, repeatability, and the
   tool-length reference chain M6 depends on. Every competitor ships
   it.
6. **Should — tool-length store**: minimal per-tool length offsets
   feeding the M6/TLS reference chain. Not a full tool library.
7. **Should — pendant wire-through**: connect the existing XHC xHB04B
   HID driver to the jog mechanism.

**Operator feedback quality (cross-backend)**

8. **Should — steady readouts**: no layout shift from a changing number
   (criterion 8). First because it applies to every surface, and the
   work that follows adds numbers to the status bar.
9. **Should — link health indicator**: one indicator when healthy,
   progressively more detail as the link degrades (criterion 9).
10. **Should — link-quality reporting**: detect stalls the average rate
    hides, report them through the existing attention channel, and
    suggest established remedies (criteria 10, 11).
11. **Should — tool recognition**: draw the selected tool and its
    holder from the profile's tool library, falling back to the
    profile's defaults from a built-in catalog.

**Deferred**

12. **Nice — global stop affordance**: a software stop available outside
   a running job (jog / MDI). The controller's hardware E-stop is the
   emergency stop; job abort and post-alarm recovery already ship, so
   this is a non-safety convenience, not a gap.
13. **Nice — telemetry extras**: spindle VFD data, drive status,
   EtherCAT health surfaced in Rove diagnostics.
14. **Deferred — macros**: high-value but every existing
    implementation edits raw opcodes and is awful. The intended
    version builds on the g-code overlay for human-language authoring;
    console MDI covers ad-hoc needs until then.
15. **Deferred — steady non-numeric readouts**: holding layout still
    when state words, units, or icons change live. A stated goal
    (§req:quality-attributes) with no committed work.
16. **Nice — link diagnostics view**: a distribution of status-report
    gaps over time, for an operator or developer investigating a link.
17. **Punted**: backend-specific per-profile config (revisit when a
    concrete need appears — capability gating covers the known cases),
    binary wire encoding (JSON until profiling says otherwise),
    LinuxCNC configuration monitor.
