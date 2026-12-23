"""Manual tool-change handshake over HAL (SPEC §spec:linuxcnc-display-supplant).

The bridge owns the ``tool-change``/``tool-changed`` handshake headless so
an M6 manual tool change advances without AXIS's dialog: the bridge surfaces
the pending change on the status snapshot, the operator acknowledges with
the ``tool_changed`` command, and the acknowledgement drives the HAL ``changed``
pin. ``settle`` releases the pin once the interpreter drops its request.
"""

from linuxcnc_ws.handlers import handle_command, handle_status
from linuxcnc_ws.tool_change import ToolChange

from .fakes import FakeHal, FakeHalComponent
from .wire import wire


def _component(change=0, number=0, changed=0):
    return FakeHalComponent(change=change, number=number, changed=changed)


def test_create_declares_the_three_handshake_pins():
    hal = FakeHal()
    ToolChange.create(hal)
    comp = hal.last_component

    assert comp.ready_called
    names = {name for name, _type, _dir in comp.declared}
    assert names == {"change", "number", "changed"}


def test_pending_true_while_change_high_and_unacknowledged():
    tc = ToolChange(_component(change=1, number=5))
    assert tc.pending is True
    assert tc.tool_number == 5


def test_not_pending_when_change_low():
    tc = ToolChange(_component(change=0, number=5))
    assert tc.pending is False


def test_not_pending_once_acknowledged():
    comp = _component(change=1, number=5)
    tc = ToolChange(comp)
    tc.acknowledge()
    assert comp["changed"] == 1
    # Acknowledged: no longer pending even though the interpreter still
    # asserts change.
    assert tc.pending is False


def test_acknowledge_is_a_noop_when_nothing_pending():
    comp = _component(change=0)
    tc = ToolChange(comp)
    tc.acknowledge()
    assert comp["changed"] == 0


def test_settle_releases_changed_after_interpreter_drops_request():
    comp = _component(change=1, number=5)
    tc = ToolChange(comp)
    tc.acknowledge()
    assert comp["changed"] == 1
    # Interpreter completes the change and drops its request.
    comp["change"] = 0
    tc.settle()
    assert comp["changed"] == 0


def test_reset_clears_a_stale_changed_pin_so_next_m6_prompts():
    # A client disconnected after acknowledge() raised changed=1 but
    # before a poll observed change dropping, so changed latched high
    # across the reconnect. On the next client's connect, reset() must
    # clear it; otherwise the next M6 reads pending = change AND NOT
    # changed as False and auto-advances past the operator prompt.
    comp = _component(change=1, number=5)
    tc = ToolChange(comp)
    tc.acknowledge()
    assert comp["changed"] == 1
    # Interpreter finished the prior change and dropped its request; a
    # fresh M6 raises change again on the new session.
    comp["change"] = 1

    tc.reset()

    assert comp["changed"] == 0
    assert tc.pending is True  # operator is prompted, not auto-satisfied


def test_reset_is_idempotent_when_changed_already_clear():
    comp = _component(change=0, changed=0)
    tc = ToolChange(comp)
    tc.reset()
    assert comp["changed"] == 0


def test_status_surfaces_a_pending_tool_change(make_bridge):
    bridge = make_bridge(tool_change=ToolChange(_component(change=1, number=7)))
    reply = wire(handle_status(bridge, {"type": "status"}))

    assert reply["tool_change"] == {"pending": True, "tool_number": 7}


def test_status_omits_tool_change_when_none_pending(make_bridge):
    bridge = make_bridge(tool_change=ToolChange(_component(change=0)))
    reply = wire(handle_status(bridge, {"type": "status"}))

    assert "tool_change" not in reply


def test_status_omits_tool_change_without_a_component(make_bridge):
    bridge = make_bridge()  # tool_change=None
    reply = wire(handle_status(bridge, {"type": "status"}))

    assert "tool_change" not in reply


def test_tool_changed_command_acknowledges_the_change(make_bridge):
    comp = _component(change=1, number=7)
    bridge = make_bridge(tool_change=ToolChange(comp))
    reply = wire(handle_command(bridge, {"type": "command", "name": "tool_changed"}))

    assert reply["type"] == "command_ack"
    assert reply["command"] == "tool_changed"
    assert comp["changed"] == 1
    # The next status no longer reports the change as pending.
    assert "tool_change" not in wire(handle_status(bridge, {"type": "status"}))


def test_tool_changed_without_a_component_acks_harmlessly(make_bridge):
    bridge = make_bridge()  # no HAL component
    reply = wire(handle_command(bridge, {"type": "command", "name": "tool_changed"}))

    assert reply["type"] == "command_ack"
