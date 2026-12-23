#!/bin/bash
# Wire-schema toolchain setup (buf + protoc)
# Installs the protobuf codegen toolchain for the linuxcnc_ws bridge
# wire contract (SPEC §spec:wire-protocol):
#   - buf: schema compile, lint, breaking-change gate, code generation
#   - protoc: builtin Python generator invoked by buf
# Everything lands inside toolchain/ — no system-wide tooling.
# The Dart generator (protoc_plugin) is a pubspec dev dependency,
# invoked via tools/proto/protoc-gen-dart.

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

# Show header
show_header() {
    echo -e "${GREEN}=== Wire-Schema Toolchain Setup (buf + protoc) ===${NC}"
    echo "Installing buf v${BUF_VERSION} and protoc v${PROTOC_VERSION}"
    echo "Toolchain Directory: $TOOLCHAIN_DIR"
    echo "Platform: $(get_platform_info)"
    echo
}

# Download a release asset with basic sanity checks.
# Usage: download_asset <url> <destination>
download_asset() {
    local url="$1"
    local destination="$2"

    print_status "URL: $url"
    if ! curl -L -f -o "$destination" "$url"; then
        print_error "Failed to download from $url"
        return 1
    fi

    local file_size
    file_size=$(stat -c%s "$destination" 2>/dev/null || stat -f%z "$destination" 2>/dev/null || echo "0")
    if [[ "$file_size" -lt 1000 ]]; then
        print_error "Downloaded file is too small ($file_size bytes), likely a 404 or error page"
        return 1
    fi
    print_status "Downloaded $file_size bytes"
}

# Download and install buf locally (single static binary per platform)
install_buf() {
    print_step "Installing buf locally..."

    local buf_dir="$TOOLCHAIN_DIR/buf"
    local binary_name="buf"
    if [[ "$(get_platform_info)" == "windows-x86_64" ]]; then
        binary_name="buf.exe"
    fi
    local existing_binary="$buf_dir/bin/$binary_name"

    if [[ -x "$existing_binary" ]]; then
        local current_version
        current_version=$("$existing_binary" --version)
        if [[ "$current_version" == "$BUF_VERSION" ]]; then
            print_status "buf $BUF_VERSION already installed"
            return 0
        else
            print_warning "Found buf $current_version, but need $BUF_VERSION"
            rm -rf "$buf_dir"
        fi
    elif [[ -d "$buf_dir" ]]; then
        print_warning "Found incomplete buf installation, removing..."
        rm -rf "$buf_dir"
    fi

    local platform
    platform=$(get_platform_info)
    local asset_name

    case "$platform" in
        "darwin-arm64")
            asset_name="buf-Darwin-arm64"
            ;;
        "darwin-x86_64")
            asset_name="buf-Darwin-x86_64"
            ;;
        "linux-x86_64")
            asset_name="buf-Linux-x86_64"
            ;;
        "linux-aarch64"|"linux-arm64")
            asset_name="buf-Linux-aarch64"
            ;;
        "windows-x86_64")
            asset_name="buf-Windows-x86_64.exe"
            ;;
        *)
            print_error "Unsupported platform for buf: $platform"
            exit 1
            ;;
    esac

    local buf_url="https://github.com/bufbuild/buf/releases/download/v${BUF_VERSION}/${asset_name}"

    print_status "Downloading buf v${BUF_VERSION} for $platform..."
    mkdir -p "$buf_dir/bin"
    if ! download_asset "$buf_url" "$buf_dir/bin/$binary_name"; then
        rm -rf "$buf_dir"
        exit 1
    fi
    chmod +x "$buf_dir/bin/$binary_name"

    print_status "buf installed: $("$buf_dir/bin/$binary_name" --version)"
}

# Download and install protoc locally (zip with bin/ and include/)
install_protoc() {
    print_step "Installing protoc locally..."

    local protoc_dir="$TOOLCHAIN_DIR/protoc"
    local binary_name="protoc"
    if [[ "$(get_platform_info)" == "windows-x86_64" ]]; then
        binary_name="protoc.exe"
    fi
    local existing_binary="$protoc_dir/bin/$binary_name"

    if [[ -x "$existing_binary" ]]; then
        local current_version
        current_version=$("$existing_binary" --version | awk '{print $2}')
        if [[ "$current_version" == "$PROTOC_VERSION" ]]; then
            print_status "protoc $PROTOC_VERSION already installed"
            return 0
        else
            print_warning "Found protoc $current_version, but need $PROTOC_VERSION"
            rm -rf "$protoc_dir"
        fi
    elif [[ -d "$protoc_dir" ]]; then
        print_warning "Found incomplete protoc installation, removing..."
        rm -rf "$protoc_dir"
    fi

    local platform
    platform=$(get_platform_info)
    local archive_name

    case "$platform" in
        "darwin-arm64")
            archive_name="protoc-${PROTOC_VERSION}-osx-aarch_64.zip"
            ;;
        "darwin-x86_64")
            archive_name="protoc-${PROTOC_VERSION}-osx-x86_64.zip"
            ;;
        "linux-x86_64")
            archive_name="protoc-${PROTOC_VERSION}-linux-x86_64.zip"
            ;;
        "linux-aarch64"|"linux-arm64")
            archive_name="protoc-${PROTOC_VERSION}-linux-aarch_64.zip"
            ;;
        "windows-x86_64")
            archive_name="protoc-${PROTOC_VERSION}-win64.zip"
            ;;
        *)
            print_error "Unsupported platform for protoc: $platform"
            exit 1
            ;;
    esac

    local protoc_url="https://github.com/protocolbuffers/protobuf/releases/download/v${PROTOC_VERSION}/${archive_name}"

    print_status "Downloading protoc v${PROTOC_VERSION} for $platform..."
    local temp_dir
    temp_dir=$(mktemp -d)

    if ! download_asset "$protoc_url" "$temp_dir/$archive_name"; then
        rm -rf "$temp_dir"
        exit 1
    fi

    if ! unzip -q "$temp_dir/$archive_name" -d "$protoc_dir"; then
        print_error "Failed to extract protoc archive"
        rm -rf "$temp_dir" "$protoc_dir"
        exit 1
    fi
    rm -rf "$temp_dir"
    chmod +x "$protoc_dir/bin/$binary_name"

    print_status "protoc installed: $("$protoc_dir/bin/$binary_name" --version)"
}

# Show usage information
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo
    echo "Install buf and protoc locally for linuxcnc_ws wire-schema"
    echo "code generation and contract checks."
    echo
    echo "Options:"
    echo "  -h, --help    Show this help message"
    echo
    echo "Configuration is loaded from tools/versions.yaml."
}

# Main execution
main() {
    local option="${1:-}"

    if [[ "$option" == "-h" || "$option" == "--help" || "$option" == "help" ]]; then
        show_usage
        exit 0
    fi

    show_header
    mkdir -p "$TOOLCHAIN_DIR"
    install_buf
    install_protoc

    echo
    print_status "Wire-schema toolchain setup complete!"
    echo
    echo "To regenerate wire-protocol code and run contract checks:"
    echo "  bash tools/ci/proto.sh"
}

# Run main function
main "$@"
