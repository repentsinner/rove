"""Machine-definition extraction from the LinuxCNC INI.

The status channel carries live state but not the static machine
definition a discrete jog needs to resolve its dispatch feed — the
per-axis configured maximum velocity lives in the INI, not in
``linuxcnc.stat`` (SPEC §spec:linuxcnc-jog-control,
§spec:machine-definition-status-split). This module reads those values
through the ``linuxcnc.ini`` reader and builds the wire
``LinuxCncMachineDefinition``.

The INI path is taken from ``stat.ini_filename``, which is the
``#INCLUDE``-expanded INI, so ``[AXIS_*] MAX_VELOCITY`` and
``[TRAJ] MAX_LINEAR_VELOCITY`` resolve directly. Velocities are reported
in the INI's native machine-units/second; the client converts.

The INI is untrusted input — a path supplied by the running controller,
parsed at read time. Every failure mode (the reader raising, a missing
file, a non-numeric value) degrades to omission rather than an error:
``read_definition`` returns None when nothing could be read, and skips
individual axes whose entry is absent or unparseable.
"""

import logging
from typing import Any

from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb

_log = logging.getLogger("linuxcnc_ws.definition")

# INI sections for the three linear axes, in pose order (X, Y, Z).
_AXIS_SECTIONS = ("AXIS_X", "AXIS_Y", "AXIS_Z")
_AXIS_MAX_VELOCITY = "MAX_VELOCITY"
_TRAJ_SECTION = "TRAJ"
_TRAJ_MAX_VELOCITY = "MAX_LINEAR_VELOCITY"


def _find_float(ini: Any, section: str, key: str) -> float | None:
    """Reads one numeric INI value, or None when absent or unparseable.

    ``ini.find`` returns None for a missing section/key; a present value
    is a raw string that may not be numeric. Either case yields None.
    """
    try:
        raw = ini.find(section, key)
    except Exception:  # noqa: BLE001 — untrusted reader, never propagate.
        _log.warning("INI read failed for [%s] %s", section, key, exc_info=True)
        return None
    if raw is None:
        return None
    try:
        return float(raw)
    except (TypeError, ValueError):
        _log.warning("INI value for [%s] %s is non-numeric: %r", section, key, raw)
        return None


def read_definition(bridge: Bridge) -> pb.LinuxCncMachineDefinition | None:
    """Builds the machine definition from the INI, or None on total failure.

    Reads ``[AXIS_X/Y/Z] MAX_VELOCITY`` and ``[TRAJ] MAX_LINEAR_VELOCITY``
    from the INI named by ``stat.ini_filename``. Per-axis velocities are
    appended in pose order; an axis with no numeric entry is omitted, so
    the list may be shorter than the axis count. Returns None when the
    INI cannot be opened or carries none of the values.
    """
    ini_path = getattr(bridge.stat, "ini_filename", None)
    if not ini_path:
        return None
    try:
        ini = bridge.linuxcnc.ini(ini_path)
    except Exception:  # noqa: BLE001 — untrusted path, never propagate.
        _log.warning("could not open INI %r", ini_path, exc_info=True)
        return None

    axis_velocities: list[float] = []
    for section in _AXIS_SECTIONS:
        velocity = _find_float(ini, section, _AXIS_MAX_VELOCITY)
        if velocity is None:
            break
        axis_velocities.append(velocity)
    traj_velocity = _find_float(ini, _TRAJ_SECTION, _TRAJ_MAX_VELOCITY)

    if not axis_velocities and traj_velocity is None:
        return None
    definition = pb.LinuxCncMachineDefinition(axis_max_velocity=axis_velocities)
    if traj_velocity is not None:
        definition.traj_max_velocity = traj_velocity
    return definition
