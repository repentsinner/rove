#!/usr/bin/env bash
# spec-status-lint.sh — Validate that every ## section in every SPEC.md
# has a *Status: <value>* line immediately after the heading.
#
# Mirrors the "Validate SPEC.md status lines" step in the notation
# governance-lint reusable workflow so local CI catches the same errors.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

errors=0

for specfile in $(find . -name 'SPEC.md' -not -path './.git/*' -not -path './toolchain/*' -not -path './.claude/*' | sort); do
  section=""
  expect_status=false

  while IFS= read -r line; do
    if [[ "$line" =~ ^##\ [^#] ]]; then
      if $expect_status; then
        echo "ERROR: $specfile: Section '$section' has no *Status: line"
        errors=$((errors + 1))
      fi
      section="$line"
      expect_status=true
      continue
    fi

    if $expect_status; then
      # skip blank lines between heading and status
      if [[ -z "$line" ]]; then
        continue
      fi

      if [[ "$line" =~ ^\*Status:\ (not\ started|in\ progress|complete)\*$ ]]; then
        expect_status=false
      else
        echo "ERROR: $specfile: Section '$section' has invalid or missing status line: $line"
        errors=$((errors + 1))
        expect_status=false
      fi
    fi
  done < <(tr -d '\r' < "$specfile")

  if $expect_status; then
    echo "ERROR: $specfile: Section '$section' has no *Status: line (end of file)"
    errors=$((errors + 1))
  fi
done

if [ "$errors" -gt 0 ]; then
  echo "$errors status-line error(s) found"
  exit 1
fi

echo "OK: All SPEC.md sections have valid status lines."
