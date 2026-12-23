#!/usr/bin/env bash
# Minimal reproducer for "W5500 stops receiving after a period of low traffic".
# grblHAL/Plugin_networking issue #24.
#
# Opens one WebSocket to a grblHAL controller, polls at a fixed, configurable
# rate, and waits for receive to stop. When it does, it immediately probes the
# controller at every network layer to establish HOW dead it is, which
# separates two failure modes that both end in a power cycle:
#
#   issue #24  chip RX wedged  -> ICMP and fresh TCP connects all fail
#   issue #23  stale session   -> ICMP fine, fresh connects fine, "?" answers
#                                 on a new socket, but "$$" is ignored
#
# Dependencies: bash, python3 (stdlib only), ping. No pip installs, no sender.
#
# Usage:
#   tools/grblhal-net/wedge-probe.sh <host> [--port N] [--interval S]
#       [--silent-hold S] [--timeout S] [--max-hours H] [--log FILE]
#
#   --interval      seconds between "?" status polls        (default 5)
#   --silent-hold   seconds of no RX before declaring wedge (default 30)
#   --timeout       seconds before an idle probe gives up   (default 5)
#   --max-hours     stop if no wedge by then                (default 12)
#
# Examples:
#   tools/grblhal-net/wedge-probe.sh 10.0.0.50                  # low traffic, 0.2 Hz
#   tools/grblhal-net/wedge-probe.sh 10.0.0.50 --interval 0.008 # ~125 Hz, as a busy sender
#   tools/grblhal-net/wedge-probe.sh 10.0.0.50 --interval 0     # fully idle; never polls
#
# The end-of-run summary is written with the host address replaced by
# <controller> and any MAC replaced by <mac>, so it is safe to paste publicly.

set -euo pipefail

HOST=${1:-}; shift || true
PORT=81; INTERVAL=5; SILENT_HOLD=30; TIMEOUT=5; MAX_HOURS=12
LOG="wedge-probe-$(date +%Y%m%d-%H%M%S).log"

while [ $# -gt 0 ]; do
    case $1 in
        --port)        PORT=$2;        shift 2;;
        --interval)    INTERVAL=$2;    shift 2;;
        --silent-hold) SILENT_HOLD=$2; shift 2;;
        --timeout)     TIMEOUT=$2;     shift 2;;
        --max-hours)   MAX_HOURS=$2;   shift 2;;
        --log)         LOG=$2;         shift 2;;
        *) printf 'unknown option: %s\n' "$1" >&2; exit 2;;
    esac
done

if [ -z "$HOST" ]; then
    sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
fi
command -v python3 >/dev/null || { echo "python3 required" >&2; exit 1; }

printf 'logging to %s\n\n' "$LOG"

HOST="$HOST" PORT="$PORT" INTERVAL="$INTERVAL" SILENT_HOLD="$SILENT_HOLD" \
TIMEOUT="$TIMEOUT" MAX_HOURS="$MAX_HOURS" \
python3 - <<'PY' 2>&1 | tee "$LOG"
import base64, os, re, socket, struct, subprocess, sys, time

HOST        = os.environ['HOST']
PORT        = int(os.environ['PORT'])
INTERVAL    = float(os.environ['INTERVAL'])
SILENT_HOLD = float(os.environ['SILENT_HOLD'])
TIMEOUT     = float(os.environ['TIMEOUT'])
MAX_SECONDS = float(os.environ['MAX_HOURS']) * 3600

T0 = time.monotonic()

def log(tag, msg=''):
    t = time.monotonic() - T0
    print(f'[{t:9.3f}] {tag:<9} {msg}', flush=True)

def redact(s):
    s = s.replace(HOST, '<controller>')
    return re.sub(r'(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b', '<mac>', s)

# --- minimal RFC6455 client -------------------------------------------------
# No Sec-WebSocket-Protocol header: grblHAL switches to binary frames only for
# the "arduino"/"webui" subprotocols, so omitting it keeps the stream as text.

