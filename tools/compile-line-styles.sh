#!/usr/bin/env bash
# Builds the app's tech_lines consumer styles into OUT_DIR, one body and
# one edge material each, with the tools/compile_style.sh of the tech_lines
# release the app resolves and the matc on PATH.
#
# Usage: tools/compile-line-styles.sh OUT_DIR
#
# The ground grid style is ground_fade.fs, which ground_fill.mat also
# includes, followed by ground_grid_style.fs. compile_style.sh copies one
# source into its build, so the two go in as one file.
#
# Both tools/build.sh compile-materials and tools/ci/materials.sh call this,
# so the committed blobs and the check build them the same way.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PKG_CONFIG="$PROJECT_ROOT/.dart_tool/package_config.json"
MATERIALS_SRC="$PROJECT_ROOT/materials"

die() { echo "compile-line-styles: $*" >&2; exit 1; }

[ $# -eq 1 ] || die "usage: $0 OUT_DIR"
out="$1"

[ -f "$PKG_CONFIG" ] || die "no .dart_tool/package_config.json — run 'flutter pub get' first"
command -v matc >/dev/null 2>&1 || die "matc not found in PATH"

# Resolve tech_lines' package root, as resolve-filament-version.sh resolves
# thermion_dart's. rootUri may be relative to .dart_tool.
TECH_LINES_ROOT="$(python3 - "$PKG_CONFIG" <<'PY'
import json, os, sys
from urllib.parse import urlparse, unquote

cfg = sys.argv[1]
base = os.path.dirname(cfg)
with open(cfg) as fh:
    data = json.load(fh)

for pkg in data.get("packages", []):
    if pkg.get("name") != "tech_lines":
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

[ -n "$TECH_LINES_ROOT" ] || die "tech_lines not found in package_config.json"
compile_style="$TECH_LINES_ROOT/tools/compile_style.sh"
[ -x "$compile_style" ] || die "$compile_style is missing; tech_lines 0.3.0 or later builds styles"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat "$MATERIALS_SRC/ground_fade.fs" "$MATERIALS_SRC/ground_grid_style.fs" \
    >"$tmp/ground_grid.fs"
MATC="$(command -v matc)" "$compile_style" \
    --params "$MATERIALS_SRC/ground_fade.params" \
    ground_grid "$tmp/ground_grid.fs" "$out"
