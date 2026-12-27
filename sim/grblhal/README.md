# grblHAL sim

A container that runs the [grblHAL simulator](https://github.com/grblHAL/Simulator)
and serves it over WebSocket, so Rove and the grblHAL live suites can reach
a grblHAL controller with no machine powered. The simulator compiles grblHAL's
own core into a Linux program, so it parses G-code, plans motion, and answers
`$` commands and status queries as the firmware does.

## Run the sim

```bash
tools/grblhal-sim.sh          # serves ws://localhost:5711
tools/grblhal-sim.sh 8081     # another port
```

The script builds the image on first use, then boots the simulator. Point Rove
at `ws://localhost:5711`. To run the live suites against it:

```bash
flutter test test/hardware test/journeys --run-skipped --concurrency=1 \
  --tags hardware --dart-define=GRBLHAL_SIM_PORT=5711
```

Each container starts from the settings profile again, so restart it to get
a fresh machine.

## Image contents

| File | Role |
| --- | --- |
| `Containerfile` | Builds `grblHAL_sim` at the commit pinned in `tools/versions.yaml` (`grblhal_sim.commit`) on Debian trixie. |
| `entrypoint.sh` | Starts the simulator on its raw telnet port, seeds settings, then runs the shim on port 80. |
| `settings.txt` | The machine profile: three axes, 285 x 175 x 39 mm travel, soft and hard limits off. |
| `seed_settings.py` | Writes the profile over the telnet port and fails the boot if the firmware refuses a setting. |
| `ws_shim.py` | Bridges WebSocket to the simulator's telnet port. |
| `patches/` | Fixes to the simulator carried until upstream takes them, applied to the pinned commit in name order. |

The shim sends controller output as text frames, as grblHAL's networking
plugin does, and forwards each client frame's payload bytes unchanged. It
serves one client at a time, and a new client replaces the old one.

## Differences from a board

- **Homing.** The simulator doesn't simulate limit switches, so a homing cycle
  seeks 1.5 times the axis travel and raises a homing alarm. The profile turns
  on manual homing with no axis in a cycle (`$22=33`, `$44`–`$46` at 0), so
  `$H` marks every axis homed at its current position without moving. Tests
  that need a real homing cycle carry the `needs-homing-switches` tag, and
  the sim's CI job excludes them.
- **Homing after a reset.** grblHAL clears a manual homing at every reset,
  and no setting keeps it, so the sim is unhomed after any restart. Leaving
  check mode is one. A machine with homing switches stays homed through a
  reset that loses no position. A tool change needs a homed machine, so the
  journeys' grblHAL target declares the difference as a sim gap, and the app
  homes the sim again before a run that follows a restart.
- **Timing.** The simulator runs in approximate real time, in 20 ms frames,
  and takes one input byte per pass of grblHAL's main loop. It ingests about
  2.6 kB/s and sends a status report at most every 20 ms, so a burst of
  queries or a streamed program queues longer than on a board. Upstream also
  tracks races between its simulated interrupts and the core thread
  (grblHAL/Simulator#28, #29), so flow-control and reset timing may differ
  from a board.
- **Realtime bytes behind a full buffer.** A board picks a realtime byte out
  of its input as it arrives. The simulator reads its input in order, so
  while its receive buffer is full a status request or a reset waits behind
  the queued lines. With lines queued behind a dwell, neither reaches it
  until the dwell is over and the queued moves have run, so a stop can't
  land in the dwell. The journey that stops a run there carries the
  `grblhal-sim-gap` tag.
- **Disconnects.** Upstream's simulator exits when it writes to a client
  that has gone away (SIGPIPE). `patches/0001-socket-drop-client-on-failed-send.patch`
  drops the client instead, as a board does. If the simulator exits anyway,
  the container stops and logs the exit status. A suite that finds no
  controller reports its tests as skipped, so check the container is still
  up when a run reports skips.
- **Silence.** The shim logs "simulator stopped answering" when a client's
  status requests go 10 seconds without a report, and
  `tools/ci/grblhal-sim-app.sh` fails the run on that line. A status request
  behind a full receive buffer waits for the queued lines, so a dwell of 10
  seconds or more with the buffer full reads as silence too.
- **Network services.** The image serves WebSocket only. The HTTP file
  listing a networked board offers isn't present; the SD card plugin serves
  an empty directory through `$F` commands.

## Bump the simulator

Set `grblhal_sim.commit` in `tools/versions.yaml` to a full commit SHA from
`grblHAL/Simulator`, then run `tools/grblhal-sim.sh`. The Simulator commit
pins the core and SD card submodules, so the one SHA fixes the firmware. If a
patch no longer applies, the build fails at the patch step. Drop a patch once
upstream carries its fix.

## Design

SPEC.md, "Simulator journeys", sets out when the sim becomes grblHAL's CI
oracle.
