#!/usr/bin/env bash
# CI subscript: governance markdown lint, heading addressing, spec lint.
# Can run standalone for debugging: bash tools/ci/governance.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 4b. Governance markdown lint ────────────────────────────────
# markdownlint-cli2 is owned tier (§spec:toolchain): the gate invokes it and
# its rule set changes between releases. It is not installed into toolchain/ —
# `npx <pkg>@<version>` resolves the exact version on demand, so the pin in
# versions.yaml is the enforcement. Node itself is bootstrap tier, supplied by
# the developer or the runner image, so say so plainly when it is absent
# rather than failing inside npx.
step "Markdown lint (governance files)"
MARKDOWNLINT_CLI2_VERSION="$(bash "$PROJECT_ROOT/tools/parse-versions.sh" 2>/dev/null \
  | sed -n 's/^export MARKDOWNLINT_CLI2_VERSION="\(.*\)"$/\1/p')"
if [ -z "$MARKDOWNLINT_CLI2_VERSION" ]; then
  fail "markdownlint: no markdownlint_cli2_version in tools/versions.yaml"
elif ! command -v npx >/dev/null 2>&1; then
  fail "markdownlint: npx not found — Node is bootstrap tier (§spec:toolchain), install it"
else
  npx "markdownlint-cli2@$MARKDOWNLINT_CLI2_VERSION" SPEC.md ROADMAP.md README.md \
    || fail "markdownlint"
fi

step "Heading addressing lint"
bash tools/heading-addressing-lint.sh || fail "heading-addressing-lint"

step "Spec status lint"
bash tools/spec-status-lint.sh || fail "spec-status-lint"

step "Spec coverage gate"
bash tools/spec-coverage.sh --gate || fail "spec-coverage"

step "Changelog lint"
bash tools/changelog-lint.sh || fail "changelog-lint"

exit $failed
