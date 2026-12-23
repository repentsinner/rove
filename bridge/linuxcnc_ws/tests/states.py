"""Canned machine states shared by unit and contract-fixture tests.

Values model the reference machine (4 joints / 3 axes, tandem-Y
gantry, YYXZ joint order) in LinuxCNC's native vocabulary, and pin
the same shape as the sim config
(``conformance_ci/sim_machine.inc``) and the Dart scenario builders
(``packages/linuxcnc_protocol/lib/testing.dart``) — one shape
everywhere (SPEC §spec:sim-development-loop). Each state corresponds to a
``snapshot_*.json`` contract fixture.
"""

from .fakes import FakeLinuxCnc as LC


def _axis(min_limit=0.0, max_limit=0.0, velocity=0.0):
    return {
        "min_position_limit": min_limit,
        "max_position_limit": max_limit,
        "velocity": velocity,
    }


def _joint(min_limit, max_limit, homed=1, velocity=0.0):
    return {
        "homed": homed,
        "homing": False,
        "inpos": True,
        "enabled": True,
        "fault": False,
        "jointType": 1,
        "units": 1.0,
        "velocity": velocity,
        "min_position_limit": min_limit,
        "max_position_limit": max_limit,
        "min_hard_limit": 0,
        "max_hard_limit": 0,
        "min_soft_limit": 0,
        "max_soft_limit": 0,
        "override_limits": 0,
    }


def _spindle(speed=0.0, direction=0, enabled=0, brake=1):
    return {
        "speed": speed,
        "direction": direction,
        "enabled": enabled,
        "brake": brake,
        "override": 1.0,
        "override_enabled": 1,
        "orient_fault": 0,
        "orient_state": 0,
    }


def idle_state(**overrides):
    """Machine on, homed, manual mode, no program loaded."""
    fields = {
        "actual_position": [-12.5, -3.25, -40.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        "position": [-12.5, -3.25, -40.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        "g5x_offset": [-1100.0, -1200.0, -20.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        "g5x_index": 1,
        "g92_offset": [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        "tool_offset": [0.0, 0.0, -42.6, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        "task_state": LC.STATE_ON,
        "task_mode": LC.MODE_MANUAL,
        "interp_state": LC.INTERP_IDLE,
        "exec_state": 2,  # EXEC_DONE
        "motion_mode": LC.TRAJ_MODE_FREE,
        "state": LC.RCS_DONE,
        "estop": 0,
        # The binding returns Python bools for these (and for several
        # per-joint/spindle flags) — the mock must be type-faithful so
        # transcription is exercised against what a real machine emits.
        "enabled": True,
        "paused": False,
        "homed": [1, 1, 1, 1, 0, 0, 0, 0, 0],
        "limit": [0, 0, 0, 0, 0, 0, 0, 0, 0],
        "axis_mask": 7,
        "joints": 4,
        "spindles": 1,
        "axis": [
            _axis(-1235.0, 0.0),
            _axis(-1235.0, 0.0),
            _axis(-150.0, 0.0),
            _axis(),
            _axis(),
            _axis(),
            _axis(),
            _axis(),
            _axis(),
        ],
        # YYXZ joint order: 0/1 = tandem-Y gantry, 2 = X, 3 = Z.
        "joint": [
            _joint(-1235.0, 0.0),
            _joint(-1235.0, 0.0),
            _joint(-1235.0, 0.0),
            _joint(-150.0, 0.0),
        ],
        "spindle": [_spindle()],
        "feedrate": 1.0,
        "rapidrate": 1.0,
        "current_vel": 0.0,
        "flood": 0,
        "mist": 0,
        "current_line": 0,
        "motion_line": 0,
        # read_line is the interpreter read frontier (leads the executing
        # lines); zero with no program loaded. queue_full is a real Python
        # bool — the binding returns bool for it, and the wire field is a
        # proto bool (not the int32 flags `enabled`/`paused`).
        "read_line": 0,
        "queue": 0,
        "queue_full": False,
        # Whether an M1 holds: LinuxCNC's optional-stop switch, a real
        # Python bool.
        "optional_stop": False,
        # The interpreter's modal state, verbatim from the binding. Slot 0
        # of `gcodes` and `mcodes` is the sequence number. Each other
        # `gcodes` slot is one modal group's active code times ten (210 =
        # G21, 911 = G91.1), and -1 marks a group with none. `mcodes` holds
        # M numbers unscaled. `settings` is the sequence number, feed,
        # speed, and the G64 P and Q tolerances. The values match the
        # LinuxCNC sim at rest after bring-up.
        "gcodes": (
            12,
            10,
            -1,
            170,
            400,
            210,
            900,
            940,
            540,
            490,
            990,
            640,
            -1,
            970,
            911,
            80,
            922,
        ),
        "mcodes": (12, -1, 5, -1, 9, -1, 48, -1, 53, 0),
        "settings": (12.0, 800.0, 0.0, 0.05, 0.05),
        "file": "",
        "echo_serial_number": 41,
        "linear_units": 1.0,
        "angular_units": 1.0,
        "ini_filename": "/home/cnc/linuxcnc/configs/gantry/gantry.ini",
    }
    fields.update(overrides)
    return fields


def running_state():
    """Program executing in auto mode, spindle on."""
    return idle_state(
        actual_position=[-210.4, -95.0, -12.7, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        position=[-210.5, -95.0, -12.7, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
        task_mode=LC.MODE_AUTO,
        interp_state=LC.INTERP_READING,
        exec_state=3,  # EXEC_WAITING_FOR_MOTION
        motion_mode=LC.TRAJ_MODE_COORD,
        state=LC.RCS_EXEC,
        spindle=[_spindle(speed=18000.0, direction=1, enabled=1, brake=0)],
        feedrate=0.85,
        # Actual trajectory velocity, machine units/second (mm here):
        # 34 mm/s → the DRO reads 2040 mm/min.
        current_vel=34.0,
        current_line=128,
        motion_line=124,
        # The interpreter reads ahead: read_line (131) leads the executing
        # line (128) and the motion line (124). queue is the planner depth.
        read_line=131,
        queue=47,
        queue_full=False,
        file="/home/cnc/nc_files/panel.ngc",
        echo_serial_number=57,
    )


def estop_state():
    """Machine in e-stop."""
    return idle_state(
        task_state=LC.STATE_ESTOP,
        estop=1,
        enabled=0,
    )


def unhomed_state():
    """Machine on but no joint homed."""
    return idle_state(
        homed=[0, 0, 0, 0, 0, 0, 0, 0, 0],
        joint=[
            _joint(-1235.0, 0.0, homed=0),
            _joint(-1235.0, 0.0, homed=0),
            _joint(-1235.0, 0.0, homed=0),
            _joint(-150.0, 0.0, homed=0),
        ],
    )


def on_limit_state():
    """Joint 1 (Y gantry partner) tripped its max hard limit
    (limit mask bit 2)."""
    return idle_state(
        task_state=LC.STATE_ON,
        limit=[0, 2, 0, 0, 0, 0, 0, 0, 0],
    )


# (kind, text) tuples drained from the error channel for the
# snapshot_errors fixture.
DRAINED_ERRORS = [
    (LC.OPERATOR_ERROR, "joint 1 on limit switch error"),
    (LC.NML_TEXT, "Probe tripped during non-probe move."),
]
