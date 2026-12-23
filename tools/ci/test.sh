#!/usr/bin/env bash
# CI subscript: root tests.
# Can run standalone for debugging: bash tools/ci/test.sh
#
# When CI_CHANGED_PKGS is set (quick mode), root tests run only if
# "." is in the changed list. Unset or empty always runs root tests,
# except when CI_TESTS_WITH_COVERAGE=1 (full mode): coverage.sh runs them.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 3. Root tests ─────────────────────────────────────────────────
if [ -n "${CI_CHANGED_PKGS:-}" ]; then
  # Quick mode: only run root tests if root app code changed.
  if echo " $CI_CHANGED_PKGS " | grep -q ' \. '; then
    step "Test root (diff-scoped)"
    flutter test --no-pub --timeout=60s --exclude-tags hardware,count-budget
  else
    step "Test root (skipped — no root changes)"
  fi
elif [ "${CI_TESTS_WITH_COVERAGE:-0}" = "1" ]; then
  # Full mode: coverage.sh runs the root suite once, with coverage.
  step "Test root (runs with coverage)"
else
  step "Test root"
  flutter test --no-pub --timeout=60s --exclude-tags hardware,count-budget
fi

exit $failed
