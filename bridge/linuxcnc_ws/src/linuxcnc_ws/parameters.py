"""The interpreter's stored parameters: every work offset, G28 and G30.

``linuxcnc.stat`` carries the active work system's offset alone
(``g5x_offset``) and no stored G28 or G30 position. The interpreter keeps
them as numbered parameters, persistent ones, in the parameter file the
INI names (``[RS274NGC] PARAMETER_FILE``): 5161-5169 for G28, 5181-5189
for G30, and 5221-5390 for G54 to G59.3, ten to a system (X Y Z A B C U V
W and the XY rotation R), 20 numbers apart. LinuxCNC G-code overview,
Numbered Parameters:
https://linuxcnc.org/docs/stable/html/gcode/overview.html

The interpreter writes the file when it synchronises with task
(``Interp::synch``), not when a G10 or G30.1 runs, so the file can lag
the interpreter by every line run since the last synch. Task synchronises
before each MDI line and program run, on an abort, on a change of mode to
MDI or auto, and on e-stop and machine off. ``linuxcnc.command`` asks for
a synch directly: "On completion of this call, the VAR file on disk is
updated with live values from the interpreter" (Python Interface,
``task_plan_synch``). The read asks for one while the interpreter is idle
outside auto mode, and reads the file as last written otherwise: task
refuses the synch while a program reads and in auto mode with the
interpreter idle, where a program leaves it, and a synch while an MDI line
runs re-reads the interpreter's world model in the middle of the line. A
refused synch reaches the operator as an error. Task synchronises on the
next change of mode, which writes the file and moves the epoch.

A client learns when to read again from the epoch every status snapshot
carries. The watch advances it when anything that could change a stored
parameter shows in the status channel, and leaves it alone for the
bridge's own synch, so a client that reads on each advance comes to rest.

One watch serves every connection, so a read takes as its own only what
its synch moved. What moved before the read, a command task echoes after
the synch, and values no reply has carried each advance the epoch: the
snapshot is how the other connections learn of them.
"""

import logging
import os
from dataclasses import dataclass, field
from typing import Any

from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb
from .validate import _ini_relative

_log = logging.getLogger("linuxcnc_ws.parameters")

# Numbered parameters (LinuxCNC G-code overview, Numbered Parameters).
G28_FIRST = 5161
G30_FIRST = 5181
G54_FIRST = 5221
# Parameters between one work system's block and the next's.
SYSTEM_STRIDE = 20
# G54, G55, G56, G57, G58, G59, G59.1, G59.2, G59.3.
WORK_SYSTEMS = 9
# X Y Z A B C U V W: the stored positions' length and an offset's.
AXES = 9

# A parameter file line: a number and its value.
_WORDS_PER_LINE = 2

# The epoch is a wire uint32.
_EPOCH_MODULUS = 2**32

# Stat fields that move when a command reaches task, the machine changes
# state or mode, or the interpreter or executor runs.
_ACTIVITY_FIELDS = (
    "echo_serial_number",
    "task_state",
    "task_mode",
    "interp_state",
    "exec_state",
)


def parse_parameter_file(text: str) -> dict[int, float]:
    """Reads the interpreter's parameter file: one number and its value
    per line, separated by white space. A line of any other shape is
    skipped."""
    parameters: dict[int, float] = {}
    for line in text.splitlines():
        words = line.split()
        if len(words) != _WORDS_PER_LINE:
            continue
        try:
            parameters[int(words[0])] = float(words[1])
        except ValueError:
            continue
    return parameters


def parameter_file_path(bridge: Bridge) -> str | None:
    """The parameter file the running controller's INI names, or None
    when the INI names none."""
    ini_path = getattr(bridge.stat, "ini_filename", None)
    if not ini_path:
        return None
    return _ini_relative(bridge, ini_path, "RS274NGC", "PARAMETER_FILE")


