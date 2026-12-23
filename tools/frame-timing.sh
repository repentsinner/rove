#!/usr/bin/env bash
# Timing tier of the frame budget ratchet (§spec:frame-budget-ratchet).
# Runs integration_test/frame_timing_test.dart in profile mode on this
# desktop several times, then prints the median of each figure and writes
# it to build/frame_timing/summary.json. Each run's report data stays in
# build/frame_timing/run-<n>.json.
#
# Needs a GPU and an awake display, so hosted CI does not run it. Close other
# GPU-heavy apps first: they share the GPU with the measured frames.
#
# Usage: bash tools/frame-timing.sh [runs]    (default 5)
set -euo pipefail

runs="${1:-5}"
out=build/frame_timing

case "$(uname -s)" in
  Darwin) device=macos ;;
  Linux) device=linux ;;
  MINGW* | MSYS* | CYGWIN*) device=windows ;;
  *)
    echo "frame-timing: no desktop device for $(uname -s)" >&2
    exit 1
    ;;
esac

# On macOS the 3D view renders on CVDisplayLink ticks, which stop while
# the display sleeps. Flutter keeps drawing, so a run started on a
# sleeping display reports no GPU frames at all. caffeinate -u wakes the
# display and -d keeps it awake for the run.
awake() {
  if [ "$device" = macos ]; then
    caffeinate -d -u "$@"
  else
    "$@"
  fi
}

rm -rf "$out"
mkdir -p "$out"

for run in $(seq 1 "$runs"); do
  echo "━━━ Frame timing run $run of $runs ━━━"
  awake env FLUTTER_TEST_OUTPUTS_DIR="$out/run-$run" flutter drive --profile \
    -d "$device" \
    --driver test_driver/integration_test.dart \
    --target integration_test/frame_timing_test.dart
  mv "$out/run-$run/integration_response_data.json" "$out/run-$run.json"
  rm -rf "$out/run-$run"
done

dart run tools/frame_timing_summary.dart --out "$out/summary.json" \
  "$out"/run-*.json
