#!/usr/bin/env bash
# DISPLAY program for sim_dev.ini (SPEC §spec:sim-development-loop). The linuxcnc launcher
# invokes this in the foreground (cwd = INI directory) once
# task/io/motion are up, passing "-ini <inifile>" — ignored here.
# Runs the bridge daemon until the container stops, so sim + daemon
# stay up for interactive development against a real binding.
#
# The dev sim routes M6 through the bridge's tool-change handshake
# (§spec:linuxcnc-display-supplant), so an M6 waits for the operator's
# confirmation as it does on a manual-change machine. sim_yyxz.hal loops
# tool-change straight back to tool-changed, because the conformance run
# shares it and has no bridge component to wire to. The bridge creates
# that component only once it starts, so the nets are replaced here.
set -euo pipefail

# Seconds to wait for the bridge's HAL component before giving up.
COMPONENT_TIMEOUT_S=30

"${CONFORMANCE_VENV:?}/bin/python" -m linuxcnc_ws \
  --host 0.0.0.0 --port "${LINUXCNC_WS_PORT:-5710}" &
daemon=$!
trap 'kill "$daemon" 2>/dev/null || true' TERM INT EXIT

deadline=$((SECONDS + COMPONENT_TIMEOUT_S))
until halcmd -s show comp rove-toolchange 2>/dev/null | grep -q rove-toolchange; do
  if [ "$SECONDS" -ge "$deadline" ] || ! kill -0 "$daemon" 2>/dev/null; then
    echo "rove-toolchange component did not appear; M6 keeps the loopback" >&2
    wait "$daemon"
    exit $?
  fi
  sleep 0.2
done

halcmd delsig tool-change-loop
halcmd net tool-change iocontrol.0.tool-change rove-toolchange.change
halcmd net tool-number iocontrol.0.tool-prep-number rove-toolchange.number
halcmd net tool-changed rove-toolchange.changed iocontrol.0.tool-changed
echo "── M6 routed through the bridge's tool-change handshake ──"

wait "$daemon"
