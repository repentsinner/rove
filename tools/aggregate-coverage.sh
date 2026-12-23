#!/usr/bin/env bash
# aggregate-coverage.sh — Collect per-package coverage and merge into
# a single combined lcov report.
#
# Flutter packages: `flutter test --coverage` produces lcov.info natively.
# Pure Dart packages: `dart test --coverage-path` produces lcov.info.
#
# Output: coverage/combined-lcov.info (root + all packages), one record
# per source file.
#
# This run is the package test run in CI's full mode, so a package whose
# tests fail fails the script. The other packages still run, so one run
# reports every failing package. Exits 1 when any package failed.
#
# Usage: tools/aggregate-coverage.sh

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"

COMBINED="$PROJECT_ROOT/coverage/combined-lcov.info"
mkdir -p "$PROJECT_ROOT/coverage"

# Start with root coverage (already collected by CI step 10).
if [[ -f "$PROJECT_ROOT/coverage/lcov.info" ]]; then
  cp "$PROJECT_ROOT/coverage/lcov.info" "$COMBINED"
else
  : > "$COMBINED"
fi

failed_pkgs=()

for pkg in packages/*/; do
  [[ -f "$pkg/pubspec.yaml" ]] || continue
  [[ -d "$pkg/test" ]] || continue

  pkg_name="$(basename "$pkg")"

  if grep -q 'sdk: flutter' "$pkg/pubspec.yaml"; then
    # Flutter package — produces lcov.info directly.
    echo "Collecting coverage: $pkg_name (flutter)"
    (cd "$pkg" && flutter test --no-pub --coverage --timeout=60s) || {
      echo "  ❌ $pkg_name: tests failed"
      failed_pkgs+=("$pkg_name")
      continue
    }

    if [[ -f "$pkg/coverage/lcov.info" ]]; then
      # Rewrite SF: paths to be relative to project root.
      sed "s|^SF:lib/|SF:${pkg}lib/|" "$pkg/coverage/lcov.info" >> "$COMBINED"
      echo "  Merged ${pkg_name}/coverage/lcov.info"
    fi
  else
    # Pure Dart package — `dart test` writes lcov itself. The package
    # filter is explicit because a workspace run otherwise reports on
    # every workspace package the tests load.
    #
    # One suite at a time: with suites loading in parallel on a cold
    # kernel cache, a suite can fail to load with "Connection closed
    # before full header was received" on the VM service socket, and the
    # runner then never exits. CI always starts cold.
    echo "Collecting coverage: $pkg_name (dart)"
    rm -f "$pkg/coverage/lcov.info"
    (cd "$pkg" && dart test --exclude-tags hardware --concurrency=1 \
      --coverage-path=coverage/lcov.info \
      --coverage-package="^${pkg_name}\$") || {
      echo "  ❌ $pkg_name: tests failed"
      failed_pkgs+=("$pkg_name")
      continue
    }

    if [[ -f "$pkg/coverage/lcov.info" ]]; then
      # SF: paths are absolute; make them relative to the project root.
      sed "s|^SF:$PROJECT_ROOT/|SF:|" "$pkg/coverage/lcov.info" >> "$COMBINED"
      echo "  Merged ${pkg_name}/coverage/lcov.info"
    fi
  fi
done

# The root suite reports on workspace packages that their own suites
# report on too, so a file can have several records. Merge them into one
# record per file: a line counts once, and is hit when any record hits it.
# Readers of the combined report then need no knowledge of the overlap.
awk '
  /^SF:/ { file = substr($0, 4); if (!(file in order)) { order[file] = ++files; name[files] = file } }
  /^DA:/ {
    split(substr($0, 4), da, ",")
    key = file SUBSEP da[1]
    if (!(key in hits)) { lines[file] = lines[file] " " da[1]; hits[key] = 0 }
    if (da[2] > hits[key]) hits[key] = da[2]
  }
  END {
    for (i = 1; i <= files; i++) {
      file = name[i]; found = 0; hit = 0
      print "SF:" file
      n = split(substr(lines[file], 2), nums, " ")
      for (j = 1; j <= n; j++) {
        count = hits[file SUBSEP nums[j]]
        print "DA:" nums[j] "," count
        found++; if (count > 0) hit++
      }
      print "LF:" found
      print "LH:" hit
      print "end_of_record"
    }
  }
' "$COMBINED" > "$COMBINED.merged"
mv "$COMBINED.merged" "$COMBINED"

echo ""
echo "Combined coverage written to $COMBINED"

# `+` keeps an empty array from tripping set -u under bash 3.2 (macOS).
if [ ${#failed_pkgs[@]} -gt 0 ]; then
  echo "Package tests failed: ${failed_pkgs[*]+${failed_pkgs[*]}}"
  exit 1
fi
