#!/usr/bin/env bash
# heading-addressing-lint.sh — Validate the §-slug heading addressing
# grammar across governance files (SPEC.md, ROADMAP.md, REQUIREMENTS.md).
#
# Mirrors the "Validate heading addressing grammar" step in the notation
# governance-lint reusable workflow so local CI catches the same errors:
#
# - Every ## heading carries the doc's required §<prefix>:slug suffix
#   (SPEC.md → §spec:, ROADMAP.md → §road:, REQUIREMENTS.md → §req:).
#   Deeper headings may carry a slug; when present it joins the namespace.
# - Positional addressing is rejected: a heading whose text begins with a
#   numeric ordinal hard-fails, as does any §<number> reference.
# - Each prefix:slug is defined exactly once across the repo.
# - Every §-reference resolves to exactly one defined slug. Code spans
#   and fenced blocks are exempt.
set -euo pipefail
export LC_ALL=C

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

errors=0
defs_file=$(mktemp)
trap 'rm -f "$defs_file"' EXIT

prefix_for() {
  case "$1" in
    SPEC.md) echo "spec" ;;
    REQUIREMENTS.md) echo "req" ;;
    ROADMAP.md) echo "road" ;;
    *) echo "" ;;
  esac
}

govfiles=$(find . \( -name 'SPEC.md' -o -name 'ROADMAP.md' -o -name 'REQUIREMENTS.md' \) \
  -not -path './.git/*' -not -path './toolchain/*' -not -path './.claude/*' | sort)

# Pass 1 — per heading: enforce required ## slug, reject positional
# ordinals, and collect slug definitions (any heading depth >= ##).
for govfile in $govfiles; do
  base=$(basename "$govfile")
  prefix=$(prefix_for "$base")
  [ -z "$prefix" ] && continue

  lineno=0
  in_fenced_block=false
  while IFS= read -r line; do
    lineno=$((lineno + 1))

    if echo "$line" | grep -qE '^```'; then
      if $in_fenced_block; then in_fenced_block=false; else in_fenced_block=true; fi
      continue
    fi
    $in_fenced_block && continue

    echo "$line" | grep -qE '^##+ ' || continue

    if echo "$line" | grep -qE '^#+ [0-9]+(\.[0-9]+)*[. ]'; then
      echo "ERROR: ${govfile}:${lineno}: Positional heading rejected (numeric ordinal): $line"
      errors=$((errors + 1))
    fi

    heading_slugs=$(echo "$line" | grep -oE '§(spec|req|road):[a-z0-9-]+' || true)

    if echo "$line" | grep -qE '^## '; then
      if ! echo "$line" | grep -qE "§${prefix}:[a-z0-9-]+"; then
        echo "ERROR: ${govfile}:${lineno}: ## heading missing §${prefix}: slug: $line"
        errors=$((errors + 1))
      fi
    fi

    for s in $heading_slugs; do
      echo "${s#§}" >> "$defs_file"
    done
  done < <(tr -d '\r' < "$govfile")
done

# Uniqueness: each prefix:slug defined exactly once.
dupes=$(sort "$defs_file" | uniq -d)
if [ -n "$dupes" ]; then
  while IFS= read -r d; do
    [ -z "$d" ] && continue
    echo "ERROR: Duplicate slug definition: §${d} (defined more than once)"
    errors=$((errors + 1))
  done <<< "$dupes"
fi

# Pass 2 — references: every §-reference resolves to exactly one
# definition; numeric references are rejected. Code spans and fenced
# blocks are exempt. A heading's own definition is not a reference.
for govfile in $govfiles; do
  lineno=0
  in_fenced_block=false
  while IFS= read -r line; do
    lineno=$((lineno + 1))

    if echo "$line" | grep -qE '^```'; then
      if $in_fenced_block; then in_fenced_block=false; else in_fenced_block=true; fi
      continue
    fi
    $in_fenced_block && continue

    stripped=$(echo "$line" | sed 's/`[^`]*`//g')

    if echo "$stripped" | grep -qE '§[0-9]'; then
      echo "ERROR: ${govfile}:${lineno}: Positional reference rejected (numeric address): $line"
      errors=$((errors + 1))
    fi

    scan="$stripped"
    if echo "$stripped" | grep -qE '^##+ '; then
      scan=$(echo "$stripped" | sed -E 's/§(spec|req|road):[a-z0-9-]+//g')
    fi

    refs=$(echo "$scan" | grep -oE '§(spec|req|road):[a-z0-9-]+' || true)
    [ -z "$refs" ] && continue

    for ref in $refs; do
      key="${ref#§}"
      count=$(grep -cxF "$key" "$defs_file" || true)
      if [ "$count" -eq 0 ]; then
        echo "ERROR: ${govfile}:${lineno}: Dangling reference ${ref} — no matching heading"
        errors=$((errors + 1))
      elif [ "$count" -gt 1 ]; then
        echo "ERROR: ${govfile}:${lineno}: Ambiguous reference ${ref} — resolves to ${count} headings"
        errors=$((errors + 1))
      fi
    done
  done < <(tr -d '\r' < "$govfile")
done

if [ "$errors" -gt 0 ]; then
  echo "$errors heading-addressing error(s) found"
  exit 1
fi

echo "OK: Heading addressing grammar valid."
