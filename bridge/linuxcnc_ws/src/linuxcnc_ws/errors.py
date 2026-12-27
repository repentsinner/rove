"""The controller's error channel, shared by every session.

The channel is destructive-read: a message read from it is gone. The
bridge reads it once for all its sessions and keeps the last messages, so
each session gets every message (SPEC §spec:bridge-daemon).
"""

from collections import deque
from dataclasses import dataclass, field
from typing import Any

from .generated import linuxcnc_ws_pb2 as pb

# How many messages the bridge keeps for sessions that have not read them.
# A session polls many times a second and an operator causes a few messages
# at a time, so only a session that stopped polling falls this far behind.
# It then gets the latest messages and misses the ones before them.
MAX_ERRORS_HELD = 256


@dataclass
class ErrorLog:
    """The last messages drained from the channel, numbered in order. One
    log serves every connection."""

    _held: deque = field(default_factory=lambda: deque(maxlen=MAX_ERRORS_HELD))
    # How many messages have been drained, which is the next one's number.
    drained: int = 0

    def drain(self, error_channel: Any) -> None:
        """Reads every queued operator and error message."""
        while (message := error_channel.poll()) is not None:
            kind, text = message
            self._held.append(pb.LinuxCncErrorMessage(kind=kind, text=text))
            self.drained += 1

    def since(self, number: int) -> list[pb.LinuxCncErrorMessage]:
        """The messages held from [number] on."""
        unread = min(self.drained - number, len(self._held))
        return list(self._held)[len(self._held) - unread :]
