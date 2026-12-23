"""Command dispatch table.

Commands are dispatched without blocking: the NML serial of the last
queued message is returned immediately, and the client observes
completion via ``echo_serial_number`` in subsequent snapshots. A keyed
home is also answered when it completes (``Session.expect_home_answer``).

Mode ownership is cooperative (a local GUI or pendant may also switch
modes), so the required task mode — and teleop, for axis jogging — is
re-asserted before a mode-dependent command rather than assumed. Both
switches are asynchronous NML messages, so dispatch waits for each to
settle (``command.wait_complete``) before issuing the command;
otherwise the motion controller silently drops a jog issued
mid-switch (SPEC §spec:linuxcnc-jog-control).
"""

from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from .bridge import Bridge


@dataclass(frozen=True)
class CommandSpec:
    """One dispatchable command.

    Attributes:
        required_mode: name of the ``linuxcnc`` task-mode constant the
            command needs (e.g. ``"MODE_MANUAL"``), or None.
        requires_teleop: axis (teleop) jogging needs
            ``teleop_enable(1)``. Teleop is global and cooperative, so it
            is re-asserted when the machine is not already in it, and the
            switch is waited on before dispatch (SPEC §spec:linuxcnc-jog-control).
        requires_joint_mode: homing needs joint (free) mode. Motion
            refuses a home in teleop ("must be in joint mode to home")
            while task reports the command done, so teleop is left first
            and the switch waited on, as AXIS does before homing.
        answers_at_completion: a keyed request is answered again when the
            command completes (SPEC §spec:homing); see
            ``Session.expect_home_answer``.
        dispatch: sends the command; receives the ``linuxcnc`` module,
            the command channel, and the request args.
    """

    required_mode: str | None
    dispatch: Callable[[Any, Any, dict], None]
    requires_teleop: bool = False
    requires_joint_mode: bool = False
    answers_at_completion: bool = False


def _joint(args: dict) -> int:
    return int(args["joint"])


def _jog(lc: Any, c: Any, args: dict) -> None:
    """Dispatch axis (teleop) jog(s) from a typed jog frame.

    ``mode`` is ``"stop"``, ``"continuous"`` or ``"increment"``. ``axes``
    is a list of per-axis specs ``{"index", "velocity", "increment"}``;
    velocity sign carries direction, increment is a positive magnitude,
    both in machine units/sec and machine units (SPEC §spec:linuxcnc-jog-control). One
    ``c.jog`` call is issued per axis — LinuxCNC jogs one axis per call.
    """
    mode = args["mode"]
    axes = args["axes"]
    if not axes:
        raise ValueError("jog requires at least one axis")
    for axis in axes:
        index = int(axis["index"])
        if mode == "stop":
            c.jog(lc.JOG_STOP, False, index)
        elif mode == "continuous":
            c.jog(lc.JOG_CONTINUOUS, False, index, float(axis["velocity"]))
        elif mode == "increment":
            c.jog(
                lc.JOG_INCREMENT,
                False,
                index,
                float(axis["velocity"]),
                float(axis["increment"]),
            )
        else:
            raise ValueError(f"unknown jog mode: {mode!r}")


def _auto(lc: Any, c: Any, args: dict) -> None:
    """Dispatch a program run/pause/resume from a typed auto frame.

    ``mode`` is ``"run"``, ``"pause"`` or ``"resume"``
    (SPEC §spec:linuxcnc-program-execution).
    ``run`` optionally carries ``line`` — a 1-based line to start from;
    absent means run from the top (line 0, LinuxCNC's convention). Stop is
    the separate ``abort`` command, so it is not a mode here.
    """
    mode = args["mode"]
    if mode == "run":
        c.auto(lc.AUTO_RUN, int(args.get("line", 0)))
    elif mode == "pause":
        c.auto(lc.AUTO_PAUSE)
    elif mode == "resume":
        c.auto(lc.AUTO_RESUME)
    else:
        raise ValueError(f"unknown auto mode: {mode!r}")


def _path(args: dict) -> str:
    return str(args["path"])


# The directions a manual spindle command accepts: forward, reverse, off.
# The speed-nudge values (INCREASE/DECREASE) and arbitrary ints are
# rejected — the manual control starts or stops the spindle, nothing else.
_SPINDLE_DIRECTIONS = frozenset({-1, 0, 1})


def _scale(args: dict) -> float:
    """Read and validate an override scale (1.0 = 100%).

    Rejects a negative value (meaningless for an override) with a
    ValueError, which the handler maps to an invalid-args error. The upper
    bound is the controller's concern — LinuxCNC clamps against its INI
    maxima. (Non-finite values cannot reach here: ProtoJSON's Struct refuses
    to carry NaN/inf over the wire.)
    """
    scale = float(args["scale"])
    if scale < 0.0:
        raise ValueError(f"override scale out of range: {scale!r}")
    return scale


def _spindle(lc: Any, c: Any, args: dict) -> None:
    """Dispatch a manual spindle start/stop.

    ``direction`` is the native ``EMC_SPINDLE`` value (forward 1, reverse
    -1, off 0); any other value is rejected. ``speed`` (RPM) is passed only
    when present — ``c.spindle`` defaults the speed when omitted, the right
    behaviour for an off command (SPEC §spec:linuxcnc-display-supplant).
    """
    direction = int(args["direction"])
    if direction not in _SPINDLE_DIRECTIONS:
        raise ValueError(f"unknown spindle direction: {direction!r}")
    if "speed" in args:
        c.spindle(direction, float(args["speed"]))
    else:
        c.spindle(direction)


