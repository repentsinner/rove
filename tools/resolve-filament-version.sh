#!/usr/bin/env bash
# Print the Filament version that the resolved thermion_dart bundles.
#
# matc compiles .mat sources into a versioned material package. The runtime
# rejects a package it cannot parse ("could not parse the material package for
# material <Name>") and the render thread aborts with SIGABRT — no graceful
# error. So the matc release must match the Filament release thermion ships,
# and that number belongs to thermion, not to us.
#
# Output: bare version, no leading "v" (e.g. "1.75.0").
# Exit 1 with an explanation when the version cannot be established. Never
# guess — a stale guess is what produces the crash this script exists to stop.
#
# Two sources, because the answer moves with how thermion is sourced:
#
#   1. filament.version, a sibling of the thermion_dart package. This is
#      thermion's own source of truth (its build hook reads the same file).
#      Present for git and path sources; absent from the published archive,
#      because it sits above the package root and pub cannot publish that.
#
#   2. The downloaded artifact directory, .dart_tool/thermion_dart/lib/v<ver>/.
#      Covers a hosted thermion, but only after the build hook has run.
#
# Upstream has been asked to expose the version as a public Dart constant,
# which would replace both branches with one lookup.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PKG_CONFIG="$PROJECT_ROOT/.dart_tool/package_config.json"

die() { echo "resolve-filament-version: $*" >&2; exit 1; }

[ -f "$PKG_CONFIG" ] || die "no .dart_tool/package_config.json — run 'flutter pub get' first"

# Resolve thermion_dart's package root. rootUri may be relative to .dart_tool.
THERMION_ROOT="$(python3 - "$PKG_CONFIG" <<'PY'
import json, os, sys
from urllib.parse import urlparse, unquote

cfg = sys.argv[1]
base = os.path.dirname(cfg)
with open(cfg) as fh:
    data = json.load(fh)

for pkg in data.get("packages", []):
    if pkg.get("name") != "thermion_dart":
        continue
    uri = pkg.get("rootUri", "")
    if uri.startswith("file://"):
        path = unquote(urlparse(uri).path)
    else:
        path = os.path.normpath(os.path.join(base, unquote(uri)))
    print(os.path.realpath(path))
    break
PY
)"

[ -n "$THERMION_ROOT" ] || die "thermion_dart not found in package_config.json"
[ -d "$THERMION_ROOT" ] || die "thermion_dart root does not exist: $THERMION_ROOT"

# 1. filament.version beside the package (git / path source).
VERSION_FILE="$(dirname "$THERMION_ROOT")/filament.version"
if [ -f "$VERSION_FILE" ]; then
    # Format: "<repo> <version>" — take the version, or the sole field.
    raw="$(awk 'NF {print ($2 != "" ? $2 : $1); exit}' "$VERSION_FILE")"
    if [ -n "$raw" ]; then
        echo "${raw#v}"
        exit 0
    fi
fi

# 2. Downloaded artifact directory (hosted source, post build hook).
ARTIFACT_DIR="$THERMION_ROOT/.dart_tool/thermion_dart/lib"
if [ -d "$ARTIFACT_DIR" ]; then
    # Newest v* entry; there is normally exactly one.
    raw="$(find "$ARTIFACT_DIR" -maxdepth 1 -type d -name 'v*' -exec basename {} \; \
           | sort -V | tail -1)"
    if [ -n "$raw" ]; then
        echo "${raw#v}"
        exit 0
    fi
fi

die "could not determine the Filament version thermion bundles.
  Looked for:
    $VERSION_FILE
    $ARTIFACT_DIR/v*
  A hosted thermion exposes the version only after its build hook runs;
  build once, then retry."
