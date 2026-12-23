#!/bin/bash
# Git Hooks Setup - Configure git to use tracked hooks from tools/hooks/
# This script sets core.hooksPath so hooks are always in sync with the repository.

set -e  # Exit on any error

# Load shared utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/setup-utils.sh"

# Set up project paths
PROJECT_ROOT="$(get_project_root)"
HOOKS_DIR="tools/hooks"

# Show header
show_header() {
    echo -e "${GREEN}=== Git Hooks Setup ===${NC}"
    echo "Project: Rove"
    echo "Hooks Directory: $HOOKS_DIR"
    echo
}

print_step() {
    echo -e "${BLUE}[STEP]${NC} $1"
}

# Check if we're in a git repository
check_git_repo() {
    print_step "Checking git repository..."

    if [ ! -d "$PROJECT_ROOT/.git" ]; then
        print_error "Not in a git repository. Git hooks setup requires a git repository."
        exit 1
    fi

    print_status "Git repository confirmed"
}

# Configure git to use tracked hooks directory
configure_hooks_path() {
    print_step "Configuring git hooks path..."

    if [ ! -d "$PROJECT_ROOT/$HOOKS_DIR" ]; then
        print_error "Hooks directory not found: $HOOKS_DIR"
        exit 1
    fi

    # Set core.hooksPath to the tracked hooks directory (relative path)
    git -C "$PROJECT_ROOT" config core.hooksPath "$HOOKS_DIR"
    print_status "Set core.hooksPath to $HOOKS_DIR"

    # Ensure hooks are executable
    chmod +x "$PROJECT_ROOT/$HOOKS_DIR"/*
    print_status "Made hooks executable"
}

# Validate hook configuration
validate_hooks() {
    print_step "Validating hook configuration..."

    local validation_failed=false
    local configured_path
    configured_path=$(git -C "$PROJECT_ROOT" config core.hooksPath 2>/dev/null || echo "")

    if [ "$configured_path" = "$HOOKS_DIR" ]; then
        print_status "core.hooksPath correctly set to $HOOKS_DIR"
    else
        print_error "core.hooksPath is '$configured_path', expected '$HOOKS_DIR'"
        validation_failed=true
    fi

    # Check that the main pre-commit hook exists and is executable
    local main_hook="$PROJECT_ROOT/$HOOKS_DIR/pre-commit"
    if [ -f "$main_hook" ] && [ -x "$main_hook" ]; then
        print_status "pre-commit hook: present and executable"
    else
        print_error "pre-commit hook: missing or not executable"
        validation_failed=true
    fi

    if [ "$validation_failed" = true ]; then
        print_error "Hook validation failed"
        exit 1
    fi

    print_status "All hooks validated successfully"
}

# Clean up old .git/hooks copies if they exist (migration from copy-based setup)
cleanup_old_hooks() {
    local git_hooks_dir="$PROJECT_ROOT/.git/hooks"

    # Remove symlinks or copies of our hooks from .git/hooks/
    for hook_template in "$PROJECT_ROOT/$HOOKS_DIR"/*; do
        if [ -f "$hook_template" ]; then
            local hook_name
            hook_name=$(basename "$hook_template")
            local old_hook="$git_hooks_dir/$hook_name"
            if [ -f "$old_hook" ] || [ -L "$old_hook" ]; then
                rm "$old_hook"
                print_status "Removed old .git/hooks/$hook_name (now using core.hooksPath)"
            fi
        fi
    done
}

# Show hook usage information
show_usage_info() {
    print_step "Git hooks usage information..."

    echo
    echo -e "${YELLOW}📋 Git Hooks Configuration:${NC}"
    echo
    echo "  Hooks are stored in: $HOOKS_DIR/"
    echo "  Git reads them directly via: core.hooksPath = $HOOKS_DIR"
    echo "  No copying or symlinking needed - changes are picked up immediately."
    echo
    echo -e "${YELLOW}🚫 To bypass hooks temporarily:${NC}"
    echo "  git commit --no-verify"
    echo
    echo -e "${YELLOW}📊 To test hooks manually:${NC}"
    echo "  bash $HOOKS_DIR/pre-commit"
    echo
}

# Show usage
show_help() {
    echo "Usage: $0 [OPTIONS]"
    echo
    echo "Configure git to use tracked hooks from $HOOKS_DIR/."
    echo
    echo "Options:"
    echo "  -h, --help     Show this help message"
    echo "  --validate     Only validate existing configuration (don't reconfigure)"
    echo "  --info         Show hook usage information only"
    echo
    echo "This script sets git's core.hooksPath to $HOOKS_DIR/ so that"
    echo "hooks are version-controlled and always in sync across all machines."
}

# Main execution
main() {
    local validate_only=false
    local info_only=false

    # Parse command line arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help|help)
                show_help
                exit 0
                ;;
            --validate)
                validate_only=true
                shift
                ;;
            --info)
                info_only=true
                shift
                ;;
            *)
                echo "Unknown option: $1"
                show_help
                exit 1
                ;;
        esac
    done

    show_header

    if [ "$info_only" = true ]; then
        show_usage_info
        exit 0
    fi

    check_git_repo

    if [ "$validate_only" = false ]; then
        configure_hooks_path
        cleanup_old_hooks
    fi

    validate_hooks
    show_usage_info

    echo
    print_status "Git hooks setup complete!"
    echo
    echo -e "${GREEN}Next steps:${NC}"
    echo "  Test the hooks: make a commit to see static analysis in action"
    echo "  All team members should run 'tools/setup-toolchain.sh' after cloning"
}

# Run main function
main "$@"
