"""Command dispatch: non-blocking, serial-correlated, mode-asserting
(SPEC §spec:bridge-daemon)."""

from linuxcnc_ws.handlers import handle_command

from .fakes import FakeLinuxCnc as LC
from .states import idle_state
from .wire import wire


def test_command_ack_carries_nml_serial(make_bridge):
    bridge = make_bridge(serial=41)
    reply = wire(handle_command(bridge, {"type": "command", "name": "abort"}))

    assert reply == {
        "type": "command_ack",
        "command": "abort",
        "serial": 42,
        "request_id": "",
        "completed": False,
    }
    assert bridge.command.calls == [("abort",)]


def test_estop_dispatches_state_command(make_bridge):
    bridge = make_bridge()
    handle_command(bridge, {"type": "command", "name": "estop"})

    assert bridge.command.calls == [("state", LC.STATE_ESTOP)]


def test_home_reasserts_manual_mode_when_in_auto(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    reply = wire(
        handle_command(
            bridge, {"type": "command", "name": "home", "args": {"joint": -1}}
        )
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_MANUAL),
        ("wait_complete",),
        ("home", -1),
    ]
    # Serial reflects the last queued message (the command itself); the
    # wait does not advance it.
    assert reply["serial"] == bridge.command.serial


def test_home_skips_mode_switch_when_already_manual(make_bridge):
    bridge = make_bridge()
    handle_command(bridge, {"type": "command", "name": "home", "args": {"joint": 0}})

    assert bridge.command.calls == [("home", 0)]


def test_home_all_joints_with_joint_minus_one(make_bridge):
    # joint -1 homes every joint (the Home-All wire contract,
    # §spec:linuxcnc-jog-control). The
    # sim homes them with NO_FORCE_HOMING.
    bridge = make_bridge()
    handle_command(bridge, {"type": "command", "name": "home", "args": {"joint": -1}})

    assert bridge.command.calls == [("home", -1)]


def test_unknown_command_is_rejected_without_dispatch(make_bridge):
    bridge = make_bridge()
    reply = wire(handle_command(bridge, {"type": "command", "name": "wiggle"}))

    assert reply["type"] == "error"
    assert reply["error"] == "unknown_command"
    assert bridge.command.calls == []


def test_missing_args_are_rejected_without_dispatch(make_bridge):
    bridge = make_bridge()
    reply = wire(handle_command(bridge, {"type": "command", "name": "home"}))

    assert reply["type"] == "error"
    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


def test_non_object_args_are_rejected(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(bridge, {"type": "command", "name": "home", "args": [0]})
    )

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


# ── Jog dispatch (SPEC §spec:linuxcnc-jog-control) ──────────────────────


def test_jog_increment_asserts_teleop_then_jogs_axis(make_bridge):
    # Already manual (idle_state) so no mode switch; idle reports
    # TRAJ_MODE_FREE, so teleop is enabled and settled before the jog.
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "increment",
                "axes": [{"index": 0, "velocity": 20.0, "increment": 1.5}],
            },
        },
    )

    assert bridge.command.calls == [
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_INCREMENT, False, 0, 20.0, 1.5),
    ]


def test_jog_continuous_passes_signed_velocity(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "continuous",
                "axes": [{"index": 2, "velocity": -33.3}],
            },
        },
    )

    assert bridge.command.calls == [
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_CONTINUOUS, False, 2, -33.3),
    ]


def test_jog_stop_takes_no_velocity(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {"mode": "stop", "axes": [{"index": 1}]},
        },
    )

    assert bridge.command.calls == [
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_STOP, False, 1),
    ]


def test_jog_reasserts_manual_mode_when_in_auto(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "continuous",
                "axes": [{"index": 0, "velocity": 10.0}],
            },
        },
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_MANUAL),
        ("wait_complete",),
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_CONTINUOUS, False, 0, 10.0),
    ]


def test_jog_issues_one_call_per_axis(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "stop",
                "axes": [{"index": 0}, {"index": 1}, {"index": 2}],
            },
        },
    )

    assert bridge.command.calls == [
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_STOP, False, 0),
        ("jog", LC.JOG_STOP, False, 1),
        ("jog", LC.JOG_STOP, False, 2),
    ]


def test_jog_with_unknown_mode_is_rejected(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {
                "type": "command",
                "name": "jog",
                "args": {"mode": "spin", "axes": [{"index": 0}]},
            },
        )
    )

    assert reply["error"] == "invalid_command_args"


def test_jog_without_axes_is_rejected(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {
                "type": "command",
                "name": "jog",
                "args": {"mode": "stop", "axes": []},
            },
        )
    )

    assert reply["error"] == "invalid_command_args"


