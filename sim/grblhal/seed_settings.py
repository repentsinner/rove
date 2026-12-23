"""Writes a settings profile into a booted grblHAL simulator.

Connects to the simulator's telnet port, waits for it to answer, sends each
$ setting from the profile and requires `ok` for every one, then soft-resets
so settings read at startup take effect. Exits non-zero on any refusal, so
a profile that no longer matches the firmware fails the boot.

Usage: python3 seed_settings.py <host> <port> <profile>
"""

import socket
import sys
import time

CONNECT_DEADLINE_S = 10.0
REPLY_TIMEOUT_S = 5.0
SOFT_RESET = b"\x18"
STATUS_QUERY = b"?"


def read_line(sock: socket.socket, buf: bytearray, deadline: float) -> str:
    while b"\n" not in buf:
        sock.settimeout(max(deadline - time.monotonic(), 0.01))
        data = sock.recv(4096)
        if not data:
            raise ConnectionError("simulator closed the connection")
        buf.extend(data)
    line, _, rest = bytes(buf).partition(b"\n")
    buf[:] = rest
    return line.decode(errors="replace").strip()


def wait_for(sock, buf, predicate, timeout_s=REPLY_TIMEOUT_S) -> str:
    deadline = time.monotonic() + timeout_s
    while True:
        line = read_line(sock, buf, deadline)
        if predicate(line):
            return line


def connect(host: str, port: int) -> socket.socket:
    deadline = time.monotonic() + CONNECT_DEADLINE_S
    while True:
        try:
            return socket.create_connection((host, port), timeout=1.0)
        except OSError:
            if time.monotonic() > deadline:
                raise
            time.sleep(0.1)


def main(host: str, port: int, profile: str) -> int:
    with open(profile, encoding="utf-8") as lines:
        settings = [
            line.strip()
            for line in lines
            if line.strip() and not line.lstrip().startswith("#")
        ]
    sock = connect(host, port)
    buf = bytearray()
    sock.sendall(STATUS_QUERY)
    wait_for(sock, buf, lambda line: line.startswith("<"))
    for setting in settings:
        sock.sendall(setting.encode() + b"\n")
        reply = wait_for(
            sock, buf, lambda line: line == "ok" or line.startswith("error")
        )
        if reply != "ok":
            print(f"seed: {setting} refused: {reply}", file=sys.stderr)
            return 1
    sock.sendall(SOFT_RESET)
    wait_for(sock, buf, lambda line: line.startswith("GrblHAL"))
    sock.close()
    print(f"seed: wrote {len(settings)} settings", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], int(sys.argv[2]), sys.argv[3]))
