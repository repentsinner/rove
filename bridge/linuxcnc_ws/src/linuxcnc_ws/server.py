"""Server: WebSocket control plane + HTTP file data-plane (SPEC
§spec:wire-protocol, §spec:linuxcnc-program-execution).

One aiohttp application serves both on a single port:

- ``GET /`` upgrades to the WebSocket control channel. Connection
  lifecycle:
  1. The bridge sends its hello unsolicited.
  2. The client's first text message must select a protocol version;
     mismatch fails the handshake loudly (error reply, then close 1002).
  3. Subsequent messages are dispatched through the stateless handler
     table — client-paced request/reply, no server push. The one reply
     that a request does not draw at once, a keyed home's completion
     answer, follows the status reply that shows it.
  Binary frames are ignored entirely. Rove probes new connections with a
  grblHAL ``0x87`` byte; discarding binary keeps this protocol free of
  grblHAL bytes.
- ``PUT /files/{name}`` stores an uploaded program (bulk bytes over HTTP,
  off the control channel) and returns a [pb.FileUploadResult] body.
"""

import asyncio
import json
import logging
import time
from collections.abc import Callable
from functools import partial

from aiohttp import WSMsgType, web
from google.protobuf import json_format
from google.protobuf.message import Message

from . import files, protocol
from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb
from .handlers import HANDLERS
from .session import open_session

_log = logging.getLogger("linuxcnc_ws.server")

_CLOSE_PROTOCOL_ERROR = 1002


def handshake_reply(message: dict) -> tuple[Message, int | None]:
    """Validates the version-select message.

    Returns ``(reply, selected_version)``; ``selected_version`` is None
    when the handshake failed and the connection must close.
    """
    if message.get("type") != "select_version":
        return (
            protocol.error_reply(
                protocol.ERROR_VERSION_NOT_SELECTED,
                detail="first message must be select_version",
                protocol_versions=protocol.PROTOCOL_VERSIONS,
            ),
            None,
        )
    try:
        request = json_format.ParseDict(
            message, pb.SelectVersion(), ignore_unknown_fields=True
        )
    except json_format.ParseError:
        # Untypeable version value; report it verbatim below.
        version: object = message.get("protocol_version")
    else:
        version = request.protocol_version
    if version not in protocol.PROTOCOL_VERSIONS:
        return (
            protocol.error_reply(
                protocol.ERROR_UNSUPPORTED_PROTOCOL_VERSION,
                detail=f"unsupported protocol version: {version!r}",
                protocol_versions=protocol.PROTOCOL_VERSIONS,
            ),
            None,
        )
    return protocol.version_selected(version), version


def _parse(raw: str) -> dict | None:
    try:
        message = json.loads(raw)
    except json.JSONDecodeError:
        return None
    return message if isinstance(message, dict) else None


class _WebSocketConnection:
    """Adapts an aiohttp [web.WebSocketResponse] to the connection
    interface [handle_connection] expects: async-iterate raw frames (str
    for text, bytes for binary), ``send(str)``, ``close(code, reason)``.

    Keeping this adapter thin lets the control-plane logic stay
    transport-agnostic and unit-testable with a scripted fake.
    """

    def __init__(self, ws: web.WebSocketResponse):
        self._ws = ws

    def __aiter__(self) -> "_WebSocketConnection":
        return self

    async def __anext__(self) -> str | bytes:
        message = await self._ws.receive()
        if message.type in (WSMsgType.TEXT, WSMsgType.BINARY):
            return message.data
        raise StopAsyncIteration  # CLOSE / CLOSING / ERROR end iteration.

    async def send(self, data: str) -> None:
        await self._ws.send_str(data)

    async def close(self, code: int = 1000, reason: str = "") -> None:
        await self._ws.close(code=code, message=reason.encode())


async def _send(connection: object, reply: Message) -> None:
    await connection.send(protocol.to_wire(reply))


