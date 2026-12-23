#!/bin/bash
# Wrapper to launch `dart mcp-server` with the project's toolchain on PATH.
# Used by .mcp.json so that MCP tools (e.g. rip_grep_packages) can find
# toolchain binaries like rg, matc, etc.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/activate-env.sh" > /dev/null 2>&1

exec dart mcp-server "$@"
