#!/usr/bin/env bash
# CI subscript: count tier of the frame budget ratchet
# (§spec:frame-budget-ratchet) and the derived-state shape count
# (§spec:derived-state-ratchet). Runs every test tagged count-budget; each
# checks its measured counts against .count-baseline and fails on any
# difference — above is a regression, below means lower the baseline.
# Runs in quick and full mode: a regression usually lands in a package,
# where the diff-scoped root test run would not see it.
# Can run standalone for debugging: bash tools/ci/count-budget.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

step "Count budgets (.count-baseline)"
if ! flutter test --no-pub --timeout=120s --tags count-budget test/perf test/lint; then
  fail "count-budget: counts differ from .count-baseline"
  record_failure "count-budget" ".count-baseline" \
    "a measured count differs from its baseline — see the test output"
fi

exit $failed
