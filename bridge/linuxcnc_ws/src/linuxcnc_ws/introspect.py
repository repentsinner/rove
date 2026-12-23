"""HAL introspection: bulk enumeration of the pin/signal/param graph
(SPEC §spec:live-introspection).

The `hal` Python binding exposes three bulk getters, each returning a
list of dicts (LinuxCNC src/hal/halmodule.cc):

- ``get_info_pins()``    — NAME, VALUE, TYPE, DIRECTION
- ``get_info_signals()`` — NAME, VALUE, TYPE, DRIVER (no DIRECTION)
- ``get_info_params()``  — NAME, VALUE, DIRECTION (no TYPE)

This module transcribes each entry verbatim into a `HalNode`, taking one
HAL-mutex pass over the whole graph. TYPE and DIRECTION are HAL's own
enum integers (hal.h `hal_type_t`, `hal_pin_dir_t`/`hal_param_dir_t`),
transcribed untranslated; the Dart adapter decodes them and builds the
dotted-name tree (no-translation rule, §spec:backend-seam). Signals omit
DIRECTION (they carry a driver, not a direction), so the node's
`direction` is left unset for them.
"""

from collections.abc import Iterable
from typing import Any

from .generated import linuxcnc_ws_pb2 as pb


def _node(entry: dict, kind: str) -> pb.HalNode:
    """Transcribe one enumeration entry verbatim into a `HalNode`.

    The three kinds differ only in which keys the binding sets: pins carry
    TYPE + DIRECTION, signals carry TYPE but a DRIVER instead of a
    DIRECTION, params carry DIRECTION but no TYPE. Reading TYPE/DIRECTION
    conditionally handles all three — TYPE defaults to 0 (the proto zero,
    "no type") and DIRECTION stays unset when absent (a signal). VALUE is
    the binding's bool/int/float printed as a string; the adapter
    re-decodes it against the typed `HalNode.type`.

    ``kind`` is the object kind ("pin"/"signal"/"param") of the getter the
    entry came from — known at the source, carried explicitly so the Dart
    side never re-infers it from which keys are present
    (§spec:live-introspection).
    """
    node = pb.HalNode(
        name=entry["NAME"],
        type=entry.get("TYPE", 0),
        value=str(entry["VALUE"]),
        kind=kind,
    )
    if "DIRECTION" in entry:
        node.direction = entry["DIRECTION"]
    return node


def enumerate_hal(hal: Any) -> pb.HalIntrospectReply:
    """Walk the whole HAL graph and transcribe it into a reply.

    ``hal`` is the imported binding (None on a HAL-less host, handled by
    the caller). Takes the global HAL mutex once per getter — the slow
    poll rate and the client's visibility gate bound that cost to when
    the operator is looking (§spec:live-introspection).
    """
    getters = (
        (hal.get_info_pins, "pin"),
        (hal.get_info_signals, "signal"),
        (hal.get_info_params, "param"),
    )
    nodes = [_node(entry, kind) for getter, kind in getters for entry in getter()]
    return pb.HalIntrospectReply(type="hal_introspect", nodes=nodes)


def sample_values(hal: Any, names: Iterable[str]) -> dict[str, str]:
    """Read each pinned HAL node by name for the display-rate snapshot.

    ``hal.get_value(name)`` resolves any node — pin, signal, or parameter —
    by a linear scan of the HAL object list, so a small pinned set costs
    little per frame; the viewport-wide watcher path is the deferred
    large-N scale-up, not this (§spec:live-introspection, Full-rate value
    sampling). The value is stringified the same way the bulk enumeration
    prints it, so a pinned row and its tree counterpart agree.

    A name absent from the live graph (a stale pin, or one from a different
    machine profile) raises in the binding; it is skipped rather than
    failing the whole snapshot — one bad pin must not stall the status
    stream (§spec:bridge-daemon).
    """
    sampled: dict[str, str] = {}
    for name in names:
        try:
            sampled[name] = str(hal.get_value(name))
        except Exception:  # noqa: BLE001 — a stale name must not drop the frame.
            continue
    return sampled
