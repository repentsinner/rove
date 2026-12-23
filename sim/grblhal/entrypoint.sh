#!/bin/bash
# Boots the grblHAL simulator, seeds its settings, then serves it over
# WebSocket on port 80 (ws_shim.py). The settings live in EEPROM.DAT in the
# scratch working directory, so they last for the container's lifetime and
# a fresh container starts from the profile again.
#
# The container stops when either process exits, and logs which one and
# its status. A shim left serving a dead simulator would accept clients and
# never answer them.
set -euo pipefail

SIM_PORT=23
WS_PORT=80
WORK_DIR="$(mktemp -d)"
cd "$WORK_DIR"
mkdir -p sdcard

# -t 1 runs in real time, so a run takes as long as it would on a machine.
# Step and block output go to /dev/null; they are debugging aids that would
# otherwise flood the log.
/opt/grblhal/grblHAL_sim -n -t 1 -p "$SIM_PORT" -d "$WORK_DIR/sdcard" \
  -s /dev/null -b /dev/null &
sim_pid=$!

python3 /opt/grblhal/seed_settings.py 127.0.0.1 "$SIM_PORT" /opt/grblhal/settings.txt

python3 /opt/grblhal/ws_shim.py "$WS_PORT" 127.0.0.1 "$SIM_PORT" &
shim_pid=$!

trap 'kill "$sim_pid" "$shim_pid" 2>/dev/null' EXIT
trap 'exit 0' INT TERM

status=0
wait -n -p exited "$sim_pid" "$shim_pid" || status=$?
if [ "$exited" = "$sim_pid" ]; then
  echo "grblhal-sim: simulator exited, status $status" >&2
else
  echo "grblhal-sim: shim exited, status $status" >&2
fi
exit "$status"
