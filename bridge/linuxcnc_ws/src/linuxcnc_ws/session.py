"""Per-connection state.

Handlers are otherwise stateless (SPEC §spec:bridge-daemon) — a reconnecting client
loses nothing. Three things are scoped to a connection:

- The machine definition is static config read once per connection and
  attached only to that connection's first snapshot, not streamed at
  liveness rate (SPEC §spec:linuxcnc-jog-control,
  §spec:machine-definition-status-split). The "already sent" flag is
  per-connection so a reconnect re-includes it on its own first
  snapshot. A live change to the definition (rare — it means the
  controller reloaded its INI) re-attaches it once.
- A home the client keyed is answered when it completes (SPEC
  §spec:homing). The answer belongs to the client that asked, and a
  closed connection has nobody to answer, so it ends with the
  connection.
- The error messages the client has had. The bridge reads the error
  channel once for every connection, and each gets the messages drained
  while it is open.
"""

import time
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any

from google.protobuf.message import Message

from . import protocol
from .bridge import Bridge
from .errors import ErrorLog
from .generated import linuxcnc_ws_pb2 as pb

# How long a finished home must show no joint homing before it is
# answered. Task can report the command done before motion's status
# shows the cycle under way; a few task cycles (10 ms each by default)
# cover that gap. The answer is late by this much at most.
HOME_SETTLE_S = 0.25


@dataclass
class _PendingHome:
    """A keyed home waiting for its completion answer."""

    request_id: str
    serial: int
    # When the command was first seen finished with no joint homing, on
    # the session's clock; None until then, and again while one homes.
    settled_since: float | None = None
    # Error texts drained while the command was pending: the controller's
    # reason when it refuses the command.
    errors: list[str] = field(default_factory=list)


@dataclass
class Session:
    """Mutable state scoped to one client connection."""

    last_definition_sent: pb.LinuxCncMachineDefinition | None = None
    clock: Callable[[], float] = time.monotonic
    # The number, in the bridge's error log, of the next message to send.
    next_error: int = 0
    _pending: list[_PendingHome] = field(default_factory=list)
    _follow_ups: list[Message] = field(default_factory=list)

    def definition_to_attach(
        self, current: pb.LinuxCncMachineDefinition | None
    ) -> pb.LinuxCncMachineDefinition | None:
        """Returns the definition to attach to the next snapshot, or None.

        Attaches on the first snapshot that carries a definition, and
        again only when the definition changes; returns None on every
        subsequent unchanged snapshot.
        """
        if current is None or current == self.last_definition_sent:
            return None
        self.last_definition_sent = current
        return current

    def take_errors(self, log: ErrorLog) -> list[pb.LinuxCncErrorMessage]:
        """Returns the messages in [log] this client has not had."""
        unread = log.since(self.next_error)
        self.next_error = log.drained
        return unread

    def expect_home_answer(self, request_id: str, serial: int) -> None:
        """Answers the home dispatched with NML [serial] once it completes."""
        self._pending.append(_PendingHome(request_id, serial))

    def settle_home_answers(
        self,
        linuxcnc: Any,
        stat: Any,
        errors: list[pb.LinuxCncErrorMessage],
    ) -> None:
        """Answers each pending home that [stat] shows complete: finished,
        with no joint homing for [HOME_SETTLE_S].

        [stat] is the polled channel the snapshot being sent was built
        from, and [errors] what that snapshot drained, so an answer never
        precedes the snapshot that shows its outcome. The answers wait in
        [take_follow_ups].

        Task runs commands in order, so an echoed serial past a command's
        means it finished. An echo of the home's own serial reports its
        status: done, still executing, or refused.
        """
        texts = [error.text for error in errors if _is_error(linuxcnc, error.kind)]
        now = self.clock()
        still_pending = []
        for pending in self._pending:
            pending.errors.extend(texts)
            answer = _answer(linuxcnc, stat, pending, now)
            if answer is None:
                still_pending.append(pending)
            else:
                self._follow_ups.append(answer)
        self._pending = still_pending

    def take_follow_ups(self) -> list[Message]:
        """Returns the answers to send after the last reply, and forgets them."""
        follow_ups, self._follow_ups = self._follow_ups, []
        return follow_ups


def open_session(
    bridge: Bridge, clock: Callable[[], float] = time.monotonic
) -> Session:
    """A session for a connection opening now, which gets the messages
    drained from here on."""
    return Session(clock=clock, next_error=bridge.error_log.drained)


def _is_error(linuxcnc: Any, kind: int) -> bool:
    return kind in (linuxcnc.NML_ERROR, linuxcnc.OPERATOR_ERROR)


def _answer(
    linuxcnc: Any, stat: Any, pending: _PendingHome, now: float
) -> Message | None:
    """The answer [stat] gives [pending], or None while it is not complete."""
    echo = stat.echo_serial_number
    if echo < pending.serial:
        return None
    if echo == pending.serial:
        if stat.state == linuxcnc.RCS_ERROR:
            detail = (
                pending.errors[-1]
                if pending.errors
                else "home: the controller refused the command"
            )
            return protocol.error_reply(
                protocol.ERROR_COMMAND_FAILED,
                detail=detail,
                request_id=pending.request_id,
            )
        if stat.state == linuxcnc.RCS_EXEC:
            return None
    if any(joint["homing"] for joint in stat.joint[: stat.joints]):
        pending.settled_since = None
        return None
    if pending.settled_since is None:
        pending.settled_since = now
    if now - pending.settled_since < HOME_SETTLE_S:
        return None
    return pb.CommandAck(
        type="command_ack",
        command="home",
        serial=pending.serial,
        request_id=pending.request_id,
        completed=True,
    )
