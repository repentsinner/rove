#!/usr/bin/env bash
# coverage-threshold.sh — Enforce minimum line coverage floors.
#
# Parses lcov.info and exits non-zero if line coverage falls below
# the overall threshold in .coverage-threshold, or if a package listed
# in .coverage-floors falls below its own floor (§spec:ci-coverage-gates).
# Every floor ratchets: it can increase, never decrease. Raise a floor
# when coverage improves.
#
# Usage: tools/coverage-threshold.sh [lcov-file]

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LCOV_FILE="${1:-$PROJECT_ROOT/coverage/lcov.info}"
THRESHOLD_FILE="$PROJECT_ROOT/.coverage-threshold"
FLOORS_FILE="$PROJECT_ROOT/.coverage-floors"

if [[ ! -f "$LCOV_FILE" ]]; then
  echo "ERROR: lcov file not found at $LCOV_FILE" >&2
  echo "Run 'flutter test --coverage' first." >&2
  exit 1
fi

if [[ ! -f "$THRESHOLD_FILE" ]]; then
  echo "ERROR: .coverage-threshold file not found at $THRESHOLD_FILE" >&2
  echo "Create it with a single number (e.g. 30) representing the minimum" >&2
  echo "line coverage percentage." >&2
  exit 1
fi

threshold=$(tr -d '[:space:]' < "$THRESHOLD_FILE")

# Count the instrumented lines, and the lines hit, in the lcov records
# whose SF: path starts with PREFIX (empty for every record). Prints
# "hit found". The report holds one record per file
# (tools/aggregate-coverage.sh merges them), so each DA: line counts once.
sum_lines() {
  local prefix="$1"
  awk -v prefix="$prefix" '
    /^SF:/ { inside = (index(substr($0, 4), prefix) == 1) }
    inside && /^DA:/ {
      split(substr($0, 4), da, ",")
      found++
      if (da[2] > 0) hit++
    }
    END { printf "%d %d\n", hit, found }
  ' "$LCOV_FILE"
}

failed=0

# check_floor LABEL PREFIX FLOOR
check_floor() {
  local label="$1" prefix="$2" floor="$3"
  local hit found coverage
  read -r hit found < <(sum_lines "$prefix")

  if [[ "$found" -eq 0 ]]; then
    echo "FAILED: $label has no coverage data in $LCOV_FILE"
    failed=1
    return
  fi

  # Integer arithmetic: coverage = (hit * 100) / found
  coverage=$((hit * 100 / found))
  printf '%-22s %3d%% (%d/%d lines), floor %d%%\n' \
    "$label" "$coverage" "$hit" "$found" "$floor"

  if [[ "$coverage" -lt "$floor" ]]; then
    echo "FAILED: $label coverage ${coverage}% is below its floor ${floor}%"
    failed=1
  fi
}

check_floor "overall" "" "$threshold"

if [[ -f "$FLOORS_FILE" ]]; then
  while read -r pkg floor; do
    [[ -z "$pkg" || "$pkg" == \#* ]] && continue
    check_floor "$pkg" "packages/$pkg/lib/" "$floor"
  done < "$FLOORS_FILE"
fi

if [[ "$failed" -ne 0 ]]; then
  exit 1
fi

echo "OK: Coverage meets every floor."
