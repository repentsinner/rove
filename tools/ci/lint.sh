#!/usr/bin/env bash
# CI subscript: restricted imports, bloc lint, domain purity, dependency
# validation, DCL checks, dart fix gate.
# Can run standalone for debugging: bash tools/ci/lint.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 4. Restricted imports ─────────────────────────────────────────
step "Check restricted imports"
bash tools/lint-restricted-imports.sh

# ── 4b. Package boundary enforcement ─────────────────────────────
step "Check package boundary imports"
bash tools/lint-boundary.sh || {
  fail "Package boundary violations found"
  # Violations already printed by lint-boundary.sh
}

# ── 4d. §spec:backend-seam backend seam boundary ratchet ──────────────────────
step "Check §spec:backend-seam backend seam boundary"
bash tools/lint-seam-boundary.sh || {
  fail "§spec:backend-seam seam boundary violations found"
  # Violations already printed by the subscript.
}

# ── 4e. Mutation gate paths (§spec:ci-coverage-gates) ────────────
step "Check mutation gate path filters"
bash tools/lint-mutation-paths.sh || {
  fail "Mutation gate path filters miss a gated path"
  record_failure "mutation-paths" "tools/lint-mutation-paths.sh" \
    "a mutation_test.xml path is not covered by its workflow path filter"
}

# ── 4f. Bloc lint (§spec:code-quality-static-analysis) ───────────
step "Check bloc lint"
bash tools/lint-bloc.sh || {
  fail "bloc_lint reported a bloc or a cubit"
  record_failure "bloc-lint" "tools/lint-bloc.sh" \
    "a bloc or a cubit breaks a rule of bloc_lint"
}

# ── 5. Domain purity — no Flutter imports ─────────────────────────
step "Domain purity — no Flutter imports"
dirs=""
for pkg in "${DOMAIN_PKGS[@]}"; do
  [ -d "$pkg/lib" ] && dirs="$dirs $pkg/lib/"
done
if [ -n "$dirs" ]; then
  flutter_violations="$(grep -rn 'import.*package:flutter' $dirs 2>/dev/null || true)"
  if [ -n "$flutter_violations" ]; then
    fail "Domain packages must not import package:flutter"
    while IFS= read -r line; do
      file_line="${line%%:import*}"
      record_failure "domain-purity-flutter" "$file_line" "imports package:flutter"
    done <<< "$flutter_violations"
  fi
fi

# ── 6. Domain purity — no dart:io imports ─────────────────────────
step "Domain purity — no dart:io imports"
dirs=""
for pkg in "${DOMAIN_PKGS[@]}"; do
  [ -d "$pkg/lib" ] && dirs="$dirs $pkg/lib/"
done
if [ -n "$dirs" ]; then
  dartio_violations="$(grep -rn 'import.*dart:io' $dirs 2>/dev/null || true)"
  if [ -n "$dartio_violations" ]; then
    fail "Domain packages must not import dart:io"
    while IFS= read -r line; do
      file_line="${line%%:import*}"
      record_failure "domain-purity-dartio" "$file_line" "imports dart:io"
    done <<< "$dartio_violations"
  fi
fi

# ── 7. Dependency validation ────────────────────────────────────
step "Validate dependencies"
dart run dependency_validator

# ── 8. DCL checks ────────────────────────────────────────────────
step "Check unused code"
dart run dart_code_linter:metrics check-unused-code lib

step "Check unused files (advisory)"
dart run dart_code_linter:metrics check-unused-files lib || true

step "Check unnecessary nullable"
dart run dart_code_linter:metrics check-unnecessary-nullable lib

# ── 9. dart fix gate ──────────────────────────────────────────────
step "Check dart fix"
output="$(dart fix --dry-run 2>&1)"
echo "$output"
grep -q 'Nothing to fix!' <<<"$output" || {
  fail "dart fix has pending fixes"
  record_failure "dart-fix" "" "dart fix has pending fixes — run: dart fix --apply"
}

exit $failed
