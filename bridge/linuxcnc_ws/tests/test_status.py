"""Status snapshot: transcription and error-channel drain (SPEC
§spec:bridge-daemon)."""

from linuxcnc_ws.errors import MAX_ERRORS_HELD
from linuxcnc_ws.handlers import handle_status
from linuxcnc_ws.session import Session, open_session
from linuxcnc_ws.snapshot import STAT_FIELDS

from .fakes import FakeSamplingHal
from .states import DRAINED_ERRORS, idle_state, running_state
from .wire import wire


def test_status_reply_carries_all_stat_fields(make_bridge):
    reply = wire(handle_status(make_bridge(), {"type": "status"}))

    assert reply["type"] == "status"
    assert set(reply["stat"].keys()) == set(STAT_FIELDS)


def test_status_polls_before_transcribing(make_bridge):
    bridge = make_bridge()
    handle_status(bridge, {"type": "status"})

    assert bridge.stat.poll_count == 1


def test_status_transcribes_values_verbatim(make_bridge):
    bridge = make_bridge(stat_fields=running_state())
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert stat["actual_position"][0] == -210.4
    assert stat["task_mode"] == bridge.linuxcnc.MODE_AUTO
    assert stat["current_line"] == 128
    assert stat["file"] == "/home/cnc/nc_files/panel.ngc"
    assert stat["axis"][1]["min_position_limit"] == -1235.0
    assert stat["echo_serial_number"] == 57
    # read_line is the interpreter read frontier: it leads the executing
    # line (current_line=128) and the motion line (motion_line=124).
    assert stat["read_line"] == 131
    assert stat["queue"] == 47
    # Actual trajectory velocity feeds the DRO's live feed readout.
    assert stat["current_vel"] == 34.0


def test_status_transcribes_coolant_state(make_bridge):
    # flood/mist are the manual coolant outputs
    # (§spec:linuxcnc-display-supplant); the UI reads them back to reflect
    # the controller's actual state.
    bridge = make_bridge(stat_fields=idle_state(flood=1, mist=0))
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert stat["flood"] == 1
    assert stat["mist"] == 0


def test_status_keeps_queue_full_a_bool(make_bridge):
    # queue_full is a proto bool, not an int32 flag: json_format rejects an
    # int for a proto bool, so transcription must not coerce it the way the
    # int32 flags (enabled/paused) are coerced. It must stay a real bool.
    bridge = make_bridge(stat_fields=running_state())
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert stat["queue_full"] is False


def test_status_reports_optional_stop_as_a_bool(make_bridge):
    # Whether an M1 holds execution: the program counter lands on an M1 at a
    # hold only while this is on (SPEC §spec:program-execution, held line).
    bridge = make_bridge(stat_fields=idle_state(optional_stop=True))
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert stat["optional_stop"] is True


def test_status_transcribes_the_modal_state_verbatim(make_bridge):
    # The interpreter's active codes and settings pass through as the
    # binding reports them: codes times ten, -1 for an empty group, and the
    # sequence number in slot 0. The client decodes them
    # (SPEC §spec:wire-protocol).
    gcodes = (
        7,
        0,
        -1,
        170,
        400,
        200,
        910,
        940,
        591,
        490,
        990,
        640,
        -1,
        970,
        911,
        80,
        922,
    )
    mcodes = (7, -1, 3, -1, 9, 8, 48, -1, -1, 0)
    settings = (7.0, 1500.0, 12000.0, 0.05, 0.0)
    bridge = make_bridge(
        stat_fields=idle_state(gcodes=gcodes, mcodes=mcodes, settings=settings)
    )
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert stat["gcodes"] == list(gcodes)
    assert stat["mcodes"] == list(mcodes)
    assert stat["settings"] == list(settings)


def test_status_transcribes_tuples_as_lists(make_bridge):
    fields = idle_state(homed=(1, 1, 1, 1, 0, 0, 0, 0, 0))
    reply = handle_status(make_bridge(stat_fields=fields), {"type": "status"})
    stat = wire(reply)["stat"]

    assert stat["homed"] == [1, 1, 1, 1, 0, 0, 0, 0, 0]


