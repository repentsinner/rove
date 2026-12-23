#!/usr/bin/env bash
# Shared helpers for CI subscripts.
# Source this file — do not execute directly.
#
# Provides: step(), fail(), record_failure(), DOMAIN_PKGS,
#           PROJECT_ROOT, failure tracking (failed, failures array),
#           CI_FAILURES_LOG path.
set -euo pipefail

PROJECT_ROOT="${PROJECT_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
cd "$PROJECT_ROOT"

# Structured failure log: check|file:line|message
# Shared across subscripts via a well-known path.
CI_FAILURES_LOG="${CI_FAILURES_LOG:-$PROJECT_ROOT/ci-failures.log}"
export CI_FAILURES_LOG

# Pure-Dart packages that must not import Flutter or dart:io: the domain
# packages and the application layer above them.
DOMAIN_PKGS=(
  packages/camera_rig
  packages/grblhal_protocol
  packages/linuxcnc_protocol
  packages/gcode_core
  packages/cnc_machine_domain
  packages/cnc_scene_description
  packages/rove_domain
  packages/rove_application
  packages/rove_presentation
)

failed=0
failures=()

step() {
  echo ""
  echo "━━━ $1 ━━━"
}

fail() {
  echo "FAILED: $1"
  failures+=("$1")
  failed=1
}

# Record a structured failure to ci-failures.log.
# Usage: record_failure "check_name" "file:line" "message"
record_failure() {
  local check="${1:-unknown}"
  local location="${2:-}"
  local message="${3:-}"
  echo "${check}|${location}|${message}" >> "$CI_FAILURES_LOG"
}

# Resolve the toolchain directory shared across git worktrees: the
# main checkout's toolchain/ when present, the local one otherwise
# (same convention as activate-env.sh).
#
# sed reads the whole listing rather than `head -1`, which exits after the
# first line: git then dies of SIGPIPE writing the rest, and under pipefail
# a long listing (many worktrees) fails the caller.
resolve_main_worktree() {
  if git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -C "$PROJECT_ROOT" worktree list --porcelain | sed -n '1s/^worktree //p'
  else
    echo "$PROJECT_ROOT"
  fi
}

# Resolve uv: a bootstrap tool (SPEC §spec:toolchain), taken from PATH and
# installed per-user by tools/setup-python.sh when absent. Sets UV.
#
# The pin is `required-version` in bridge/linuxcnc_ws/pyproject.toml, which
# uv enforces itself: an older uv refuses to run against the project rather
# than passing unremarked, which is how this once ran 0.8.0 against a
# pinned 0.11.19 for months. The interpreter and package cache stay in uv's
# shared per-user stores.
resolve_uv() {
  case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
  esac
  if ! command -v uv >/dev/null 2>&1; then
    step "Bootstrap Python toolchain (uv)"
    bash "$PROJECT_ROOT/tools/setup-python.sh"
  fi
  UV="$(command -v uv)"
}

# Resolve the container runtime for Linux-container jobs: podman by
# default, docker as fallback (SPEC §spec:sim-development-loop — podman ships on GitHub's
# Ubuntu runners and on the development host). Sets CONTAINER_RUNTIME
# and returns non-zero when neither runtime is usable; callers decide
# whether that is a loud skip or a failure.
resolve_container_runtime() {
  local runtime
  for runtime in podman docker; do
    if command -v "$runtime" >/dev/null 2>&1 \
      && "$runtime" info >/dev/null 2>&1; then
      CONTAINER_RUNTIME="$runtime"
      return 0
    fi
  done
  CONTAINER_RUNTIME=""
  return 1
}

# List the test tags a run against journey target $1 excludes: the tags of
# the capabilities the target does not declare
# (test/journeys/journey_capabilities.dart, SPEC
# §spec:backend-agnostic-journeys), and of its parity gaps, which the
# controller has and Rove's backend for it does not. Prints each exclusion
# with its capability and which of the two it is, and sets
# JOURNEY_EXCLUDED_TAGS to the tags, comma-separated.
journey_exclusions() {
  local target="$1" listing tag capability reason
  # Captured first, so a failure of the tool fails the caller.
  listing="$(dart "$PROJECT_ROOT/tools/journey_excluded_tags.dart" "$target")"
  JOURNEY_EXCLUDED_TAGS=""
  while read -r tag capability reason; do
    [ -n "$tag" ] || continue
    if [ "$reason" = parity-gap ]; then
      echo "excluded on $target: $tag (parity gap: the controller has $capability, Rove's backend for it does not)"
    else
      echo "excluded on $target: $tag (the target lacks $capability)"
    fi
    JOURNEY_EXCLUDED_TAGS="${JOURNEY_EXCLUDED_TAGS:+$JOURNEY_EXCLUDED_TAGS,}$tag"
  done <<<"$listing"
}

