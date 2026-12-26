#!/usr/bin/env bash
# Runs the CI checks locally, one after another.
# Usage: tools/ci.sh [quick|full]
#
# A convenience for a developer's machine; `tools/build.sh ci` delegates to
# it. GitHub Actions never calls it: the quality workflow decides which
# checks gate a pull request and runs the same subscripts as parallel jobs
# (SPEC §spec:ci-pipeline-architecture).
#
# Modes:
#   full  (default) — all checks: format, analyze, test, rebuild budget,
#                      lint, governance, coverage, mutation, integration.
#   quick           — format, analyze, diff-scoped tests, rebuild budget.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PROJECT_ROOT
cd "$PROJECT_ROOT"

CI_DIR="$PROJECT_ROOT/tools/ci"
MODE="${1:-full}"

# Full mode collects coverage, and the coverage run is the test run: the
# root and package suites run once, there, so analyze.sh and test.sh skip
# their own test passes. Quick mode collects no coverage and keeps them.
if [ "$MODE" = "full" ]; then
  export CI_TESTS_WITH_COVERAGE=1
  # Full mode runs every mutation gate. A selection left in the
  # environment by a quick run would narrow it.
  unset CI_MUTATION_PKGS
fi

# Resolve all workspace members from root (single pubspec.lock).
# CI does this once up front; all downstream flutter commands use
# --no-pub to avoid redundant resolution and the "File modified
# during build" race that adds ~10s and a forced rebuild.
flutter pub get --enforce-lockfile 2>/dev/null || flutter pub get
# The analyzer plugin is a package of its own, outside the workspace
# (§spec:code-quality-static-analysis), with its own lockfile.
(cd packages/rove_analyzer_plugin && dart pub get --enforce-lockfile)

# The checks this run makes, in order. tools/ci/run.sh runs them.
checks=()
run_subscript() {
  checks+=("$(basename "$1" .sh)")
}

# ── Diff-scoped package detection (quick mode) ──────────────────
# In quick mode, identify packages changed relative to the merge base.
# Export CI_CHANGED_PKGS so subscripts can scope their work.
if [ "$MODE" = "quick" ]; then
  merge_base=$(git merge-base HEAD origin/main 2>/dev/null || true)
  if [ -n "$merge_base" ]; then
    changed_files=$(git diff --name-only "$merge_base"...HEAD 2>/dev/null || true)
  fi
  # If merge-base detection failed (shallow clone, detached HEAD),
  # fall back to testing all packages.
  if [ -z "${changed_files:-}" ]; then
    echo "Quick mode — could not detect merge base; testing all packages"
    changed_files=$(find . -name '*.dart' -o -name 'pubspec.yaml' | sed 's|^\./||')
  fi

  changed_pkgs=()
  # Check if root app code changed
  if grep -qE '^(lib/|test/|pubspec\.)' <<<"$changed_files"; then
    changed_pkgs+=(".")
  fi
  # Check each package
  for pkg in packages/*/; do
    pkg_name=$(basename "$pkg")
    if grep -q "^packages/$pkg_name/" <<<"$changed_files"; then
      changed_pkgs+=("$pkg")
    fi
  done
  # Conformance vectors are consumed by the Dart linuxcnc_protocol
  # package; a bridge wire change must run its tests too.
  if grep -qE '^(bridge/linuxcnc_ws/(proto|conformance)/|buf\.(gen\.)?yaml)' <<<"$changed_files"; then
    case " ${changed_pkgs[*]-} " in
      *" packages/linuxcnc_protocol/ "*) ;;
      *) changed_pkgs+=("packages/linuxcnc_protocol/") ;;
    esac
  fi
  # Bridge daemon checks run when bridge code or its CI tooling change.
  if grep -qE '^(bridge/|tools/ci/bridge\.sh|tools/setup-python\.sh)' <<<"$changed_files"; then
    CI_BRIDGE_CHANGED=1
  fi
  # Wire-schema contract checks run when the schema, generated code,
  # vectors, or their tooling change.
  if grep -qE '^(bridge/linuxcnc_ws/(proto|conformance)/|bridge/linuxcnc_ws/src/linuxcnc_ws/generated/|bridge/linuxcnc_ws/tests/gen_conformance\.py|packages/linuxcnc_protocol/lib/src/generated/|buf\.(gen\.)?yaml|tools/proto/|tools/ci/proto\.sh|tools/setup-buf\.sh)' <<<"$changed_files"; then
    CI_PROTO_CHANGED=1
  fi
  # Generated DI is regenerated from annotations spread across lib/ and the
  # application/infrastructure packages, and from injectable itself, so any
  # Dart source or dependency change can move it. Docs-only PRs skip it.
  if grep -qE '\.dart$|^pubspec\.(yaml|lock)$|^packages/[^/]+/pubspec\.yaml$' <<<"$changed_files"; then
    CI_DI_CHANGED=1
  fi
  # Binding-conformance checks run when the schema, bridge, or the
  # conformance tooling (including the LinuxCNC pin) change.
  if grep -qE '^(proto/|bridge/|tools/ci/conformance\.sh|tools/versions\.yaml|tools/parse-versions\.sh)' <<<"$changed_files"; then
    CI_CONFORMANCE_CHANGED=1
  fi

  # A package's mutation gate runs when its mutated code, its tests, or
  # the gate itself change, so a pull request that lets a mutant survive
  # fails before it merges rather than after. The paths come from the
  # package's mutation_test.xml (mutation.sh --paths), the same list the
  # mutation job's path filters are checked against
  # (tools/lint-mutation-paths.sh).
  mutation_pkgs=""
  for mutation_config in packages/*/mutation_test.xml; do
    [ -f "$mutation_config" ] || continue
    mutation_pkg="$(basename "$(dirname "$mutation_config")")"
    while IFS= read -r mutation_path; do
      while IFS= read -r changed_file; do
        # Unquoted: a file entry may hold a `*`, and the trailing `*`
        # takes in everything under a directory.
        case "$changed_file" in
          $mutation_path*)
            mutation_pkgs="$mutation_pkgs $mutation_pkg"
            break 2
            ;;
        esac
      done <<<"$changed_files"
    done < <(bash "$CI_DIR/mutation.sh" --paths "$mutation_pkg")
  done
  if grep -qE '^(\.mutation-baseline|tools/ci/mutation\.sh)$' <<<"$changed_files"; then
    # Every gate: mutation.sh reads the packages from the baseline file.
    mutation_pkgs=""
    CI_MUTATION_CHANGED=1
  fi
  if [ -n "$mutation_pkgs" ]; then
    CI_MUTATION_CHANGED=1
  fi
  export CI_MUTATION_PKGS="$mutation_pkgs"

  # `+` keeps an empty array from tripping set -u under bash 3.2 (macOS).
  export CI_CHANGED_PKGS="${changed_pkgs[*]+${changed_pkgs[*]}}"
  echo "Quick mode — changed packages: ${CI_CHANGED_PKGS:-none}"
