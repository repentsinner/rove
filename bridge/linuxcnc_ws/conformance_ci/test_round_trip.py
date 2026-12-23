"""Protocol round-trip against the sim over a real WebSocket
(SPEC §spec:binding-conformance).

The daemon runs as a subprocess against the live sim; a real
WebSocket client exercises hello → select_version → status → command,
asserting plausible live values (positions present, per-axis limits
matching sim.ini) — not just message shapes.
"""

import json
import time
from contextlib import contextmanager

from conftest import SIM_AXIS_LIMITS, SIM_JOINTS, expected_linuxcnc_version
from websockets.sync.client import connect

RECV_TIMEOUT_S = 10.0

SELECT_V1 = json.dumps({"type": "select_version", "protocol_version": 1})
STATUS = json.dumps({"type": "status"})


def _recv(ws) -> dict:
    return json.loads(ws.recv(timeout=RECV_TIMEOUT_S))


@contextmanager
def _hello_session(url):
    """Connects and consumes the unsolicited hello."""
    with connect(url, open_timeout=RECV_TIMEOUT_S) as ws:
        yield ws, _recv(ws)


@contextmanager
def _session(url):
    """A version-selected session, hello and ack consumed."""
    with _hello_session(url) as (ws, _):
        ws.send(SELECT_V1)
        ack = _recv(ws)
        assert ack["type"] == "version_selected"
        yield ws


def test_hello_identifies_bridge_and_pinned_linuxcnc(daemon_url):
    with _hello_session(daemon_url) as (_, hello):
        assert hello["type"] == "hello"
        assert hello["server"] == "linuxcnc-ws"
        assert hello["linuxcnc_version"] == expected_linuxcnc_version()
        assert 1 in hello["protocol_versions"]


def test_binary_frame_is_ignored_without_killing_connection(daemon_url):
    # Rove probes new connections with grblHAL's 0x87 byte; the bridge
    # must discard it silently and keep serving (SPEC §spec:backend-detection).
    with _session(daemon_url) as ws:
        ws.send(b"\x87")
        ws.send(STATUS)
        reply = _recv(ws)
        assert reply["type"] == "status"


def test_status_snapshot_carries_live_sim_state(daemon_url):
    with _session(daemon_url) as ws:
        ws.send(STATUS)
        reply = _recv(ws)

    assert reply["type"] == "status"
    stat = reply["stat"]

    # Positions present, machine-length tuples transcribed as lists.
    assert len(stat["position"]) >= 3
    assert all(isinstance(value, int | float) for value in stat["position"])
    assert len(stat["actual_position"]) >= 3

    # Per-axis limits match sim_machine.inc's values — the snapshot
    # reflects the running machine, not defaults.
    for index, (min_limit, max_limit) in enumerate(SIM_AXIS_LIMITS):
        axis = stat["axis"][index]
        assert axis["min_position_limit"] == min_limit
        assert axis["max_position_limit"] == max_limit

    # YYXZ tandem-Y gantry: four joints over a three-axis envelope.
    assert stat["joints"] == SIM_JOINTS
    # The launcher expands #INCLUDE into "<ini>.expanded" and runs that.
    assert "sim.ini" in stat["ini_filename"]
    assert isinstance(reply["errors"], list)


def test_homing_round_trip_homes_all_joints(daemon_url):
    # Exercises the YYXZ homing config live (SPEC
    # §spec:sim-development-loop): zero search
    # velocity (instant) and the gantry squaring sequence (negative
    # HOME_SEQUENCE for the Y pair). Machine-level homed = ALL joints
    # homed — four on this sim, while axes = 3 (SPEC §spec:first-vertical-slice).
    with _session(daemon_url) as ws:
        for name, args in [
            ("estop_reset", None),
            ("machine_on", None),
            ("home", {"joint": -1}),
        ]:
            request: dict = {"type": "command", "name": name}
            if args is not None:
                request["args"] = args
            ws.send(json.dumps(request))
            assert _recv(ws)["type"] == "command_ack"

        deadline = time.monotonic() + RECV_TIMEOUT_S
        while True:
            ws.send(STATUS)
            stat = _recv(ws)["stat"]
            homed = stat["homed"][:SIM_JOINTS]
            if all(flag == 1 for flag in homed):
                break
            assert time.monotonic() < deadline, (
                f"joints not homed within {RECV_TIMEOUT_S}s: homed={homed}"
            )
            time.sleep(0.1)


