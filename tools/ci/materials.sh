#!/usr/bin/env bash
# CI subscript: the committed .filamat blobs match their .mat sources,
# compiled by the matc that matches thermion's Filament.
# Can run standalone for debugging: bash tools/ci/materials.sh
#
# Why this check exists
# --------------------
# The compiled materials are committed, because CD builds the app with
# `flutter build --no-pub` and never compiles them — so whatever is in git is
# what ships. That makes them a generated artifact under version control, and
# generated artifacts under version control go stale in two ways:
#
#   1. A .mat source is edited and nobody recompiles.
#   2. thermion moves to a new Filament release, so the material *format*
#      version moves, and the committed blobs no longer parse at runtime. That
#      failure is a render-thread SIGABRT at startup, not an error message.
#
# matc is deterministic — the same source, version and flags produce
# byte-identical output — so recompiling and diffing is a sound check rather
# than a flaky one.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
MATERIALS_SRC="$PROJECT_ROOT/materials"
MATERIALS_DST="$PROJECT_ROOT/assets/materials"

# One blob per material carrying every backend the app ships on: Metal for
# macOS, OpenGL and Vulkan for Linux and Windows. A per-platform split would be
# leaner, but it costs ~0.5 MB total here and would need per-platform asset
# selection at load time; see SPEC §spec:materials-lighting.
MATC_BACKENDS=(-a opengl -a metal -a vulkan)

step "Materials match their sources"

# Local runs may not have the Filament toolchain installed. Skip loudly
# rather than fail — never silently, and never in CI, where the check is the
# whole point (the same split conformance.sh uses).
if ! command -v matc >/dev/null 2>&1; then
    if [ -n "${GITHUB_ACTIONS:-}" ]; then
        fail "matc not found in PATH — the workflow must install it before this check"
        exit "${failed:-1}"
    fi
    echo "  skip — matc not installed; run ./tools/setup-toolchain.sh matc to check materials"
    exit 0
fi

# matc must come from thermion's Filament release, or it emits a package the
# runtime cannot parse. setup-matc.sh records the release it installed.
desired="$("$PROJECT_ROOT/tools/resolve-filament-version.sh")"
marker="$(cd "$(dirname "$(command -v matc)")/.." && pwd)/.filament-version"
installed=""
[ -f "$marker" ] && installed="$(cat "$marker")"
if [ "$installed" != "$desired" ]; then
    fail "matc is from Filament ${installed:-unknown}, thermion bundles $desired — run ./tools/setup-toolchain.sh matc"
    exit "${failed:-1}"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

drift=()
for mat in "$MATERIALS_SRC"/*.mat; do
    name="$(basename "${mat%.mat}")"
    matc "${MATC_BACKENDS[@]}" -o "$tmp/$name.filamat" "$mat"
    if ! cmp -s "$tmp/$name.filamat" "$MATERIALS_DST/$name.filamat"; then
        drift+=("$name.filamat")
    fi
done

# tech_vis_thermion ships its billboard material as a package asset, built
# beside its own sources.
PACKAGE_DIR="$PROJECT_ROOT/packages/tech_vis_thermion"
for mat in "$PACKAGE_DIR"/materials/*.mat; do
    name="$(basename "${mat%.mat}")"
    matc "${MATC_BACKENDS[@]}" -o "$tmp/package-$name.filamat" "$mat"
    if ! cmp -s "$tmp/package-$name.filamat" "$PACKAGE_DIR/assets/materials/$name.filamat"; then
        drift+=("tech_vis_thermion/$name.filamat")
    fi
done

# The tech_lines consumer styles, built the way compile-materials builds
# them.
mkdir -p "$tmp/styles"
"$PROJECT_ROOT/tools/compile-line-styles.sh" "$tmp/styles"
for blob in "$tmp/styles"/*.filamat; do
    name="$(basename "$blob")"
    if ! cmp -s "$blob" "$MATERIALS_DST/$name"; then
        drift+=("$name")
    fi
done

if [ ${#drift[@]} -gt 0 ]; then
    fail "committed materials are stale: ${drift[*]}"
    echo "  Recompile and commit them:" >&2
    echo "    ./tools/build.sh compile-materials && git add assets/materials packages/tech_vis_thermion/assets/materials" >&2
    echo "  Compiled against Filament $desired with: matc ${MATC_BACKENDS[*]}" >&2
fi

exit "${failed:-0}"
