#!/usr/bin/env bash
# In-container sim boot (SPEC §spec:binding-conformance, §spec:sim-development-loop). Invoked with the
# repository mounted read-only at /repo.
#
# Modes (first argument, default "conformance"):
#   conformance — boots sim.ini; the DISPLAY program is run_checks.sh,
#                 whose pytest exit code propagates through the
#                 linuxcnc launcher and becomes this script's exit
#                 code. Invoked by tools/ci/conformance.sh with
#                 LINUXCNC_EXPECTED_VERSION exported from
#                 tools/versions.yaml.
#   dev         — boots sim_dev.ini; the DISPLAY program runs the
#                 bridge daemon in the foreground, so sim + daemon
#                 stay up. Invoked by tools/linuxcnc-sim.sh with the
#                 WebSocket port published.
#
# Installs the daemon from the mounted repo (pyproject.toml is the
# authority for runtime dependencies; uv.lock pins the dev
# environment, while this venv mirrors a production host install —
# see ../README.md) and copies the sim config to a writable scratch
# directory (LinuxCNC writes its parameter file beside the INI; the
# repo mount is read-only).
set -euo pipefail

MODE="${1:-conformance}"
case "$MODE" in
  conformance) INI=sim.ini ;;
  dev) INI=sim_dev.ini ;;
  *)
    echo "unknown mode: $MODE (expected conformance|dev)" >&2
    exit 64
    ;;
esac

REPO=/repo
VENV=/opt/linuxcnc-ws
RUN_DIR="$(mktemp -d)"

echo "── Installing daemon from mounted repo ──"
"$VENV/bin/pip" install --quiet "$REPO/bridge/linuxcnc_ws"

cp -r "$REPO/bridge/linuxcnc_ws/conformance_ci/." "$RUN_DIR/"
chmod +x "$RUN_DIR/run_checks.sh" "$RUN_DIR/run_daemon.sh"

# Dev mode: seed the program directory with the repo's sample programs
# so the Explorer (§spec:program-library) has files to browse against a
# real binding. PROGRAM_PREFIX comes from the INI [DISPLAY] (the bridge
# also stores uploads under it); the samples are mounted read-only at
# /repo/assets. Conformance mode is left untouched — its tests own the
# directory contents.
if [ "$MODE" = dev ]; then
  PROGRAM_PREFIX="$(awk -F= '/^[[:space:]]*PROGRAM_PREFIX/{gsub(/[[:space:]]/,"",$2); print $2; exit}' "$RUN_DIR/$INI")"
  if [ -n "${PROGRAM_PREFIX:-}" ]; then
    mkdir -p "$PROGRAM_PREFIX"
    cp /repo/assets/*.nc "$PROGRAM_PREFIX/" 2>/dev/null || true
    # The programs the app-level sim tests run (test/hardware), at the top
    # of the directory, where an operator's own files sit.
    cp "$REPO"/bridge/linuxcnc_ws/conformance_ci/programs/*.nc "$PROGRAM_PREFIX/"
    echo "── Seeded $(ls "$PROGRAM_PREFIX"/*.nc 2>/dev/null | wc -l | tr -d ' ') sample programs into $PROGRAM_PREFIX ──"
  fi
fi

export CONFORMANCE_VENV="$VENV"
export HOME="${HOME:-/root}"

# The launcher writes diagnostics to $HOME on failure; surface them —
# a silent sim death costs a full CI round to re-diagnose.
dump_diagnostics() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "── linuxcnc exited rc=$rc; debug files ──"
    tail -n 120 "$HOME"/linuxcnc_debug.txt "$HOME"/linuxcnc_print.txt \
      /tmp/linuxcnc.print.* 2>/dev/null || echo "(no debug files written)"
  fi
  return "$rc"
}
trap dump_diagnostics EXIT

echo "── rtapi_app: $(ls -l /usr/bin/rtapi_app 2>/dev/null || echo missing) ──"
echo "── Booting LinuxCNC sim ($MODE mode, as: $(id)) ──"
# -v: verbose launcher. No exec — the EXIT trap must fire on failure.
linuxcnc -v "$RUN_DIR/$INI"
