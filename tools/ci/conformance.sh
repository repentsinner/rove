#!/usr/bin/env bash
# CI subscript: LinuxCNC binding conformance (SPEC §spec:binding-conformance).
# Can run standalone for debugging: bash tools/ci/conformance.sh
#
# Boots a pinned LinuxCNC (uspace, headless sim) in a Linux
# container, then:
#   1. introspects the live `linuxcnc.stat` surface against the wire
#      schema and runs the daemon's transcription against it
#      (conformance_ci/test_surface.py);
#   2. runs the daemon against the sim and exercises the protocol
#      round-trip over a real WebSocket
#      (conformance_ci/test_round_trip.py).
#
# Container runtime: podman by default, docker as fallback
# (SPEC §spec:sim-development-loop — resolve_container_runtime in _helpers.sh).
#
# Local/CI parity carve-out: LinuxCNC runs only on Linux, so this is
# the one check that cannot run natively on macOS. Encapsulating the
# whole job in a container keeps it runnable on any machine with a
# container runtime — identical to the GitHub Actions
# linuxcnc-conformance job. When no runtime is available the check is
# SKIPPED with a loud notice (below), never silently; the GHA job
# remains the enforcement point.
#
# The LinuxCNC version pin lives in tools/versions.yaml (single
# source of truth); the linuxcnc.org bookworm package carries Debian
# epoch 1, so the apt pin is "1:<version>".
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

step "Conformance: LinuxCNC sim (container)"

if ! resolve_container_runtime; then
  cat <<'EOF'
╔══════════════════════════════════════════════════════════════════╗
║  SKIPPED: LinuxCNC binding conformance (SPEC §spec:binding-conformance)               ║
║                                                                   ║
║  Neither podman nor docker is available on this machine. This    ║
║  check boots a real LinuxCNC sim in a container and CANNOT run   ║
║  without a container runtime. It WILL run in GitHub Actions      ║
║  (linuxcnc-conformance job) — do not treat a green local run as  ║
║  covering it.                                                     ║
╚══════════════════════════════════════════════════════════════════╝
EOF
  exit 0
fi

echo "container runtime: $CONTAINER_RUNTIME"

step "Conformance: build image"
if ! build_linuxcnc_sim_image; then
  fail "conformance image build"
  record_failure "conformance-build" \
    "bridge/linuxcnc_ws/conformance_ci/Dockerfile" \
    "$CONTAINER_RUNTIME build failed (or linuxcnc.version pin missing)"
  exit "$failed"
fi

step "Conformance: sim boot + surface + round-trip"
# --init reaps LinuxCNC's process tree; the repo mounts read-only —
# the sim config runs from a scratch copy inside the container.
# shm-size/memlock: uspace rtapi maps shared memory and mlocks;
# the 64MB /dev/shm default and memlock limits are below what a
# desktop Linux host provides.
"$CONTAINER_RUNTIME" run --rm --init \
  --shm-size=512m \
  --ulimit memlock=-1:-1 \
  --security-opt label=disable \
  --volume "$PROJECT_ROOT:/repo:ro" \
  --env "LINUXCNC_EXPECTED_VERSION=$LINUXCNC_VERSION" \
  "$LINUXCNC_SIM_IMAGE" \
  bash /repo/bridge/linuxcnc_ws/conformance_ci/entrypoint.sh || {
  fail "conformance run"
  record_failure "conformance-run" "bridge/linuxcnc_ws/conformance_ci" \
    "sim conformance suite failed"
}

exit "$failed"
