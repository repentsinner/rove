#!/bin/bash
# Development Environment Verification
# Run this script after installing tooling

echo "=== Rove Development Environment Check ==="
echo "Date: $(date)"
echo

# Check prerequisites (fvm)
echo "Checking prerequisites..."
if command -v fvm &> /dev/null; then
    echo "  fvm installed"
else
    echo "  fvm not found - run: ./tools/setup-toolchain.sh flutter"
fi
echo

# Check Flutter installation
echo "Checking Flutter installation..."
if command -v flutter &> /dev/null; then
    flutter --version
    echo "  Flutter installed"
else
    echo "  Flutter not found - run: fvm install (from project root)"
fi
echo

# Check Dart installation (comes with Flutter)
echo "Checking Dart installation..."
if command -v dart &> /dev/null; then
    dart --version
    echo "  Dart installed"
else
    echo "  Dart not found - usually comes with Flutter"
fi
echo

# Check development tools
echo "Checking development tools..."
# Owned tools the build invokes, then convenience tools the project no
# longer installs (§spec:toolchain) — reported so a contributor knows what
# is worth having, never required.
tools=("git" "code" "cmake" "gh" "rg" "lcov")
for tool in "${tools[@]}"; do
    if command -v "$tool" &> /dev/null; then
        echo "  $tool installed"
    else
        echo "  $tool not found"
    fi
done
echo

# Run Flutter doctor
echo "Running Flutter doctor..."
if command -v flutter &> /dev/null; then
    flutter doctor
else
    echo "  Cannot run flutter doctor - Flutter not installed"
fi
echo

# Check project structure
echo "Checking project structure..."
required_dirs=("docs" "team" "tools")
for dir in "${required_dirs[@]}"; do
    if [ -d "$dir" ]; then
        echo "  $dir directory exists"
    else
        echo "  $dir directory missing"
    fi
done
echo

echo "=== End Verification ==="
