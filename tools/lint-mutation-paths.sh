#!/usr/bin/env bash
# Mutation gate paths (§spec:ci-coverage-gates).
#
# A package's mutation_test.xml is the list of record for the files its
# gate mutates and the tests it runs. The mutation job of the quality
# workflow decides from a path filter, mutation_<package>, whether that
# gate runs on a pull request. A path the config reads and the filter
# misses lets a change to it merge with the gate never run.
#
# For every package that carries a config, this check fails when:
#   - the workflow has no filter named mutation_<package>,
#   - a path the gate reads (tools/ci/mutation.sh --paths) is not covered
#     by one of that filter's globs, or
#   - the workflow never runs `tools/ci/mutation.sh <package>`.
#
# tools/ci.sh selects a quick run's gates from the same --paths output,
# so it has no list of its own to check.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

WORKFLOW="${MUTATION_PATHS_WORKFLOW:-.github/workflows/quality.yml}"
MUTATION_CONFIG="mutation_test.xml"

# filter_globs FILTER: the globs listed under FILTER in the workflow's
# paths-filter block, one per line.
filter_globs() {
  awk -v key="$1:" '
    inside && $1 == "-" {
      glob = $2
      gsub(/^\047|\047$/, "", glob)
      print glob
      next
    }
    { inside = ($1 == key && NF == 1) }
  ' "$WORKFLOW"
}

# glob_regex GLOB: GLOB as an anchored extended regex, with the
# paths-filter meaning: `**` crosses directories and `*` does not.
glob_regex() {
  local regex="$1"
  local marker=$'\001'
  regex="${regex//./[.]}"
  regex="${regex//\*\*/$marker}"
  regex="${regex//\*/[^/]*}"
  regex="${regex//$marker/.*}"
  printf '^%s$' "$regex"
}

# sample_of PATH: one concrete path PATH stands for. A `*` becomes a
# name, and a directory gains a test file under it.
sample_of() {
  local sample="${1//\*/sample}"
  case "$sample" in
    */) sample="${sample}sample_test.dart" ;;
  esac
  printf '%s' "$sample"
}

violations=0
violation() {
  echo "VIOLATION: $1"
  violations=$((violations + 1))
}

packages=0
for config in packages/*/"$MUTATION_CONFIG"; do
  [ -f "$config" ] || continue
  packages=$((packages + 1))
  package="$(basename "$(dirname "$config")")"
  filter="mutation_$package"

  globs="$(filter_globs "$filter")"
  if [ -z "$globs" ]; then
    violation "$WORKFLOW has no path filter $filter for $config"
    continue
  fi

  while IFS= read -r path; do
    sample="$(sample_of "$path")"
    covered=0
    while IFS= read -r glob; do
      if grep -qE "$(glob_regex "$glob")" <<<"$sample"; then
        covered=1
        break
      fi
    done <<<"$globs"
    if [ "$covered" -eq 0 ]; then
      violation "$path, read by the $package gate, is not covered by the $filter filter in $WORKFLOW"
    fi
  done < <(bash tools/ci/mutation.sh --paths "$package")

  if ! grep -qE "tools/ci/mutation\.sh +$package( |\$)" "$WORKFLOW"; then
    violation "$WORKFLOW never runs tools/ci/mutation.sh $package"
  fi
done

if [ "$packages" -eq 0 ]; then
  violation "no package carries a $MUTATION_CONFIG"
fi

if [ "$violations" -gt 0 ]; then
  echo ""
  echo "$violations mutation gate path violation(s) found."
  echo "Add the path to the filter, or the gate will not run when it changes."
  exit 1
fi

echo "Mutation gate paths are covered by the workflow's filters."
