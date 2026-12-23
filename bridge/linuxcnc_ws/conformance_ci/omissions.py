"""Deliberate schema omissions from the live binding surface
(SPEC §spec:binding-conformance).

The wire schema is a curated subset of ``linuxcnc.stat`` — its
authority is Rove's need, not LinuxCNC's full surface (SPEC §spec:wire-protocol).
This manifest makes every omission an explicit, reviewed decision:
test_surface asserts that the live surface minus the schema equals
exactly these sets, so a field we forgot, a new field appearing on a
version-pin bump, or a manifest entry that vanishes upstream all fail
the conformance job until triaged.

Triage a new upstream field by either adding it to the schema
(proto/linuxcnc_ws.proto + STAT_FIELDS) or recording it here with a
reason.
"""

DELIBERATE_OMISSIONS: dict[str, set[str]] = {
    # Top-level stat attributes not carried in slice 1 (§spec:deferred-scope deferred
    # scope). Grouped by the work that would pull them in.
    "stat": {
        # Program/interpreter state — parity-stage program execution
        # (upload-then-run model).
        "command",
        "call_level",
        "program_units",
        "interpreter_errcode",
        "block_delete",
        "queued_mdi_commands",
        "delay_left",
        "input_timeout",
        "task_paused",
        # Motion detail — parity-stage execution display.
        "velocity",
        "acceleration",
        "max_velocity",
        "max_acceleration",
        "distance_to_go",
        "dtg",
        "motion_type",
        "motion_id",
        "active_queue",
        "inpos",
        # Probing — parity-stage probe workflows.
        "probe_tripped",
        "probing",
        "probe_val",
        "probed_position",
        # Tooling — parity-stage M6/tool table.
        "tool_in_spindle",
        "tool_from_pocket",
        "pocket_prepped",
        "tool_table",
        # IO — telemetry extras (§spec:deferred-scope).
        "ain",
        "aout",
        "din",
        "dout",
        "lube",
        "lube_level",
        # Joint/kinematics model — §spec:deferred-scope joint/axis work.
        "joint_position",
        "joint_actual_position",
        "num_extrajoints",
        "kinematics_type",
        # Coordinate-system rotation (G10 R). Revisit at
        # connect-visualize review: rendered WCS ignores rotation
        # until carried.
        "rotation_xy",
        # Capability mapping inputs — parity-stage overrides.
        "feed_override_enabled",
        "adaptive_feed_enabled",
        "feed_hold_enabled",
        # Diagnostics/misc.
        "misc_error",
        "debug",
        "cycle_time",
    },
    # Per-axis dict: schema carries the full live surface.
    "axis": set(),
    # Per-joint dict: following-error and servo diagnostics, not
    # machine-state display.
    "joint": {
        "backlash",
        "min_ferror",
        "max_ferror",
        "ferror_current",
        "ferror_highmark",
        "input",
        "output",
    },
    # Per-spindle dict: `homed` exists on the binding but the docs
    # mark the feature unimplemented — the value is never meaningful
    # on 2.9.8.
    "spindle": {"homed"},
}
