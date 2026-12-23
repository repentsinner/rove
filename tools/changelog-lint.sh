#!/usr/bin/env bash
# Validate CHANGELOG.md follows Keep a Changelog format.
# Checks: structure, no empty sections, dates in YYYY-MM-DD,
# [Unreleased] section present.
set -euo pipefail

PROJECT_ROOT="${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
CHANGELOG="$PROJECT_ROOT/CHANGELOG.md"

errors=0

err() {
  echo "CHANGELOG.md: $1" >&2
  ((errors++))
}

if [[ ! -f "$CHANGELOG" ]]; then
  echo "CHANGELOG.md not found" >&2
  exit 1
fi

# 1. Must have an ## [Unreleased] section
if ! grep -qE '^## \[Unreleased\]' "$CHANGELOG"; then
  err "missing ## [Unreleased] section"
fi

# 2. Version headers must have dates in YYYY-MM-DD format
#    Match ## [x.y.z] or ## [x.y.z](link) followed by date
while IFS= read -r line; do
  # Skip [Unreleased] header
  if [[ "$line" =~ ^##\ \[Unreleased\] ]]; then
    continue
  fi
  # Extract date portion after the version header
  if [[ "$line" =~ ^##\ \[([0-9]+\.[0-9]+\.[0-9]+) ]]; then
    if [[ "$line" =~ \(([0-9]{4}-[0-9]{2}-[0-9]{2})\) ]]; then
      date="${BASH_REMATCH[1]}"
      # Validate date components (strip leading zeros for arithmetic)
      year=$((10#${date:0:4}))
      month=$((10#${date:5:2}))
      day=$((10#${date:8:2}))
      if (( month < 1 || month > 12 )); then
        err "invalid month in date '$date' on line: $line"
      fi
      if (( day < 1 || day > 31 )); then
        err "invalid day in date '$date' on line: $line"
      fi
      if (( year < 2020 || year > 2099 )); then
        err "suspicious year in date '$date' on line: $line"
      fi
    else
      err "version header missing YYYY-MM-DD date: $line"
    fi
  fi
done < "$CHANGELOG"

# 3. No empty sections: a group header (### Added, ### Changed, etc.)
#    with no content lines before the next header indicates an empty section.
last_group_header=""
has_content=false
while IFS= read -r line; do
  if [[ "$line" =~ ^###\ (Added|Changed|Deprecated|Removed|Fixed|Security) ]]; then
    if [[ -n "$last_group_header" ]] && ! $has_content; then
      err "empty section: $last_group_header"
    fi
    last_group_header="$line"
    has_content=false
  elif [[ "$line" =~ ^##\  ]]; then
    if [[ -n "$last_group_header" ]] && ! $has_content; then
      err "empty section: $last_group_header"
    fi
    last_group_header=""
    has_content=false
  elif [[ -n "$line" && -n "$last_group_header" ]]; then
    has_content=true
  fi
done < "$CHANGELOG"
# Check the last group header in the file
if [[ -n "$last_group_header" ]] && ! $has_content; then
  err "empty section: $last_group_header"
fi

# 4. Versions should be in reverse chronological order
prev_date=""
while IFS= read -r line; do
  if [[ "$line" =~ ^##\ \[Unreleased\] ]]; then
    continue
  fi
  if [[ "$line" =~ \(([0-9]{4}-[0-9]{2}-[0-9]{2})\) ]]; then
    date="${BASH_REMATCH[1]}"
    if [[ -n "$prev_date" && "$date" > "$prev_date" ]]; then
      err "versions not in reverse chronological order: $date appears after $prev_date"
    fi
    prev_date="$date"
  fi
done < "$CHANGELOG"

if (( errors > 0 )); then
  echo "CHANGELOG.md: $errors error(s) found" >&2
  exit 1
fi

echo "CHANGELOG.md: OK"
