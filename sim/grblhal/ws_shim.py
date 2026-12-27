"""WebSocket front end for the grblHAL simulator's raw telnet port.

Rove reaches a grblHAL controller over WebSocket, the way the networking
plugin's websocketd serves it. The simulator serves the same byte stream
on raw TCP (``grblHAL_sim -p``). This shim joins the two:

- controller output goes to the client as text frames, as websocketd sends
  it (the app reads every frame as a string);
- a client frame's payload bytes, text or binary, go to the simulator
  verbatim, so a realtime byte reaches the simulator exactly as the client
  framed it.

One client at a time, as the controller serves one stream. A new client
replaces the old one, so a reconnect after a dropped link succeeds the way
it does against a board.

The shim also watches the simulator: a client that goes on asking for status
and gets no report is logged with SILENT_MARKER, which
tools/ci/grblhal-sim-app.sh fails the run on.

Standard library only: the runtime image carries no pip packages.

Usage: python3 ws_shim.py <listen_port> <sim_host> <sim_port>
"""

import asyncio
import base64
import codecs
import hashlib
import struct
import sys
import time

WS_GUID = b"258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
OP_CONT, OP_TEXT, OP_BINARY, OP_CLOSE, OP_PING, OP_PONG = 0x0, 0x1, 0x2, 0x8, 0x9, 0xA
FIN = 0x80
MASK_BIT = 0x80
LEN_16, LEN_64 = 126, 127
MAX_HEADER_BYTES = 8192
SIM_READ_BYTES = 4096
CLOSE_NORMAL = 1000

# The realtime status requests, and the character every report starts with.
STATUS_REQUESTS = (b"?", b"\x80", b"\x87")
REPORT_START = b"<"

# How long, and over how many requests, the simulator may leave a client that
# asks for status without a report. A request behind a full receive buffer
# waits for a queued line to finish, which takes seconds. A reset discards a
# request, so one lost is no silence.
SILENT_AFTER_S = 10.0
SILENT_AFTER_REQUESTS = 5
SILENT_MARKER = "simulator stopped answering"

_active: asyncio.Task | None = None


def encode_frame(opcode: int, payload: bytes) -> bytes:
    n = len(payload)
    head = bytes([FIN | opcode])
    if n < LEN_16:
        head += bytes([n])
    elif n < 1 << 16:
        head += bytes([LEN_16]) + struct.pack(">H", n)
    else:
        head += bytes([LEN_64]) + struct.pack(">Q", n)
    return head + payload


async def read_frame(reader: asyncio.StreamReader) -> tuple[int, bytes]:
    b0, b1 = await reader.readexactly(2)
    opcode, n, masked = b0 & 0x0F, b1 & 0x7F, b1 & MASK_BIT
    if n == LEN_16:
        (n,) = struct.unpack(">H", await reader.readexactly(2))
    elif n == LEN_64:
        (n,) = struct.unpack(">Q", await reader.readexactly(8))
    mask = await reader.readexactly(4) if masked else b""
    payload = await reader.readexactly(n)
    if masked:
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    return opcode, payload


