"""Connection lifecycle: unsolicited hello, version handshake, binary
frames ignored (SPEC §spec:wire-protocol)."""

import asyncio
import hashlib
import json

from aiohttp.test_utils import TestClient, TestServer

from linuxcnc_ws.server import build_app, handle_connection
from linuxcnc_ws.tool_change import ToolChange

from .fakes import FakeHalComponent, FakeLinuxCnc


class FakeConnection:
    """Scripted WebSocket connection: yields queued frames, records sends."""

    def __init__(self, incoming=()):
        self._incoming = list(incoming)
        self.sent = []
        self.closed = None

    def __aiter__(self):
        return self

    async def __anext__(self):
        if self.closed is not None or not self._incoming:
            raise StopAsyncIteration
        return self._incoming.pop(0)

    async def send(self, data):
        self.sent.append(json.loads(data))

    async def close(self, code=1000, reason=""):
        self.closed = (code, reason)


SELECT_V1 = json.dumps({"type": "select_version", "protocol_version": 1})
STATUS = json.dumps({"type": "status"})


def serve(bridge, *incoming):
    connection = FakeConnection(incoming)
    asyncio.run(handle_connection(bridge, connection))
    return connection


def test_hello_is_sent_unsolicited(make_bridge):
    connection = serve(make_bridge())

    assert connection.sent == [
        {
            "type": "hello",
            "server": "linuxcnc-ws",
            "server_version": "0.1.0",
            "linuxcnc_version": "2.9.8",
            "protocol_versions": [1],
        }
    ]


def test_handshake_clears_a_stale_tool_change_latch(make_bridge):
    # A prior client left changed=1 latched (disconnected after
    # acknowledge but before settle). Completing the version handshake
    # resets it so a pending M6 (change=1) still reads as pending,
    # prompting the operator instead of auto-advancing
    # (§spec:linuxcnc-display-supplant).
    comp = FakeHalComponent(change=1, number=5, changed=1)
    bridge = make_bridge(tool_change=ToolChange(comp))

    serve(bridge, SELECT_V1)

    assert comp["changed"] == 0
    assert bridge.tool_change.pending is True


def test_pre_handshake_connect_leaves_the_tool_change_latch_intact(make_bridge):
    # A bare connect that never completes the handshake must not perturb
    # an in-flight M6 — only an established Rove session resets the latch.
    comp = FakeHalComponent(change=1, number=5, changed=1)
    bridge = make_bridge(tool_change=ToolChange(comp))

    serve(bridge)  # hello sent, no version selected

    assert comp["changed"] == 1


def test_version_select_is_acknowledged(make_bridge):
    connection = serve(make_bridge(), SELECT_V1)

    assert connection.sent[1] == {"type": "version_selected", "protocol_version": 1}
    assert connection.closed is None


def test_unsupported_version_fails_handshake_loudly(make_bridge):
    connection = serve(
        make_bridge(),
        json.dumps({"type": "select_version", "protocol_version": 99}),
        STATUS,  # Never processed: the connection closes first.
    )

    reply = connection.sent[1]
    assert reply["type"] == "error"
    assert reply["error"] == "unsupported_protocol_version"
    assert reply["protocol_versions"] == [1]
    assert connection.closed[0] == 1002
    assert len(connection.sent) == 2


def test_first_message_must_select_version(make_bridge):
    connection = serve(make_bridge(), STATUS)

    reply = connection.sent[1]
    assert reply["type"] == "error"
    assert reply["error"] == "version_not_selected"
    assert connection.closed[0] == 1002


def test_binary_frames_are_ignored(make_bridge):
    # Rove probes new connections with grblHAL's 0x87 complete-report
    # request; the bridge must discard it silently, never answer it.
    connection = serve(make_bridge(), b"\x87", SELECT_V1, b"\x18", STATUS)

    types = [reply["type"] for reply in connection.sent]
    assert types == ["hello", "version_selected", "status"]
    assert connection.closed is None


def test_status_round_trip_after_handshake(make_bridge):
    connection = serve(make_bridge(), SELECT_V1, STATUS)

    reply = connection.sent[2]
    assert reply["type"] == "status"
    assert reply["stat"]["task_state"] == 4  # STATE_ON
    assert reply["errors"] == []


def test_invalid_json_gets_error_reply_and_connection_survives(make_bridge):
    connection = serve(make_bridge(), "{not json", SELECT_V1, STATUS)

    types = [reply["type"] for reply in connection.sent]
    assert types == ["hello", "error", "version_selected", "status"]
    assert connection.sent[1]["error"] == "invalid_json"


def test_unknown_message_type_gets_error_reply(make_bridge):
    connection = serve(make_bridge(), SELECT_V1, json.dumps({"type": "subscribe"}))

    reply = connection.sent[2]
    assert reply["type"] == "error"
    assert reply["error"] == "unknown_message_type"
    assert connection.closed is None


# ── HTTP file data-plane routes ────────────────────────────────────


def _files_bridge(make_bridge, prefix):
    return make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values={("DISPLAY", "PROGRAM_PREFIX"): str(prefix)}),
    )


async def _serve(bridge, run):
    async with TestClient(TestServer(build_app(bridge))) as client:
        return await run(client)


def test_get_files_lists_tree(make_bridge, tmp_path):
    bridge = _files_bridge(make_bridge, tmp_path)
    (tmp_path / "rove").mkdir()
    (tmp_path / "rove" / "job.ngc").write_bytes(b"G0\n")

    async def run(client):
        resp = await client.get("/files")
        return resp.status, resp.content_type, await resp.json()

    status, content_type, body = asyncio.run(_serve(bridge, run))
    assert status == 200
    assert content_type == "application/json"
    assert body["type"] == "file_listing"
    paths = {e["path"] for e in body["entries"]}
    assert "rove/job.ngc" in paths


def test_get_files_fetch_returns_bytes_and_checksum_header(make_bridge, tmp_path):
    bridge = _files_bridge(make_bridge, tmp_path)
    body = b"G0 X10 Y10\nM2\n"
    (tmp_path / "rove").mkdir()
    (tmp_path / "rove" / "job.ngc").write_bytes(body)

    async def run(client):
        resp = await client.get("/files/rove/job.ngc")
        return resp.status, resp.content_type, resp.headers, await resp.read()

    status, content_type, headers, data = asyncio.run(_serve(bridge, run))
    assert status == 200
    assert content_type == "application/octet-stream"
    assert data == body
    assert headers["X-Rove-Sha256"] == hashlib.sha256(body).hexdigest()


def test_get_files_fetch_missing_is_404(make_bridge, tmp_path):
    bridge = _files_bridge(make_bridge, tmp_path)

    async def run(client):
        resp = await client.get("/files/rove/missing.ngc")
        return resp.status

    assert asyncio.run(_serve(bridge, run)) == 404


def test_get_files_fetch_traversal_is_400(make_bridge, tmp_path):
    bridge = _files_bridge(make_bridge, tmp_path)

    async def run(client):
        # `..%2f` is one URL segment, so aiohttp's router does not collapse
        # it: the literal `../escape` reaches the handler, which the
        # realpath containment check rejects.
        resp = await client.get("/files/..%2fescape.ngc")
        return resp.status

    assert asyncio.run(_serve(bridge, run)) == 400
