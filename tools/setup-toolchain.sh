#!/bin/bash
# Local Toolchain Setup - Container-style development for desktop GUI software
# Uses FVM for Flutter, direct downloads for CMake/DCM
#
# This script bootstraps from a bare system (aside from git, curl, and
# platform SDKs like MSVC/Xcode). fvm is installed as a standalone binary
# via https://fvm.app/install.sh (no Dart prerequisite).

set -e  # Exit on any error

# Load shared utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup-utils.sh"
source "$SCRIPT_DIR/get_platform_info.sh"

# Load configuration
load_versions

# Set up project paths
PROJECT_ROOT="$(get_project_root)"
# The shared location activate-env puts on PATH. toolchain/ lives in the main
# checkout only; a worktree reuses it rather than installing its own, so
# resolving from PROJECT_ROOT would install and report a toolchain nothing
# reads (the same bug fixed for setup-matc.sh in #768).
TOOLCHAIN_DIR="$(get_toolchain_dir "$PROJECT_ROOT")"

# Show header
show_header() {
    echo -e "${GREEN}=== Local Toolchain Setup ===${NC}"
    echo "Project: Rove"
    echo "Toolchain Directory: $TOOLCHAIN_DIR"
    echo "Platform: $(uname -s) $(uname -m)"
    echo
}

# Ensure fvm is installed (auto-installs if missing)
# Uses the standalone installer — no Dart prerequisite.
ensure_fvm() {
    if command_exists fvm && fvm --version >/dev/null 2>&1; then
        print_status "fvm already installed"
        return 0
    fi

    print_step "Installing fvm (Flutter version manager)..."

    # Ensure ~/.local/bin is on PATH for the current session
    if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
        export PATH="$HOME/.local/bin:$PATH"
    fi

    # FVM_INSTALL_DIR controls where the binary is placed.
    # The installer creates $FVM_INSTALL_DIR/bin/fvm.
    export FVM_INSTALL_DIR="$HOME/.local"
    mkdir -p "$HOME/.local/bin"

    if ! curl -fsSL https://fvm.app/install.sh | bash; then
        print_error "Failed to install fvm"
        print_error "Ensure ~/.local/bin is on your PATH, then re-run"
        exit 1
    fi

    if command_exists fvm; then
        print_status "fvm installed successfully: $(fvm --version)"
    else
        print_error "fvm binary not found after install"
        print_error "Ensure ~/.local/bin is on your PATH, then re-run"
        exit 1
    fi
}

# Create toolchain directory structure
setup_directories() {
    print_step "Setting up toolchain directory structure..."
    mkdir -p "$TOOLCHAIN_DIR"/{cmake,matc,cmgen,cache}
    print_status "Created toolchain directories"
}

# Install Flutter via FVM (reads .fvmrc)
install_flutter() {
    print_step "Installing Flutter via FVM..."

    if [[ ! -f "$PROJECT_ROOT/.fvmrc" ]]; then
        print_error ".fvmrc not found at project root"
        exit 1
    fi

    # Install into the cache tools/activate-env.{sh,fish} read SDKs from.
    # Without this, a shell that has not set FVM_CACHE_PATH installs into
    # fvm's default cache, where activation never looks.
    export FVM_CACHE_PATH="${FVM_CACHE_PATH:-$HOME/.local/share/fvm}"

    # fvm install reads .fvmrc and installs the pinned version
    (cd "$PROJECT_ROOT" && fvm install)

    # Verify
    if (cd "$PROJECT_ROOT" && fvm flutter --version >/dev/null 2>&1); then
        print_status "Flutter installed successfully via FVM"
        (cd "$PROJECT_ROOT" && fvm flutter --version)
    else
        print_error "FVM Flutter installation failed"
        exit 1
    fi
}

