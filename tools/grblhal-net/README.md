# grblHAL networking diagnostics

Tools for investigating a controller-side fault: on STM32F4xx + WIZnet W5500
boards, ethernet receive stops after a period of low traffic and recovers only
on a power cycle. Tracked upstream as
[grblHAL/Plugin_networking#24](https://github.com/grblHAL/Plugin_networking/issues/24).

The fault is in controller firmware, not in this application. These scripts
exist to characterise it from the host side and to answer the maintainer's
questions with measurements rather than impressions.

## Scripts

| Script | Needs hardware | Purpose |
| --- | --- | --- |
| `wedge-probe.sh` | yes | Opens one WebSocket, polls at a fixed rate, waits for receive to stop, then probes every network layer to classify the failure. |
| `enet-irq-history.sh` | no | Verifies, from published git history alone, that mainline never carried the vendor's IRQ pin-level check. |
| `mock_grblhal.py` | no | Test fixture: a fake grblHAL WebSocket endpoint that wedges on cue, so `wedge-probe.sh` can be exercised without a machine. |

## Running against a controller

```bash
tools/grblhal-net/wedge-probe.sh 10.0.0.50                  # idle-ish, 0.2 Hz
tools/grblhal-net/wedge-probe.sh 10.0.0.50 --interval 0.008 # ~125 Hz
tools/grblhal-net/wedge-probe.sh 10.0.0.50 --interval 0     # never polls
```

Run it against a machine that is powered but not cutting. It holds the
connection until receive stalls for `--silent-hold` seconds (default 30), then
probes and exits. Default give-up is 12 hours.

### Reading the result

At the stall the script probes ICMP, ARP, fresh TCP connects to HTTP, telnet
and the WebSocket port, and then opens a *new* WebSocket to try a realtime
command (`?`) followed by a line command (`$I`). That separates two faults
that look identical from a sender:

| Observation | Fault |
| --- | --- |
| ICMP fails, every fresh TCP connect fails | #24 — chip RX not serviced |
| ICMP fine, fresh connect fine, `?` answers, `$I` ignored | [#23](https://github.com/grblHAL/Plugin_networking/issues/23) — a stale session still owns `hal.stream` |

Issue #23 is a different bug with a different workaround
(`-DSOCKET_TIMEOUT=60`), so establishing which one is in play comes first.

## Testing without hardware

```bash
python3 tools/grblhal-net/mock_grblhal.py 8181 8 &   # wedge 8s after connect
tools/grblhal-net/wedge-probe.sh 127.0.0.1 --port 8181 \
    --interval 2 --silent-hold 10 --timeout 3
```

The mock speaks enough of RFC6455 and the grbl protocol to exercise the
probe: handshake, masked client frames, `?` → status report, and the
server-initiated Ping every 3s that `websocketd.c` sends when idle.

Passing `0` for the wedge delay keeps it healthy, which exercises the
no-wedge path.

## Two deliberate deviations from `tools/` convention

**No `tools/ci/_helpers.sh`, no `§spec:` citations.** Both scripts are
written to be handed to an upstream maintainer verbatim and to have their
output pasted into a public issue tracker. Sourcing repo helpers would break
them outside this checkout, and a spec citation would point into a private
repository. Keep them standalone and keep this repository's name, its
application's name, and its spec slugs out of them.

**Redaction is a feature, not decoration.** `wedge-probe.sh` takes the
controller address as an argument — never hardcode it — and its end-of-run
summary rewrites the host to `<controller>` and any MAC to `<mac>`. Check
any new output you add stays safe to paste.

## Re-testing after an upstream change

A candidate fix landed upstream in
[`d20f5b6`](https://github.com/grblHAL/Plugin_networking/commit/d20f5b6623ad4ed29b722d63f34b2a44ac4fff61)
(2026-09-06): `enet_poll()` now calls `enet_process()` unconditionally on
every systick, polling the chip at 1ms regardless of interrupts. The
maintainer describes it as a potential workaround pending confirmation.

To produce a useful before/after, pin the firmware's networking submodule to
`9967223` for the baseline run, then to `d20f5b6` or later, and use identical
`--interval` and `--silent-hold` for both. Firmware built from current
mainline already contains the workaround, so a run against it is an "after"
measurement even if it was not intended as one.