def _coolant(method: str) -> Callable[[Any, Any, dict], None]:
    """Build a flood/mist dispatcher reading a boolean ``on`` arg.

    ``c.flood``/``c.mist`` take the native ON/OFF constant; the wire
    carries a plain boolean (SPEC §spec:linuxcnc-display-supplant).
    """

    def dispatch(lc: Any, c: Any, args: dict) -> None:
        on = bool(args["on"])
        getattr(c, method)(1 if on else 0)

    return dispatch


COMMANDS: dict[str, CommandSpec] = {
    "estop": CommandSpec(None, lambda lc, c, a: c.state(lc.STATE_ESTOP)),
    "estop_reset": CommandSpec(None, lambda lc, c, a: c.state(lc.STATE_ESTOP_RESET)),
    "machine_on": CommandSpec(None, lambda lc, c, a: c.state(lc.STATE_ON)),
    "machine_off": CommandSpec(None, lambda lc, c, a: c.state(lc.STATE_OFF)),
    "abort": CommandSpec(None, lambda lc, c, a: c.abort()),
    "home": CommandSpec(
        "MODE_MANUAL",
        lambda lc, c, a: c.home(_joint(a)),
        requires_joint_mode=True,
        answers_at_completion=True,
    ),
    "unhome": CommandSpec("MODE_MANUAL", lambda lc, c, a: c.unhome(_joint(a))),
    "jog": CommandSpec("MODE_MANUAL", _jog, requires_teleop=True),
    # Program execution (SPEC §spec:linuxcnc-program-execution).
    # program_open loads a resident file for the interpreter; auto
    # runs/pauses/resumes it. Both need
    # MODE_AUTO — re-asserted before dispatch like the manual-mode
    # commands above.
    "program_open": CommandSpec("MODE_AUTO", lambda lc, c, a: c.program_open(_path(a))),
    "auto": CommandSpec("MODE_AUTO", _auto),
    # MDI: execute one RS274 G-code line through the interpreter
    # (SPEC §spec:work-coordinate-control). Needs MODE_MDI — re-asserted
    # before dispatch like the other mode-dependent commands. Rove routes
    # the typed work-offset / WCS-select commands here; the interpreter
    # owns execution and the result reaches Rove on the next status poll.
    "mdi": CommandSpec("MODE_MDI", lambda lc, c, a: c.mdi(str(a["command"]))),
    # Override setters (SPEC §spec:linuxcnc-display-supplant). Each takes an
    # absolute scale where 1.0 = 100%; Rove resolves its relative override
    # actions against the reported current value before sending. No mode
    # requirement — overrides apply in any task mode.
    "feed_override": CommandSpec(None, lambda lc, c, a: c.feedrate(_scale(a))),
    "rapid_override": CommandSpec(None, lambda lc, c, a: c.rapidrate(_scale(a))),
    "spindle_override": CommandSpec(
        None, lambda lc, c, a: c.spindleoverride(_scale(a))
    ),
    # Limit-override recovery (SPEC §spec:linuxcnc-display-supplant): clears
    # the soft-limit inhibit for one jog off a tripped limit; the flag
    # re-arms on the next homing. Jogging off a limit is a manual gesture,
    # so MODE_MANUAL is re-asserted before dispatch.
    "override_limits": CommandSpec("MODE_MANUAL", lambda lc, c, a: c.override_limits()),
    # Manual spindle and coolant (SPEC §spec:linuxcnc-display-supplant) for
    # tool setup and warm-up. All manual-mode gestures.
    "spindle": CommandSpec("MODE_MANUAL", _spindle),
    "flood": CommandSpec("MODE_MANUAL", _coolant("flood")),
    "mist": CommandSpec("MODE_MANUAL", _coolant("mist")),
}


# Bounded wait for an async mode/teleop switch to settle before the
# dependent command. Switches normally complete in well under a second;
# the timeout only stops a wedged controller from blocking dispatch
# indefinitely.
_SETTLE_TIMEOUT_S = 2.0


def dispatch(bridge: Bridge, spec: CommandSpec, args: dict) -> int:
    """Dispatches one command, returning the NML serial of the last
    message queued (the command itself, after any mode/teleop switch).

    ``command.mode`` and ``command.teleop_enable`` are asynchronous, so
    the dependent command is held until each settles (``wait_complete``)
    — otherwise the motion controller drops a jog issued mid-switch.
    Teleop is re-asserted only when the machine is not already in it, so
    a steady-state jog perturbs nothing. Joint mode is entered the same
    way, only when the machine is in teleop.
    """
    lc = bridge.linuxcnc
    if spec.required_mode is not None:
        mode = getattr(lc, spec.required_mode)
        bridge.stat.poll()
        if bridge.stat.task_mode != mode:
            bridge.command.mode(mode)
            bridge.command.wait_complete(_SETTLE_TIMEOUT_S)
    if spec.requires_teleop:
        bridge.stat.poll()
        if bridge.stat.motion_mode != lc.TRAJ_MODE_TELEOP:
            bridge.command.teleop_enable(1)
            bridge.command.wait_complete(_SETTLE_TIMEOUT_S)
    if spec.requires_joint_mode:
        bridge.stat.poll()
        if bridge.stat.motion_mode == lc.TRAJ_MODE_TELEOP:
            bridge.command.teleop_enable(0)
            bridge.command.wait_complete(_SETTLE_TIMEOUT_S)
    spec.dispatch(lc, bridge.command, args)
    return bridge.command.serial
