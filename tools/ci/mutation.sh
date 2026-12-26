#!/usr/bin/env bash
# CI subscript: mutation gate on the pure decision code
# (§spec:ci-coverage-gates). One gate per package that carries a
# mutation_test.xml. A gate fails when more mutants survive than the
# package's line of .mutation-baseline allows. A baseline ratchets down:
# lower it when a run reports fewer survivors, never raise it.
#
# Usage: bash tools/ci/mutation.sh [package...]
#        bash tools/ci/mutation.sh --paths PACKAGE
# With no argument it runs the packages named in CI_MUTATION_PKGS, and
# every package that carries a mutation_test.xml when that is unset. The
# configs are the list of record: a package with a config and no baseline
# line fails, so a deleted or mistyped line cannot skip its gate.
#
# --paths prints the repository paths PACKAGE's gate reads, one per line,
# read from its config. tools/ci.sh selects a quick run's gates from them,
# and tools/lint-mutation-paths.sh checks the quality workflow's path
# filters against them, so the config is the one place a path is written.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

MUTATION_CONFIG="mutation_test.xml"
# The rules every gate applies. mutation_test's builtin set also brings
# exclusions that no package config can lift, so the gate passes the
# rules alone and each config states its own exclusions.
MUTATION_RULES="tools/ci/mutation_rules.xml"
BASELINE_FILE="$PROJECT_ROOT/.mutation-baseline"
REPORT_ROOT="$PROJECT_ROOT/coverage/mutation"

# baseline_of PACKAGE: the committed survivor count on PACKAGE's line.
baseline_of() {
  awk -v package="$1" '$1 == package { print $2 }' "$BASELINE_FILE"
}

# gate_failed DETAIL [LOCATION]: record a failure of the gate.
gate_failed() {
  fail "mutation: $1"
  record_failure "mutation" "${2:-}" "$1"
}

# print_timeouts REPORT_DIR: the mutants whose test command timed out, from
# the junit report in REPORT_DIR. A test that hangs under a mutant can be
# killed by its own timeout on a fast host and run past the command's on a
# slow one, so the log names each one.
print_timeouts() {
  local report
  for report in "$1"/*.junit.xml; do
    [ -f "$report" ] || continue
    awk '/<error type="timeout"/ { show = 1 } show { print } /<\/error>/ { show = 0 }' \
      "$report"
  done
}

# run_gate PACKAGE: mutate PACKAGE's listed files and compare the
# survivors with its baseline.
run_gate() {
  local package="$1"
  local package_dir="packages/$package"
  local config="$package_dir/$MUTATION_CONFIG"
  local report_dir="$REPORT_ROOT/$package"
  local baseline output undetected timeouts survivors

  step "Mutation gate ($package)"

  baseline="$(baseline_of "$package")"
  if ! [[ "$baseline" =~ ^[0-9]+$ ]]; then
    gate_failed "$package has no baseline count" ".mutation-baseline"
    return
  fi
  if [ ! -f "$PROJECT_ROOT/$config" ]; then
    gate_failed "$package has no $MUTATION_CONFIG" "$config"
    return
  fi

  # mutation_test runs the test command on the unmodified sources first
  # and exits non-zero when it fails, so a broken suite cannot read as
  # every mutant detected.
  if ! output="$(cd "$PROJECT_ROOT/$package_dir" \
    && dart run mutation_test --no-builtin \
      --rules "$PROJECT_ROOT/$MUTATION_RULES" "$MUTATION_CONFIG" \
      --output "$report_dir" --format junit 2>&1)"; then
    echo "$output"
    gate_failed "mutation_test exited non-zero for $package" "$config"
    return
  fi

  # The summary block carries the run-wide counts; per-file lines come first.
  undetected="$(echo "$output" \
    | sed -n 's/^Undetected Mutations: \([0-9][0-9]*\).*/\1/p' | tail -1)"
  timeouts="$(echo "$output" \
    | sed -n 's/^Timeouts: \([0-9][0-9]*\).*/\1/p' | tail -1)"
  echo "$output" | sed -n '/--- Results ---/,$p'

  if [ -z "$undetected" ] || [ -z "$timeouts" ]; then
    gate_failed "no survivor count in mutation_test output for $package" \
      "$config"
    return
  fi

  # mutation_test counts a timed-out mutant as undetected. The mutant
  # changed what the tests do, so it counts as detected here, and a test
  # that hangs under load cannot raise the count. The hang itself fails
  # the gate, because a test that can hang under a mutant should fail fast.
  survivors=$((undetected - timeouts))
  if [ "$timeouts" -gt 0 ]; then
    echo "  --- Timed-out mutants ---"
    print_timeouts "$report_dir"
    gate_failed \
      "$package: timed-out mutants: $timeouts; make the test that hangs under each one fail fast — see $report_dir" \
      "$package_dir/"
  fi

  echo "Surviving mutants in $package: $survivors (baseline $baseline)"
  if [ "$survivors" -gt "$baseline" ]; then
    gate_failed \
      "$package: $survivors surviving mutants, baseline $baseline — see $report_dir" \
      "$package_dir/"
  elif [ "$survivors" -lt "$baseline" ]; then
    echo "Fewer survivors than the baseline: lower the $package line of .mutation-baseline to $survivors."
  fi
}

# gate_paths PACKAGE: the paths PACKAGE's gate reads: the files its config
# mutates, the tests its command runs, the config, and the shared rules.
# A directory ends in a slash, and a file entry may hold a `*`.
gate_paths() {
  local package_dir="packages/$1"
  local config="$PROJECT_ROOT/$package_dir/$MUTATION_CONFIG"
  if [ ! -f "$config" ]; then
    echo "mutation: $1 has no $MUTATION_CONFIG" >&2
    return 1
  fi
  sed -n 's|.*<file>\(.*\)</file>.*|\1|p' "$config" \
    | sed "s|^|$package_dir/|"
  # Each test command's arguments under test/ are what each mutant runs. A
  # command with a working-directory of ../OTHER runs OTHER's tests, which
  # exercise this package's code from the package that consumes it.
  local line dir
  while IFS= read -r line; do
    dir="$package_dir"
    case "$line" in
      *'working-directory="../'*)
        dir="${line#*working-directory=\"../}"
        dir="packages/${dir%%\"*}"
        ;;
    esac
    { echo "$line" | tr ' <>' '\n\n\n' | grep '^test/' || true; } \
      | sed "s|^|$dir/|"
  done < <(sed -n '/<command /p' "$config")
  echo "$package_dir/$MUTATION_CONFIG"
  echo "$MUTATION_RULES"
}

if [ "${1:-}" = "--paths" ]; then
  gate_paths "${2:?--paths needs a package}"
  exit
fi

if [ "$#" -gt 0 ]; then
  packages="$*"
elif [ -n "${CI_MUTATION_PKGS:-}" ]; then
  packages="$CI_MUTATION_PKGS"
else
  packages=""
  for config in "$PROJECT_ROOT"/packages/*/"$MUTATION_CONFIG"; do
    [ -f "$config" ] || continue
    packages="$packages $(basename "$(dirname "$config")")"
  done
fi

# A run of no gates would exit 0 with nothing checked.
if [ -z "${packages// /}" ]; then
  step "Mutation gate"
  gate_failed "no package carries a $MUTATION_CONFIG" "packages/"
  exit $failed
fi

for package in $packages; do
  run_gate "$package"
done

exit $failed
