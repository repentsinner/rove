#!/bin/bash
# Cross-Platform Build Script for Rove Monorepo
# Handles all platform-specific build tasks for multiple Flutter projects

set -e  # Exit on any error

# Activate local toolchain environment
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -f "$PROJECT_ROOT/tools/activate-env.sh" ]]; then
    source "$PROJECT_ROOT/tools/activate-env.sh"
fi
cd "$PROJECT_ROOT"

# Define Flutter project (single root-level app)
FLUTTER_PROJECTS=(
    "."
)

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}=== Rove Build Script ===${NC}"
echo "Platform: $(uname -s)"
echo "Architecture: $(uname -m)"
echo

# Function to print colored status
print_status() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Run the live suites and the journeys against one machine target: the
# tests that carry the target's tag, less those tagged for a capability the
# target does not declare (test/journeys/journey_capabilities.dart). A run
# selects one target, because a capability tag excludes a journey on every
# target the run reaches.
#   $1  the target's label (grblhal-machine, linuxcnc-machine)
#   $2  the tag its tests carry (dart_test.yaml)
run_machine_suite() {
    local target="$1" tag="$2" listing excluded="" excluded_tag capability reason
    listing="$(fvm dart "$PROJECT_ROOT/tools/journey_excluded_tags.dart" "$target")"
    while read -r excluded_tag capability reason; do
        [[ -n "$excluded_tag" ]] || continue
        if [[ "$reason" == parity-gap ]]; then
            print_status "excluded on $target: $excluded_tag (parity gap: the controller has $capability, Rove's backend for it does not)"
        else
            print_status "excluded on $target: $excluded_tag (the target lacks $capability)"
        fi
        excluded="${excluded:+$excluded,}$excluded_tag"
    done <<<"$listing"
    print_status "Running the live suites and journeys against $target..."
    fvm flutter test test/hardware/ test/journeys/ \
        --tags "$tag" ${excluded:+--exclude-tags "$excluded"} \
        --concurrency=1 --run-skipped \
        --dart-define-from-file="$PROJECT_ROOT/.env.test" \
        --timeout=120s
}

# Detect the current desktop platform for flutter run/build
detect_desktop_platform() {
    case "$OSTYPE" in
        darwin*)  echo "macos" ;;
        linux*)   echo "linux" ;;
        msys*|mingw*|cygwin*) echo "windows" ;;
        *)
            # Fallback: check uname
            case "$(uname -s)" in
                Darwin)       echo "macos" ;;
                Linux)        echo "linux" ;;
                MINGW*|MSYS*) echo "windows" ;;
                *)            echo "unknown" ;;
            esac
            ;;
    esac
}

# Check fvm and Flutter installation
check_flutter() {
    print_status "Checking Flutter installation..."
    if ! command -v fvm &> /dev/null; then
        print_error "fvm not found. Run: ./tools/setup-toolchain.sh flutter"
        exit 1
    fi

    fvm flutter --version
    echo
}

# Get dependencies
# Rebuild dependency injection
rebuild_di() {
    print_status "Rebuilding dependency injection..."

    # Sub-package micro-package codegen (must run before root)
    for pkg in packages/rove_application packages/rove_presentation packages/rove_infrastructure; do
        if [[ -f "$pkg/pubspec.yaml" ]] && grep -q build_runner "$pkg/pubspec.yaml" 2>/dev/null; then
            print_status "  Running build_runner in $pkg..."
            (cd "$pkg" && fvm flutter pub run build_runner build --delete-conflicting-outputs)
        fi
    done

    # Root app codegen (references generated micro-package modules)
    fvm flutter pub run build_runner build --delete-conflicting-outputs
    echo
}

