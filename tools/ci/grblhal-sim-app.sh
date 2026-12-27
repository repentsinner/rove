#!/usr/bin/env bash
# CI subscript: the grblHAL live suite against the grblHAL sim (sim/grblhal).
# Can run standalone: bash tools/ci/grblhal-sim-app.sh [port]   (default port: 5713)
#
# Boots a sim of its own in a container, on a port no developer's sim uses
# by default, and runs every `hardware` test against it, the journeys
# among them (test/journeys, SPEC §spec:backend-agnostic-journeys), except
# those excluded by a tag: a capability the sim lacks or a parity gap of
# Rove's backend, both from test/journeys/journey_capabilities.dart and
# listed in the job log, and a defect of the sim's own (`grblhal-sim-gap`).
# The tests share one controller, so they run one at a time. The
# container is removed on exit.
#
# A suite that finds no controller marks its tests skipped, so a sim that
# dies partway reads as a pass. The run fails when the container is no
# longer up afterwards, when any test reports the controller unreachable, or
# when the shim logged that the sim stopped answering status requests.
#
# Container runtime: podman by default, docker as fallback. Without one the
# check is SKIPPED with a notice, as tools/ci/sim-app.sh does; the GitHub
# Actions grblhal-sim-app job is the enforcement point.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

PORT="${1:-5713}"

# How long the sim may take to boot and answer a WebSocket upgrade.
SIM_BOOT_TIMEOUT_S=60

# What a suite prints when it skips for want of a controller.
UNREACHABLE_MARKER='Controller unreachable'

# What the sim's shim logs when status requests go unanswered
# (sim/grblhal/ws_shim.py, SILENT_MARKER).
SILENT_MARKER='simulator stopped answering'

step "grblHAL sim tests: grblHAL sim (container)"

if ! resolve_container_runtime; then
  echo "SKIPPED: the grblHAL sim tests need podman or docker. They run in"
  echo "GitHub Actions (grblhal-sim-app job); a green local run does not"
  echo "cover them."
  exit 0
fi

step "grblHAL sim tests: build image"
build_grblhal_sim_image

step "grblHAL sim tests: boot sim on port $PORT"
container="rove-grblhal-sim-app-$PORT-$$"
"$CONTAINER_RUNTIME" run --detach --rm --init \
  --name "$container" \
  --publish "127.0.0.1:$PORT:80" \
  "$GRBLHAL_SIM_IMAGE" >/dev/null

log="$(mktemp)"
cleanup() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "── sim log (last 80 lines) ──"
    "$CONTAINER_RUNTIME" logs --tail 80 "$container" 2>&1 || true
  fi
  "$CONTAINER_RUNTIME" rm --force "$container" >/dev/null 2>&1 || true
  rm -f "$log"
  return "$rc"
}
trap cleanup EXIT

# The shim answers an upgrade request with 101 once the simulator is
# seeded. curl then waits on the open socket until --max-time and exits
# non-zero, so the status code is read and its exit status ignored.
upgrade_status() {
  curl --silent --output /dev/null --max-time 2 \
    --header 'Connection: Upgrade' --header 'Upgrade: websocket' \
    --header 'Sec-WebSocket-Version: 13' \
    --header 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
    --write-out '%{http_code}' "http://127.0.0.1:$PORT/" || true
}
deadline=$((SECONDS + SIM_BOOT_TIMEOUT_S))
until [ "$(upgrade_status)" = 101 ]; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    fail "grblHAL sim did not serve within ${SIM_BOOT_TIMEOUT_S}s"
    exit 1
  fi
  sleep 1
done

step "grblHAL sim tests: journey exclusions"
journey_exclusions grblhal-sim

step "grblHAL sim tests: run"
suite_rc=0
flutter test --no-pub test/hardware test/journeys \
  --tags hardware \
  --exclude-tags "${JOURNEY_EXCLUDED_TAGS:+$JOURNEY_EXCLUDED_TAGS,}grblhal-sim-gap" \
  --run-skipped --concurrency=1 --reporter expanded \
  --dart-define=GRBLHAL_SIM_PORT="$PORT" 2>&1 | tee "$log" \
  || suite_rc=$?

if [ "$suite_rc" -ne 0 ]; then
  fail "grblHAL sim tests"
  record_failure "grblhal-sim-app" "test/hardware test/journeys" "tests against the grblHAL sim failed"
fi
if [ "$("$CONTAINER_RUNTIME" inspect --format '{{.State.Running}}' "$container" 2>/dev/null)" != "true" ]; then
  fail "grblHAL sim exited during the run"
  record_failure "grblhal-sim-app" "sim/grblhal" "the simulator exited during the run"
fi
if grep -q "$UNREACHABLE_MARKER" "$log"; then
  fail "grblHAL sim tests skipped for an unreachable controller"
  record_failure "grblhal-sim-app" "test/hardware" "a test found no controller"
fi

if "$CONTAINER_RUNTIME" logs "$container" 2>&1 | grep "$SILENT_MARKER"; then
  fail "grblHAL sim stopped answering status requests"
  record_failure "grblhal-sim-app" "sim/grblhal" "the simulator stopped answering status requests"
fi

exit "$failed"