async def handle_connection(
    bridge: Bridge,
    connection: object,
    clock: Callable[[], float] = time.monotonic,
) -> None:
    """Serves one WebSocket connection over the adapter interface.

    [clock] times the settle window of a home's completion answer.
    """
    await _send(connection, protocol.hello(bridge))
    session = open_session(bridge, clock=clock)
    selected_version = None
    async for raw in connection:
        if isinstance(raw, bytes):
            continue  # Binary frames (e.g. grblHAL probes) are ignored.
        message = _parse(raw)
        if message is None:
            await _send(connection, protocol.error_reply(protocol.ERROR_INVALID_JSON))
            continue
        if selected_version is None:
            reply, selected_version = handshake_reply(message)
            await _send(connection, reply)
            if selected_version is None:
                await connection.close(_CLOSE_PROTOCOL_ERROR, "handshake failed")
                return
            # The protocol handshake succeeded: a real Rove session begins.
            # Clear any stale tool-change acknowledgement latched by a prior
            # client that disconnected mid-handshake, so the next M6 prompts
            # the operator rather than auto-advancing. Gated on the handshake
            # so a bare TCP probe cannot perturb an in-flight M6
            # (§spec:linuxcnc-display-supplant).
            if bridge.tool_change is not None:
                bridge.tool_change.reset()
            continue
        handler = HANDLERS.get(message.get("type"))
        if handler is None:
            await _send(
                connection,
                protocol.error_reply(
                    protocol.ERROR_UNKNOWN_MESSAGE_TYPE,
                    detail=f"unknown message type: {message.get('type')!r}",
                ),
            )
            continue
        await _send(connection, handler(bridge, message, session))
        for follow_up in session.take_follow_ups():
            await _send(connection, follow_up)


async def _ws_route(bridge: Bridge, request: web.Request) -> web.WebSocketResponse:
    ws = web.WebSocketResponse()
    await ws.prepare(request)
    await handle_connection(bridge, _WebSocketConnection(ws))
    return ws


async def _upload_route(bridge: Bridge, request: web.Request) -> web.Response:
    """Stores a program upload, returning its [pb.FileUploadResult] (SPEC
    §spec:linuxcnc-program-execution). A rejected name or unresolvable
    program directory is a 400."""
    body = await request.read()
    # The program directory is read from the live INI path; poll so
    # stat.ini_filename is populated (as handle_status does before
    # reading stat).
    bridge.stat.poll()
    try:
        result = files.store_upload(bridge, request.match_info["name"], body)
    except files.UploadError as exc:
        return web.json_response({"error": str(exc)}, status=400)
    return web.Response(text=protocol.to_wire(result), content_type="application/json")


async def _list_route(bridge: Bridge, request: web.Request) -> web.Response:
    """Lists the controller's program directory, returning a
    [pb.FileListing] body (SPEC §spec:program-library). An unresolvable
    program directory is a 400."""
    # The program directory is read from the live INI path; poll so
    # stat.ini_filename is populated (as _upload_route does).
    bridge.stat.poll()
    try:
        listing = files.list_programs(bridge)
    except files.UploadError as exc:
        return web.json_response({"error": str(exc)}, status=400)
    return web.Response(text=protocol.to_wire(listing), content_type="application/json")


async def _fetch_route(bridge: Bridge, request: web.Request) -> web.Response:
    """Returns a program file's raw bytes (SPEC
    §spec:linuxcnc-program-execution). The body is the bytes themselves
    (``application/octet-stream``); the SHA-256 rides the
    ``X-Rove-Sha256`` response header rather than a JSON envelope, so the
    body stays the exact stored bytes a client checks byte-for-byte. An
    unsafe path is a 400, a missing file a 404."""
    bridge.stat.poll()
    try:
        body, sha256 = files.fetch_program(bridge, request.match_info["path"])
    except files.UploadError as exc:
        return web.json_response({"error": str(exc)}, status=400)
    except FileNotFoundError:
        return web.json_response({"error": "file not found"}, status=404)
    return web.Response(
        body=body,
        content_type="application/octet-stream",
        headers={"X-Rove-Sha256": sha256},
    )


def build_app(bridge: Bridge) -> web.Application:
    """The aiohttp application serving the control plane and data-plane."""
    app = web.Application()
    app.add_routes(
        [
            web.get("/", partial(_ws_route, bridge)),
            web.put("/files/{name}", partial(_upload_route, bridge)),
            # The listing route is registered before the fetch matcher so
            # GET /files lists; GET /files/<path> (any depth) fetches.
            web.get("/files", partial(_list_route, bridge)),
            web.get("/files/", partial(_list_route, bridge)),
            web.get("/files/{path:.+}", partial(_fetch_route, bridge)),
        ]
    )
    return app


async def run(bridge: Bridge, host: str, port: int) -> None:
    """Runs the server until cancelled."""
    runner = web.AppRunner(build_app(bridge))
    await runner.setup()
    site = web.TCPSite(runner, host, port)
    await site.start()
    _log.info("listening on %s:%d", host, port)
    try:
        await asyncio.get_running_loop().create_future()
    finally:
        await runner.cleanup()
