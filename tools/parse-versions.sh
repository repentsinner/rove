#!/bin/bash
# Shell-agnostic YAML parser for versions.yaml
# Outputs environment variable assignments that can be sourced by any shell
#
# Note: Flutter version is managed by FVM (.fvmrc) and is not tracked in versions.yaml.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSIONS_FILE="$SCRIPT_DIR/versions.yaml"

if [[ ! -f "$VERSIONS_FILE" ]]; then
    echo "Error: versions.yaml not found at $VERSIONS_FILE" >&2
    exit 1
fi

# Simple YAML parser that outputs shell variable assignments
# This handles the specific structure of our versions.yaml file
parse_yaml() {
    local prefix=""
    local file="$1"

    while IFS= read -r line; do
        # Skip comments and empty lines
        [[ $line =~ ^[[:space:]]*# ]] && continue
        [[ $line =~ ^[[:space:]]*$ ]] && continue

        # Remove leading/trailing whitespace
        line=$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

        # Handle top-level keys (sections)
        if [[ $line =~ ^[a-z0-9_]+:[[:space:]]*$ ]]; then
            section=$(echo "$line" | cut -d: -f1)
            continue
        fi

        # Handle key-value pairs (after whitespace removal, no need to handle spaces in regex)
        if [[ $line =~ ^[a-z0-9_]+:[[:space:]].+ ]]; then
            key=$(echo "$line" | cut -d: -f1 | tr '[:lower:]' '[:upper:]' | sed 's/^[[:space:]]*//')
            value=$(echo "$line" | cut -d: -f2- | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')

            # Convert key names to standard environment variable format
            case "$key" in
                "VERSION")
                    case "$section" in
                        "linuxcnc") echo "export LINUXCNC_VERSION=\"$value\"" ;;
                    esac
                    ;;
                "COMMIT")
                    case "$section" in
                        "grblhal_sim") echo "export GRBLHAL_SIM_COMMIT=\"$value\"" ;;
                    esac
                    ;;
                "XCODE_MIN_VERSION") echo "export XCODE_MIN_VERSION=\"$value\"" ;;
                "ANDROID_SDK_VERSION") echo "export ANDROID_SDK_VERSION=\"$value\"" ;;
                "CMAKE_VERSION") echo "export CMAKE_VERSION=\"$value\"" ;;
                "CMAKE_MIN_VERSION") echo "export CMAKE_MIN_VERSION=\"$value\"" ;;
                "MATC_VERSION") echo "export MATC_VERSION=\"$value\"" ;;
                "CMGEN_VERSION") echo "export CMGEN_VERSION=\"$value\"" ;;
                "BUF_VERSION") echo "export BUF_VERSION=\"$value\"" ;;
                "PROTOC_VERSION") echo "export PROTOC_VERSION=\"$value\"" ;;
                "MARKDOWNLINT_CLI2_VERSION") echo "export MARKDOWNLINT_CLI2_VERSION=\"$value\"" ;;
            esac
        fi
    done < "$file"
}

# Main execution
if [[ "$1" == "--print-versions" ]]; then
    # Print formatted version information
    eval "$(parse_yaml "$VERSIONS_FILE")"
    echo "=== Toolchain Versions ==="
    echo "CMake Version: $CMAKE_VERSION"
    echo "=========================="
else
    # Default: output the export statements
    parse_yaml "$VERSIONS_FILE"
fi