fi

# ── Checks ───────────────────────────────────────────────────────
run_subscript "$CI_DIR/format.sh"
run_subscript "$CI_DIR/analyze.sh"
run_subscript "$CI_DIR/test.sh"
# Count budgets gate every build, quick or full (§spec:frame-budget-ratchet).
run_subscript "$CI_DIR/count-budget.sh"

# Rebuild count budget (§spec:frame-budget-ratchet): every mode, because a
# view-model change in any package can widen a rove_ui rebuild scope.
run_subscript "$CI_DIR/rebuild-budget.sh"

# Bridge daemon (Python): always in full mode, diff-scoped in quick mode.
if [ "$MODE" = "full" ] || [ "${CI_BRIDGE_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/bridge.sh"
fi

# Wire-schema contract (buf lint/breaking + generated-code freshness):
# always in full mode, diff-scoped in quick mode.
if [ "$MODE" = "full" ] || [ "${CI_PROTO_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/proto.sh"
fi

# LinuxCNC binding conformance (SPEC §spec:binding-conformance): containerized, Linux-only,
# so it runs via Docker (conformance.sh prints a loud skip notice when
# Docker is missing — never silent).
if [ "$MODE" = "full" ] || [ "${CI_CONFORMANCE_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/conformance.sh"
fi

# The app against the LinuxCNC sim (SPEC §spec:sim-development-loop): boots
# a sim of its own in a container and runs every `linuxcnc-sim` test.
if [ "$MODE" = "full" ]; then
  run_subscript "$CI_DIR/sim-app.sh"
fi

# The grblHAL live suite against the grblHAL sim (sim/grblhal).
if [ "$MODE" = "full" ]; then
  run_subscript "$CI_DIR/grblhal-sim-app.sh"
fi

# Generated DI matches its sources. A stale initializer here registers
# nothing and the app dies at startup, and no other check runs the
# generator — CD builds with --no-pub.
if [ "$MODE" = "full" ] || [ "${CI_DI_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/di.sh"
fi

# Committed .filamat blobs match their .mat sources and the Filament release
# thermion bundles. They are generated artifacts under version control —
# CD ships whatever is in git without recompiling — so drift is invisible
# until the render thread aborts at startup.
if [ "$MODE" = "full" ] || [ "${CI_MATERIALS_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/materials.sh"
fi

if [ "$MODE" = "full" ]; then
  run_subscript "$CI_DIR/lint.sh"
  run_subscript "$CI_DIR/governance.sh"
  run_subscript "$CI_DIR/coverage.sh"
  run_subscript "$CI_DIR/integration.sh"
fi

# Mutation gate (§spec:ci-coverage-gates), one gate per package that
# carries a mutation_test.xml. Full mode runs every gate. Quick mode runs
# the gates whose paths changed
# (CI_MUTATION_PKGS), or every gate when the baseline or the gate script
# changed.
if [ "$MODE" = "full" ] || [ "${CI_MUTATION_CHANGED:-0}" = "1" ]; then
  run_subscript "$CI_DIR/mutation.sh"
fi

exec bash "$CI_DIR/run.sh" "${checks[@]}"
