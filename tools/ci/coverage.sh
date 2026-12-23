#!/usr/bin/env bash
# CI subscript: coverage collection and threshold enforcement.
# Can run standalone for debugging: bash tools/ci/coverage.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 10. Coverage ─────────────────────────────────────────────────
step "Test root with coverage"
flutter test --no-pub --coverage --timeout=60s --exclude-tags hardware \
  || fail "root tests (coverage run)"
echo "Root coverage written to coverage/lcov.info"

# Collect per-package coverage and aggregate into a combined report.
step "Test packages with coverage"
bash tools/aggregate-coverage.sh || fail "package tests (coverage run)"

step "Enforce coverage threshold"
bash tools/coverage-threshold.sh coverage/combined-lcov.info \
  || fail "coverage below threshold"

exit $failed