class WS:
    def __init__(self, host, port, timeout):
        self.sock = socket.create_connection((host, port), timeout)
        self.sock.settimeout(timeout)
        self.buf = b''
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall(
            f'GET / HTTP/1.1\r\nHost: {host}:{port}\r\n'
            f'Upgrade: websocket\r\nConnection: Upgrade\r\n'
            f'Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n'
            .encode())
        while b'\r\n\r\n' not in self.buf:
            d = self.sock.recv(4096)
            if not d:
                raise ConnectionError('closed during handshake')
            self.buf += d
        head, _, self.buf = self.buf.partition(b'\r\n\r\n')
        if b'101' not in head.split(b'\r\n')[0]:
            raise ConnectionError(f'handshake refused: {head.splitlines()[0]!r}')

    def send(self, data, opcode=0x1):
        n, mask = len(data), os.urandom(4)
        hdr = bytes([0x80 | opcode])
        if   n < 126:  hdr += bytes([0x80 | n])
        elif n < 65536:hdr += bytes([0x80 | 126]) + struct.pack('>H', n)
        else:          hdr += bytes([0x80 | 127]) + struct.pack('>Q', n)
        self.sock.sendall(hdr + mask +
                          bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def _need(self, n):
        while len(self.buf) < n:
            d = self.sock.recv(4096)
            if not d:
                raise ConnectionError('closed by peer')
            self.buf += d

    def recv(self):
        """One frame -> (opcode, payload). Answers Ping so the session lives:
        grblHAL closes after 3 unanswered pings (~9 s)."""
        self._need(2)
        b0, b1 = self.buf[0], self.buf[1]
        opcode, n, off = b0 & 0x0f, b1 & 0x7f, 2
        if n == 126:
            self._need(4); n = struct.unpack('>H', self.buf[2:4])[0]; off = 4
        elif n == 127:
            self._need(10); n = struct.unpack('>Q', self.buf[2:10])[0]; off = 10
        self._need(off + n)
        payload, self.buf = self.buf[off:off + n], self.buf[off + n:]
        if opcode == 0x9:                      # Ping -> Pong
            self.send(payload, opcode=0xA)
        elif opcode == 0x8:
            raise ConnectionError('server sent Close')
        return opcode, payload

    def close(self):
        try: self.sock.close()
        except OSError: pass

# --- layer probes -----------------------------------------------------------

def probe_icmp():
    r = subprocess.run(['ping', '-c', '2', '-W', '2', HOST],
                       capture_output=True, text=True)
    return r.returncode == 0, (r.stdout.strip().splitlines() or [''])[-1]

def probe_tcp(port):
    t = time.monotonic()
    try:
        socket.create_connection((HOST, port), TIMEOUT).close()
        return True, f'connected in {time.monotonic()-t:.3f}s'
    except OSError as e:
        return False, f'{type(e).__name__}: {e}'

def probe_arp():
    r = subprocess.run(['ip', 'neigh', 'show', HOST],
                       capture_output=True, text=True)
    out = r.stdout.strip() or '(no entry)'
    return ('REACHABLE' in out or 'STALE' in out), redact(out)

def probe_fresh_session():
    """The #24 vs #23 discriminator: on a brand-new socket, does the controller
    answer a realtime '?' and then a line command '$I'?"""
    try:
        ws = WS(HOST, PORT, TIMEOUT)
    except Exception as e:
        return False, False, f'{type(e).__name__}: {e}'
    rt = line = False
    try:
        ws.send(b'?')
        deadline = time.monotonic() + TIMEOUT
        while time.monotonic() < deadline:
            op, p = ws.recv()
            if op == 0x1 and b'<' in p:
                rt = True
                break
        ws.send(b'$I\n')
        deadline = time.monotonic() + TIMEOUT
        while time.monotonic() < deadline:
            op, p = ws.recv()
            if op == 0x1 and (b'[VER:' in p or b'ok' in p):
                line = True
                break
    except Exception as e:
        return rt, line, f'{type(e).__name__}: {e}'
    finally:
        ws.close()
    return rt, line, 'ok'

def run_probes():
    log('PROBE', 'receive stalled — probing every layer')
    icmp, icmp_d = probe_icmp();            log('  icmp',   f'{"UP" if icmp else "DOWN"}  {icmp_d}')
    arp,  arp_d  = probe_arp();             log('  arp',    arp_d)
    tcp = {}
    for name, p in (('http', 80), ('telnet', 23), ('websocket', PORT)):
        ok, d = probe_tcp(p); tcp[name] = ok
        log(f'  tcp/{p}', f'{"OPEN" if ok else "REFUSED"}  {d}')
    rt, line, d = probe_fresh_session()
    log('  session', f'new socket: realtime={"yes" if rt else "no"} '
                     f'line-command={"yes" if line else "no"}  ({d})')

    log('VERDICT')
    if not icmp and not any(tcp.values()):
        log('', 'dead at every layer: ICMP and all fresh TCP connects fail.')
        log('', 'Consistent with issue #24 (chip RX not serviced).')
    elif icmp and any(tcp.values()) and rt and not line:
        log('', 'reachable; realtime answers but line commands do not.')
        log('', 'That is issue #23 (stale session owns hal.stream), NOT #24.')
    elif icmp and not any(tcp.values()):
        log('', 'ICMP up but no TCP accepts — stack up, sockets not serviced.')
    else:
        log('', 'mixed result; see the layer lines above.')

# --- main -------------------------------------------------------------------

log('START', f'host=<controller>:{PORT} interval={INTERVAL}s '
             f'silent_hold={SILENT_HOLD}s max={MAX_SECONDS/3600:.1f}h')
log('NOTE', 'a fully idle link is not RX-silent: grblHAL pings every 3s and '
            'this client pongs, so RX traffic continues either way.')

try:
    ws = WS(HOST, PORT, TIMEOUT)
except Exception as e:
    log('FATAL', f'could not connect: {type(e).__name__}: {e}')
    sys.exit(1)
log('OPEN', 'websocket established')

ws.sock.settimeout(1.0)
last_rx = last_tx = time.monotonic()
rx_frames = rx_status = tx_polls = 0
states = {}

try:
    while True:
        now = time.monotonic()

        if now - T0 > MAX_SECONDS:
            log('END', f'no wedge within {MAX_SECONDS/3600:.1f}h — '
                       f'rx_frames={rx_frames} status={rx_status} tx={tx_polls}')
            break

        if INTERVAL > 0 and now - last_tx >= INTERVAL:
            try:
                ws.send(b'?')
                tx_polls += 1
                last_tx = now
            except OSError as e:
                log('TX-FAIL', f'{type(e).__name__}: {e}')
                run_probes()
                break

        try:
            op, payload = ws.recv()
            rx_frames += 1
            last_rx = time.monotonic()
            if op == 0x1 and payload.startswith(b'<'):
                rx_status += 1
                st = payload[1:].split(b'|')[0].decode('ascii', 'replace')
                states[st] = states.get(st, 0) + 1
                if rx_status % 50 == 1:
                    log('RX', f'status #{rx_status} state={st}')
        except socket.timeout:
            pass
        except (ConnectionError, OSError) as e:
            log('RX-FAIL', f'{type(e).__name__}: {e}')
            run_probes()
            break

        silent = time.monotonic() - last_rx
        if silent >= SILENT_HOLD:
            log('WEDGE', f'no frame for {silent:.1f}s after '
                         f'{(last_rx-T0)/60:.1f} min of traffic')
            log('', f'rx_frames={rx_frames} status={rx_status} tx={tx_polls}')
            log('', f'controller states seen: {states or "none"}')
            run_probes()
            break
except KeyboardInterrupt:
    log('ABORT', f'interrupted after {(time.monotonic()-T0)/60:.1f} min; '
                 f'rx_frames={rx_frames} status={rx_status} tx={tx_polls}')
finally:
    ws.close()

log('SUMMARY', 'lines below are redacted and safe to paste into the issue')
print(f"""
  poll interval    : {INTERVAL} s ({'idle, no polling' if INTERVAL==0 else f'{1/INTERVAL:.3f} Hz'})
  silent threshold : {SILENT_HOLD} s
  ran for          : {(time.monotonic()-T0)/60:.1f} min
  frames received  : {rx_frames} ({rx_status} status reports)
  polls sent       : {tx_polls}
  states seen      : {states or 'none'}
""", flush=True)
PY