# ── Mode/teleop settling (SPEC §spec:linuxcnc-jog-control) ──────────────
#
# command.mode() and command.teleop_enable() are asynchronous NML
# messages; the jog must not be issued until each has settled, or the
# motion controller silently drops it while still transitioning. The
# bridge waits (command.wait_complete) after every switch, and only
# re-asserts teleop when the machine is not already in it.


def test_jog_settles_teleop_before_dispatch(make_bridge):
    # idle_state reports TRAJ_MODE_FREE, so teleop is enabled and then
    # allowed to settle before the jog — without the wait, the async
    # teleop switch races the jog and the motion is dropped.
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "continuous",
                "axes": [{"index": 0, "velocity": 10.0}],
            },
        },
    )

    assert bridge.command.calls == [
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_CONTINUOUS, False, 0, 10.0),
    ]


def test_jog_skips_teleop_when_already_in_teleop(make_bridge):
    # Steady state: re-asserting teleop would needlessly re-transition the
    # motion controller and re-introduce the race, so dispatch issues the
    # jog alone.
    bridge = make_bridge(stat_fields=idle_state(motion_mode=LC.TRAJ_MODE_TELEOP))
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "continuous",
                "axes": [{"index": 0, "velocity": 10.0}],
            },
        },
    )

    assert bridge.command.calls == [("jog", LC.JOG_CONTINUOUS, False, 0, 10.0)]


def test_jog_settles_mode_and_teleop_switches_in_order(make_bridge):
    # From AUTO: switch to MANUAL and settle, then enable teleop and settle,
    # then jog — each async switch waited on before the next step.
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "jog",
            "args": {
                "mode": "continuous",
                "axes": [{"index": 0, "velocity": 10.0}],
            },
        },
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_MANUAL),
        ("wait_complete",),
        ("teleop_enable", 1),
        ("wait_complete",),
        ("jog", LC.JOG_CONTINUOUS, False, 0, 10.0),
    ]


# ── Program execution (SPEC §spec:linuxcnc-program-execution) ──────────────────────


def test_program_open_switches_to_auto_then_opens(make_bridge):
    # From idle (MANUAL) the open switches to AUTO and settles first —
    # program_open and auto are MODE_AUTO commands
    # (SPEC §spec:linuxcnc-program-execution).
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {
                "type": "command",
                "name": "program_open",
                "args": {"path": "/var/lib/linuxcnc/rove/job.ngc"},
            },
        )
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_AUTO),
        ("wait_complete",),
        ("program_open", "/var/lib/linuxcnc/rove/job.ngc"),
    ]
    assert reply["serial"] == bridge.command.serial


def test_program_open_skips_mode_switch_when_already_auto(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "program_open", "args": {"path": "/p.ngc"}},
    )

    assert bridge.command.calls == [("program_open", "/p.ngc")]


def test_program_open_requires_a_path(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    reply = wire(handle_command(bridge, {"type": "command", "name": "program_open"}))

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


def test_auto_run_from_the_top(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "auto", "args": {"mode": "run"}},
    )

    # Run from the top is line 0 (LinuxCNC's command.auto(AUTO_RUN, 0)).
    assert bridge.command.calls == [("auto", LC.AUTO_RUN, 0)]


def test_auto_run_from_a_line(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "auto", "args": {"mode": "run", "line": 42}},
    )

    assert bridge.command.calls == [("auto", LC.AUTO_RUN, 42)]


def test_auto_pause(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "auto", "args": {"mode": "pause"}},
    )

    assert bridge.command.calls == [("auto", LC.AUTO_PAUSE)]


def test_auto_resume(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "auto", "args": {"mode": "resume"}},
    )

    assert bridge.command.calls == [("auto", LC.AUTO_RESUME)]


def test_auto_rejects_an_unknown_mode(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    reply = wire(
        handle_command(
            bridge,
            {"type": "command", "name": "auto", "args": {"mode": "wiggle"}},
        )
    )

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


def test_mdi_switches_to_mdi_then_executes_the_gcode(make_bridge):
    # From idle (MANUAL) an MDI command switches to MODE_MDI and settles
    # first, then executes the G-code line (SPEC §spec:work-coordinate-control).
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {
                "type": "command",
                "name": "mdi",
                "args": {"command": "G10 L20 P1 X0 Y0 Z0"},
            },
        )
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_MDI),
        ("wait_complete",),
        ("mdi", "G10 L20 P1 X0 Y0 Z0"),
    ]
    assert reply["serial"] == bridge.command.serial