# Build the LinuxCNC sim container image (SPEC §spec:binding-conformance, §spec:sim-development-loop), with
# linuxcnc-uspace pinned to tools/versions.yaml. Requires
# CONTAINER_RUNTIME (resolve_container_runtime). Sets
# LINUXCNC_SIM_IMAGE and LINUXCNC_VERSION; returns non-zero when the
# pin is missing or the build fails.
build_linuxcnc_sim_image() {
  # Capture-then-eval: process substitution is unreliable in some
  # sandboxed shells, and the output is trusted (our own script).
  local versions
  versions="$(bash "$PROJECT_ROOT/tools/parse-versions.sh")"
  eval "$versions"
  if [ -z "${LINUXCNC_VERSION:-}" ]; then
    echo "linuxcnc.version not set in tools/versions.yaml" >&2
    return 1
  fi
  LINUXCNC_SIM_IMAGE="linuxcnc-ws-conformance:$LINUXCNC_VERSION"
  # CI keeps the built image in an archive between runs, so a run does not
  # fetch LinuxCNC's packages from linuxcnc.org, which times out under
  # load. An archive that exists is loaded; one that does not is written
  # after the build. The cache key covers what the image is built from.
  local archive="${LINUXCNC_SIM_IMAGE_ARCHIVE:-}"
  if [ -n "$archive" ] && [ -f "$archive" ]; then
    "$CONTAINER_RUNTIME" load --input "$archive"
    return
  fi
  "$CONTAINER_RUNTIME" build \
    --file "$PROJECT_ROOT/bridge/linuxcnc_ws/conformance_ci/Dockerfile" \
    --build-arg "LINUXCNC_DEB_VERSION=1:$LINUXCNC_VERSION" \
    --tag "$LINUXCNC_SIM_IMAGE" \
    "$PROJECT_ROOT/bridge/linuxcnc_ws/conformance_ci" || return
  if [ -n "$archive" ]; then
    "$CONTAINER_RUNTIME" save --output "$archive" "$LINUXCNC_SIM_IMAGE"
  fi
}

# Build the grblHAL sim container image (sim/grblhal), with the
# grblHAL/Simulator commit pinned in tools/versions.yaml. Requires
# CONTAINER_RUNTIME (resolve_container_runtime). Sets GRBLHAL_SIM_IMAGE
# and GRBLHAL_SIM_COMMIT; returns non-zero when the pin is missing or the
# build fails.
build_grblhal_sim_image() {
  local versions
  versions="$(bash "$PROJECT_ROOT/tools/parse-versions.sh")"
  eval "$versions"
  if [ -z "${GRBLHAL_SIM_COMMIT:-}" ]; then
    echo "grblhal_sim.commit not set in tools/versions.yaml" >&2
    return 1
  fi
  GRBLHAL_SIM_IMAGE="grblhal-sim:${GRBLHAL_SIM_COMMIT:0:12}"
  "$CONTAINER_RUNTIME" build \
    --file "$PROJECT_ROOT/sim/grblhal/Containerfile" \
    --build-arg "GRBLHAL_SIM_COMMIT=$GRBLHAL_SIM_COMMIT" \
    --tag "$GRBLHAL_SIM_IMAGE" \
    "$PROJECT_ROOT/sim/grblhal"
}

# Resolve buf. setup-buf.sh installs buf and protoc into the shared
# toolchain at the versions in tools/versions.yaml, and is a no-op when the
# installed binaries already match. It runs on every resolve because a
# toolchain that merely exists can predate a version bump, and stale protoc
# output fails the freshness diff with no hint of the cause. Sets BUF.
resolve_buf() {
  step "Wire-schema toolchain (buf + protoc)"
  bash "$PROJECT_ROOT/tools/setup-buf.sh" || return 1
  BUF="$(resolve_main_worktree)/toolchain/buf/bin/buf"
}
