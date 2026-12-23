"""HAL introspection handler (SPEC §spec:live-introspection).

The handler reads the `hal` binding's bulk enumeration
(`get_info_pins`/`get_info_signals`/`get_info_params`) and transcribes
each entry verbatim into a `HalNode`. Type/direction integers are HAL's
own enum values, untranslated; the Dart adapter decodes them.
"""

from google.protobuf import json_format

from linuxcnc_ws.bridge import Bridge
from linuxcnc_ws.generated import linuxcnc_ws_pb2 as pb
from linuxcnc_ws.handlers import handle_hal_introspect
from linuxcnc_ws.introspect import sample_values

from .fakes import (
    FakeCommand,
    FakeErrorChannel,
    FakeLinuxCnc,
    FakeSamplingHal,
    FakeStat,
)


class FakeHalIntrospect:
    """A `hal` module exposing the bulk-enumeration getters.

    Mirrors the real binding's return shape: a list of dicts keyed
    NAME/VALUE/TYPE/DIRECTION (pins), NAME/VALUE/TYPE/DRIVER (signals),
    NAME/VALUE/DIRECTION (params). Values come from halmodule.cc.
    """

    HAL_BIT = 1
    HAL_FLOAT = 2
    HAL_S32 = 3
    HAL_IN = 16
    HAL_OUT = 32
    HAL_RO = 64
    HAL_RW = 192

    def __init__(self, pins=None, signals=None, params=None):
        self._pins = pins or []
        self._signals = signals or []
        self._params = params or []

    def get_info_pins(self):
        return self._pins

    def get_info_signals(self):
        return self._signals

    def get_info_params(self):
        return self._params


def _bridge(hal) -> Bridge:
    return Bridge(
        linuxcnc=FakeLinuxCnc(),
        stat=FakeStat(),
        command=FakeCommand(),
        error=FakeErrorChannel(),
        hal=hal,
    )


def test_pins_transcribed_verbatim():
    hal = FakeHalIntrospect(
        pins=[
            {
                "NAME": "joint.0.pos-fb",
                "VALUE": 12.5,
                "TYPE": FakeHalIntrospect.HAL_FLOAT,
                "DIRECTION": FakeHalIntrospect.HAL_OUT,
            },
            {
                "NAME": "joint.0.home-sw-in",
                "VALUE": False,
                "TYPE": FakeHalIntrospect.HAL_BIT,
                "DIRECTION": FakeHalIntrospect.HAL_IN,
            },
        ]
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})

    assert isinstance(reply, pb.HalIntrospectReply)
    assert reply.type == "hal_introspect"
    assert len(reply.nodes) == 2
    first = reply.nodes[0]
    assert first.name == "joint.0.pos-fb"
    assert first.type == FakeHalIntrospect.HAL_FLOAT
    assert first.direction == FakeHalIntrospect.HAL_OUT
    assert first.value == "12.5"
    second = reply.nodes[1]
    assert second.name == "joint.0.home-sw-in"
    assert second.type == FakeHalIntrospect.HAL_BIT
    assert second.direction == FakeHalIntrospect.HAL_IN
    # Bool printed verbatim as Python's repr; the adapter decodes it.
    assert second.value == "False"


def test_signals_carry_no_direction():
    hal = FakeHalIntrospect(
        signals=[
            {
                "NAME": "spindle-speed",
                "VALUE": 0.0,
                "TYPE": FakeHalIntrospect.HAL_FLOAT,
                "DRIVER": "motion.spindle-speed-out",
            },
        ]
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})

    assert len(reply.nodes) == 1
    node = reply.nodes[0]
    assert node.name == "spindle-speed"
    assert node.type == FakeHalIntrospect.HAL_FLOAT
    # Signals carry a driver, not a direction; direction is unset on the wire.
    assert not node.HasField("direction")
    assert node.value == "0.0"


def test_params_have_direction_no_type():
    hal = FakeHalIntrospect(
        params=[
            {
                "NAME": "joint.0.home-offset",
                "VALUE": 1.0,
                "DIRECTION": FakeHalIntrospect.HAL_RW,
            },
        ]
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})

    assert len(reply.nodes) == 1
    node = reply.nodes[0]
    assert node.name == "joint.0.home-offset"
    # Params omit TYPE; the field stays at its zero default.
    assert node.type == 0
    assert node.direction == FakeHalIntrospect.HAL_RW
    assert node.value == "1.0"