def test_mdi_skips_mode_switch_when_already_mdi(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_MDI))
    handle_command(
        bridge,
        {"type": "command", "name": "mdi", "args": {"command": "G55"}},
    )

    assert bridge.command.calls == [("mdi", "G55")]


def test_mdi_requires_a_command_string(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_MDI))
    reply = wire(handle_command(bridge, {"type": "command", "name": "mdi"}))

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


# ── Override setters (SPEC §spec:linuxcnc-display-supplant) ─────────────
# c.feedrate/rapidrate/spindleoverride take an absolute scale where
# 1.0 = 100%. Rove resolves its relative override actions to an absolute
# target before sending. No mode requirement — overrides apply in any mode.


def test_feed_override_sets_absolute_scale(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {"type": "command", "name": "feed_override", "args": {"scale": 1.1}},
        )
    )

    assert bridge.command.calls == [("feedrate", 1.1)]
    assert reply["serial"] == bridge.command.serial


def test_rapid_override_sets_absolute_scale(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "rapid_override", "args": {"scale": 0.5}},
    )

    assert bridge.command.calls == [("rapidrate", 0.5)]


def test_spindle_override_sets_absolute_scale(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "spindle_override", "args": {"scale": 0.9}},
    )

    assert bridge.command.calls == [("spindleoverride", 0.9)]


def test_feed_override_requires_a_scale(make_bridge):
    bridge = make_bridge()
    reply = wire(handle_command(bridge, {"type": "command", "name": "feed_override"}))

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


# ── Limit-override recovery (SPEC §spec:linuxcnc-display-supplant) ──────
# override_limits clears a soft-limit inhibit for one jog off the limit;
# the flag re-arms on the next homing. Needs MODE_MANUAL — jogging off a
# limit is a manual gesture — re-asserted before dispatch.


def test_override_limits_reasserts_manual_mode_when_in_auto(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    reply = wire(handle_command(bridge, {"type": "command", "name": "override_limits"}))

    assert bridge.command.calls == [
        ("mode", LC.MODE_MANUAL),
        ("wait_complete",),
        ("override_limits",),
    ]
    assert reply["serial"] == bridge.command.serial


def test_override_limits_skips_mode_switch_when_already_manual(make_bridge):
    bridge = make_bridge()
    handle_command(bridge, {"type": "command", "name": "override_limits"})

    assert bridge.command.calls == [("override_limits",)]


# ── Manual spindle and coolant (SPEC §spec:linuxcnc-display-supplant) ───
# Manual spindle start/stop and coolant toggles for tool setup and
# warm-up. All manual-mode gestures.


def test_spindle_forward_passes_direction_and_speed(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {
            "type": "command",
            "name": "spindle",
            "args": {"direction": 1, "speed": 18000},
        },
    )

    assert bridge.command.calls == [("spindle", LC.SPINDLE_FORWARD, 18000.0)]


def test_spindle_off_omits_speed(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "spindle", "args": {"direction": 0}},
    )

    assert bridge.command.calls == [("spindle", LC.SPINDLE_OFF)]


def test_spindle_reasserts_manual_mode_when_in_auto(make_bridge):
    bridge = make_bridge(stat_fields=idle_state(task_mode=LC.MODE_AUTO))
    handle_command(
        bridge,
        {"type": "command", "name": "spindle", "args": {"direction": 1}},
    )

    assert bridge.command.calls == [
        ("mode", LC.MODE_MANUAL),
        ("wait_complete",),
        ("spindle", LC.SPINDLE_FORWARD),
    ]


def test_spindle_requires_a_direction(make_bridge):
    bridge = make_bridge()
    reply = wire(handle_command(bridge, {"type": "command", "name": "spindle"}))

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


def test_flood_on_dispatches_coolant(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "flood", "args": {"on": True}},
    )

    assert bridge.command.calls == [("flood", LC.FLOOD_ON)]


def test_flood_off_dispatches_coolant(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "flood", "args": {"on": False}},
    )

    assert bridge.command.calls == [("flood", LC.FLOOD_OFF)]


def test_mist_on_dispatches_coolant(make_bridge):
    bridge = make_bridge()
    handle_command(
        bridge,
        {"type": "command", "name": "mist", "args": {"on": True}},
    )

    assert bridge.command.calls == [("mist", LC.MIST_ON)]


def test_override_rejects_a_negative_scale(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {"type": "command", "name": "feed_override", "args": {"scale": -0.5}},
        )
    )

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []


def test_spindle_rejects_an_unknown_direction(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge,
            {"type": "command", "name": "spindle", "args": {"direction": 2}},
        )
    )

    assert reply["error"] == "invalid_command_args"
    assert bridge.command.calls == []
