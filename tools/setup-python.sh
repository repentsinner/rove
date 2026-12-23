#!/bin/bash
# Python toolchain setup (uv)
# Ensures a per-user uv and syncs the linuxcnc_ws bridge environment.
#
# uv owns the Python side end to end: it downloads the interpreter
# pinned in bridge/linuxcnc_ws/.python-version and installs the locked
# dependencies from bridge/linuxcnc_ws/uv.lock into the project venv.
# uv is a bootstrap tool like fvm (SPEC §spec:toolchain): installed once
# per user under ~/.local, with the interpreter and package cache in uv's
# shared per-user stores. Its pin is `required-version` in the bridge's
# pyproject, which uv itself enforces.

set -e  # Exit on any error

# Load shared utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup-utils.sh"
source "$SCRIPT_DIR/get_platform_info.sh"

# Load configuration
load_versions

# Set up project paths
PROJECT_ROOT="$(get_project_root)"
BRIDGE_DIR="$PROJECT_ROOT/bridge/linuxcnc_ws"

# Show header
show_header() {
    echo -e "${GREEN}=== Python Toolchain Setup (uv) ===${NC}"
    echo "Ensuring uv and syncing bridge/linuxcnc_ws"
    echo "Platform: $(get_platform_info)"
    echo
}

# Ensure a per-user uv (auto-installs if missing), like ensure_fvm in
# setup-toolchain.sh. The standalone installer needs no Python and puts uv
# and uvx in ~/.local/bin. The version floor is enforced by uv on use.
ensure_uv() {
    if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
        export PATH="$HOME/.local/bin:$PATH"
    fi

    if command_exists uv && uv --version >/dev/null 2>&1; then
        print_status "uv already installed: $(uv --version)"
        return 0
    fi

    print_step "Installing uv (per-user, ~/.local/bin)..."
    if [[ "$(get_platform_info)" == "windows-x86_64" ]]; then
        powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
    else
        curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="$HOME/.local/bin" sh
    fi

    if command_exists uv; then
        print_status "uv installed: $(uv --version)"
    else
        print_error "uv binary not found after install"
        print_error "Ensure ~/.local/bin is on your PATH, then re-run"
        exit 1
    fi
}

# Sync the bridge daemon environment (interpreter + locked deps)
sync_bridge() {
    print_step "Syncing bridge/linuxcnc_ws environment..."

    if [[ ! -d "$BRIDGE_DIR" ]]; then
        print_warning "Bridge directory not found at $BRIDGE_DIR — skipping sync"
        return 0
    fi

    uv sync --project "$BRIDGE_DIR" --frozen
    print_status "Bridge environment ready at $BRIDGE_DIR/.venv"
}

# Show usage information
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo
    echo "Ensure a per-user uv and sync the linuxcnc_ws bridge Python"
    echo "environment (interpreter + locked dependencies)."
    echo
    echo "Options:"
    echo "  -h, --help    Show this help message"
    echo
    echo "The Python interpreter is pinned in bridge/linuxcnc_ws/.python-version;"
    echo "the uv floor is required-version in bridge/linuxcnc_ws/pyproject.toml."
}

# Main execution
main() {
    local option="${1:-}"

    if [[ "$option" == "-h" || "$option" == "--help" || "$option" == "help" ]]; then
        show_usage
        exit 0
    fi

    show_header
    ensure_uv
    sync_bridge

    echo
    print_status "Python toolchain setup complete!"
    echo
    echo "To use uv:"
    echo "  1. Source the environment: source tools/activate-env.sh"
    echo "  2. Run the bridge tests: cd bridge/linuxcnc_ws && uv run pytest"
}

# Run main function
main "$@"