def test_status_drops_binding_fields_outside_the_schema(make_bridge):
    # The schema selects the transmitted subset: extra binding fields
    # (real per-joint dicts carry more keys than the wire) are dropped,
    # never renamed.
    joints = idle_state()["joint"]
    joints[0]["ferror_current"] = 0.002
    bridge = make_bridge(stat_fields=idle_state(joint=joints))
    stat = wire(handle_status(bridge, {"type": "status"}))["stat"]

    assert "ferror_current" not in stat["joint"][0]
    assert stat["joint"][0]["min_position_limit"] == -1235.0


def test_status_drains_error_channel(make_bridge):
    bridge = make_bridge(errors=list(DRAINED_ERRORS))
    reply = wire(handle_status(bridge, {"type": "status"}))

    assert reply["errors"] == [
        {"kind": kind, "text": text} for kind, text in DRAINED_ERRORS
    ]
    # Destructive read: a second status finds the channel empty.
    assert wire(handle_status(bridge, {"type": "status"}))["errors"] == []


def test_status_attaches_definition_on_first_snapshot_only(make_bridge):
    # Definition is static config: attached to the first snapshot of a
    # connection, omitted on every subsequent frame (SPEC
    # §spec:linuxcnc-jog-control, §spec:machine-definition-status-split).
    bridge = make_bridge()
    session = Session()

    first = wire(handle_status(bridge, {"type": "status"}, session))
    assert first["definition"]["axis_max_velocity"] == [100.0, 100.0, 100.0]
    assert first["definition"]["traj_max_velocity"] == 100.0

    second = wire(handle_status(bridge, {"type": "status"}, session))
    assert "definition" not in second


def test_status_redelivers_definition_on_new_session(make_bridge):
    # A reconnect is a new session: its first snapshot re-includes the
    # definition (reconnect-safe, SPEC §spec:linuxcnc-jog-control).
    bridge = make_bridge()

    handle_status(bridge, {"type": "status"}, Session())  # first session
    reconnected = wire(handle_status(bridge, {"type": "status"}, Session()))

    assert reconnected["definition"]["axis_max_velocity"] == [100.0, 100.0, 100.0]


def test_status_omits_definition_when_ini_unreadable(make_bridge):
    from .fakes import FakeLinuxCnc

    bridge = make_bridge(linuxcnc=FakeLinuxCnc(ini_error=OSError("no ini")))
    reply = wire(handle_status(bridge, {"type": "status"}, Session()))

    assert "definition" not in reply


# ── Full-rate pinned-value sampling (§spec:live-introspection) ──────────


def test_status_samples_pinned_names_by_value(make_bridge):
    # The pinned HAL names ride the status request; the bridge reads each
    # by name and returns the results keyed by name, so the operator's
    # pinned rows refresh at display rate.
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5, "spindle-speed": 0.0})
    bridge = make_bridge(hal=hal)
    reply = wire(
        handle_status(
            bridge,
            {"type": "status", "pinned_names": ["joint.0.pos-fb", "spindle-speed"]},
        )
    )

    assert reply["sampled_values"] == {
        "joint.0.pos-fb": "12.5",
        "spindle-speed": "0.0",
    }


def test_status_samples_nothing_when_no_names_pinned(make_bridge):
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5})
    reply = wire(handle_status(make_bridge(hal=hal), {"type": "status"}))

    assert reply["sampled_values"] == {}


def test_status_samples_nothing_without_hal_binding(make_bridge):
    # A sim or HAL-less host: the snapshot serves on, sampling is skipped.
    reply = wire(
        handle_status(
            make_bridge(hal=None),
            {"type": "status", "pinned_names": ["joint.0.pos-fb"]},
        )
    )

    assert reply["sampled_values"] == {}


def test_status_skips_a_stale_pinned_name(make_bridge):
    # A pinned name no longer in the graph raises in the binding; it is
    # skipped rather than failing the whole snapshot (§spec:bridge-daemon).
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5})
    reply = wire(
        handle_status(
            make_bridge(hal=hal),
            {"type": "status", "pinned_names": ["joint.0.pos-fb", "gone.pin"]},
        )
    )

    assert reply["sampled_values"] == {"joint.0.pos-fb": "12.5"}


