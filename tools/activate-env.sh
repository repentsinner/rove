#!/bin/bash
# Activate local toolchain environment
# Uses FVM for Flutter, direct paths for CMake/lcov/DCM
# Usage: source ./tools/activate-env.sh

# When sourced, ${BASH_SOURCE[0]} is the script path and $0 is the parent
# shell. When executed via shebang, bash starts a child process where the
# two are equal; PATH exports apply only to that child
# and evaporate on exit, so commands like `matc` remain unreachable.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "Error: This script must be sourced, not executed directly"
    echo "Usage: source ./tools/activate-env.sh"
    exit 1
fi

# Get project root from this script's location (tools/activate-env.sh).
# ${BASH_SOURCE[0]} is bash-only and is empty under zsh, which would
# resolve the root one level too high and break the toolchain shims. Fall
# back to zsh's %x (current file) and finally $0 so activation works
# regardless of the sourcing shell. The zsh-only ${(%):-%x} sits in a
# branch bash never executes, so it stays parse-safe under bash.
if [ -n "${BASH_SOURCE:-}" ]; then
    _activate_env_self="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
    _activate_env_self="${(%):-%x}"
else
    _activate_env_self="${0}"
fi
PROJECT_ROOT="$(cd "$(dirname "$_activate_env_self")/.." && pwd)"
unset _activate_env_self

# Shared resources (toolchain/, .fvm/) only exist in the main checkout.
# In a git worktree, resolve the main worktree root so we reuse them.
if git -C "$PROJECT_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    MAIN_WORKTREE="$(git -C "$PROJECT_ROOT" worktree list --porcelain | sed -n '1s/^worktree //p')"
else
    MAIN_WORKTREE="$PROJECT_ROOT"
fi
TOOLCHAIN_DIR="$MAIN_WORKTREE/toolchain"

# Source version configuration from YAML
if [[ -f "$PROJECT_ROOT/tools/parse-versions.sh" ]]; then
    source <("$PROJECT_ROOT/tools/parse-versions.sh")
fi

# --- fvm cache path (XDG-compliant) ---
export FVM_CACHE_PATH="${FVM_CACHE_PATH:-$HOME/.local/share/fvm}"

# --- Flutter via FVM ---
# The SDK is resolved from this checkout's .fvmrc pin in fvm's per-user
# cache, not through the .fvm/flutter_sdk link: that link is created by
# `fvm use` and goes stale when a pull changes the pin. Reading the pin also
# lets a worktree on a different version get its own SDK.
_fvm_pin="$(sed -n 's/.*"flutter"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$PROJECT_ROOT/.fvmrc" 2>/dev/null | head -n1)"
if [[ -n "$_fvm_pin" && -d "$FVM_CACHE_PATH/versions/$_fvm_pin" ]]; then
    export FLUTTER_HOME="$FVM_CACHE_PATH/versions/$_fvm_pin"
    export FLUTTER_ROOT="$FLUTTER_HOME"
    export PATH="$FLUTTER_HOME/bin:$PATH"
else
    echo "   WARNING: Flutter ${_fvm_pin:-(no .fvmrc pin)} is not installed"
    echo "   Run: fvm install  (from project root)"
fi
unset _fvm_pin

# --- macOS SDK root (required for toolchain CMake to find C++ headers) ---
if [[ "$OSTYPE" == "darwin"* ]] && command -v xcrun &>/dev/null; then
    export SDKROOT="$(xcrun --show-sdk-path)"
fi

# --- CMake (direct install in toolchain/) ---
export CMAKE_HOME="$TOOLCHAIN_DIR/cmake"
if [[ -d "$CMAKE_HOME/CMake.app/Contents/bin" ]]; then
    # macOS CMake app bundle
    export PATH="$CMAKE_HOME/CMake.app/Contents/bin:$PATH"
elif [[ -d "$CMAKE_HOME/bin" ]]; then
    # Linux/Windows CMake binary
    export PATH="$CMAKE_HOME/bin:$PATH"
fi


# --- matc (Filament material compiler, direct install in toolchain/) ---
export MATC_HOME="$TOOLCHAIN_DIR/matc"
if [[ -d "$MATC_HOME/bin" ]]; then
    export PATH="$MATC_HOME/bin:$PATH"
fi

# --- cmgen (Filament environment map tool, direct install in toolchain/) ---
export CMGEN_HOME="$TOOLCHAIN_DIR/cmgen"
if [[ -d "$CMGEN_HOME/bin" ]]; then
    export PATH="$CMGEN_HOME/bin:$PATH"
fi


# --- uv (Python toolchain manager, per-user install) ---
# uv is a bootstrap tool like fvm (SPEC §spec:toolchain): installed once per
# user, its pin enforced by `required-version` in the bridge's pyproject. The
# interpreter and package cache stay in uv's shared per-user stores.
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
    export PATH="$HOME/.local/bin:$PATH"
fi


echo "Activated local toolchain environment"
_missing_tools=()
_print_tool() {
    local name="$1" cmd="$2"
    local path
    # `|| true`: which exits non-zero when the tool is missing, and this file is
    # sourced by scripts running under `set -e` — without it, reporting an
    # absent tool kills the caller instead of printing "not found".
    path="$(which "$cmd" 2>/dev/null || true)"
    if [[ -n "$path" ]]; then
        echo "   $name: $path"
    else
        echo "   $name: not found"
        _missing_tools+=("$name")
    fi
}

_print_tool "Flutter" flutter
_print_tool "Dart" dart
_print_tool "CMake" cmake
_print_tool "matc" matc
_print_tool "cmgen" cmgen
_print_tool "uv" uv

if [[ ${#_missing_tools[@]} -gt 0 ]]; then
    echo
    echo "   Missing tools: ${_missing_tools[*]}"
    echo "   Run: ./tools/setup-toolchain.sh"
    echo "   Or to start fresh: ./tools/setup-toolchain.sh clean && ./tools/setup-toolchain.sh"
fi
unset _missing_tools _print_tool