def test_keyed_home_is_answered_after_the_snapshot_that_shows_it_homed(
    daemon_url,
):
    # A keyed home draws a second ack once the command has finished and no
    # joint is homing (SPEC §spec:homing). It follows the status reply
    # built from the stat that shows the outcome, so every joint reads
    # homed in the snapshot just before it. The sim homes at once, as a
    # machine already at its switches does, so no snapshot shows a cycle.
    request_id = "home-conformance"
    with _session(daemon_url) as ws:
        for name in ("estop_reset", "machine_on"):
            ws.send(json.dumps({"type": "command", "name": name}))
            assert _recv(ws)["type"] == "command_ack"
        ws.send(
            json.dumps(
                {
                    "type": "command",
                    "name": "home",
                    "args": {"joint": -1},
                    "request_id": request_id,
                }
            )
        )
        dispatched = _recv(ws)
        assert dispatched["type"] == "command_ack"
        assert dispatched["request_id"] == request_id
        assert dispatched["completed"] is False

        deadline = time.monotonic() + RECV_TIMEOUT_S
        last_stat = None
        while True:
            ws.send(STATUS)
            frame = _recv(ws)
            assert frame["type"] == "status"
            last_stat = frame["stat"]
            try:
                answer = json.loads(ws.recv(timeout=0.05))
            except TimeoutError:
                assert time.monotonic() < deadline, "home was not answered"
                continue
            break

    assert answer == {
        "type": "command_ack",
        "command": "home",
        "serial": dispatched["serial"],
        "request_id": request_id,
        "completed": True,
    }
    assert all(flag == 1 for flag in last_stat["homed"][:SIM_JOINTS])
    assert not any(joint["homing"] for joint in last_stat["joint"][:SIM_JOINTS])


def test_mdi_round_trip_selects_a_work_coordinate_system(daemon_url):
    # Work-coordinate control (SPEC §spec:work-coordinate-control): Rove
    # routes the typed WCS-select command to the bridge `mdi` frame, which
    # the bridge executes in MODE_MDI. The interpreter requires a homed,
    # idle machine, so home first; the active WCS then reaches the client
    # via g5x_index in the next status poll, not a fixture-table re-query.
    with _session(daemon_url) as ws:
        for name, args in [
            ("estop_reset", None),
            ("machine_on", None),
            ("home", {"joint": -1}),
        ]:
            request: dict = {"type": "command", "name": name}
            if args is not None:
                request["args"] = args
            ws.send(json.dumps(request))
            assert _recv(ws)["type"] == "command_ack"

        deadline = time.monotonic() + RECV_TIMEOUT_S
        while True:
            ws.send(STATUS)
            stat = _recv(ws)["stat"]
            if all(flag == 1 for flag in stat["homed"][:SIM_JOINTS]):
                break
            assert time.monotonic() < deadline, "machine did not home in time"
            time.sleep(0.1)

        # Select G55 (g5x_index 2) through MDI.
        ws.send(
            json.dumps({"type": "command", "name": "mdi", "args": {"command": "G55"}})
        )
        ack = _recv(ws)
        assert ack["type"] == "command_ack"
        assert ack["command"] == "mdi"

        deadline = time.monotonic() + RECV_TIMEOUT_S
        while True:
            ws.send(STATUS)
            stat = _recv(ws)["stat"]
            if stat["g5x_index"] == 2:  # G55
                break
            assert time.monotonic() < deadline, (
                f"g5x_index did not reach 2 (G55): {stat['g5x_index']}"
            )
            time.sleep(0.1)


def test_command_round_trip_returns_serial_and_executes(daemon_url):
    with _session(daemon_url) as ws:
        ws.send(json.dumps({"type": "command", "name": "estop_reset"}))
        ack = _recv(ws)
        assert ack["type"] == "command_ack"
        assert ack["command"] == "estop_reset"
        assert isinstance(ack["serial"], int)
        assert ack["serial"] > 0

        # Completion is observed via the echoed serial in subsequent
        # snapshots (SPEC §spec:bridge-daemon).
        deadline = time.monotonic() + RECV_TIMEOUT_S
        while True:
            ws.send(STATUS)
            stat = _recv(ws)["stat"]
            if stat["echo_serial_number"] >= ack["serial"]:
                break
            assert time.monotonic() < deadline, (
                f"echo_serial_number stuck at {stat['echo_serial_number']}, "
                f"expected >= {ack['serial']}"
            )
            time.sleep(0.1)
