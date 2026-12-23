#!/bin/bash
# Platform detection utility for toolchain setup scripts
# Returns standardized platform information for cross-platform compatibility

# Get standardized platform information
get_platform_info() {
    local os_raw=$(uname -s)
    local arch=$(uname -m)
    
    # Normalize OS names to standard format
    case "$os_raw" in
        Darwin) echo "darwin-$arch" ;;
        Linux) echo "linux-$arch" ;;
        MINGW*|MSYS*|CYGWIN*) echo "windows-$arch" ;;
        *) echo "unknown-$arch" ;;
    esac
}

# If this script is executed directly, output the platform info
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    get_platform_info
fi