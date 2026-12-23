#!/usr/bin/env bash
# Enforce monorepo package boundary rules.
# Each package may only import monorepo packages listed in its allowed
# dependencies. Scans lib/ only — tests may legitimately import across
# packages for test helpers.
set -euo pipefail

# All monorepo package names.
MONOREPO_PKGS=(
  camera_rig
  grblhal_protocol
  linuxcnc_protocol
  rove_backend_grblhal
  rove_backend_linuxcnc
  tool_geometry
  gcode_core
  cnc_machine_domain
  cnc_scene_description
  rove_domain
  rove_application
  rove_infrastructure
  rove_presentation
  rove_rendering
  rove_ui
  tech_vis_renderer
  tech_vis_thermion
)

# Allowed monorepo dependencies per package.
# Returns space-separated list of allowed monorepo dep names.
# Packages not listed here have no allowed monorepo deps.
allowed_deps() {
  case "$1" in
    cnc_machine_domain)     echo "gcode_core" ;;
    cnc_scene_description)  echo "gcode_core cnc_machine_domain tech_vis_renderer" ;;
    rove_domain)            echo "gcode_core cnc_machine_domain" ;;
    rove_application)       echo "camera_rig rove_domain cnc_machine_domain gcode_core cnc_scene_description tech_vis_renderer tool_geometry" ;;
    rove_infrastructure)    echo "rove_domain cnc_machine_domain gcode_core rove_backend_grblhal rove_backend_linuxcnc" ;;
    rove_backend_grblhal)   echo "rove_domain cnc_machine_domain gcode_core grblhal_protocol" ;;
    rove_backend_linuxcnc)  echo "rove_domain cnc_machine_domain gcode_core linuxcnc_protocol" ;;
    rove_presentation)      echo "rove_application rove_domain cnc_machine_domain gcode_core cnc_scene_description tool_geometry" ;;
    rove_rendering)         echo "cnc_scene_description tech_vis_renderer tech_vis_thermion" ;;
    rove_ui)                echo "rove_domain rove_application rove_presentation cnc_machine_domain gcode_core cnc_scene_description tech_vis_renderer" ;;
    tech_vis_thermion)      echo "tech_vis_renderer" ;;
    *)                      echo "" ;;
  esac
}

violations=0

for pkg in "${MONOREPO_PKGS[@]}"; do
  pkg_lib="packages/$pkg/lib"
  [ -d "$pkg_lib" ] || continue

  deps="$(allowed_deps "$pkg")"

  # Build list of disallowed monorepo packages (all except self and allowed).
  disallowed=()
  for candidate in "${MONOREPO_PKGS[@]}"; do
    [[ "$candidate" == "$pkg" ]] && continue

    is_allowed=false
    for dep in $deps; do
      if [[ "$dep" == "$candidate" ]]; then
        is_allowed=true
        break
      fi
    done
    $is_allowed && continue

    disallowed+=("$candidate")
  done

  [[ ${#disallowed[@]} -eq 0 ]] && continue

  # Build grep -E pattern: import.*package:(pkg1|pkg2|...)
  pattern="import.*package:($(IFS='|'; echo "${disallowed[*]}"))"

  while IFS= read -r match; do
    file="${match%%:*}"
    rest="${match#*:}"
    lineno="${rest%%:*}"
    content="${rest#*:}"

    # Extract the disallowed package name from the import
    imported=""
    for d in "${disallowed[@]}"; do
      if [[ "$content" == *"package:$d/"* ]]; then
        imported="$d"
        break
      fi
    done

    echo "BOUNDARY VIOLATION: $file:$lineno"
    echo "  package '$pkg' must not import 'package:$imported'"
    echo "  $content"
    violations=$((violations + 1))
  done < <(grep -rn --include='*.dart' -E "$pattern" "$pkg_lib" 2>/dev/null || true)
done

# tech_vis_renderer is the engine-neutral renderer interface
# (§spec:renderer-interface): its lib/ imports tech_vis and vector_math
# alone, so it carries no Flutter, engine or CNC type.
while IFS= read -r match; do
  echo "BOUNDARY VIOLATION: ${match%%:*}"
  echo "  package 'tech_vis_renderer' imports only tech_vis and vector_math"
  echo "  ${match#*:*:}"
  violations=$((violations + 1))
done < <(grep -rn --include='*.dart' -E "^import 'package:" packages/tech_vis_renderer/lib 2>/dev/null \
  | grep -vE "import 'package:(tech_vis|tech_vis_renderer|vector_math)/" || true)

# tech_vis_thermion is the Thermion implementation of the renderer
# interface (§spec:renderer-interface): its lib/ imports the engine, the
# primitives, the interface, the line renderer, vector_math, logging and
# meta alone, so it carries no Flutter and no CNC type.
while IFS= read -r match; do
  echo "BOUNDARY VIOLATION: ${match%%:*}"
  echo "  package 'tech_vis_thermion' imports only thermion_dart, tech_vis, tech_vis_renderer, tech_lines, vector_math, logging and meta"
  echo "  ${match#*:*:}"
  violations=$((violations + 1))
done < <(grep -rn --include='*.dart' -E "^import 'package:" packages/tech_vis_thermion/lib 2>/dev/null \
  | grep -vE "import 'package:(thermion_dart|tech_vis|tech_vis_renderer|tech_vis_thermion|tech_lines|vector_math|logging|meta)/" || true)

if [[ $violations -gt 0 ]]; then
  echo ""
  echo "$violations package boundary violation(s) found."
  exit 1
fi

echo "No package boundary violations."
