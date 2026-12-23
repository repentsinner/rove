#!/usr/bin/env bash
# spec-coverage.sh — Report which SPEC.md sections have @spec test tags
#
# Extracts ## section headings (with their §spec:<slug> suffix) from the
# root SPEC.md and counts `@spec §spec:<slug>` occurrences across test/
# and packages/*/test/ files. Tags on a subsection slug count toward the
# subsection's parent ## section.
#
# When --gate is passed, exits non-zero if any section with status
# "in progress" or "complete" has zero @spec tags.
#
# Prose-only sections (no testable behavior) can be exempted by adding
# their slug to the EXEMPT_SECTIONS array below.

set -uo pipefail
export LC_ALL=C

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPEC="$PROJECT_ROOT/SPEC.md"

# Sections exempt from the coverage gate. These are prose-only sections
# with no testable behavior (e.g., problem statement, target users).
EXEMPT_SECTIONS=(problem-statement target-users planned-features)

if [[ ! -f "$SPEC" ]]; then
  echo "ERROR: SPEC.md not found at $SPEC" >&2
  exit 1
fi

# Collect all test directories: root test/ + packages/*/test/
TEST_DIRS=()
if [[ -d "$PROJECT_ROOT/test" ]]; then
  TEST_DIRS+=("$PROJECT_ROOT/test")
fi
for pkg_test in "$PROJECT_ROOT"/packages/*/test; do
  if [[ -d "$pkg_test" ]]; then
    TEST_DIRS+=("$pkg_test")
  fi
done

if [[ ${#TEST_DIRS[@]} -eq 0 ]]; then
  echo "ERROR: no test directories found" >&2
  exit 1
fi

gate=false
if [[ "${1:-}" == "--gate" ]]; then
  gate=true
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# Sections: <slug>\t<title>\t<status>, in document order.
awk '
  function flush() {
    if (slug != "") print slug "\t" title "\t" status
    slug = ""
  }
  /^## / {
    flush()
    if (match($0, /§spec:[a-z0-9-]+/)) {
      slug = substr($0, RSTART, RLENGTH)
      sub(/^§spec:/, "", slug)
      title = substr($0, 4, RSTART - 4)
      gsub(/[ \t]+$/, "", title)
      status = "not started"
    }
    next
  }
  /^\*Status: / {
    if (slug != "") {
      s = $0
      sub(/^\*Status: /, "", s); sub(/\*$/, "", s)
      status = s
    }
    next
  }
  END { flush() }
' "$SPEC" > "$TMP/sections"

# Subsection slugs (### or deeper): <parent-slug>\t<sub-slug>.
awk '
  /^## / {
    if (match($0, /§spec:[a-z0-9-]+/)) {
      current = substr($0, RSTART, RLENGTH)
      sub(/^§spec:/, "", current)
    }
    next
  }
  /^###/ {
    if (current != "" && match($0, /§spec:[a-z0-9-]+/)) {
      s = substr($0, RSTART, RLENGTH)
      sub(/^§spec:/, "", s)
      print current "\t" s
    }
  }
' "$SPEC" > "$TMP/subs"

# All @spec tags in the test suites, one slug per line.
grep -rhoE '@spec §spec:[a-z0-9-]+' "${TEST_DIRS[@]}" --include='*.dart' 2>/dev/null \
  | sed 's/^@spec §spec://' > "$TMP/tags" || true

count_tag() {
  grep -cxF "$1" "$TMP/tags" || true
}

total_sections=0
covered_sections=0
gated_sections=0
uncovered_gated=()

while IFS=$'\t' read -r slug title status; do
  count=$(count_tag "$slug")
  while IFS=$'\t' read -r parent sub_slug; do
    if [[ "$parent" == "$slug" ]]; then
      sub_count=$(count_tag "$sub_slug")
      count=$((count + sub_count))
    fi
  done < "$TMP/subs"

  printf "§spec:%-38s %-30s %d tests  [%s]\n" "$slug" "$title" "$count" "$status"

  total_sections=$((total_sections + 1))
  if [[ "$count" -gt 0 ]]; then
    covered_sections=$((covered_sections + 1))
  fi

  if [[ "$status" == "in progress" || "$status" == "complete" ]]; then
    exempt=false
    for ex in "${EXEMPT_SECTIONS[@]}"; do
      if [[ "$slug" == "$ex" ]]; then
        exempt=true
        break
      fi
    done

    if [[ "$exempt" == true ]]; then
      printf "  (exempt — prose-only)\n"
    else
      gated_sections=$((gated_sections + 1))
      if [[ "$count" -eq 0 ]]; then
        uncovered_gated+=("§spec:${slug} ${title}")
      fi
    fi
  fi
done < "$TMP/sections"

echo ""
echo "Coverage: $covered_sections / $total_sections sections have @spec tags"
echo "Gated:    $((gated_sections - ${#uncovered_gated[@]})) / $gated_sections active sections covered"

if [[ "$gate" == true && ${#uncovered_gated[@]} -gt 0 ]]; then
  echo ""
  echo "ERROR: The following active sections have zero @spec tags:"
  for section in "${uncovered_gated[@]}"; do
    echo "  - $section"
  done
  exit 1
fi