def test_all_three_kinds_concatenated():
    hal = FakeHalIntrospect(
        pins=[{"NAME": "p", "VALUE": 1, "TYPE": 3, "DIRECTION": 16}],
        signals=[{"NAME": "s", "VALUE": 2, "TYPE": 3, "DRIVER": "p"}],
        params=[{"NAME": "m", "VALUE": 3, "DIRECTION": 64}],
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})

    names = [node.name for node in reply.nodes]
    assert names == ["p", "s", "m"]


def test_kind_carried_explicitly_per_getter():
    # The kind comes from which getter enumerated the entry, not from
    # which keys are present — carried so the Dart side never re-infers it
    # (§spec:live-introspection).
    hal = FakeHalIntrospect(
        pins=[{"NAME": "p", "VALUE": 1, "TYPE": 3, "DIRECTION": 16}],
        signals=[{"NAME": "s", "VALUE": 2, "TYPE": 3, "DRIVER": "p"}],
        params=[{"NAME": "m", "VALUE": 3, "DIRECTION": 64}],
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})

    assert [node.kind for node in reply.nodes] == ["pin", "signal", "param"]


# ── By-name value sampling (§spec:live-introspection) ───────────────────


def test_sample_values_reads_each_name():
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5, "spindle-speed": 0.0})

    assert sample_values(hal, ["joint.0.pos-fb", "spindle-speed"]) == {
        "joint.0.pos-fb": "12.5",
        "spindle-speed": "0.0",
    }


def test_sample_values_stringifies_like_the_bulk_walk():
    # A pinned row and its tree counterpart must agree, so values are
    # stringified the same way the enumeration prints them.
    hal = FakeSamplingHal({"on": True, "count": 7})

    assert sample_values(hal, ["on", "count"]) == {"on": "True", "count": "7"}


def test_sample_values_skips_a_name_absent_from_the_graph():
    hal = FakeSamplingHal({"joint.0.pos-fb": 12.5})

    assert sample_values(hal, ["joint.0.pos-fb", "gone.pin"]) == {
        "joint.0.pos-fb": "12.5"
    }


def test_no_hal_binding_yields_empty():
    """When the bridge has no `hal` handle (a sim or HAL-less host), the
    reply is empty — the bridge serves on, the section renders empty."""
    bridge = Bridge(
        linuxcnc=FakeLinuxCnc(),
        stat=FakeStat(),
        command=FakeCommand(),
        error=FakeErrorChannel(),
        hal=None,
    )
    reply = handle_hal_introspect(bridge, {"type": "hal_introspect"})

    assert isinstance(reply, pb.HalIntrospectReply)
    assert reply.type == "hal_introspect"
    assert len(reply.nodes) == 0


def test_malformed_entry_yields_error_reply_not_a_crash():
    """A binding entry missing a required key is reported as an error
    reply, not an uncaught exception that would drop the connection."""

    class BadHal(FakeHalIntrospect):
        def get_info_pins(self):
            return [{"VALUE": 1, "TYPE": 1, "DIRECTION": 16}]  # no NAME

    reply = handle_hal_introspect(_bridge(BadHal()), {"type": "hal_introspect"})

    assert isinstance(reply, pb.BridgeError)
    assert reply.error == "invalid_command_args"


def test_binding_fault_yields_error_reply():
    """A getter raising a value/type fault is reported as an error reply,
    not an uncaught exception that would drop the connection."""

    class FaultingHal(FakeHalIntrospect):
        def get_info_pins(self):
            raise ValueError("bad enumeration")

    reply = handle_hal_introspect(_bridge(FaultingHal()), {"type": "hal_introspect"})

    assert isinstance(reply, pb.BridgeError)
    assert reply.error == "invalid_command_args"


def test_binding_runtime_error_yields_error_reply():
    """The LinuxCNC hal C binding raises RuntimeError on enumeration
    failure; it must be caught and reported, not propagated to drop the
    WebSocket. Guards against a narrow except tuple that omits it."""

    class FaultingHal(FakeHalIntrospect):
        def get_info_pins(self):
            raise RuntimeError("hal mutex unavailable")

    reply = handle_hal_introspect(_bridge(FaultingHal()), {"type": "hal_introspect"})

    assert isinstance(reply, pb.BridgeError)
    assert reply.error == "invalid_command_args"


def test_reply_serializes_to_wire():
    """The reply round-trips through ProtoJSON with the wire `type`."""
    hal = FakeHalIntrospect(
        pins=[{"NAME": "a.b", "VALUE": True, "TYPE": 1, "DIRECTION": 32}]
    )
    reply = handle_hal_introspect(_bridge(hal), {"type": "hal_introspect"})
    wire = json_format.MessageToJson(reply)
    assert '"hal_introspect"' in wire
    assert '"a.b"' in wire
