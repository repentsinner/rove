"""Stored parameters against the live sim (SPEC §spec:binding-conformance,
§spec:linuxcnc-backend).

The bridge reads every work offset and the stored G28 and G30 positions
from the interpreter's parameter file, after asking task to synchronise.
The first test pins the binding fact that read path rests on: the file
lags a G10 until a synch. The others drive the bridge over a real
WebSocket and see its reply and its epoch follow G10 L2 and G30.1.
"""

import json
import os
import time
from contextlib import contextmanager

from conftest import SIM_JOINTS
from websockets.sync.client import connect

RECV_TIMEOUT_S = 10.0
POLL_INTERVAL_S = 0.1

SELECT_V1 = json.dumps({"type": "select_version", "protocol_version": 1})
STATUS = json.dumps({"type": "status"})
PARAMETERS = json.dumps({"type": "parameters"})

# Numbered parameters (LinuxCNC G-code overview, Numbered Parameters).
G55_X = 5241
G30_X = 5181
G55_INDEX = 1

# Where the sim lists programs, and one the test opens.
PROGRAM_DIR = "/home/cnc/nc_files"
PROGRAM = "sim_incremental_move.nc"

# LinuxCNC's task mode for a program.
MODE_AUTO = 2

# The G55 offset and the machine position the tests store, in the sim's
# millimetres.
G55_OFFSET = (12.5, -3.25)
G30_AT = (-100.0, -50.0, -10.0)


def _recv(ws) -> dict:
    return json.loads(ws.recv(timeout=RECV_TIMEOUT_S))


@contextmanager
def _session(url):
    with connect(url, open_timeout=RECV_TIMEOUT_S) as ws:
        assert _recv(ws)["type"] == "hello"
        ws.send(SELECT_V1)
        assert _recv(ws)["type"] == "version_selected"
        yield ws


def _command(ws, name, args=None):
    request: dict = {"type": "command", "name": name}
    if args is not None:
        request["args"] = args
    ws.send(json.dumps(request))
    assert _recv(ws)["type"] == "command_ack"


def _status(ws) -> dict:
    ws.send(STATUS)
    return _recv(ws)


def _wait(ws, predicate, what):
    deadline = time.monotonic() + RECV_TIMEOUT_S
    while True:
        reply = _status(ws)
        if predicate(reply):
            return reply
        assert time.monotonic() < deadline, f"{what} within {RECV_TIMEOUT_S}s"
        time.sleep(POLL_INTERVAL_S)


def _at_rest(reply) -> bool:
    stat = reply["stat"]
    return stat["interp_state"] == 1 and stat["queue"] == 0  # INTERP_IDLE


def _mdi(ws, line):
    _command(ws, "mdi", {"command": line})
    _wait(ws, _at_rest, f"{line!r} to run")


def _homed(ws):
    _command(ws, "estop_reset")
    _command(ws, "machine_on")
    _command(ws, "home", {"joint": -1})
    _wait(
        ws,
        lambda reply: all(flag == 1 for flag in reply["stat"]["homed"][:SIM_JOINTS]),
        "the machine to home",
    )


def _parameters(ws) -> dict:
    ws.send(PARAMETERS)
    reply = _recv(ws)
    assert reply["type"] == "parameters"
    return reply


def _restore(ws):
    # Numbered parameters take an assignment, which stores without moving.
    _mdi(ws, "G10 L2 P2 X0 Y0")
    _mdi(ws, "#5181=0 #5182=0 #5183=0")
    _mdi(ws, "G53 G0 X0 Y0 Z0")


def _file_value(stat, linuxcnc_mod, number):
    ini = linuxcnc_mod.ini(stat.ini_filename)
    path = os.path.join(
        os.path.dirname(stat.ini_filename), ini.find("RS274NGC", "PARAMETER_FILE")
    )
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            words = line.split()
            if len(words) == 2 and int(words[0]) == number:
                return float(words[1])
    return None


def test_parameter_file_lags_g10_until_task_synchronises(
    daemon_url, stat, linuxcnc_mod
):
    # The interpreter writes its parameter file when it synchronises, not
    # when G10 runs, so a read of the file alone shows the old offset.
    command = linuxcnc_mod.command()
    with _session(daemon_url) as ws:
        _homed(ws)
        _mdi(ws, "G10 L2 P2 X0")
        command.task_plan_synch()
        _mdi(ws, f"G10 L2 P2 X{G55_OFFSET[0]}")
        stat.poll()

        lagging = _file_value(stat, linuxcnc_mod, G55_X)
        command.task_plan_synch()
        synchronised = _file_value(stat, linuxcnc_mod, G55_X)

        _restore(ws)

    assert lagging == 0.0
    assert synchronised == G55_OFFSET[0]


def test_reply_follows_g10_and_g30_1(daemon_url):
    with _session(daemon_url) as ws:
        _homed(ws)
        before = _status(ws)["parameter_epoch"]

        _mdi(ws, f"G10 L2 P2 X{G55_OFFSET[0]} Y{G55_OFFSET[1]}")
        x, y, z = G30_AT
        _mdi(ws, f"G53 G0 X{x} Y{y} Z{z}")
        _mdi(ws, "G30.1")
        after = _status(ws)["parameter_epoch"]
        reply = _parameters(ws)

        _restore(ws)

    assert after != before
    assert len(reply["work_offsets"]) == 9
    assert reply["work_offsets"][G55_INDEX]["offset"][:2] == list(G55_OFFSET)
    assert reply["g30"][:3] == list(G30_AT)
    assert reply["linear_units"] == 1.0


def test_epoch_settles_after_a_read(daemon_url):
    # The read's own synch does not advance the epoch, so a client that
    # reads on each advance comes to rest.
    with _session(daemon_url) as ws:
        _homed(ws)
        _mdi(ws, "G10 L2 P2 X1")
        _parameters(ws)
        settled = _status(ws)["parameter_epoch"]
        time.sleep(POLL_INTERVAL_S)
        again = _status(ws)["parameter_epoch"]

        _restore(ws)

    assert again == settled


def test_a_read_in_auto_mode_raises_no_error(daemon_url):
    # A program leaves task in auto mode with the interpreter idle, as
    # opening one does, and task refuses a synch there and reports the
    # refusal on the error channel. One session reads the parameters and
    # drains the channel, so a refusal the read caused reaches it.
    with _session(daemon_url) as ws:
        _homed(ws)
        _command(ws, "program_open", {"path": f"{PROGRAM_DIR}/{PROGRAM}"})
        _wait(
            ws,
            lambda reply: reply["stat"]["task_mode"] == MODE_AUTO and _at_rest(reply),
            "task to enter auto mode",
        )

        _parameters(ws)
        errors = _status(ws).get("errors", [])

        _restore(ws)

    assert [error["text"] for error in errors] == []
