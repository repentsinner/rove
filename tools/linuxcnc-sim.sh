#!/usr/bin/env bash
# Dev-mode LinuxCNC sim (SPEC §spec:sim-development-loop): boots the reference-machine sim
# plus the bridge daemon in the conformance container and stays up
# with the WebSocket port published. Rove connects to a real binding
# and real protocol at ws://localhost:<port> with no machine powered.
#
# Usage: tools/linuxcnc-sim.sh [port]   (default port: 5710)
#
# Shares the conformance image and machine config with the §spec:binding-conformance CI
# job (bridge/linuxcnc_ws/conformance_ci); only the INI [DISPLAY]
# program differs (sim_dev.ini runs the daemon instead of pytest).
# Container runtime: podman by default, docker as fallback. Stop with
# Ctrl-C.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/ci/_helpers.sh"

PORT="${1:-5710}"

# Minimum podman-machine memory for the LinuxCNC realtime sim. The
# realtime task plus the bridge daemon OOM-kill the container under
# podman's ~3.8 GiB default VM (exit 137, hours into a run); 6 GiB has
# headroom. Only VM-backed podman (macOS/Windows) is sized here —
# native-Linux podman and docker use host RAM and have no machine to
# resize.
SIM_MIN_MACHINE_MIB=6144

# Raise the podman machine to SIM_MIN_MACHINE_MIB when it is under-sized,
# so the sim cannot silently OOM. A no-op for docker and for native-Linux
# podman (no machine). The raise restarts the machine once.
ensure_machine_memory() {
  [ "$CONTAINER_RUNTIME" = podman ] || return 0
  local current
  current="$(podman machine inspect --format '{{.Resources.Memory}}' 2>/dev/null)" \
    || return 0  # no machine (native Linux): nothing to size
  [ -n "$current" ] || return 0
  if [ "$current" -lt "$SIM_MIN_MACHINE_MIB" ]; then
    step "LinuxCNC sim: raising podman machine memory ${current} -> ${SIM_MIN_MACHINE_MIB} MiB (restarts the machine)"
    podman machine stop
    podman machine set --memory "$SIM_MIN_MACHINE_MIB"
    podman machine start
  fi
}

if ! resolve_container_runtime; then
  echo "error: neither podman nor docker is available — the sim runs" >&2
  echo "in a Linux container (LinuxCNC is Linux-only)." >&2
  exit 1
fi

echo "container runtime: $CONTAINER_RUNTIME"

ensure_machine_memory

step "LinuxCNC sim: build image"
build_linuxcnc_sim_image

# label=disable: on an SELinux host the container cannot read the
# bind-mounted repo under its default label, and the entrypoint fails
# with "Permission denied". Relabelling the mount (:z) would rewrite the
# labels of the developer's checkout; disabling confinement for this one
# dev container leaves the checkout untouched. It is a no-op elsewhere.
step "LinuxCNC sim: boot (dev mode, ws://localhost:$PORT)"
exec "$CONTAINER_RUNTIME" run --rm --init \
  --shm-size=512m \
  --ulimit memlock=-1:-1 \
  --security-opt label=disable \
  --volume "$PROJECT_ROOT:/repo:ro" \
  --publish "127.0.0.1:$PORT:5710" \
  "$LINUXCNC_SIM_IMAGE" \
  bash /repo/bridge/linuxcnc_ws/conformance_ci/entrypoint.sh dev