# Download and install CMake locally
install_cmake() {
    print_step "Installing CMake locally..."

    local cmake_dir="$TOOLCHAIN_DIR/cmake"

    # Check for existing installation based on platform
    local existing_cmake_binary
    if [[ -d "$cmake_dir/CMake.app/Contents/bin" && -x "$cmake_dir/CMake.app/Contents/bin/cmake" ]]; then
        existing_cmake_binary="$cmake_dir/CMake.app/Contents/bin/cmake"
    elif [[ -d "$cmake_dir/bin" && -x "$cmake_dir/bin/cmake" ]]; then
        existing_cmake_binary="$cmake_dir/bin/cmake"
    elif [[ -d "$cmake_dir/bin" && -x "$cmake_dir/bin/cmake.exe" ]]; then
        existing_cmake_binary="$cmake_dir/bin/cmake.exe"
    fi

    if [[ -n "$existing_cmake_binary" ]]; then
        local current_version=$("$existing_cmake_binary" --version | head -n1 | awk '{print $3}')
        if [[ "$current_version" == "$CMAKE_VERSION" ]]; then
            print_status "CMake $CMAKE_VERSION already installed"
            return 0
        else
            print_warning "Found CMake $current_version, but need $CMAKE_VERSION"
            rm -rf "$cmake_dir"
        fi
    elif [[ -d "$cmake_dir" ]]; then
        print_warning "Found incomplete CMake installation, removing..."
        rm -rf "$cmake_dir"
    fi

    # Determine platform and download URL
    local platform=$(get_platform_info)
    local cmake_url
    local is_zip=false

    case "$platform" in
        "darwin-"*) # Both x86_64 and arm64 use universal binary
            cmake_url="https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-macos-universal.tar.gz"
            ;;
        "linux-x86_64")
            cmake_url="https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-linux-x86_64.tar.gz"
            ;;
        "windows-x86_64")
            cmake_url="https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-windows-x86_64.zip"
            is_zip=true
            ;;
        *)
            print_error "Unsupported platform for CMake: $platform"
            exit 1
            ;;
    esac

    print_status "Downloading CMake $CMAKE_VERSION for $platform..."

    local temp_dir=$(mktemp -d)
    local filename=$(basename "$cmake_url")

    if ! curl -L -o "$temp_dir/$filename" "$cmake_url"; then
        print_error "Failed to download CMake"
        rm -rf "$temp_dir"
        exit 1
    fi

    print_status "Extracting CMake to $cmake_dir..."

    if [[ "$is_zip" == true ]]; then
        if ! unzip -q "$temp_dir/$filename" -d "$temp_dir"; then
            print_error "Failed to extract CMake"
            rm -rf "$temp_dir"
            exit 1
        fi
    else
        if ! tar -xzf "$temp_dir/$filename" -C "$temp_dir"; then
            print_error "Failed to extract CMake"
            rm -rf "$temp_dir"
            exit 1
        fi
    fi

    # Move CMake to toolchain directory
    local extracted_dir
    case "$platform" in
        "darwin-"*)
            extracted_dir="$temp_dir/cmake-${CMAKE_VERSION}-macos-universal"
            ;;
        "linux-x86_64")
            extracted_dir="$temp_dir/cmake-${CMAKE_VERSION}-linux-x86_64"
            ;;
        "windows-x86_64")
            extracted_dir="$temp_dir/cmake-${CMAKE_VERSION}-windows-x86_64"
            ;;
    esac

    if [[ -d "$extracted_dir" ]]; then
        mv "$extracted_dir" "$cmake_dir"
        print_status "Moved CMake to $cmake_dir"
    else
        print_error "CMake directory not found after extraction"
        rm -rf "$temp_dir"
        exit 1
    fi

    rm -rf "$temp_dir"

    # Verify installation
    local cmake_binary
    case "$platform" in
        "darwin-"*)
            cmake_binary="$cmake_dir/CMake.app/Contents/bin/cmake"
            ;;
        "linux-x86_64")
            cmake_binary="$cmake_dir/bin/cmake"
            ;;
        "windows-x86_64")
            cmake_binary="$cmake_dir/bin/cmake.exe"
            ;;
    esac

    if [[ -x "$cmake_binary" ]]; then
        print_status "CMake $CMAKE_VERSION installed successfully"
    else
        print_error "CMake installation failed - binary not found at $cmake_binary"
        exit 1
    fi
}

