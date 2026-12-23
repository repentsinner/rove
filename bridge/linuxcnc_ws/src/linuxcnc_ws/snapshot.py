"""Status snapshot transcription.

Transcribes ``linuxcnc.stat`` fields verbatim — native names, native
values, no translation to client vocabulary. The schema
(``proto/linuxcnc_ws.proto``) selects the transmitted subset: binding
fields outside it are dropped, never renamed. Field semantics are
documented by the LinuxCNC Python Interface reference:
https://linuxcnc.org/docs/stable/html/config/python-interface.html
"""

from typing import Any

from google.protobuf import json_format

from .generated import linuxcnc_ws_pb2 as pb

# stat attributes transcribed into every snapshot. Tuple lengths
# (positions, homed, limit, axis/joint/spindle entries) are
# machine-dependent; clients treat them as lists.
STAT_FIELDS = (
    # Positions and offsets.
    "actual_position",
    "position",
    "g5x_offset",
    "g5x_index",
    "g92_offset",
    "tool_offset",
    # Task / interpreter / execution state.
    "task_state",
    "task_mode",
    "interp_state",
    "exec_state",
    "motion_mode",
    "state",
    "estop",
    "enabled",
    "paused",
    # Homing and limits.
    "homed",
    "limit",
    # Axis / joint / spindle structure.
    "axis_mask",
    "joints",
    "spindles",
    "axis",
    "joint",
    "spindle",
    # Overrides and rates.
    "feedrate",
    "rapidrate",
    # Actual trajectory velocity (user units/second) — the DRO's live feed
    # readout (§spec:digital-readout).
    "current_vel",
    # Coolant outputs (manual flood/mist, §spec:linuxcnc-display-supplant).
    "flood",
    "mist",
    # Program progress.
    "current_line",
    "motion_line",
    # Interpreter read frontier and trajectory-planner depth: read_line
    # leads current_line/motion_line (the interpreter reads ahead); queue
    # is the planner depth, queue_full the full flag.
    "read_line",
    "queue",
    "queue_full",
    "file",
    # Whether an M1 holds: the optional-stop switch.
    "optional_stop",
    # The interpreter's modal state: active G-codes (times ten), active
    # M-codes, and the feed and speed settings. Clients compare a
    # program's assumptions with them.
    "gcodes",
    "mcodes",
    "settings",
    # Command correlation and machine identity.
    "echo_serial_number",
    "linear_units",
    "angular_units",
    "ini_filename",
)


# Top-level stat fields whose wire type is a proto `bool`. Their values
# pass through verbatim — json_format rejects an int for a proto bool, so
# they must NOT take the bool→int coercion the int32 flags rely on.
_BOOL_FIELDS = frozenset({"queue_full", "optional_stop"})


def _jsonable(value: Any) -> Any:
    """Converts stat values (nested tuples/dicts) to JSON-encodable types.

    Bools coerce to ints: the binding returns Python bools for several
    flags (`enabled`, `paused`, per-joint/spindle flags) while the schema
    carries them as int32, and protobuf's json_format rejects bools for
    integer fields. Proto `bool` wire fields (see `_BOOL_FIELDS`) are
    exempt — `transcribe` keeps them as real bools.
    """
    if isinstance(value, bool):
        return int(value)
    if isinstance(value, tuple | list):
        return [_jsonable(item) for item in value]
    if isinstance(value, dict):
        return {key: _jsonable(item) for key, item in value.items()}
    return value


def transcribe(stat: Any) -> dict:
    """Copies the transcribed stat fields from an already-polled channel.

    Proto `bool` wire fields (`_BOOL_FIELDS`) pass through verbatim; every
    other field goes through `_jsonable`, which coerces the binding's
    Python bools to int for the int32 flag fields.
    """
    return {
        name: getattr(stat, name)
        if name in _BOOL_FIELDS
        else _jsonable(getattr(stat, name))
        for name in STAT_FIELDS
    }


def to_stat(stat: Any) -> pb.LinuxCncStat:
    """Builds the wire stat message from an already-polled channel.

    Unknown binding fields (e.g. extra per-joint keys the schema does
    not carry) are ignored.
    """
    return json_format.ParseDict(
        transcribe(stat), pb.LinuxCncStat(), ignore_unknown_fields=True
    )


def drain_errors(error_channel: Any) -> list[pb.LinuxCncErrorMessage]:
    """Drains all queued operator/error messages.

    The error channel is destructive-read; draining into the status reply
    means the bridge holds no message queue of its own.
    """
    drained: list[pb.LinuxCncErrorMessage] = []
    while (message := error_channel.poll()) is not None:
        kind, text = message
        drained.append(pb.LinuxCncErrorMessage(kind=kind, text=text))
    return drained
