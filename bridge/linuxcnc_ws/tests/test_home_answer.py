"""A home that carries a request key is answered when it completes
(SPEC §spec:homing, §spec:bridge-daemon)."""

import asyncio
import json

from linuxcnc_ws.handlers import handle_command, handle_status
from linuxcnc_ws.server import handle_connection
from linuxcnc_ws.session import HOME_SETTLE_S, Session

from .fakes import FakeLinuxCnc as LC
from .states import idle_state
from .test_server import SELECT_V1, FakeConnection
from .wire import wire

REQUEST_ID = "home-3"

HOME = {
    "type": "command",
    "name": "home",
    "args": {"joint": -1},
    "request_id": REQUEST_ID,
}


class FakeClock:
    """A monotonic clock the test advances by hand."""

    def __init__(self):
        self.now = 100.0

    def __call__(self):
        return self.now


def _session():
    clock = FakeClock()
    return Session(clock=clock), clock


def _homing(stat, homing):
    stat.joint = [dict(joint, homing=homing) for joint in stat.joint]


def _complete(stat, serial, state=LC.RCS_DONE):
    stat.echo_serial_number = serial
    stat.state = state


def _poll(bridge, session):
    handle_status(bridge, {"type": "status"}, session)
    return [wire(answer) for answer in session.take_follow_ups()]


def test_dispatch_ack_echoes_the_request_key(make_bridge):
    bridge = make_bridge()
    session, _ = _session()

    reply = wire(handle_command(bridge, HOME, session))

    assert reply == {
        "type": "command_ack",
        "command": "home",
        "serial": bridge.command.serial,
        "request_id": REQUEST_ID,
        "completed": False,
    }


def test_home_is_answered_once_finished_and_settled(make_bridge):
    bridge = make_bridge()
    session, clock = _session()
    handle_command(bridge, HOME, session)
    serial = bridge.command.serial

    # Not yet received by task: no answer.
    assert _poll(bridge, session) == []

    # Finished at once, as a machine already at its switches does. The
    # answer waits for the settle window, so a cycle task reports done
    # before motion shows it homing is not mistaken for its end.
    _complete(bridge.stat, serial)
    assert _poll(bridge, session) == []
    clock.now += HOME_SETTLE_S
    assert _poll(bridge, session) == [
        {
            "type": "command_ack",
            "command": "home",
            "serial": serial,
            "request_id": REQUEST_ID,
            "completed": True,
        }
    ]

    # Answered once.
    clock.now += HOME_SETTLE_S
    assert _poll(bridge, session) == []


def test_home_is_not_answered_while_a_joint_is_homing(make_bridge):
    bridge = make_bridge()
    session, clock = _session()
    handle_command(bridge, HOME, session)
    _complete(bridge.stat, bridge.command.serial)
    _homing(bridge.stat, True)

    assert _poll(bridge, session) == []
    clock.now += HOME_SETTLE_S
    assert _poll(bridge, session) == []

    # The cycle ends: the settle window starts from here.
    _homing(bridge.stat, False)
    assert _poll(bridge, session) == []
    clock.now += HOME_SETTLE_S
    answers = _poll(bridge, session)
    assert [answer["completed"] for answer in answers] == [True]


def test_a_later_command_finishing_finishes_the_home(make_bridge):
    # An abort issued during the cycle moves the echoed serial past the
    # home's. Task runs commands in order, so the home has finished.
    bridge = make_bridge()
    session, clock = _session()
    handle_command(bridge, HOME, session)
    _complete(bridge.stat, bridge.command.serial + 1, state=LC.RCS_EXEC)

    assert _poll(bridge, session) == []
    clock.now += HOME_SETTLE_S
    answers = _poll(bridge, session)
    assert [answer["request_id"] for answer in answers] == [REQUEST_ID]


def test_refused_home_is_answered_with_the_controllers_reason(make_bridge):
    reason = (
        "command (EMC_JOINT_HOME) cannot be executed until the machine is "
        "out of E-stop and turned on"
    )
    bridge = make_bridge(errors=[(LC.OPERATOR_ERROR, reason)])
    session, _ = _session()
    handle_command(bridge, HOME, session)
    _complete(bridge.stat, bridge.command.serial, state=LC.RCS_ERROR)

    assert _poll(bridge, session) == [
        {
            "type": "error",
            "error": "command_failed",
            "detail": reason,
            "protocol_versions": [],
            "request_id": REQUEST_ID,
        }
    ]


def test_refused_home_without_a_reason_names_the_command(make_bridge):
    bridge = make_bridge()
    session, _ = _session()
    handle_command(bridge, HOME, session)
    _complete(bridge.stat, bridge.command.serial, state=LC.RCS_ERROR)

    (answer,) = _poll(bridge, session)
    assert answer["error"] == "command_failed"
    assert "home" in answer["detail"]


def test_home_without_a_request_key_gets_no_completion_answer(make_bridge):
    # A client that predates the key reads the next frame after a status
    # request as the snapshot, so it is sent nothing it did not ask for.
    bridge = make_bridge()
    session, clock = _session()
    handle_command(
        bridge, {k: v for k, v in HOME.items() if k != "request_id"}, session
    )
    _complete(bridge.stat, bridge.command.serial)

    assert _poll(bridge, session) == []
    clock.now += HOME_SETTLE_S
    assert _poll(bridge, session) == []


def test_invalid_home_is_refused_with_the_request_key(make_bridge):
    bridge = make_bridge()
    reply = wire(
        handle_command(
            bridge, {"type": "command", "name": "home", "request_id": REQUEST_ID}
        )
    )

    assert reply["error"] == "invalid_command_args"
    assert reply["request_id"] == REQUEST_ID


def test_home_leaves_teleop_for_joint_mode_first(make_bridge):
    # Motion refuses a home in teleop ("must be in joint mode to home") yet
    # task reports the command done, so the bridge switches to joint mode
    # and waits for the switch, as for any mode the command needs.
    bridge = make_bridge(stat_fields=idle_state(motion_mode=LC.TRAJ_MODE_TELEOP))

    handle_command(bridge, HOME)

    assert bridge.command.calls == [
        ("teleop_enable", 0),
        ("wait_complete",),
        ("home", -1),
    ]


def test_connection_sends_the_answer_after_the_snapshot_that_shows_it(
    make_bridge,
):
    bridge = make_bridge()
    clock = FakeClock()

    class FinishingConnection(FakeConnection):
        """Finishes the home once it is dispatched, and lets the settle
        window pass between status requests."""

        async def send(self, data):
            await super().send(data)
            reply = self.sent[-1]
            if reply.get("type") == "command_ack":
                _complete(bridge.stat, reply["serial"])
            clock.now += HOME_SETTLE_S

    status = json.dumps({"type": "status"})
    connection = FinishingConnection([SELECT_V1, json.dumps(HOME), status, status])
    asyncio.run(handle_connection(bridge, connection, clock=clock))

    types = [(reply["type"], reply.get("completed")) for reply in connection.sent]
    assert types == [
        ("hello", None),
        ("version_selected", None),
        ("command_ack", False),
        ("status", None),
        ("status", None),
        ("command_ack", True),
    ]
