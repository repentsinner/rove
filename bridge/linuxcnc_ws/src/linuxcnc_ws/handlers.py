"""Request handlers.

Each handler maps one client message to one reply. Live machine state is
stateless — a reconnecting client loses nothing — but the static machine
definition is attached only to a connection's first snapshot (SPEC
§spec:linuxcnc-jog-control, §spec:machine-definition-status-split), so
handlers receive the per-connection [Session] that tracks it.
Requests are parsed into generated wire types here; the server stays a
generic router.
"""

from google.protobuf import json_format
from google.protobuf.message import Message

from . import (
    commands,
    definition,
    files,
    introspect,
    parameters,
    protocol,
    snapshot,
    validate,
)
from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb
from .session import Session, open_session

# Upper bound on pinned HAL names sampled per status frame
# (§spec:live-introspection). The operator pins a handful and the full
# viewport is ~100 rows, so 256 is generous headroom; the cap bounds the
# per-frame O(graph) `hal.get_value` cost so an over-long or malformed
# client list cannot stall the status loop. The names ride untrusted client
# input, so the bridge enforces the bound rather than trusting the count.
MAX_PINNED_SAMPLE_NAMES = 256


def handle_status(
    bridge: Bridge, message: dict, session: Session | None = None
) -> Message:
    """Full stat snapshot plus drained operator/error messages.

    The machine definition is attached only to the first snapshot of each
    connection (and again only if it changes); the session tracks what has
    been sent (SPEC §spec:linuxcnc-jog-control,
    §spec:machine-definition-status-split). With no session (a single-shot call)
    a fresh one is used, so the definition is included.
    """
    if session is None:
        session = open_session(bridge)
    bridge.stat.poll()
    bridge.error_log.drain(bridge.error)
    reply = pb.StatusSnapshot(
        type="status",
        stat=snapshot.to_stat(bridge.stat),
        errors=session.take_errors(bridge.error_log),
        parameter_epoch=bridge.parameter_watch.observe(bridge),
    )
    # A keyed home completes on the stat this snapshot carries, so its
    # answer follows the snapshot that shows the outcome (§spec:homing).
    session.settle_home_answers(bridge.linuxcnc, bridge.stat, list(reply.errors))
    # Sample the operator's pinned HAL nodes by name at display rate
    # (§spec:live-introspection, Full-rate value sampling). The names ride
    # the status request; the bridge holds no pinned-set state of its own.
    # Skipped when HAL is unavailable or nothing is pinned.
    if bridge.hal is not None:
        # The field pins `json_name = "pinned_names"`, so proto3 JSON always
        # emits snake_case — no camelCase form to hedge against. The value is
        # read raw off the untrusted client dict, so validate it is a list of
        # strings and cap its length before sampling: a non-list must not
        # crash the handler, a string must not be iterated character-by-
        # character into bogus lookups, and an over-long list must not stall
        # the status loop with unbounded O(graph) reads.
        pinned_names = message.get("pinned_names")
        if isinstance(pinned_names, list):
            names = [n for n in pinned_names if isinstance(n, str)][
                :MAX_PINNED_SAMPLE_NAMES
            ]
            if names:
                reply.sampled_values.update(introspect.sample_values(bridge.hal, names))
    attach = session.definition_to_attach(definition.read_definition(bridge))
    if attach is not None:
        reply.definition.CopyFrom(attach)
    # Surface a pending manual tool change (§spec:linuxcnc-display-supplant).
    # The handshake state is read from HAL each poll; settle releases the
    # acknowledgement once the interpreter has dropped its request.
    if bridge.tool_change is not None:
        bridge.tool_change.settle()
        if bridge.tool_change.pending:
            reply.tool_change.CopyFrom(
                pb.ToolChangeRequest(
                    pending=True,
                    tool_number=bridge.tool_change.tool_number,
                )
            )
    return reply


