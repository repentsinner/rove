#!/usr/bin/env bash
# CI subscript: rebuild count budget (§spec:frame-budget-ratchet). Counts
# widget rebuilds per widget type under simulated 125 Hz status reports and
# a simulated program stream, and fails when a count differs from the
# committed baseline in .rebuild-budget.json. A higher count is a widened
# rebuild scope; a lower count lowers the baseline in the same commit.
#
# Runs in quick mode too: a change to a view-model cubit in another package
# widens the scope as surely as a widget change, and quick mode's
# diff-scoped package tests would skip rove_ui.
# Can run standalone for debugging: bash tools/ci/rebuild-budget.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

BUDGET_PKG="$PROJECT_ROOT/packages/rove_ui"
BUDGET_TEST="test/widgets/rebuild_count_budget_test.dart"

step "Rebuild count budget"
(cd "$BUDGET_PKG" && flutter test --no-pub "$BUDGET_TEST") || {
  fail "rebuild budget"
  record_failure "rebuild-budget" ".rebuild-budget.json" \
    "rebuild counts differ from the baseline — see packages/rove_ui/$BUDGET_TEST"
}

exit $failed