@dataclass
class ParameterWatch:
    """Advances an epoch when the controller may have changed a stored
    parameter. One watch serves every connection, so one client's read
    is not a change to another's."""

    epoch: int = 0
    _last: tuple | None = None
    # The values of the last reply, None before the first.
    _carried: tuple | None = None
    # The INI the parameter file path was resolved from, and that path.
    _path_for: tuple[str, str | None] | None = field(default=None, repr=False)

    def observe(self, bridge: Bridge) -> int:
        """Compares the polled status with the last observed and returns
        the epoch, advanced if anything moved."""
        key = self._key(bridge)
        if self._last is not None and key != self._last:
            self.epoch = (self.epoch + 1) % _EPOCH_MODULUS
        self._last = key
        return self.epoch

    def absorb(self, bridge: Bridge, synch_serial: int) -> None:
        """Takes the polled status as observed without advancing the
        epoch, when the command task echoes is the read's own synch
        ([synch_serial]). Another command's echo is left to the next
        observation, which advances the epoch for it."""
        if getattr(bridge.stat, "echo_serial_number", None) == synch_serial:
            self._last = self._key(bridge)

    def carry(self, values: tuple) -> None:
        """Records the [values] a reply carries, and advances the epoch
        when no reply has carried them: a read that finds a change is the
        other connections' only word of it."""
        if self._carried is not None and values != self._carried:
            self.epoch = (self.epoch + 1) % _EPOCH_MODULUS
        self._carried = values

    def _key(self, bridge: Bridge) -> tuple:
        stat = bridge.stat
        return (
            *(getattr(stat, name, None) for name in _ACTIVITY_FIELDS),
            self._file_mtime(bridge),
        )

    def _file_mtime(self, bridge: Bridge) -> int | None:
        ini_path = getattr(bridge.stat, "ini_filename", "")
        if self._path_for is None or self._path_for[0] != ini_path:
            self._path_for = (ini_path, parameter_file_path(bridge))
        path = self._path_for[1]
        if path is None:
            return None
        try:
            return os.stat(path).st_mtime_ns
        except OSError:
            return None


def read_parameters(bridge: Bridge) -> pb.ParametersReply:
    """Reads every work offset and the stored G28 and G30 positions.

    Asks task to synchronise first when the interpreter is idle outside
    auto mode, so the file holds what the interpreter holds, and takes what
    that synch moved as observed. What moved before the read is observed as
    any snapshot observes it. A file that cannot be read gives a reply with
    no values.
    """
    lc: Any = bridge.linuxcnc
    watch = bridge.parameter_watch
    bridge.stat.poll()
    watch.observe(bridge)
    if (
        bridge.stat.interp_state == lc.INTERP_IDLE
        and bridge.stat.task_mode != lc.MODE_AUTO
    ):
        bridge.command.task_plan_synch()
        synch_serial = bridge.command.serial
        bridge.stat.poll()
        watch.absorb(bridge, synch_serial)

    reply = pb.ParametersReply(type="parameters", linear_units=bridge.stat.linear_units)
    path = parameter_file_path(bridge)
    if path is None:
        _log.warning("INI names no parameter file; stored parameters unread")
        return reply
    try:
        with open(path, encoding="utf-8") as handle:
            parameters = parse_parameter_file(handle.read())
    except OSError:
        _log.warning("parameter file %r unreadable", path, exc_info=True)
        return reply

    def values(first: int, count: int) -> list[float]:
        return [parameters.get(number, 0.0) for number in range(first, first + count)]

    for system in range(WORK_SYSTEMS):
        first = G54_FIRST + system * SYSTEM_STRIDE
        reply.work_offsets.append(
            pb.WorkOffsetParameters(
                offset=values(first, AXES),
                rotation=parameters.get(first + AXES, 0.0),
            )
        )
    reply.g28.extend(values(G28_FIRST, AXES))
    reply.g30.extend(values(G30_FIRST, AXES))
    watch.carry(
        (
            *((*system.offset, system.rotation) for system in reply.work_offsets),
            tuple(reply.g28),
            tuple(reply.g30),
        )
    )
    return reply