def handle_command(
    bridge: Bridge, message: dict, session: Session | None = None
) -> Message:
    """Non-blocking command dispatch; the ack carries the NML serial and
    echoes the request key.

    A keyed command that answers at completion (a home) is registered with
    the session, which answers it again once a snapshot shows it complete
    (§spec:homing). An unkeyed one is answered on dispatch alone, as a
    client that sends no key expects.
    """
    request_id = _request_id(message)
    if session is None:
        session = Session()
    try:
        request = json_format.ParseDict(
            message, pb.CommandRequest(), ignore_unknown_fields=True
        )
    except json_format.ParseError as exc:
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail=str(exc),
            request_id=request_id,
        )
    # The manual tool-change acknowledgement (§spec:linuxcnc-display-supplant)
    # completes the io handshake over HAL, not the NML command channel, so
    # it is handled here rather than through the COMMANDS dispatch table.
    # The ack carries no NML serial (serial 0); completion is observed when
    # the next snapshot drops the pending tool_change.
    if request.name == "tool_changed":
        if bridge.tool_change is not None:
            bridge.tool_change.acknowledge()
        return pb.CommandAck(
            type="command_ack", command=request.name, serial=0, request_id=request_id
        )
    spec = commands.COMMANDS.get(request.name)
    if spec is None:
        return protocol.error_reply(
            protocol.ERROR_UNKNOWN_COMMAND,
            detail=f"unknown command: {request.name!r}",
            request_id=request_id,
        )
    args = json_format.MessageToDict(request.args)
    try:
        serial = commands.dispatch(bridge, spec, args)
    except (KeyError, TypeError, ValueError) as exc:
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail=f"{request.name}: {exc!r}",
            request_id=request_id,
        )
    if spec.answers_at_completion and request_id:
        session.expect_home_answer(request_id, serial)
    return pb.CommandAck(
        type="command_ack",
        command=request.name,
        serial=serial,
        request_id=request_id,
    )


def _request_id(message: dict) -> str:
    """Returns the request key a client sent, empty when it sent none.

    Read raw off the untrusted client dict, so the key reaches the error
    reply for a request that does not parse. The result and the error
    both take the key from here.
    """
    request_id = message.get("request_id")
    return request_id if isinstance(request_id, str) else ""


def handle_validate(
    bridge: Bridge, message: dict, session: Session | None = None
) -> Message:
    """Validate a resident program through the controller's RS274
    interpreter; the reply carries the result (SPEC
    §spec:controller-interpreter-validation).

    The program path is read from the live INI, so poll first (as the
    file data-plane does) to populate ``stat.ini_filename``. An unsafe
    path, unresolvable program directory, or missing file is an invalid-
    args error. The result and every error carry the request's
    ``request_id`` back, so the client matches the reply to the request
    it is waiting on.
    """
    request_id = _request_id(message)
    try:
        request = json_format.ParseDict(
            message, pb.ValidateRequest(), ignore_unknown_fields=True
        )
    except json_format.ParseError as exc:
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail=str(exc),
            request_id=request_id,
        )
    if not request.path:
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail="validate requires a path",
            request_id=request_id,
        )
    bridge.stat.poll()
    try:
        result = validate.validate_program(bridge, request.path)
    except files.UploadError as exc:
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail=str(exc),
            request_id=request_id,
        )
    result.request_id = request_id
    return result


def handle_hal_introspect(
    bridge: Bridge, message: dict, session: Session | None = None
) -> Message:
    """One bulk HAL enumeration: the whole pin/signal/param graph (SPEC
    §spec:live-introspection).

    A request/reply, not a non-blocking dispatch — the bridge walks HAL
    and replies with the transcribed graph. When no `hal` binding is
    attached (a sim or HAL-less host) the reply is empty rather than an
    error: the bridge serves on and the Pins & Signals section renders
    empty. The client polls this at a slow rate and only while the
    section is visible, bounding the per-walk HAL-mutex cost to a
    cooperating client.

    A binding fault or a malformed enumeration entry is reported as an
    error reply, not an uncaught exception: every other handler guards its
    own faults so a single bad request cannot drop the connection.
    """
    if bridge.hal is None:
        return pb.HalIntrospectReply(type="hal_introspect")
    try:
        return introspect.enumerate_hal(bridge.hal)
    except Exception as exc:  # noqa: BLE001 — HAL C binding fault, never drop the connection.
        return protocol.error_reply(
            protocol.ERROR_INVALID_COMMAND_ARGS,
            detail=f"hal_introspect failed: {exc!r}",
        )


def handle_parameters(
    bridge: Bridge, message: dict, session: Session | None = None
) -> Message:
    """Every work offset and the stored G28 and G30 positions, read from
    the interpreter's parameter file (SPEC §spec:linuxcnc-backend).

    A request/reply: the bridge asks task to synchronise the interpreter
    when it is idle, then reads the file. A file that cannot be read gives
    a reply with no values rather than an error, so the client takes the
    request as answered.
    """
    return parameters.read_parameters(bridge)


HANDLERS = {
    "status": handle_status,
    "command": handle_command,
    "validate": handle_validate,
    "hal_introspect": handle_hal_introspect,
    "parameters": handle_parameters,
}