# Run tests for a single package directory.
# Uses dart test for pure Dart packages, flutter test for Flutter packages.
run_package_tests() {
    local pkg="$1"
    local pkg_name
    pkg_name=$(basename "$pkg")
    if [[ ! -d "$pkg/test" ]]; then
        return 0
    fi
    if grep -q 'sdk: flutter' "$pkg/pubspec.yaml" 2>/dev/null; then
        fvm flutter test "$pkg/test/" --timeout=60s
    else
        (cd "$pkg" && fvm dart test --timeout=60s)
    fi
}

# Run root-level tests (unit, widget, integration).
# Run tests across all packages and root.
run_tests_monorepo() {
    print_status "Running monorepo-wide tests..."
    local failed=0
    local total=0
    local pass=0

    # Package tests
    for pkg in packages/*/; do
        if [[ -f "$pkg/pubspec.yaml" ]] && [[ -d "$pkg/test" ]]; then
            local pkg_name
            pkg_name=$(basename "$pkg")
            print_status "Testing packages/$pkg_name..."
            if run_package_tests "$pkg"; then
                pass=$((pass + 1))
            else
                print_error "FAIL: packages/$pkg_name"
                failed=1
            fi
            total=$((total + 1))
        fi
    done

    # Root tests
    print_status "Testing root app..."
    if fvm flutter test --timeout=60s; then
        pass=$((pass + 1))
    else
        print_error "FAIL: root"
        failed=1
    fi
    total=$((total + 1))

    echo
    if [[ "$failed" -eq 0 ]]; then
        print_status "All $total test suites passed."
    else
        print_error "$pass/$total test suites passed."
        exit 1
    fi
}

# Compile Filament material definitions (.mat → .filamat)
compile_materials() {
    local project_dir="$1"
    local materials_src="$project_dir/materials"
    local materials_dst="$project_dir/assets/materials"

    if [[ ! -d "$materials_src" ]]; then
        return 0  # No material sources to compile
    fi

    # Check for .mat files
    local mat_files=("$materials_src"/*.mat)
    if [[ ! -f "${mat_files[0]}" ]]; then
        return 0  # No .mat files found
    fi

    # Check if matc is available
    if ! command -v matc &> /dev/null; then
        print_warning "matc not found in PATH"
        if [[ -d "$materials_dst" ]] && ls "$materials_dst"/*.filamat &>/dev/null 2>&1; then
            print_warning "Using pre-compiled .filamat files from $materials_dst"
            return 0
        else
            print_error "No pre-compiled .filamat files found and matc is not installed"
            print_error "Run: ./tools/setup-toolchain.sh matc"
            return 1
        fi
    fi

    # matc emits a versioned material package. If it came from a different
    # Filament release than thermion bundles, the runtime cannot parse the
    # result and the render thread aborts with SIGABRT at startup — no
    # graceful error, and nothing points at the version skew. Fail here
    # instead, where the cause is still legible.
    local matc_bin desired_filament installed_filament marker
    matc_bin="$(command -v matc)"
    if desired_filament="$("$project_dir/tools/resolve-filament-version.sh" 2>/dev/null)"; then
        marker="$(cd "$(dirname "$matc_bin")/.." && pwd)/.filament-version"
        installed_filament=""
        [[ -f "$marker" ]] && installed_filament="$(cat "$marker")"
        if [[ "$installed_filament" != "$desired_filament" ]]; then
            print_error "matc/Filament version mismatch"
            print_error "  matc in use:        $matc_bin"
            print_error "  built from Filament: ${installed_filament:-unknown}"
            print_error "  thermion bundles:    $desired_filament"
            print_error "Compiling with this matc produces a material package the"
            print_error "runtime cannot parse; the app aborts on the render thread."
            print_error "Run: ./tools/setup-toolchain.sh matc"
            return 1
        fi
    else
        print_warning "Could not derive thermion's Filament version; skipping the matc version check"
    fi

    mkdir -p "$materials_dst"

    print_status "Compiling Filament materials (Filament $desired_filament)..."
    local compile_failed=false

    for mat_file in "${mat_files[@]}"; do
        local basename=$(basename "$mat_file" .mat)
        local output_file="$materials_dst/${basename}.filamat"

        print_status "Compiling $basename.mat → $basename.filamat"
        if ! matc -a opengl -a metal -a vulkan -o "$output_file" "$mat_file"; then
            print_error "Failed to compile $mat_file"
            compile_failed=true
        fi
    done

    # tech_vis_thermion ships its billboard material as a package asset.
    local package_dir="$project_dir/packages/tech_vis_thermion"
    for mat_file in "$package_dir"/materials/*.mat; do
        local basename=$(basename "$mat_file" .mat)
        print_status "Compiling tech_vis_thermion $basename.mat → $basename.filamat"
        if ! matc -a opengl -a metal -a vulkan \
            -o "$package_dir/assets/materials/${basename}.filamat" "$mat_file"; then
            print_error "Failed to compile $mat_file"
            compile_failed=true
        fi
    done

    # The tech_lines consumer styles build from the same sources directory
    # through tech_lines' own generator.
    print_status "Compiling tech_lines line styles"
    if ! "$project_dir/tools/compile-line-styles.sh" "$materials_dst"; then
        print_error "Failed to compile the line styles"
        compile_failed=true
    fi

    if [[ "$compile_failed" == true ]]; then
        print_error "Some material compilations failed"
        return 1
    fi

    print_status "Material compilation complete"
}

# Generate IBL (Image-Based Lighting) from HDR environment map
generate_ibl() {
    local project_dir="$1"
    local cache_dir="$TOOLCHAIN_DIR/cache"
    local ibl_output_dir="$project_dir/assets/ibl"
    local hdr_filename="studio_small_09_1k.hdr"
    local hdr_path="$cache_dir/$hdr_filename"
    local hdr_url="https://dl.polyhaven.org/file/ph-assets/HDRIs/hdr/1k/$hdr_filename"

    # Check cmgen is available
    if ! command -v cmgen &> /dev/null; then
        print_error "cmgen not found in PATH"
        print_error "Run: ./tools/setup-toolchain.sh cmgen"
        return 1
    fi

    # Download HDR if not cached
    if [[ ! -f "$hdr_path" ]]; then
        print_status "Downloading studio_small_09 HDR from Poly Haven..."
        mkdir -p "$cache_dir"
        if ! curl -L -f -o "$hdr_path" "$hdr_url"; then
            print_error "Failed to download HDR from $hdr_url"
            rm -f "$hdr_path"
            return 1
        fi
        print_status "HDR downloaded to $hdr_path"
    else
        print_status "Using cached HDR: $hdr_path"
    fi

    # Generate IBL with cmgen
    # cmgen -x <parent_dir> outputs files into <parent_dir>/ with a prefix
    # derived from the last path component. We use a dedicated subdirectory
    # so the output prefix matches our asset expectations.
    local cmgen_output_dir="$ibl_output_dir/studio_small_09"
    mkdir -p "$cmgen_output_dir"

    # Clean previous output
    rm -f "$cmgen_output_dir"/*.ktx "$cmgen_output_dir"/sh.txt

    print_status "Generating IBL with cmgen (size=64, format=ktx)..."
    if ! cmgen -x "$cmgen_output_dir" --format=ktx --size=64 "$hdr_path"; then
        print_error "cmgen IBL generation failed"
        return 1
    fi

    # Verify the expected output file exists
    # cmgen names output as <dirname>_ibl.ktx, so studio_small_09_ibl.ktx
    local ibl_ktx="$cmgen_output_dir/studio_small_09_ibl.ktx"
    if [[ ! -f "$ibl_ktx" ]]; then
        print_error "Expected IBL file not found at $ibl_ktx"
        print_status "Contents of $cmgen_output_dir:"
        find "$cmgen_output_dir" -type f
        return 1
    fi

    print_status "IBL generated successfully:"
    find "$cmgen_output_dir" -type f
}

# Build for specific platform
build_platform() {
    local platform=$1
    print_status "Building for $platform..."

    # Every build path funnels through here, so the materials are compiled
    # here rather than in each command arm. `build` and `all` previously had
    # no call at all, so they bundled whatever .filamat happened to be
    # committed while `build-single` and `run` recompiled first — the same
    # binary could ship different shaders depending on which command produced
    # it. Cheap to repeat: matc is deterministic and the full set takes ~2s,
    # so a redundant run is a no-op that rewrites nothing.
    compile_materials "$(pwd)"

    # Rebuild dependency injection for fresh build
    rebuild_di

    case $platform in
        "macos")
            fvm flutter build macos --release
            print_status "macOS build completed: build/macos/Build/Products/Release/"
            ;;
        "ios")
            if [[ "$OSTYPE" == "darwin"* ]]; then
                fvm flutter build ios --release
                print_status "iOS build completed: build/ios/Release-iphoneos/"
            else
                print_warning "iOS builds only available on macOS"
            fi
            ;;
        "android")
            fvm flutter build apk --release
            print_status "Android APK completed: build/app/outputs/flutter-apk/"
            ;;
        "linux")
            if [[ "$OSTYPE" == "linux-gnu"* ]]; then
                fvm flutter build linux --release
                print_status "Linux build completed: build/linux/x64/release/bundle/"
            else
                print_warning "Linux builds only available on Linux"
            fi
            ;;
        "windows")
            fvm flutter build windows --release
            print_status "Windows build completed: build/windows/x64/runner/Release/"
            ;;
        *)
            print_error "Unknown platform: $platform"
            echo "Available platforms: macos, ios, android, linux, windows"
            exit 1
            ;;
    esac
}

# Monorepo functions for handling multiple Flutter projects
get_dependencies_all() {
    print_status "Getting dependencies for all Flutter projects..."
    for project in "${FLUTTER_PROJECTS[@]}"; do
        if [[ -d "$project" && -f "$project/pubspec.yaml" ]]; then
            print_status "Getting dependencies for $project..."
            (cd "$project" && fvm flutter pub get)
        else
            print_warning "Skipping $project - not a Flutter project"
        fi
    done
    echo
}

run_tests_all() {
    fvm flutter analyze --fatal-infos
    run_tests_monorepo
}

build_platform_all() {
    local platform=$1
    print_status "Building all Flutter projects for $platform..."
    
    for project in "${FLUTTER_PROJECTS[@]}"; do
        if [[ -d "$project" && -f "$project/pubspec.yaml" ]]; then
            print_status "Building $project for $platform..."
            (cd "$project" && build_platform "$platform")
        else
            print_warning "Skipping $project - not a Flutter project"
        fi
    done
    echo
}

clean_all() {
    print_status "Cleaning all Flutter projects..."
    for project in "${FLUTTER_PROJECTS[@]}"; do
        if [[ -d "$project" && -f "$project/pubspec.yaml" ]]; then
            print_status "Cleaning $project..."
            (cd "$project" && fvm flutter clean && rm -rf build/)
        else
            print_warning "Skipping $project - not a Flutter project"
        fi
    done
    echo
}

# Main execution
main() {
    local command=${1:-"help"}
    
    case $command in
        "setup")
            print_status "Setting up development environment for all projects..."
            check_flutter
            get_dependencies_all
            ;;
        "test")
            check_flutter
            get_dependencies_all
            run_tests_all
            ;;
        "test-all")
            check_flutter
            fvm flutter pub get
            run_tests_monorepo
            ;;
        "test-single")
            # Root project only (no packages)
            check_flutter
            print_status "Running root tests for Rove project..."
            fvm flutter pub get && fvm flutter analyze && fvm flutter test --timeout=60s
            ;;
        "test-unit")
            check_flutter
            print_status "Running unit tests for Rove project..."
            fvm flutter test test/unit/ --enable-flutter-gpu --enable-impeller --timeout=60s
            ;;
        "test-widget")
            check_flutter
            print_status "Running widget tests for Rove project..."
            fvm flutter test test/widget/ --enable-flutter-gpu --enable-impeller --timeout=60s
            ;;
        "test-integration")
            # Delegates to the CI subscript so the suite, its timeout and its
            # tag exclusions have one definition. This arm previously ran
            # `flutter test integration_test/` — a directory that does not
            # exist; the suite lives in test/integration/.
            check_flutter
            bash "$PROJECT_ROOT/tools/ci/integration.sh"
            ;;
        "test-hardware")
            check_flutter
            if [[ ! -f "$PROJECT_ROOT/.env.test" ]]; then
                print_error ".env.test not found. Copy .env.test.example and set GRBLHAL_URL."
                exit 1
            fi
            # One run per backend whose machine .env.test names, or the one
            # backend named: `test-hardware grblhal`, `test-hardware linuxcnc`.
            local backend=${2:-""} ran=0 machine_failed=0
            fvm flutter pub get
            if [[ "$backend" != "linuxcnc" ]] \
                && grep -q '^GRBLHAL_URL=' "$PROJECT_ROOT/.env.test"; then
                ran=1
                run_machine_suite grblhal-machine hardware || machine_failed=1
            fi
            if [[ "$backend" != "grblhal" ]] \
                && grep -q '^LINUXCNC_URL=' "$PROJECT_ROOT/.env.test"; then
                ran=1
                run_machine_suite linuxcnc-machine linuxcnc-sim || machine_failed=1
            fi
            if [[ "$ran" -eq 0 ]]; then
                print_error "No machine to test: .env.test sets no address key${backend:+ for $backend} (GRBLHAL_URL, LINUXCNC_URL)."
                exit 1
            fi
            exit "$machine_failed"
            ;;
        "build")
            local platform=${2:-""}
            if [[ -z "$platform" ]]; then
                print_error "Please specify platform: macos, ios, android, linux"
                exit 1
            fi
            check_flutter
            get_dependencies_all
            run_tests_all
            build_platform_all "$platform"
            ;;
        "build-single")
            local platform=${2:-""}
            if [[ -z "$platform" ]]; then
                print_error "Usage: $0 build-single <platform>"
                print_error "Platforms: macos, ios, android, linux, windows"
                exit 1
            fi
            check_flutter
            print_status "Building Rove project for $platform..."
            fvm flutter pub get
            build_platform "$platform"
            ;;
        "run")
            check_flutter
            local run_platform
            run_platform=$(detect_desktop_platform)
            if [[ "$run_platform" == "unknown" ]]; then
                print_error "Could not detect desktop platform"
                exit 1
            fi
            fvm flutter pub get
            compile_materials "$(pwd)"
            print_status "Running Rove on $run_platform..."
            fvm flutter run -d "$run_platform"
            ;;
        "compile-materials")
            print_status "Compiling Filament materials..."
            compile_materials "$(pwd)"
            ;;
        "generate-ibl")
            print_status "Generating IBL from HDR environment map..."
            generate_ibl "$(pwd)"
            ;;
        "lint")
            # tools/ci/lint.sh owns the linter contract — unused code, unused
            # files, unnecessary nullables, import boundaries and domain
            # purity. This arm previously reimplemented three of those checks
            # alongside it, so the two could disagree about what "lint" means.
            check_flutter
            bash "$PROJECT_ROOT/tools/ci/lint.sh"
            ;;
        "analyze-metrics")
            # Not part of the CI contract: a reporting view for humans, kept
            # here because nothing else offers it.
            print_status "Running comprehensive code metrics analysis..."
            fvm dart run dart_code_linter:metrics analyze --reporter=console lib
            ;;
        "dcl-fix")
            # Not part of the CI contract: mutates source, so it stays
            # opt-in and never runs in a gate.
            print_status "Attempting to auto-fix code issues with dart_code_linter..."
            fvm dart run dart_code_linter:metrics fix lib
            ;;
        "rebuild-di")
            print_status "Rebuilding dependency injection for Rove project..."
            check_flutter
            fvm flutter pub get
            rebuild_di
            ;;
        "all")
            check_flutter
            get_dependencies_all
            run_tests_all

            # Build all platforms available on current OS for all projects
            local host_platform
            host_platform=$(detect_desktop_platform)
            case "$host_platform" in
                macos)
                    build_platform_all "macos"
                    build_platform_all "ios"
                    build_platform_all "android"
                    ;;
                linux)
                    build_platform_all "linux"
                    build_platform_all "android"
                    ;;
                windows)
                    build_platform_all "windows"
                    build_platform_all "android"
                    ;;
            esac
            ;;
        "ci")
            check_flutter
            print_status "Running CI checks (same as GitHub Actions)..."
            bash "$PROJECT_ROOT/tools/ci.sh"
            ;;
        "ci-quick")
            check_flutter
            print_status "Running quick CI checks (diff-scoped)..."
            bash "$PROJECT_ROOT/tools/ci.sh" quick
            ;;
        "clean")
            print_status "Cleaning build artifacts for all projects..."
            clean_all
            ;;
        "help"|*)
            echo "Usage: $0 <command> [options]"
            echo
            echo "Project Commands:"
            echo "  setup                    - Setup development environment"
            echo "  run                      - Build and run on current desktop platform (auto-detected)"
            echo "  test                     - Run tests and analysis"
            echo "  build <platform>         - Build for platform (macos, ios, android, linux, windows)"
            echo "  all                      - Build for all available platforms"
            echo "  ci                       - Run full CI checks (same as GitHub Actions)"
            echo "  ci-quick                 - Run quick CI checks (diff-scoped, for PRs)"
            echo "  clean                    - Clean build artifacts"
            echo
            echo "Test Commands:"
            echo "  test-all                 - Run all tests (packages + root)"
            echo "  test-single              - Run root tests only"
            echo "  test-unit                - Run root unit tests only"
            echo "  test-widget              - Run widget tests only"
            echo "  test-integration         - Run integration tests only"
            echo "  test-hardware [grblhal|linuxcnc]"
            echo "                           - Run the live suites and journeys against each"
            echo "                             machine .env.test names, or the one named"
            echo "  build-single <platform>  - Build for specific platform"
            echo
            echo "🔧 Code Quality & Diagnostics:"
            echo "  lint                                - Run the linter contract (tools/ci/lint.sh)"
            echo "  analyze-metrics                     - Run comprehensive code metrics analysis"
            echo "  dcl-fix                             - Auto-fix code issues with dart_code_linter"
            echo "  compile-materials                   - Compile Filament .mat files to .filamat"
            echo "  generate-ibl                        - Generate IBL from HDR environment map"
            echo "  rebuild-di                          - Rebuild dependency injection and code generation"
            echo
            echo "Available Platforms:"
            echo "  • macos    - macOS desktop application"
            echo "  • ios      - iOS mobile application (macOS only)"
            echo "  • android  - Android mobile application"
            echo "  • linux    - Linux desktop application (Linux only)"
            echo "  • windows  - Windows desktop application (Windows only)"
            echo
            echo "Examples:"
            echo "  $0 setup                                    # Setup project dependencies"
            echo "  $0 run                                      # Build and run on current platform"
            echo "  $0 test                                     # Test project"
            echo "  $0 test-single                             # Run all tests"
            echo "  $0 build macos                             # Build project for macOS"
            echo "  $0 build-single macos                      # Build for macOS"
            echo "  $0 rebuild-di                              # Rebuild dependency injection"
            echo "  $0 all                                      # Build project for all platforms"
            echo "  $0 clean                                    # Clean project artifacts"
            ;;
    esac
}

# Run main function with all arguments
main "$@"