#!/usr/bin/env bash
# §spec:backend-seam backend seam boundary.
#
# The §spec:backend-seam seam confines controller-specific knowledge to the
# protocol packages and the backend packages (rove_backend_grblhal,
# rove_backend_linuxcnc). Each backend package exports one driver, and the
# DI module of rove_infrastructure (lib/src/di/) registers the drivers
# once. The backend-neutral layers (domain, application, ui, app shell)
# import neither protocol package and construct no grbl `$`-command wire
# string (§spec:residual-grblhal-leakage).
#
# Infrastructure shared by every backend (transport, coordination,
# repositories, the session ports, rendering) holds to the import rule too:
# only the backend packages import a protocol package. Shared
# infrastructure imports no backend package either; it reaches a backend
# through the session its driver builds for the open link.
# tools/lint-boundary.sh refuses a protocol import anywhere in
# rove_infrastructure, the DI module included.
#
# Two places in rove_infrastructure import the backend packages: the DI
# module, which constructs the drivers, and lib/src/testing/, which builds
# them for tests. The DI module names a backend only to build its driver
# and to put the drivers in their registry: it reads no member of a
# driver, so no registration there takes a seam from a named backend.
#
# No layer above the seam and no shared infrastructure names a value of
# `ControllerBackend`: the backend comes from the connection.
#
# The contracts only a backend implements live in
# `package:cnc_machine_domain/backend_seam.dart`. The backend packages and
# rove_infrastructure import it; the layers above the seam do not.
#
# This is an absolute rule with no allowlist. A controller-specific need
# above the seam is met by a typed domain command or a domain port that
# each backend implements.
set -euo pipefail

# Backend-neutral library directories scanned for seam violations.
# Infrastructure is excluded: it hosts the composition root.
SCAN_DIRS=()
for d in \
  packages/cnc_machine_domain/lib \
  packages/rove_domain/lib \
  packages/rove_application/lib \
  packages/rove_presentation/lib \
  packages/rove_ui/lib \
  lib; do
  [ -d "$d" ] && SCAN_DIRS+=("$d")
done

