#!/usr/bin/env bash
# CI subscript: the committed dependency-injection code matches what its
# sources generate.
# Can run standalone for debugging: bash tools/ci/di.sh
#
# Why this check exists
# --------------------
# The generated DI files are committed, because the app imports
# injection.config.dart directly and no build step regenerates it. That makes
# them a generated artifact under version control, and this one failed
# silently for months: @InjectableInit carried no externalPackageModulesBefore
# while injectable had dropped auto-discovery, so regenerating produced an
# initializer that registered *nothing* (#773). The committed file stayed
# correct only because nobody regenerated it.
#
# A broken initializer is not a subtle fault — configureOpenDependencies()
# eagerly resolves two BLoCs, so the app dies at startup before it draws a
# frame. Nothing else catches it: CD builds with --no-pub, and no other check
# runs the generator.
#
# Regeneration is deterministic once its output is formatted, so recompiling
# and diffing is a sound check rather than a flaky one. The generator emits
# unformatted code — dart format normalises it to what is committed — so the
# format step here is required, not cosmetic.
#
# On failure the regenerated files are left in the working tree: that diff is
# the fix, ready to inspect and commit.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# The only tracked generator outputs in the tree. Kept explicit so an
# unrelated dirty file cannot fail this check, and so a newly generated file
# that nobody committed shows up as an omission here rather than passing
# unnoticed.
GENERATED=(
  "lib/di/injection.config.dart"
  "packages/rove_application/lib/src/di/injection.module.dart"
  "packages/rove_presentation/lib/src/di/injection.module.dart"
  "packages/rove_infrastructure/lib/src/di/injection.module.dart"
)

step "Generated DI matches its sources"

# Refuse to run against a tree that is already dirty in these paths — the
# diff afterwards could not distinguish drift from the caller's own edits.
if ! git -C "$PROJECT_ROOT" diff --quiet -- "${GENERATED[@]}"; then
    fail "generated DI files have uncommitted changes; commit or restore them before running this check"
    exit "${failed:-1}"
fi

# Sub-package codegen first: the root generator reads the module classes they
# produce.
for pkg in packages/rove_application packages/rove_presentation packages/rove_infrastructure; do
    (cd "$PROJECT_ROOT/$pkg" && flutter pub run build_runner build --delete-conflicting-outputs) \
        >/dev/null 2>&1 || { fail "build_runner failed in $pkg"; exit "${failed:-1}"; }
done
(cd "$PROJECT_ROOT" && flutter pub run build_runner build --delete-conflicting-outputs) \
    >/dev/null 2>&1 || { fail "build_runner failed at the root"; exit "${failed:-1}"; }

# The generator's own formatting is not canonical; normalise before diffing.
(cd "$PROJECT_ROOT" && dart format "${GENERATED[@]}") >/dev/null 2>&1

if ! git -C "$PROJECT_ROOT" diff --quiet -- "${GENERATED[@]}"; then
    drifted=$(git -C "$PROJECT_ROOT" diff --name-only -- "${GENERATED[@]}" | tr '\n' ' ')
    fail "committed DI is stale: $drifted"
    echo "  Regenerated output differs from what is committed. The working tree now" >&2
    echo "  holds the regenerated files — inspect and commit them:" >&2
    echo "    git diff -- ${GENERATED[*]}" >&2
    echo "  A dropped registration here means the app registers nothing and dies at" >&2
    echo "  startup; check the diff for missing PackageModule().init calls." >&2
fi

exit "${failed:-0}"
