#!/usr/bin/env bash
# CI subscript: formatting check.
# Can run standalone for debugging: bash tools/ci/format.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 0. Formatting ────────────────────────────────────────────────
step "Check formatting"
format_output="$(dart format --output=none --set-exit-if-changed . 2>&1)" || {
  fail "dart format"
  # Record each unformatted file as a structured failure.
  while IFS= read -r line; do
    # dart format outputs "Changed path/to/file.dart" for violations.
    file=$(echo "$line" | sed -n 's/^Changed //p')
    if [ -n "$file" ]; then
      record_failure "format" "$file" "needs formatting"
    fi
  done <<< "$format_output"
}
echo "$format_output"

exit $failed
