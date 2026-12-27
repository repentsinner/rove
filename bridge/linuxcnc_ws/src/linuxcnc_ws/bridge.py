"""Handles to the LinuxCNC Python binding.

The ``linuxcnc`` module is only importable on a machine running LinuxCNC,
so every consumer receives these handles by injection. Tests substitute
fakes; ``__main__`` wires the real module.
"""

from dataclasses import dataclass, field
from typing import Any

from .errors import ErrorLog


def _new_parameter_watch() -> Any:
    # Imported here: the watch reads the INI through modules that import
    # this one.
    from .parameters import ParameterWatch

    return ParameterWatch()


@dataclass(frozen=True)
class Bridge:
    """Channel handles from the ``linuxcnc`` Python binding.

    Attributes:
        linuxcnc: the imported module itself (constants such as
            ``STATE_ESTOP`` and the ``version`` string).
        stat: a ``linuxcnc.stat()`` status channel.
        command: a ``linuxcnc.command()`` command channel.
        error: a ``linuxcnc.error_channel()`` error channel.
        tool_change: the manual tool-change HAL handshake
            (§spec:linuxcnc-display-supplant), or None when no HAL
            component is configured. When None the io handshake is the
            host's own concern (e.g. a sim loopback), and the bridge
            surfaces no pending change.
        hal: the imported ``hal`` module, used for live introspection's
            bulk enumeration (§spec:live-introspection), or None when HAL
            is unavailable. When None a `hal_introspect` request replies
            empty rather than failing — the bridge serves on.
        parameter_watch: the epoch that tells clients when the stored
            parameters may have changed (``parameters.ParameterWatch``).
            One per bridge, so every connection shares it.
        error_log: what the error channel has reported
            (``errors.ErrorLog``). One per bridge, so every connection
            gets each message.
    """

    linuxcnc: Any
    stat: Any
    command: Any
    error: Any
    tool_change: Any = None
    hal: Any = None
    parameter_watch: Any = field(default_factory=_new_parameter_watch)
    error_log: ErrorLog = field(default_factory=ErrorLog)
