#!/bin/bash
# Filament Environment Map Tool (cmgen) Setup
# Installs cmgen locally for generating IBL (Image-Based Lighting) from HDR images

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

# cmgen ships in the same Filament release as matc and is subject to the same
# drift, so it takes the version from thermion too (see
# tools/resolve-filament-version.sh). versions.yaml is a bootstrap fallback.
if resolved_filament="$("$SCRIPT_DIR/resolve-filament-version.sh" 2>/dev/null)"; then
    CMGEN_VERSION="$resolved_filament"
else
    print_warning "Could not derive the Filament version from thermion; falling back to versions.yaml (CMGEN_VERSION=$CMGEN_VERSION)"
fi

CMGEN_VERSION_MARKER="$TOOLCHAIN_DIR/cmgen/.filament-version"

# Show header
show_header() {
    echo -e "${GREEN}=== Filament Environment Map Tool (cmgen) Setup ===${NC}"
    echo "Installing cmgen v${CMGEN_VERSION} for IBL generation"
    echo "Toolchain Directory: $TOOLCHAIN_DIR"
    echo "Platform: $(get_platform_info)"
    echo
}

# Download and install cmgen locally
install_cmgen() {
    print_step "Installing cmgen locally..."

    local cmgen_dir="$TOOLCHAIN_DIR/cmgen"

    # Check if already installed and working
    local existing_binary="$cmgen_dir/bin/cmgen"
    if [[ "$(get_platform_info)" == "windows-x86_64" ]]; then
        existing_binary="$cmgen_dir/bin/cmgen.exe"
    fi

    if [[ -d "$cmgen_dir" && -x "$existing_binary" ]]; then
        print_status "Testing existing cmgen installation..."
        local installed_version=""
        [[ -f "$CMGEN_VERSION_MARKER" ]] && installed_version="$(cat "$CMGEN_VERSION_MARKER")"
        if [[ "$installed_version" != "$CMGEN_VERSION" ]]; then
            print_warning "Installed cmgen is from Filament ${installed_version:-unknown}, need $CMGEN_VERSION — reinstalling"
            rm -rf "$cmgen_dir"
        elif "$existing_binary" --help >/dev/null 2>&1; then
            print_status "cmgen already installed at Filament $CMGEN_VERSION"
            return 0
        else
            print_warning "Found cmgen but it's not working, removing..."
            rm -rf "$cmgen_dir"
        fi
    elif [[ -d "$cmgen_dir" ]]; then
        print_warning "Found incomplete cmgen installation, removing..."
        rm -rf "$cmgen_dir"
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
            print_error "Unsupported platform for cmgen: $platform"
            print_error "Supported platforms: macOS (Intel/Apple Silicon), Linux x86_64, Windows x86_64"
            exit 1
            ;;
    esac

    local cmgen_url="https://github.com/google/filament/releases/download/v${CMGEN_VERSION}/filament-v${CMGEN_VERSION}-${archive_suffix}"

    print_status "Downloading Filament v${CMGEN_VERSION} release for $platform..."
    print_status "URL: $cmgen_url"

    # Download filament release
    local temp_dir=$(mktemp -d)
    local filename=$(basename "$cmgen_url")

    if ! curl -L -f -o "$temp_dir/$filename" "$cmgen_url"; then
        print_error "Failed to download Filament release from $cmgen_url"
        print_error "Check if the URL is accessible and version ${CMGEN_VERSION} exists"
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

    # Create cmgen directory and copy only the cmgen binary
    mkdir -p "$cmgen_dir/bin"

    # Look for cmgen binary in the extracted archive
    local cmgen_binary=""
    local binary_name="cmgen"
    if [[ "$platform" == "windows-x86_64" ]]; then
        binary_name="cmgen.exe"
    fi

    # Filament release structure: filament/bin/cmgen
    cmgen_binary=$(find "$temp_dir" -name "$binary_name" -type f -path "*/bin/*" | head -n1)

    if [[ -z "$cmgen_binary" ]]; then
        # Broader search
        cmgen_binary=$(find "$temp_dir" -name "$binary_name" -type f | head -n1)
    fi

    if [[ -n "$cmgen_binary" && -f "$cmgen_binary" ]]; then
        local target_binary="$cmgen_dir/bin/cmgen"
        if [[ "$platform" == "windows-x86_64" ]]; then
            target_binary="$cmgen_dir/bin/cmgen.exe"
        fi
        cp "$cmgen_binary" "$target_binary"
        chmod +x "$target_binary"
        printf '%s' "$CMGEN_VERSION" > "$CMGEN_VERSION_MARKER"
        print_status "Installed cmgen (Filament $CMGEN_VERSION) to $cmgen_dir/bin/"
    else
        print_error "cmgen binary not found after extraction"
        print_status "Available files in extracted archive:"
        find "$temp_dir" -type f -name "cmgen*" | head -20
        rm -rf "$temp_dir"
        exit 1
    fi

    rm -rf "$temp_dir"

    # Verify installation
    local final_binary="$cmgen_dir/bin/cmgen"
    if [[ "$platform" == "windows-x86_64" ]]; then
        final_binary="$cmgen_dir/bin/cmgen.exe"
    fi

    if [[ -x "$final_binary" ]]; then
        print_status "Testing cmgen installation..."
        if "$final_binary" --help >/dev/null 2>&1; then
            print_status "cmgen installed successfully"
        else
            print_error "cmgen binary found but --help failed"
            exit 1
        fi
    else
        print_error "cmgen installation failed - binary not found or not executable at $final_binary"
        exit 1
    fi
}

# Show usage information
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo
    echo "Install Filament cmgen (environment map tool) locally."
    echo
    echo "Options:"
    echo "  -h, --help    Show this help message"
    echo
    echo "This script downloads cmgen from the Filament v${CMGEN_VERSION} release"
    echo "and installs it to the local toolchain for generating IBL"
    echo "(Image-Based Lighting) from HDR environment maps."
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
    print_status "Starting cmgen installation..."
    echo

    # Create toolchain directory if it doesn't exist
    mkdir -p "$TOOLCHAIN_DIR"

    install_cmgen

    echo
    print_status "cmgen setup complete!"
    echo
    echo "To use cmgen:"
    echo "  1. Source the environment: source tools/activate-env.sh"
    echo "  2. Run: cmgen --help"
    echo "  3. Generate IBL: ./tools/build.sh generate-ibl"
    echo
}

# Run main function
main "$@"
