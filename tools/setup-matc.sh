#!/bin/bash
# Filament Material Compiler (matc) Setup
# Installs matc locally for compiling .mat material definitions to .filamat

set -e  # Exit on any error

# Load shared utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup-utils.sh"
source "$SCRIPT_DIR/get_platform_info.sh"

# Load configuration
load_versions

# Set up project paths
PROJECT_ROOT="$(get_project_root)"
TOOLCHAIN_DIR="$(get_toolchain_dir "$PROJECT_ROOT")"

# matc must match the Filament release thermion bundles, or the runtime
# rejects the compiled material package and the render thread aborts. That
# number belongs to thermion, so derive it and treat versions.yaml only as a
# bootstrap fallback for a tree that has not run `flutter pub get` yet.
if resolved_filament="$("$SCRIPT_DIR/resolve-filament-version.sh" 2>/dev/null)"; then
    MATC_VERSION="$resolved_filament"
else
    print_warning "Could not derive the Filament version from thermion; falling back to versions.yaml (MATC_VERSION=$MATC_VERSION)"
    print_warning "If material compilation later fails to parse, re-run this script after 'flutter pub get'."
fi

# Records which Filament release the installed binary came from. matc --version
# reports the material *format* version (e.g. 75), not the Filament version, so
# the binary cannot be interrogated for this.
MATC_VERSION_MARKER="$TOOLCHAIN_DIR/matc/.filament-version"

# Show header
show_header() {
    echo -e "${GREEN}=== Filament Material Compiler (matc) Setup ===${NC}"
    echo "Installing matc v${MATC_VERSION} for Filament material compilation"
    echo "Toolchain Directory: $TOOLCHAIN_DIR"
    echo "Platform: $(get_platform_info)"
    echo
}