if [ ${#SCAN_DIRS[@]} -eq 0 ]; then
  echo "No directories to scan."
  exit 0
fi

# Infrastructure code shared by every backend: everything in
# rove_infrastructure but the DI module and the test support.
SHARED_INFRA_DIRS=()
for d in \
  packages/rove_infrastructure/lib/src/services \
  packages/rove_infrastructure/lib/src/repositories \
  packages/rove_infrastructure/lib/src/backends \
  packages/rove_rendering/lib; do
  [ -d "$d" ] && SHARED_INFRA_DIRS+=("$d")
done

violations=0

# ── Rule 1: protocol package imports above the seam ─────────────────
while IFS= read -r line; do
  echo "VIOLATION: $line"
  echo "  -> Protocol package import above the §spec:backend-seam seam."
  echo "     Use a backend-neutral domain type instead (§spec:residual-grblhal-leakage)."
  violations=$((violations + 1))
done < <(grep -rnE --include='*.dart' \
  "import.*package:(grblhal_protocol|linuxcnc_protocol)" \
  "${SCAN_DIRS[@]}" "${SHARED_INFRA_DIRS[@]}" || true)

# ── Rule 2: grbl `$`-literal wire strings above the seam ────────────
# Matches grbl command strings: r'$...' or '\$...' (e.g. '$#', '$J=',
# '$110'). A `$` followed by a letter, digit, or grbl punctuation is wire
# syntax; Dart interpolation (`'$name'`, `'${expr}'`) is unescaped and
# does not match.
while IFS= read -r line; do
  echo "VIOLATION: $line"
  echo "  -> grbl \$-literal wire string above the §spec:backend-seam seam."
  echo "     Add a typed domain command translated per backend (§spec:linuxcnc-jog-control)."
  violations=$((violations + 1))
done < <(grep -rnE --include='*.dart' "(r'\\\$|'\\\\\\\$)[A-Za-z0-9#\$={]" \
  "${SCAN_DIRS[@]}" || true)

# ── Rule 3: backend imports into shared infrastructure ──────────────
# Shared code asks a backend through the session of the open link, which
# hands out the interfaces the backend implements. Importing a backend
# package reaches past the session.
while IFS= read -r line; do
  echo "VIOLATION: $line"
  echo "  -> Shared infrastructure imports a backend package."
  echo "     Ask the backend through the open link's session (§spec:backend-seam)."
  violations=$((violations + 1))
done < <(grep -rnE --include='*.dart' \
  "import 'package:rove_backend_(grblhal|linuxcnc)/" \
  "${SHARED_INFRA_DIRS[@]}" || true)

# ── Rule 4: the backend-facing contracts above the seam ─────────────
# cnc_machine_domain exports the contracts a backend implements (the
# command translator, its wire forms, the link traits) from
# backend_seam.dart, apart from its main library. A layer above the seam
# that imports it could build or read a wire form.
ABOVE_SEAM_DIRS=()
for d in "${SCAN_DIRS[@]}"; do
  [ "$d" = packages/cnc_machine_domain/lib ] || ABOVE_SEAM_DIRS+=("$d")
done
if [ ${#ABOVE_SEAM_DIRS[@]} -gt 0 ]; then
  while IFS= read -r line; do
    echo "VIOLATION: $line"
    echo "  -> Backend-facing contract imported above the §spec:backend-seam seam."
    echo "     Send a domain command through CommunicationRepository instead."
    violations=$((violations + 1))
  done < <(grep -rnE --include='*.dart' \
    "(import|export) 'package:cnc_machine_domain/backend_seam\.dart'" \
    "${ABOVE_SEAM_DIRS[@]}" || true)
fi

# ── Rule 5: a backend named outside the backends ────────────────────
# Shared code takes the backend from the connection and reaches it
# through the session of the open link, so it names no backend itself. Naming
# one is a branch, or a default, that the next backend would have to
# find. The test support each package ships (lib/src/testing/) builds
# links and drivers for a named backend, and is exempt.
while IFS= read -r line; do
  echo "VIOLATION: $line"
  echo "  -> A backend is named outside the backend packages and the DI module."
  echo "     Read the backend from the connection and ask the open link's session (§spec:backend-seam)."
  violations=$((violations + 1))
done < <(grep -rnE --include='*.dart' \
  "ControllerBackend\.(grblHal|linuxCnc)" \
  "${SCAN_DIRS[@]}" "${SHARED_INFRA_DIRS[@]}" \
  | grep -v '/lib/src/testing/' || true)

# ── Rule 6: the DI module names a backend only to build its driver ──
# A seam some backends do not implement is an optional member of the
# open link's session. A registration that took it from a driver would
# put one backend's implementation on every link, the other backend's
# included. So in the DI module a driver is a value only where it is
# built and where the registry of drivers takes it: no other
# registration has a driver for a parameter, and none reads a member of
# one.
DI_MODULE=packages/rove_infrastructure/lib/src/di/infrastructure_module.dart
DRIVER_REGISTRY_METHOD=backendDrivers
if [ -f "$DI_MODULE" ]; then
  # The driver classes are the classes the module builds from a backend
  # package's export: `<Name>Driver`.
  driver_param='[A-Z][A-Za-z0-9]*Driver [a-z][A-Za-z0-9]*[,)]'
  while IFS= read -r line; do
    echo "VIOLATION: $DI_MODULE:$line"
    echo "  -> A registration other than the registry of drivers takes a driver."
    echo "     Register a port that asks the open link's session (§spec:backend-seam)."
    violations=$((violations + 1))
  done < <(awk -v registry="$DRIVER_REGISTRY_METHOD" -v param="$driver_param" '
    # A member of the module: its name is the identifier before the
    # parameter list that opens on this line.
    /^  [A-Za-z][A-Za-z0-9<>?, ]* [a-zA-Z_][A-Za-z0-9_]*\(/ {
      header = $0
      sub(/\(.*/, "", header)
      n = split(header, words, " ")
      method = words[n]
    }
    $0 ~ param && method != registry { print FNR ": " $0 }
  ' "$DI_MODULE")

  driver_names="$(grep -oE "$driver_param" "$DI_MODULE" \
    | awk '{ name = $2; sub(/[,)]$/, "", name); print name }' | sort -u)"
  for name in $driver_names; do
    while IFS= read -r line; do
      echo "VIOLATION: $DI_MODULE:$line"
      echo "  -> The DI module reads a member of a named driver."
      echo "     Make the seam a member of the session (§spec:backend-seam)."
      violations=$((violations + 1))
    done < <(grep -nE "(^|[^A-Za-z0-9_.])$name\.\.?[A-Za-z_]" "$DI_MODULE" || true)
  done
fi

if [[ $violations -gt 0 ]]; then
  echo ""
  echo "$violations §spec:backend-seam seam boundary violation(s) found."
  exit 1
fi

echo "No §spec:backend-seam seam boundary violations."
