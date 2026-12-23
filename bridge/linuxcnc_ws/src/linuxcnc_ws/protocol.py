"""Wire-protocol message builders and serialization (server → client).

Protocol version 1, ProtoJSON text frames over WebSocket. The wire
contract is the protobuf schema (``proto/linuxcnc_ws.proto``); the
message types here are generated from it by ``buf generate``
(SPEC §spec:wire-protocol).
"""

from google.protobuf import json_format
from google.protobuf.message import Message

from . import __version__
from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb

PROTOCOL_VERSIONS = [1]
SERVER_NAME = "linuxcnc-ws"

# Error codes carried in error replies.
ERROR_INVALID_JSON = "invalid_json"
ERROR_UNKNOWN_MESSAGE_TYPE = "unknown_message_type"
ERROR_UNKNOWN_COMMAND = "unknown_command"
ERROR_INVALID_COMMAND_ARGS = "invalid_command_args"
ERROR_VERSION_NOT_SELECTED = "version_not_selected"
ERROR_UNSUPPORTED_PROTOCOL_VERSION = "unsupported_protocol_version"
# A dispatched command the controller refused (RCS_ERROR), answered at
# completion to a keyed request.
ERROR_COMMAND_FAILED = "command_failed"


def to_wire(message: Message) -> str:
    """Serializes one reply to its ProtoJSON wire frame.

    No-presence fields are always printed, so zero-valued stat fields
    and empty lists appear explicitly on the wire; ``optional`` fields
    stay omitted when unset (wire conventions, proto/linuxcnc_ws.proto).
    """
    return json_format.MessageToJson(
        message, always_print_fields_with_no_presence=True, indent=None
    )


def hello(bridge: Bridge) -> pb.BridgeHello:
    """The unsolicited identification message sent on connect."""
    return pb.BridgeHello(
        type="hello",
        server=SERVER_NAME,
        server_version=__version__,
        linuxcnc_version=bridge.linuxcnc.version,
        protocol_versions=PROTOCOL_VERSIONS,
    )


def version_selected(version: int) -> pb.VersionSelected:
    """Acknowledges the client's protocol version selection."""
    return pb.VersionSelected(type="version_selected", protocol_version=version)


def error_reply(
    error: str,
    detail: str | None = None,
    protocol_versions: list[int] | None = None,
    request_id: str = "",
) -> pb.BridgeError:
    """An error reply; ``protocol_versions`` is attached to handshake
    failures, and ``request_id`` to the error that answers a keyed
    request."""
    reply = pb.BridgeError(type="error", error=error)
    if detail is not None:
        reply.detail = detail
    if protocol_versions is not None:
        reply.protocol_versions.extend(protocol_versions)
    reply.request_id = request_id
    return reply