async def handshake(reader, writer) -> bool:
    head = await reader.readuntil(b"\r\n\r\n")
    if len(head) > MAX_HEADER_BYTES:
        return False
    key = None
    for line in head.split(b"\r\n")[1:]:
        name, _, value = line.partition(b":")
        if name.strip().lower() == b"sec-websocket-key":
            key = value.strip()
    if key is None:
        writer.write(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
        await writer.drain()
        return False
    accept = base64.b64encode(hashlib.sha1(key + WS_GUID).digest())
    writer.write(
        b"HTTP/1.1 101 Switching Protocols\r\n"
        b"Upgrade: websocket\r\nConnection: Upgrade\r\n"
        b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n"
    )
    await writer.drain()
    return True


class StatusWatch:
    """Logs a simulator that leaves a client's status requests unanswered."""

    def __init__(self):
        self._asked = 0
        self._since = 0.0

    def requested(self, payload: bytes) -> None:
        asked = sum(payload.count(request) for request in STATUS_REQUESTS)
        if not asked:
            return
        if not self._asked:
            self._since = time.monotonic()
        self._asked += asked
        silent = time.monotonic() - self._since
        if silent > SILENT_AFTER_S and self._asked >= SILENT_AFTER_REQUESTS:
            print(
                f"[shim] {SILENT_MARKER}: {self._asked} status requests over "
                f"{silent:.0f} s with no report",
                flush=True,
            )
            self._asked = 0

    def answered(self, data: bytes) -> None:
        if REPORT_START in data:
            self._asked = 0


async def sim_to_client(sim_reader, ws_writer, watch):
    # Text frames must carry whole UTF-8 sequences; the decoder holds a
    # sequence split across reads until its last byte arrives.
    decoder = codecs.getincrementaldecoder("utf-8")(errors="replace")
    while data := await sim_reader.read(SIM_READ_BYTES):
        watch.answered(data)
        text = decoder.decode(data)
        if text:
            ws_writer.write(encode_frame(OP_TEXT, text.encode()))
            await ws_writer.drain()


async def client_to_sim(ws_reader, ws_writer, sim_writer, watch):
    while True:
        opcode, payload = await read_frame(ws_reader)
        if opcode in (OP_TEXT, OP_BINARY, OP_CONT):
            watch.requested(payload)
            sim_writer.write(payload)
            await sim_writer.drain()
        elif opcode == OP_PING:
            ws_writer.write(encode_frame(OP_PONG, payload))
            await ws_writer.drain()
        elif opcode == OP_CLOSE:
            ws_writer.write(encode_frame(OP_CLOSE, struct.pack(">H", CLOSE_NORMAL)))
            await ws_writer.drain()
            return


async def session(ws_reader, ws_writer, sim_host, sim_port):
    sim_reader, sim_writer = await asyncio.open_connection(sim_host, sim_port)
    watch = StatusWatch()
    pumps = [
        asyncio.create_task(sim_to_client(sim_reader, ws_writer, watch)),
        asyncio.create_task(client_to_sim(ws_reader, ws_writer, sim_writer, watch)),
    ]
    try:
        await asyncio.wait(pumps, return_when=asyncio.FIRST_COMPLETED)
    finally:
        # Reached on a pump ending and on this session being replaced
        # (cancelled); either way both pumps are reaped, so neither leaves
        # an unretrieved exception behind.
        for task in pumps:
            task.cancel()
        await asyncio.gather(*pumps, return_exceptions=True)
        sim_writer.close()
        ws_writer.close()


async def on_client(ws_reader, ws_writer, sim_host, sim_port):
    global _active
    peer = ws_writer.get_extra_info("peername")
    try:
        if not await handshake(ws_reader, ws_writer):
            ws_writer.close()
            return
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, ConnectionError):
        ws_writer.close()
        return
    if _active is not None and not _active.done():
        print(f"[shim] {peer} replaces the connected client", flush=True)
        _active.cancel()
        await asyncio.gather(_active, return_exceptions=True)
    print(f"[shim] client {peer} connected", flush=True)
    _active = asyncio.current_task()
    try:
        await session(ws_reader, ws_writer, sim_host, sim_port)
    except (asyncio.IncompleteReadError, ConnectionError):
        pass
    finally:
        print(f"[shim] client {peer} disconnected", flush=True)


async def main(listen_port: int, sim_host: str, sim_port: int):
    server = await asyncio.start_server(
        lambda r, w: on_client(r, w, sim_host, sim_port), "0.0.0.0", listen_port
    )
    print(
        f"[shim] ws://0.0.0.0:{listen_port} -> tcp://{sim_host}:{sim_port}", flush=True
    )
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main(int(sys.argv[1]), sys.argv[2], int(sys.argv[3])))