# Install Filament material compiler (matc)
setup_matc() {
    print_step "Setting up Filament material compiler (matc)..."
    "$SCRIPT_DIR/setup-matc.sh"
}

# Install Filament environment map tool (cmgen)
setup_cmgen() {
    print_step "Setting up Filament environment map tool (cmgen)..."
    "$SCRIPT_DIR/setup-cmgen.sh"
}



# Install uv (Python toolchain for the linuxcnc_ws bridge)
setup_python() {
    print_step "Setting up Python toolchain (uv)..."
    "$SCRIPT_DIR/setup-python.sh"
}

# Install buf + protoc (wire-schema codegen for the linuxcnc_ws bridge)
setup_buf() {
    print_step "Setting up wire-schema toolchain (buf + protoc)..."
    "$SCRIPT_DIR/setup-buf.sh"
}



# Report what the toolchain holds, by tier and size.
#
# The tiers live in SPEC §spec:toolchain: owned tools the build invokes at a
# verified pin, bootstrap tools needed before toolchain/ exists, and
# convenience tools the project does not install. Drift between the rule and
# the directory has needed an audit to find each time; this makes it a
# command.
report_toolchain() {
    print_step "Toolchain report"

    if [[ ! -d "$TOOLCHAIN_DIR" ]]; then
        print_warning "No toolchain/ directory at $TOOLCHAIN_DIR"
        return 0
    fi

    printf "  %-12s %-12s %8s\n" "COMPONENT" "TIER" "SIZE"
    local total=0
    for dir in "$TOOLCHAIN_DIR"/*/; do
        [[ -d "$dir" ]] || continue
        local name tier size_kb
        name="$(basename "$dir")"
        case "$name" in
            cmake|matc|cmgen|buf|protoc)            tier="owned" ;;
            cache)                                  tier="cache" ;;
            gh|ripgrep|lcov|glslang|ruby|asdf|asdf-data|deps|fnm|uv|python)  tier="retired" ;;
            *)                                      tier="unexpected" ;;
        esac
        size_kb="$(du -sk "$dir" 2>/dev/null | cut -f1)"
        total=$((total + size_kb))
        printf "  %-12s %-12s %7sM\n" "$name" "$tier" "$((size_kb / 1024))"
    done
    echo
    printf "  %-25s %7sM\n" "total" "$((total / 1024))"
    echo
    print_status "tier 'retired' is left over from an installer the project dropped — safe to delete"
    print_status "tier 'unexpected' matches no tier in SPEC §spec:toolchain — worth explaining"
}

# Install git hooks for code quality
setup_git_hooks() {
    print_step "Setting up git hooks..."
    "$SCRIPT_DIR/setup-git-hooks.sh"
}

# Run Flutter doctor to check system dependencies
check_system_dependencies() {
    print_step "Checking system dependencies with Flutter doctor..."

    if [[ -f "$PROJECT_ROOT/tools/activate-env.sh" ]]; then
        (
            source "$PROJECT_ROOT/tools/activate-env.sh" > /dev/null 2>&1
            echo
            echo "=== Flutter Doctor Output ==="
            flutter doctor
            echo "=== End Flutter Doctor ==="
        )
    else
        print_warning "Environment activation script not found"
    fi

    echo
    print_warning "Review Flutter doctor output above for any missing system dependencies"
}

# Remove all toolchain state (project-local and user-level)
clean_toolchain() {
    print_step "Cleaning all toolchain state..."

    # Project-local state
    if [[ -d "$TOOLCHAIN_DIR" ]]; then
        print_status "Removing $TOOLCHAIN_DIR..."
        rm -rf "$TOOLCHAIN_DIR"
    fi

    if [[ -d "$PROJECT_ROOT/.fvm" ]]; then
        print_status "Removing $PROJECT_ROOT/.fvm..."
        rm -rf "$PROJECT_ROOT/.fvm"
    fi

    # fvm is bootstrap tier (§spec:toolchain): the developer supplies it, and
    # $HOME/.local/bin is outside anything this project owns. Removing it
    # would break every other Flutter project on the machine, so clean leaves
    # it alone and says where it is.
    if [[ -f "$HOME/.local/bin/fvm" ]]; then
        print_status "Leaving $HOME/.local/bin/fvm — bootstrap tier, not ours to remove"
    fi

    # fvm SDK cache
    local fvm_cache="${FVM_CACHE_PATH:-$HOME/.local/share/fvm}"
    if [[ -d "$fvm_cache" ]]; then
        print_status "Removing fvm SDK cache at $fvm_cache..."
        rm -rf "$fvm_cache"
    fi

    # Transitional: clean legacy locations from prior install method
    for legacy in "$HOME/.pub-cache/bin/fvm" "$HOME/.pub-cache/bin/fvm.bat"; do
        if [[ -f "$legacy" ]]; then
            print_status "Removing legacy fvm wrapper: $legacy"
            rm -f "$legacy"
        fi
    done
    if [[ -d "$HOME/fvm" ]]; then
        print_status "Removing legacy fvm cache at ~/fvm..."
        rm -rf "$HOME/fvm"
    fi

    print_status "Clean complete. Run $0 to rebuild from scratch."
}

# Show usage information
show_usage() {
    echo "Usage: $0 [COMPONENT]"
    echo
    echo "Install local development toolchain components."
    echo "Automatically installs fvm if not present."
    echo
    echo "Components:"
    echo "  directories    Set up toolchain directory structure"
    echo "  flutter        Install Flutter SDK via FVM"
    echo "  cmake          Install CMake build system"
    echo "  matc           Install Filament material compiler (matc)"
    echo "  cmgen          Install Filament environment map tool (cmgen)"
    echo "  python         Install uv and sync the linuxcnc_ws bridge env"
    echo "  buf            Install buf + protoc (wire-schema codegen)"
    echo "  doctor         Run Flutter doctor to check dependencies"
    echo "  report         Report installed components by tier and size"
    echo "  clean          Remove all project-local toolchain state"
    echo
    echo "If no component is specified, installs all components in correct order."
    echo
    echo "Examples:"
    echo "  $0              # Install everything"
    echo "  $0 flutter      # Install only Flutter (via FVM)"
    echo "  $0 clean        # Wipe toolchain/ and .fvm/, then re-run $0"
    echo "  $0 doctor       # Check system dependencies"
}

# Main execution
main() {
    local component="$1"

    # Show usage if help requested
    if [[ "$component" == "-h" || "$component" == "--help" || "$component" == "help" ]]; then
        show_usage
        exit 0
    fi

    show_header

    # Handle individual component installation
    case "$component" in
        "directories")
            setup_directories
            ;;
        "flutter")
            setup_directories
            ensure_fvm
            install_flutter
            ;;
        "cmake")
            setup_directories
            install_cmake
            ;;
        "matc")
            setup_directories
            setup_matc
            ;;
        "cmgen")
            setup_directories
            setup_cmgen
            ;;
        "python")
            setup_directories
            setup_python
            ;;
        "buf")
            setup_directories
            setup_buf
            ;;
        "clean")
            clean_toolchain
            ;;
        "report")
            report_toolchain
            ;;
        "doctor")
            check_system_dependencies
            ;;
        "")
            # Install all components
            print_status "Starting local toolchain setup..."
            print_status "Target directory: $TOOLCHAIN_DIR"
            echo

            setup_directories
            ensure_fvm
            install_flutter
            install_cmake
            setup_matc
            setup_cmgen
            setup_python
            setup_buf
            setup_git_hooks
            ;;
        *)
            print_error "Unknown component: $component"
            show_usage
            exit 1
            ;;
    esac

    if [[ -n "$component" && "$component" != "doctor" ]]; then
        echo
        print_status "Component '$component' setup complete!"
        echo
        echo "To install all components: $0"
        echo "To see available components: $0 --help"
    fi
}

# Run main function
main "$@"
