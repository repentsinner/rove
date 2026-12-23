#!/usr/bin/env fish
# Activate local toolchain environment for Fish shell
# Uses FVM for Flutter, direct paths for CMake/lcov/DCM
# Usage: source ./tools/activate-env.fish

# When sourced into an interactive shell, status is-interactive is true.
# When executed via shebang, fish starts a non-interactive child process
# whose env evaporates on exit — the PATH exports never
# reach the user's shell, so commands like `matc` remain unreachable.
if not status is-interactive
    echo "Error: This script must be sourced, not executed directly" >&2
    echo "Usage: source ./tools/activate-env.fish" >&2
    exit 1
end

# Get project root directory
set SCRIPT_DIR (dirname (status --current-filename))
set PROJECT_ROOT (realpath $SCRIPT_DIR/..)

# Shared resources (toolchain/, .fvm/) only exist in the main checkout.
# In a git worktree, resolve the main worktree root so we reuse them.
if git -C $PROJECT_ROOT rev-parse --is-inside-work-tree >/dev/null 2>&1
    set MAIN_WORKTREE (git -C $PROJECT_ROOT worktree list --porcelain | sed -n '1s/^worktree //p')
else
    set MAIN_WORKTREE $PROJECT_ROOT
end
set TOOLCHAIN_DIR $MAIN_WORKTREE/toolchain

# Color output functions
function print_status
    echo -e "\033[0;32m[INFO]\033[0m $argv"
end

function print_warning
    echo -e "\033[1;33m[WARN]\033[0m $argv"
end

# Check if we have a valid project structure
if not test -f $PROJECT_ROOT/tools/setup-toolchain.sh
    echo -e "\033[0;31m[ERROR]\033[0m Could not find setup-toolchain.sh - are you in the right directory?"
    exit 1
end

# Source version configuration from YAML
if test -f $PROJECT_ROOT/tools/parse-versions.sh
    for line in ($PROJECT_ROOT/tools/parse-versions.sh | string replace 'export ' '')
        set var_name (echo $line | cut -d= -f1)
        set var_value (echo $line | cut -d= -f2- | string trim -c '"')
        set -gx $var_name $var_value
    end
end

# --- fvm cache path (XDG-compliant) ---
if not set -q FVM_CACHE_PATH
    set -gx FVM_CACHE_PATH $HOME/.local/share/fvm
end

# --- Flutter via FVM ---
# Resolved from this checkout's .fvmrc pin in fvm's per-user cache, not via
# the .fvm/flutter_sdk link, which goes stale when a pull changes the pin.
set -l _fvm_pin (sed -n 's/.*"flutter"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' $PROJECT_ROOT/.fvmrc 2>/dev/null | head -n1)
if test -n "$_fvm_pin"; and test -d $FVM_CACHE_PATH/versions/$_fvm_pin
    set -gx FLUTTER_HOME $FVM_CACHE_PATH/versions/$_fvm_pin
    set -gx FLUTTER_ROOT $FLUTTER_HOME
    set -gx PATH $FLUTTER_HOME/bin $PATH
    print_status "Flutter $_fvm_pin added to PATH (via FVM)"
else
    print_warning "Flutter $_fvm_pin is not installed"
    echo "   Run: fvm install  (from project root)"
end

# --- CMake (direct install in toolchain/) ---
set -gx CMAKE_HOME $TOOLCHAIN_DIR/cmake
if test -d $CMAKE_HOME/CMake.app/Contents/bin
    # macOS CMake app bundle
    set -gx PATH $CMAKE_HOME/CMake.app/Contents/bin $PATH
    print_status "CMake added to PATH"
else if test -d $CMAKE_HOME/bin
    # Linux/Windows CMake binary
    set -gx PATH $CMAKE_HOME/bin $PATH
    print_status "CMake added to PATH"
end


# --- matc (Filament material compiler, direct install in toolchain/) ---
set -gx MATC_HOME $TOOLCHAIN_DIR/matc
if test -d $MATC_HOME/bin
    set -gx PATH $MATC_HOME/bin $PATH
    print_status "matc added to PATH"
end

# --- cmgen (Filament environment map tool, direct install in toolchain/) ---
set -gx CMGEN_HOME $TOOLCHAIN_DIR/cmgen
if test -d $CMGEN_HOME/bin
    set -gx PATH $CMGEN_HOME/bin $PATH
    print_status "cmgen added to PATH"
end


# --- uv (Python toolchain manager, per-user install) ---
# A bootstrap tool like fvm (SPEC §spec:toolchain); its pin is enforced by
# `required-version` in the bridge's pyproject, and the interpreter and
# package cache stay in uv's shared per-user stores.
if not contains $HOME/.local/bin $PATH
    set -gx PATH $HOME/.local/bin $PATH
end


echo "Activated local toolchain environment"
set -l _missing_tools

function _check_tool -a display_name cmd_name
    set -l tool_path (which $cmd_name 2>/dev/null)
    if test -n "$tool_path"
        echo "   $display_name: $tool_path"
    else
        echo "   $display_name: not found"
        set -a _missing_tools $display_name
    end
end

_check_tool "Flutter" flutter
_check_tool "Dart" dart
_check_tool "CMake" cmake
_check_tool "matc" matc
_check_tool "cmgen" cmgen
_check_tool "uv" uv

if test (count $_missing_tools) -gt 0
    echo
    echo "   Missing tools: $_missing_tools"
    echo "   Run: ./tools/setup-toolchain.sh"
    echo "   Or to start fresh: ./tools/setup-toolchain.sh clean && ./tools/setup-toolchain.sh"
end

functions -e _check_tool
