#!/usr/bin/env bash
# CI subscript: linuxcnc_ws bridge daemon — Python format, lint, tests.
# Can run standalone for debugging: bash tools/ci/bridge.sh
#
# Bootstraps its own toolchain (uv via tools/setup-python.sh) so the
# GitHub Actions workflow needs no extra step — tools/ci.sh remains the
# single source of truth for CI checks.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

BRIDGE_DIR="$PROJECT_ROOT/bridge/linuxcnc_ws"

resolve_uv

# ── Bridge: sync locked environment ──────────────────────────────
step "Bridge: sync environment"
"$UV" sync --project "$BRIDGE_DIR" --frozen

# ── Bridge: formatting ────────────────────────────────────────────
step "Bridge: ruff format"
(cd "$BRIDGE_DIR" && "$UV" run --frozen ruff format --check .) || {
  fail "bridge ruff format"
  record_failure "bridge-format" "bridge/linuxcnc_ws" "run: uv run ruff format"
}

# ── Bridge: lint ──────────────────────────────────────────────────
step "Bridge: ruff check"
(cd "$BRIDGE_DIR" && "$UV" run --frozen ruff check .) || {
  fail "bridge ruff check"
  record_failure "bridge-lint" "bridge/linuxcnc_ws" "ruff check failed"
}

# ── Bridge: tests (mocked linuxcnc module) ───────────────────────
step "Bridge: pytest"
(cd "$BRIDGE_DIR" && "$UV" run --frozen pytest) || {
  fail "bridge pytest"
  record_failure "bridge-test" "bridge/linuxcnc_ws" "pytest failed"
}

exit $failed
