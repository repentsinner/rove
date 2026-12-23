#!/usr/bin/env bash
# Run CI inside an Ubuntu 24.04 container matching GitHub Actions.
# Catches glibc / shared library differences that macOS masks.
#
# Usage: tools/ci-docker.sh [quick|full]
#
# Requires Docker. The Flutter SDK is installed inside the container
# at the version pinned in .fvmrc.
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-full}"

# Read Flutter version from .fvmrc (single source of truth).
FLUTTER_VERSION=$(grep -o '"flutter": *"[^"]*"' "$PROJECT_ROOT/.fvmrc" | grep -o '[0-9][0-9.]*')
if [ -z "$FLUTTER_VERSION" ]; then
  echo "ERROR: Could not read Flutter version from .fvmrc"
  exit 1
fi

echo "Running CI in Ubuntu 24.04 container (Flutter $FLUTTER_VERSION, mode: $MODE)"

docker run --rm \
  -v "$PROJECT_ROOT:/workspace" \
  -w /workspace \
  -e HOME=/root \
  ubuntu:24.04 \
  bash -c "
    set -euo pipefail

    # APT dependencies matching the quality workflow
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq \
      clang libc++-dev libc++abi-dev libgl-dev libegl-dev \
      libgles-dev libdrm-dev libgbm-dev zlib1g-dev \
      curl git unzip xz-utils zip ca-certificates \
      > /dev/null

    # Install Flutter SDK
    FLUTTER_ARCHIVE=\"flutter_linux_${FLUTTER_VERSION}-stable.tar.xz\"
    curl -fsSL \"https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/\$FLUTTER_ARCHIVE\" \
      -o /tmp/flutter.tar.xz
    tar xf /tmp/flutter.tar.xz -C /opt
    rm /tmp/flutter.tar.xz
    export PATH=\"/opt/flutter/bin:/opt/flutter/bin/cache/dart-sdk/bin:\$PATH\"

    # Trust the mounted workspace
    git config --global --add safe.directory /workspace

    # Disable Flutter analytics in container
    flutter config --no-analytics 2>/dev/null || true
    dart --disable-analytics 2>/dev/null || true

    # Run CI
    bash tools/ci.sh $MODE
  "
