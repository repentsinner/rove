#!/usr/bin/env bash
# CI subscript: the app against the LinuxCNC sim (SPEC §spec:sim-development-loop).
# Can run standalone: bash tools/ci/sim-app.sh [port]   (default port: 5712)
#
# Boots a dev-mode sim of its own in a container, on a port no developer's
# sim uses by default, and runs every test tagged `linuxcnc-sim` against it:
# the protocol tests, the app-level tests, which compose the whole app
# over the sim's WebSocket and HTTP data plane, and the journeys
# (test/journeys, SPEC §spec:backend-agnostic-journeys), less those that
# need a capability the sim lacks or that is a parity gap of Rove's
# backend, both from test/journeys/journey_capabilities.dart. The tests
# share one sim, so they run one file at a time. The container is removed on exit.
#
# Container runtime: podman by default, docker as fallback. Without one the
# check is SKIPPED with a notice, as tools/ci/conformance.sh does; the GitHub
# Actions linuxcnc-sim-app job is the enforcement point.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

PORT="${1:-5712}"

# How long the sim may take to boot and serve its program listing.
SIM_BOOT_TIMEOUT_S=180

step "Sim app tests: LinuxCNC sim (container)"

if ! resolve_container_runtime; then
  echo "SKIPPED: the app-level sim tests need podman or docker. They run in"
  echo "GitHub Actions (linuxcnc-sim-app job); a green local run does not"
  echo "cover them."
  exit 0
fi

step "Sim app tests: build image"
build_linuxcnc_sim_image

step "Sim app tests: boot sim on port $PORT"
container="rove-sim-app-$PORT-$$"
"$CONTAINER_RUNTIME" run --detach --rm --init \
  --name "$container" \
  --shm-size=512m \
  --ulimit memlock=-1:-1 \
  --security-opt label=disable \
  --volume "$PROJECT_ROOT:/repo:ro" \
  --publish "127.0.0.1:$PORT:5710" \
  "$LINUXCNC_SIM_IMAGE" \
  bash /repo/bridge/linuxcnc_ws/conformance_ci/entrypoint.sh dev >/dev/null

cleanup() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "── sim log (last 80 lines) ──"
    "$CONTAINER_RUNTIME" logs --tail 80 "$container" 2>&1 || true
  fi
  "$CONTAINER_RUNTIME" rm --force "$container" >/dev/null 2>&1 || true
  return "$rc"
}
trap cleanup EXIT

# The listing answers once the bridge serves and the sim has its programs.
deadline=$((SECONDS + SIM_BOOT_TIMEOUT_S))
until curl --silent --fail "http://127.0.0.1:$PORT/files/" >/dev/null; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    fail "sim did not serve within ${SIM_BOOT_TIMEOUT_S}s"
    exit 1
  fi
  sleep 2
done

# The one test that needs a sim nothing has homed runs first. The bridge
# cannot unhome a machine left in teleop by a jog, so it cannot run later.
FRESH_SIM_TEST=test/hardware/linuxcnc_sim_test.dart

step "Sim app tests: journey exclusions"
journey_exclusions linuxcnc-sim

run_sim_tests() {
  flutter test --no-pub "$@" \
    --tags linuxcnc-sim --exclude-tags "$JOURNEY_EXCLUDED_TAGS" \
    --run-skipped --concurrency=1 \
    --dart-define=LINUXCNC_SIM_PORT="$PORT"
}

step "Sim app tests: run"
later_tests=()
while IFS= read -r file; do
  [ "$file" = "$FRESH_SIM_TEST" ] || later_tests+=("$file")
done < <(cd "$PROJECT_ROOT" \
  && find test/hardware test/journeys -name '*_test.dart' | sort)

{ run_sim_tests "$FRESH_SIM_TEST" && run_sim_tests "${later_tests[@]}"; } || {
  fail "sim app tests"
  record_failure "sim-app" "test/hardware test/journeys" "tests against the LinuxCNC sim failed"
}

exit "$failed"
