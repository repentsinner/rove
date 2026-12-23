"""Mock grblHAL websocket endpoint for testing tools/grblhal-net/wedge-probe.sh.

Speaks enough of RFC6455 + the grbl protocol to exercise the reproducer:
handshake, masked client frames, "?" -> status report, server-initiated Ping
every 3s when idle (as websocketd.c does), and an optional hard wedge that
stops all transmission after N seconds to emulate the failure.
"""
import base64, hashlib, os, socket, struct, sys, threading, time

GUID = b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8181
WEDGE_AFTER = float(sys.argv[2]) if len(sys.argv) > 2 else 0   # 0 = never


def frame(payload, opcode=0x1):
    n = len(payload)
    h = bytes([0x80 | opcode])
    if n < 126:      h += bytes([n])
    elif n < 65536:  h += bytes([126]) + struct.pack('>H', n)
    else:            h += bytes([127]) + struct.pack('>Q', n)
    return h + payload


def read_frame(sock, buf):
    def need(n):
        nonlocal buf
        while len(buf) < n:
            d = sock.recv(4096)
            if not d:
                raise ConnectionError
            buf += d
    need(2)
    b1 = buf[1]
    opcode, n, masked, off = buf[0] & 0x0f, b1 & 0x7f, b1 & 0x80, 2
    if n == 126:
        need(4); n = struct.unpack('>H', buf[2:4])[0]; off = 4
    elif n == 127:
        need(10); n = struct.unpack('>Q', buf[2:10])[0]; off = 10
    if masked:
        need(off + 4); mask = buf[off:off + 4]; off += 4
    need(off + n)
    payload = buf[off:off + n]
    if masked:
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    return opcode, payload, buf[off + n:]


def serve(conn, addr):
    buf = b''
    while b'\r\n\r\n' not in buf:
        d = conn.recv(4096)
        if not d:
            return
        buf += d
    head, _, buf = buf.partition(b'\r\n\r\n')
    key = b''
    for line in head.split(b'\r\n'):
        if line.lower().startswith(b'sec-websocket-key:'):
            key = line.split(b':', 1)[1].strip()
    accept = base64.b64encode(hashlib.sha1(key + GUID).digest())
    conn.sendall(b'HTTP/1.1 101 Switching Protocols\r\n'
                 b'Upgrade: websocket\r\nConnection: Upgrade\r\n'
                 b'Sec-WebSocket-Accept: ' + accept + b'\r\n\r\n')
    print(f'[mock] handshake ok from {addr[0]}', flush=True)

    t0 = time.monotonic()
    last_send = time.monotonic()
    wedged = False
    conn.settimeout(0.25)

    while True:
        if WEDGE_AFTER and not wedged and time.monotonic() - t0 > WEDGE_AFTER:
            wedged = True
            print(f'[mock] WEDGING now (t+{WEDGE_AFTER}s) — silent from here',
                  flush=True)

        try:
            opcode, payload, buf = read_frame(conn, buf)
            if opcode == 0x8:
                print('[mock] client closed', flush=True)
                return
            if opcode == 0xA:
                print('[mock] pong received', flush=True)
            elif opcode == 0x1 and not wedged:
                if payload.startswith(b'?'):
                    conn.sendall(frame(b'<Idle|MPos:0.000,0.000,0.000|FS:0,0>'))
                    last_send = time.monotonic()
                elif payload.startswith(b'$I'):
                    conn.sendall(frame(b'[VER:1.1f.20260906:]\r\nok'))
                    last_send = time.monotonic()
        except socket.timeout:
            pass
        except (ConnectionError, OSError):
            print('[mock] connection gone', flush=True)
            return

        # websocketd.c: ping every 3s of no outgoing traffic
        if not wedged and time.monotonic() - last_send > 3:
            conn.sendall(frame(b'Hi', opcode=0x9))
            last_send = time.monotonic()
            print('[mock] ping sent', flush=True)


srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(('127.0.0.1', PORT))
srv.listen(5)
print(f'[mock] listening on 127.0.0.1:{PORT} '
      f'(wedge_after={WEDGE_AFTER or "never"})', flush=True)
while True:
    c, a = srv.accept()
    threading.Thread(target=serve, args=(c, a), daemon=True).start()
