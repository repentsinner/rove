#!/usr/bin/env bash
# Dev-mode grblHAL sim: boots the grblHAL simulator in a container and
# serves it over WebSocket, the transport Rove uses for grblHAL. Rove and
# the live suites connect at ws://localhost:<port> with no machine powered.
#
# Usage: tools/grblhal-sim.sh [port]   (default port: 5711)
#
# The image builds grblHAL/Simulator at the commit pinned in
# tools/versions.yaml (sim/grblhal/Containerfile). Each run starts from the
# settings profile in sim/grblhal/settings.txt. Container runtime: podman
# by default, docker as fallback. Stop with Ctrl-C.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ci/_helpers.sh"

# 5710 is the LinuxCNC sim's port, so both sims can run side by side.
PORT="${1:-5711}"

if ! resolve_container_runtime; then
  echo "error: neither podman nor docker is available — the sim runs" >&2
  echo "in a Linux container." >&2
  exit 1
fi

echo "container runtime: $CONTAINER_RUNTIME"

step "grblHAL sim: build image"
build_grblhal_sim_image

step "grblHAL sim: boot (ws://localhost:$PORT)"
exec "$CONTAINER_RUNTIME" run --rm --init \
  --publish "127.0.0.1:$PORT:80" \
  "$GRBLHAL_SIM_IMAGE"