def test_status_ignores_a_non_list_pinned_names(make_bridge):
    # pinned_names rides untrusted client input: a non-list (here an int)
    # must be ignored, never crash the handler nor iterate.
    class TrackingHal(FakeSamplingHal):
        def __init__(self):
            super().__init__({})
            self.calls = 0

        def get_value(self, name):
            self.calls += 1
            return super().get_value(name)

    hal = TrackingHal()
    reply = wire(
        handle_status(make_bridge(hal=hal), {"type": "status", "pinned_names": 123})
    )

    assert reply["sampled_values"] == {}
    assert hal.calls == 0


def test_status_does_not_iterate_a_string_pinned_names_char_by_char(make_bridge):
    # A string is iterable; without the list guard each character would
    # become a bogus get_value lookup. The guard rejects it wholesale.
    class TrackingHal(FakeSamplingHal):
        def __init__(self):
            super().__init__({})
            self.calls = 0

        def get_value(self, name):
            self.calls += 1
            return super().get_value(name)

    hal = TrackingHal()
    reply = wire(
        handle_status(
            make_bridge(hal=hal),
            {"type": "status", "pinned_names": "joint.0.pos-fb"},
        )
    )

    assert reply["sampled_values"] == {}
    assert hal.calls == 0


def test_status_drops_non_string_pinned_entries(make_bridge):
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5})
    reply = wire(
        handle_status(
            make_bridge(hal=hal),
            {"type": "status", "pinned_names": ["joint.0.pos-fb", 7, None]},
        )
    )

    assert reply["sampled_values"] == {"joint.0.pos-fb": "12.5"}


def test_status_caps_an_over_long_pinned_list(make_bridge):
    # An over-long client list must not stall the loop with unbounded
    # O(graph) reads; the bridge caps the sampled set.
    from linuxcnc_ws.handlers import MAX_PINNED_SAMPLE_NAMES

    class CountingHal(FakeSamplingHal):
        def __init__(self):
            super().__init__({})
            self.calls = 0

        def get_value(self, name):
            self.calls += 1
            return 0

    hal = CountingHal()
    names = [f"pin.{i}" for i in range(MAX_PINNED_SAMPLE_NAMES + 50)]
    handle_status(make_bridge(hal=hal), {"type": "status", "pinned_names": names})

    assert hal.calls == MAX_PINNED_SAMPLE_NAMES


def errors_of(bridge, session):
    return [
        error["text"]
        for error in wire(handle_status(bridge, {"type": "status"}, session))["errors"]
    ]


def test_every_session_gets_each_error_once(make_bridge):
    bridge = make_bridge(errors=[(11, "first"), (11, "second")])
    app = open_session(bridge)
    other = open_session(bridge)

    assert errors_of(bridge, other) == ["first", "second"]
    assert errors_of(bridge, app) == ["first", "second"]
    assert errors_of(bridge, app) == []
    assert errors_of(bridge, other) == []


def test_session_gets_errors_another_drained_between_its_polls(make_bridge):
    bridge = make_bridge(errors=[(11, "first")])
    app = open_session(bridge)
    other = open_session(bridge)
    assert errors_of(bridge, app) == ["first"]

    bridge.error.post(11, "second")
    assert errors_of(bridge, other) == ["first", "second"]
    bridge.error.post(11, "third")

    assert errors_of(bridge, app) == ["second", "third"]


def test_session_gets_no_error_drained_before_it_opened(make_bridge):
    bridge = make_bridge(errors=[(11, "before")])
    assert errors_of(bridge, open_session(bridge)) == ["before"]
    late = open_session(bridge)
    bridge.error.post(11, "after")

    assert errors_of(bridge, late) == ["after"]


def test_session_that_fell_behind_gets_the_latest_errors(make_bridge):
    bridge = make_bridge()
    idle = open_session(bridge)
    polling = open_session(bridge)
    for number in range(MAX_ERRORS_HELD + 2):
        bridge.error.post(11, str(number))
        errors_of(bridge, polling)

    held = errors_of(bridge, idle)

    assert len(held) == MAX_ERRORS_HELD
    assert held[0] == "2"
    assert held[-1] == str(MAX_ERRORS_HELD + 1)
    assert errors_of(bridge, idle) == []
