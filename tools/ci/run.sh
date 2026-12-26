#!/usr/bin/env bash
# Runs the named CI checks and reports what failed.
# Usage: bash tools/ci/run.sh <check>...   (each names tools/ci/<check>.sh)
#
# Every check runs, whatever the one before it did, so one run reports
# every failure. Each job of the quality workflow calls this with its own
# checks, and tools/ci.sh calls it with a local run's, so a failing job
# reproduces with the command its log shows. Under GitHub Actions the
# failures also go to the job summary.
set -euo pipefail

CI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$CI_DIR/../.." && pwd)"
export PROJECT_ROOT
cd "$PROJECT_ROOT"

if [ $# -eq 0 ]; then
  echo "usage: $0 <check>..." >&2
  exit 2
fi

# Structured failures the checks record (tools/ci/_helpers.sh).
export CI_FAILURES_LOG="$PROJECT_ROOT/ci-failures.log"
: > "$CI_FAILURES_LOG"

failures=()
for check in "$@"; do
  bash "$CI_DIR/$check.sh" || failures+=("$check")
done

echo ""
if [ ${#failures[@]} -eq 0 ]; then
  echo "✅ Passed: $*"
  exit 0
fi

echo "❌ CI checks failed:"
for f in "${failures[@]}"; do
  echo "  • $f   (bash tools/ci/run.sh $f)"
done
if [ -s "$CI_FAILURES_LOG" ]; then
  echo ""
  echo "Structured failures (check|file:line|message):"
  cat "$CI_FAILURES_LOG"
fi

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "## CI Failures"
    echo ""
    echo "| Check | Location | Message |"
    echo "|-------|----------|---------|"
    while IFS='|' read -r check location message; do
      echo "| $check | \`$location\` | $message |"
    done < "$CI_FAILURES_LOG"
    for f in "${failures[@]}"; do
      echo "| $f | | reproduce with \`bash tools/ci/run.sh $f\` |"
    done
  } >> "$GITHUB_STEP_SUMMARY"
fi
exit 1
