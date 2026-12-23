#!/usr/bin/env bash
# CI subscript: static analysis (root + per-package).
# Can run standalone for debugging: bash tools/ci/analyze.sh
#
# When CI_CHANGED_PKGS is set (quick mode), only changed packages
# are analyzed and tested. Unset or empty runs all packages.
# When CI_TESTS_WITH_COVERAGE=1 (full mode), packages are analyzed only:
# coverage.sh runs their tests once, with coverage.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 1. Root analysis ──────────────────────────────────────────────
# The root context holds every workspace package's lib/, so this run is
# where the analyzer plugin (packages/rove_analyzer_plugin) reports.
step "Analyze (root, with the analyzer plugin)"
flutter analyze --fatal-infos --no-pub

# ── 1b. dart_code_linter rules (not run by flutter analyze) ──────
# Covers root app and all packages in a single pass (~10s).
step "Lint (dart_code_linter)"
dart run dart_code_linter:metrics analyze --reporter=console lib packages/*/lib

# ── 2. Per-package analyze + test ─────────────────────────────────
if [ "${CI_TESTS_WITH_COVERAGE:-0}" = "1" ]; then
  run_tests=0
  step "Analyze packages (tests run with coverage)"
else
  run_tests=1
  step "Analyze and test packages"
fi
pkg_pids=()
pkg_names=()
pkg_logs=()
pkg_log_dir="$(mktemp -d)"

# Build list of packages to check.
if [ -n "${CI_CHANGED_PKGS:-}" ]; then
  # Quick mode: only changed packages (excluding root ".").
  read -ra _changed <<< "$CI_CHANGED_PKGS"
  target_pkgs=()
  for p in "${_changed[@]}"; do
    # Skip root app — handled by root analysis and test.sh.
    [ "$p" = "." ] && continue
    # Normalize: ensure trailing slash for consistency.
    target_pkgs+=("${p%/}/")
  done
else
  # Full mode: all packages.
  target_pkgs=()
  for pkg in packages/*/; do
    target_pkgs+=("$pkg")
  done
fi

# Packages that link thermion test one after another. Each `flutter test`
# takes the lock of thermion's native build hook, a waiter gives up after
# five minutes, and a cold build on a busy runner takes longer than that.
native_turn=""

# `+` keeps an empty array from tripping set -u under bash 3.2 (macOS).
for pkg in ${target_pkgs[@]+"${target_pkgs[@]}"}; do
  if [ -f "$pkg/pubspec.yaml" ]; then
    pkg_names+=("$pkg")
    pkg_log="$pkg_log_dir/$(basename "$pkg").log"
    pkg_logs+=("$pkg_log")
    wait_for=""
    done_file=""
    if [ "$run_tests" = 1 ] && grep -q '^  thermion' "$pkg/pubspec.yaml"; then
      wait_for="$native_turn"
      done_file="$pkg_log.done"
      native_turn="$done_file"
    fi
    (
      if [ -n "$done_file" ]; then trap 'touch "$done_file"' EXIT; fi
      cd "$pkg"
      # Without plugins: the plugin analyzes the whole workspace from any
      # package, and the root run above already reports it.
      flutter analyze --fatal-infos --no-pub --no-plugins
      while [ -n "$wait_for" ] && [ ! -e "$wait_for" ]; do sleep 1; done
      if grep -q 'sdk: flutter' pubspec.yaml; then
        if [ "$run_tests" = 1 ] && [ -d test ]; then flutter test --no-pub; fi
      else
        if [ "$run_tests" = 1 ] && [ -d test ]; then dart test; fi
      fi
    ) > "$pkg_log" 2>&1 &
    pkg_pids+=($!)
  fi
done

for i in ${pkg_pids[@]+"${!pkg_pids[@]}"}; do
  if ! wait "${pkg_pids[$i]}"; then
    fail "${pkg_names[$i]}"
    echo ""
    echo "── ${pkg_names[$i]} output ──"
    # Show analysis errors and test failures, skip noisy dep resolution.
    # Flutter's compact reporter marks failing tests with [E] and prints
    # the assertion + stack after them — the previous filter matched
    # only summary lines, so failure diagnostics never reached the CI
    # log (two intermittent failures shipped zero test names).
    grep -E -A 30 '\[E\]' "${pkg_logs[$i]}" |
      grep -v -E '^\d\d:\d\d \+[0-9]+' || true
    grep -E '(error •|warning •|FAIL|❌|Some tests failed)' \
      "${pkg_logs[$i]}" || {
      # A crash of the tool names its exception above the first stack
      # frame, which the tail of a long trace cuts off.
      grep -m1 -B 10 -A 5 '^#0 ' "${pkg_logs[$i]}" || true
      tail -20 "${pkg_logs[$i]}"
    }
    echo "── end ${pkg_names[$i]} ──"
  else
    # Print test summary line for passing packages
    tail -1 "${pkg_logs[$i]}" | grep -q 'passed' && tail -1 "${pkg_logs[$i]}"
  fi
done
rm -rf "$pkg_log_dir"

exit $failed
