#!/usr/bin/env bash
# CI subscript: integration tests.
# Can run standalone for debugging: bash tools/ci/integration.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/_helpers.sh"

# ── 11. Integration tests ───────────────────────────────────────
step "Integration tests"
flutter test --no-pub test/integration/ --timeout=60s --exclude-tags hardware

exit $failed
