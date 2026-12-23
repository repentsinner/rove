#!/usr/bin/env bash
# CI subscript: linuxcnc_ws wire-schema contract (SPEC §spec:wire-protocol).
# Can run standalone for debugging: bash tools/ci/proto.sh
#
# Gates:
#   1. buf lint        — schema style.
#   2. buf breaking    — WIRE_JSON compatibility against origin/main;
#                        a schema change that breaks the deployed wire
#                        fails here, not in review.
#   3. buf generate    — freshness: regenerate both language sides and
#                        the conformance vectors, then fail on drift
#                        (generated code is checked in; the schema is
#                        the source of truth).
#
# Bootstraps its own toolchain (buf + protoc via tools/setup-buf.sh,
# uv via tools/setup-python.sh) so the GitHub Actions workflow needs no
# extra step — tools/ci.sh remains the single source of truth.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

BRIDGE_DIR="$PROJECT_ROOT/bridge/linuxcnc_ws"
GENERATED_PATHS=(
  "bridge/linuxcnc_ws/src/linuxcnc_ws/generated"
  "packages/linuxcnc_protocol/lib/src/generated"
  "bridge/linuxcnc_ws/conformance"
)

resolve_buf
resolve_uv

# ── Schema: lint ──────────────────────────────────────────────────
step "Schema: buf lint"
"$BUF" lint || {
  fail "buf lint"
  record_failure "proto-lint" "proto" "buf lint failed"
}

# ── Schema: breaking-change gate ──────────────────────────────────
# Compare against origin/main. Skipped when origin/main has no schema
# yet (first introduction) or the ref is unavailable (shallow clone).
step "Schema: buf breaking (against origin/main)"
if git rev-parse --verify --quiet origin/main >/dev/null \
  && git cat-file -e origin/main:buf.yaml 2>/dev/null; then
  "$BUF" breaking --against "$PROJECT_ROOT/.git#branch=origin/main" || {
    fail "buf breaking"
    record_failure "proto-breaking" "proto" \
      "wire-breaking schema change vs origin/main"
  }
else
  echo "origin/main has no schema (or ref unavailable) — skipping"
fi

# ── Generated code and vectors: freshness ─────────────────────────
step "Schema: regenerate (buf generate + conformance vectors)"
(cd "$PROJECT_ROOT" && "$BUF" generate) || {
  fail "buf generate"
  record_failure "proto-generate" "buf.gen.yaml" "buf generate failed"
}
# Generated Dart is normalized with the repo formatter so the
# freshness diff is formatter-stable.
dart format "$PROJECT_ROOT/packages/linuxcnc_protocol/lib/src/generated" \
  >/dev/null
(cd "$BRIDGE_DIR" && "$UV" run --frozen python -m tests.gen_conformance) || {
  fail "conformance vectors"
  record_failure "proto-conformance" "bridge/linuxcnc_ws/tests/gen_conformance.py" \
    "vector regeneration failed"
}

step "Schema: freshness diff"
if ! git -C "$PROJECT_ROOT" diff --exit-code -- "${GENERATED_PATHS[@]}"; then
  fail "generated code drift"
  record_failure "proto-freshness" "proto" \
    "checked-in generated code does not match the schema — commit the regenerated files"
fi

exit $failed