# Download and install matc locally
install_matc() {
    print_step "Installing matc locally..."

    local matc_dir="$TOOLCHAIN_DIR/matc"

    # Check if already installed and working
    local existing_binary="$matc_dir/bin/matc"
    if [[ "$(get_platform_info)" == "windows-x86_64" ]]; then
        existing_binary="$matc_dir/bin/matc.exe"
    fi

    if [[ -d "$matc_dir" && -x "$existing_binary" ]]; then
        print_status "Testing existing matc installation..."
        local installed_version=""
        [[ -f "$MATC_VERSION_MARKER" ]] && installed_version="$(cat "$MATC_VERSION_MARKER")"
        if [[ "$installed_version" != "$MATC_VERSION" ]]; then
            # Checking only that the binary runs is what let matc drift behind
            # thermion's Filament until materials failed to parse at runtime.
            print_warning "Installed matc is from Filament ${installed_version:-unknown}, need $MATC_VERSION — reinstalling"
            rm -rf "$matc_dir"
        elif "$existing_binary" --help >/dev/null 2>&1; then
            print_status "matc already installed at Filament $MATC_VERSION"
            return 0
        else
            print_warning "Found matc but it's not working, removing..."
            rm -rf "$matc_dir"
        fi
    elif [[ -d "$matc_dir" ]]; then
        print_warning "Found incomplete matc installation, removing..."
        rm -rf "$matc_dir"
    fi

    # Determine platform for download
    local platform=$(get_platform_info)
    local archive_suffix

    case "$platform" in
        "darwin-arm64"|"darwin-x86_64")
            archive_suffix="mac.tgz"
            ;;
        "linux-x86_64")
            archive_suffix="linux.tgz"
            ;;
        "windows-x86_64")
            archive_suffix="windows.tgz"
            ;;
        *)
            print_error "Unsupported platform for matc: $platform"
            print_error "Supported platforms: macOS (Intel/Apple Silicon), Linux x86_64, Windows x86_64"
            exit 1
            ;;
    esac

    local matc_url="https://github.com/google/filament/releases/download/v${MATC_VERSION}/filament-v${MATC_VERSION}-${archive_suffix}"

    print_status "Downloading Filament v${MATC_VERSION} release for $platform..."
    print_status "URL: $matc_url"

    # Download filament release
    local temp_dir=$(mktemp -d)
    local filename=$(basename "$matc_url")

    if ! curl -L -f -o "$temp_dir/$filename" "$matc_url"; then
        print_error "Failed to download Filament release from $matc_url"
        print_error "Check if the URL is accessible and version ${MATC_VERSION} exists"
        rm -rf "$temp_dir"
        exit 1
    fi

    # Verify we got a proper archive
    local file_size=$(stat -c%s "$temp_dir/$filename" 2>/dev/null || stat -f%z "$temp_dir/$filename" 2>/dev/null || echo "0")
    if [[ "$file_size" -lt 1000 ]]; then
        print_error "Downloaded file is too small ($file_size bytes), likely a 404 or error page"
        rm -rf "$temp_dir"
        exit 1
    fi

    print_status "Downloaded $file_size bytes, extracting..."

    # Extract filament release (tgz format)
    if ! tar -xzf "$temp_dir/$filename" -C "$temp_dir"; then
        print_error "Failed to extract Filament release"
        rm -rf "$temp_dir"
        exit 1
    fi

    # Create matc directory and copy only the matc binary
    mkdir -p "$matc_dir/bin"

    # Look for matc binary in the extracted archive
    local matc_binary=""
    local binary_name="matc"
    if [[ "$platform" == "windows-x86_64" ]]; then
        binary_name="matc.exe"
    fi

    # Filament release structure: filament/bin/matc
    matc_binary=$(find "$temp_dir" -name "$binary_name" -type f -path "*/bin/*" | head -n1)

    if [[ -z "$matc_binary" ]]; then
        # Broader search
        matc_binary=$(find "$temp_dir" -name "$binary_name" -type f | head -n1)
    fi

    if [[ -n "$matc_binary" && -f "$matc_binary" ]]; then
        local target_binary="$matc_dir/bin/matc"
        if [[ "$platform" == "windows-x86_64" ]]; then
            target_binary="$matc_dir/bin/matc.exe"
        fi
        cp "$matc_binary" "$target_binary"
        chmod +x "$target_binary"
        printf '%s' "$MATC_VERSION" > "$MATC_VERSION_MARKER"
        print_status "Installed matc (Filament $MATC_VERSION) to $matc_dir/bin/"
    else
        print_error "matc binary not found after extraction"
        print_status "Available files in extracted archive:"
        find "$temp_dir" -type f -name "matc*" | head -20
        rm -rf "$temp_dir"
        exit 1
    fi

    rm -rf "$temp_dir"

    # Verify installation
    local final_binary="$matc_dir/bin/matc"
    if [[ "$platform" == "windows-x86_64" ]]; then
        final_binary="$matc_dir/bin/matc.exe"
    fi

    if [[ -x "$final_binary" ]]; then
        print_status "Testing matc installation..."
        if "$final_binary" --help >/dev/null 2>&1; then
            print_status "matc installed successfully"
        else
            print_error "matc binary found but --help failed"
            exit 1
        fi
    else
        print_error "matc installation failed - binary not found or not executable at $final_binary"
        exit 1
    fi
}

# Show usage information
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo
    echo "Install Filament matc (material compiler) locally."
    echo
    echo "Options:"
    echo "  -h, --help    Show this help message"
    echo
    echo "This script downloads matc from the Filament v${MATC_VERSION} release"
    echo "and installs it to the local toolchain for compiling .mat material"
    echo "definitions to .filamat binaries."
    echo
    echo "Configuration is loaded from tools/versions.yaml"
}

# Main execution
main() {
    local option="${1:-}"

    # Show usage if help requested
    if [[ "$option" == "-h" || "$option" == "--help" || "$option" == "help" ]]; then
        show_usage
        exit 0
    fi

    show_header
    print_status "Starting matc installation..."
    echo

    # Create toolchain directory if it doesn't exist
    mkdir -p "$TOOLCHAIN_DIR"

    install_matc

    echo
    print_status "matc setup complete!"
    echo
    echo "To use matc:"
    echo "  1. Source the environment: source tools/activate-env.sh"
    echo "  2. Run: matc --help"
    echo "  3. Compile materials: ./tools/build.sh compile-materials"
    echo
}

# Run main function
main "$@"
