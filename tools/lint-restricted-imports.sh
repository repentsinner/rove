#!/usr/bin/env bash
# Enforce restricted import and API usage rules.
# Each rule has its own pattern, allowlist, and error message.
set -euo pipefail

# Scan root lib/, extracted packages, and tests
SCAN_DIRS=()
[ -d lib/ ] && SCAN_DIRS+=(lib/)
[ -d packages/ ] && SCAN_DIRS+=(packages/)
[ -d test/ ] && SCAN_DIRS+=(test/)

if [ ${#SCAN_DIRS[@]} -eq 0 ]; then
  echo "No directories to scan."
  exit 0
fi

violations=0

# --- Helpers ----------------------------------------------------------
# report_matches MESSAGE ALLOWLIST_ENTRY... < grep-output
# Counts every grep match whose file is not allowlisted. A match on a
# comment line is not a use, so prose may name what a rule forbids.
report_matches() {
  local message="$1"
  shift
  local allowlist=("$@")

  while IFS= read -r line; do
    file="${line%%:*}"
    code="${line#*:*:}"
    [[ "$code" =~ ^[[:space:]]*// ]] && continue
    allowed=false

    # ${a[@]+...}: bash 3.2 treats an empty array as unset under set -u.
    # An entry is a path or a glob: 'packages/x/lib/*' allows a package.
    for entry in ${allowlist[@]+"${allowlist[@]}"}; do
      # shellcheck disable=SC2053 # the entry is matched as a glob
      if [[ "$file" == $entry ]]; then
        allowed=true
        break
      fi
    done

    if [[ "$allowed" == false ]]; then
      echo "VIOLATION: $line"
      echo "  -> $message"
      violations=$((violations + 1))
    fi
  done
}

# check_rule PATTERN MESSAGE ALLOWLIST_ENTRY...
# Basic-regex PATTERN, scanned across SCAN_DIRS (code and tests).
check_rule() {
  local pattern="$1"
  local message="$2"
  shift 2
  report_matches "$message" "$@" \
    < <(grep -rn --include='*.dart' "$pattern" "${SCAN_DIRS[@]}" || true)
}

# check_lib_rule PATTERN MESSAGE PACKAGE... [-- ALLOWLIST_ENTRY...]
# Extended-regex PATTERN, scanned across each PACKAGE's lib/ only:
# tests may drive time and the locator to set up what they assert.
check_lib_rule() {
  local pattern="$1"
  local message="$2"
  shift 2
  local dirs=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do
    [ -d "packages/$1/lib/" ] && dirs+=("packages/$1/lib/")
    shift
  done
  [[ $# -gt 0 ]] && shift
  [[ ${#dirs[@]} -eq 0 ]] && return 0
  report_matches "$message" "$@" \
    < <(grep -rnE --include='*.dart' "$pattern" "${dirs[@]}" || true)
}

# check_all_lib_rule PATTERN MESSAGE ALLOWLIST_ENTRY...
# Extended-regex PATTERN, scanned across the app's lib/ and every
# package's lib/, so a new package is covered without being listed.
check_all_lib_rule() {
  local pattern="$1"
  local message="$2"
  shift 2
  local dirs=()
  [ -d lib/ ] && dirs+=(lib/)
  for dir in packages/*/lib/; do
    [ -d "$dir" ] && dirs+=("$dir")
  done
  [[ ${#dirs[@]} -eq 0 ]] && return 0
  report_matches "$message" "$@" \
    < <(grep -rnE --include='*.dart' "$pattern" "${dirs[@]}" || true)
}

# --- Rule 1: internal cubit imports -----------------------------------
CUBIT_ALLOWLIST=(
  # Self
  'packages/rove_application/lib/src/blocs/machine_state_cubit.dart'
  # Aggregator
  'packages/rove_application/lib/src/blocs/system_lifecycle/system_lifecycle_cubit.dart'
  # Orchestrator
  'packages/rove_ui/lib/src/app/app_integration_layer.dart'
  # UI consumers with legitimate direct need
  'packages/rove_ui/lib/src/widgets/dro_display.dart'
  'packages/rove_ui/lib/src/layouts/status_bar.dart'
  'packages/rove_ui/lib/src/widgets/panels/machine_state/hierarchical_machine_state_view.dart'
  # DI
  'lib/di/bloc_module.dart'
  'lib/di/injection.config.dart'
  'packages/rove_application/lib/src/di/bloc_module.dart'
  'packages/rove_application/lib/src/di/injection.module.dart'
  # Tests (unit tests for internal cubits)
  'packages/rove_application/test/blocs/machine_state_cubit_test.dart'
  'packages/rove_application/test/blocs/system_lifecycle_cubit_test.dart'
  # Builds a real SystemLifecycleCubit, which takes a MachineStateCubit
  'packages/rove_application/test/blocs/profile_management/profile_state_owner_test.dart'
  # Services
  'packages/rove_application/lib/src/services/scene_manager.dart'
  # Root
  'lib/app.dart'
)

CUBIT_MSG="Use SystemLifecycleCubit instead of importing these cubits directly."

check_rule 'import.*machine_state_cubit' "$CUBIT_MSG" "${CUBIT_ALLOWLIST[@]}"

# --- Rule 2: debugPrint -----------------------------------------------
LOGGING_ALLOWLIST=(
  'packages/rove_infrastructure/lib/src/services/logging_service.dart'
)

DEBUGPRINT_MSG="Use package:logging (Logger) instead of debugPrint. Only LoggingService may call debugPrint."

check_rule 'debugPrint(' "$DEBUGPRINT_MSG" "${LOGGING_ALLOWLIST[@]}"

# --- Rule 3: dart:developer --------------------------------------------
DART_DEV_MSG="Use package:logging (Logger) instead of dart:developer. Only LoggingService may import dart:developer."

check_rule 'import.*dart:developer' "$DART_DEV_MSG" "${LOGGING_ALLOWLIST[@]}"

# --- Rule 4: wall clock and timers in the domain ----------------------
# §spec:layer-purity-enforcement: time enters a domain function as an
# argument or through a port, so the rules stay testable as tables and
# replayable from a recording.
# Narrower than DOMAIN_PKGS in tools/ci/_helpers.sh on purpose: the spec
# names the two domain packages, not every pure Dart package.
DOMAIN_TIME_PKGS=(cnc_machine_domain rove_domain)

DOMAIN_TIME_MSG="Domain code must not read the clock or create a timer. Take the time as an argument, or through a port the caller supplies."

check_lib_rule 'DateTime\.now|\bStopwatch\b|\bTimer\b|Future\.delayed|Stream\.periodic' \
  "$DOMAIN_TIME_MSG" "${DOMAIN_TIME_PKGS[@]}"

# --- Rule 5: service locator in widgets --------------------------------
# §spec:layer-purity-enforcement: only the integration layer resolves
# from the locator; widgets read what it provides from their context.
LOCATOR_ALLOWLIST=(
  'packages/rove_ui/lib/src/app/app_integration_layer.dart'
)

LOCATOR_MSG="Widgets must not resolve from GetIt. Read the dependency from context or take it as a constructor argument; only AppIntegrationLayer resolves from the locator."

check_lib_rule '\bGetIt\b|\bgetIt\b|package:get_it/' \
  "$LOCATOR_MSG" rove_ui -- "${LOCATOR_ALLOWLIST[@]}"

# --- Rule 6: stream controllers by layer -----------------------------
# §spec:layer-purity-enforcement: a component creates a stream to
# publish a fact or a sequence it owns. The infrastructure and backend
# packages own the link, the transport and the stores. In the domain and
# application packages each publisher is named here, because a stream
# kept current from another component's state is the copy
# §spec:derived-state forbids. Presentation, UI and the rest create none.
STREAM_CONTROLLER_ALLOWLIST=(
  # Infrastructure and backends: the link, its sessions and the stores
  'packages/rove_infrastructure/lib/*'
  'packages/rove_backend_grblhal/lib/*'
  'packages/rove_backend_linuxcnc/lib/*'
  # Names the type in order to refuse it
  'packages/rove_analyzer_plugin/lib/*'
  # Domain: each runner publishes the status of the run it owns
  'packages/rove_domain/lib/src/services/controller_paced_program_runner.dart'
  'packages/rove_domain/lib/src/services/sender_paced_program_runner.dart'
  # Domain test doubles: each publishes what its test sets
  'packages/cnc_machine_domain/lib/src/testing/fake_connection_state_provider.dart'
  'packages/cnc_machine_domain/lib/src/testing/stub_controller_backend_driver.dart'
  'packages/rove_domain/lib/src/testing/fake_link_motion_record.dart'
  # Application: announces a change of a value the owner derives on read
  'packages/rove_application/lib/src/blocs/jogging/jogging_bloc.dart'
  'packages/rove_application/lib/src/blocs/program_execution/program_execution_bloc.dart'
  'packages/rove_application/lib/src/blocs/route_management/route_management_cubit.dart'
  'packages/rove_application/lib/src/services/jog_activity.dart'
  # Application: publishes a record or a sequence the service owns
  'packages/rove_application/lib/src/services/console_message_service.dart'
  'packages/rove_application/lib/src/services/controller_fact_cache.dart'
  'packages/rove_application/lib/src/services/controller_fact_refresh.dart'
  'packages/rove_application/lib/src/services/gcode_processor.dart'
  'packages/rove_application/lib/src/services/status_report_watchdog.dart'
  # Application: routes each parsed message of the link to its stream
  'packages/rove_application/lib/src/services/machine_message_distributor.dart'
)

STREAM_CONTROLLER_MSG="Create a StreamController only to publish a fact your component owns. If another component owns the value, read it from the owner's state or stream. If this component owns it, add the file to STREAM_CONTROLLER_ALLOWLIST in tools/lint-restricted-imports.sh and to StreamControllerLayerRule in packages/rove_analyzer_plugin."

check_all_lib_rule '\bStreamController\b' \
  "$STREAM_CONTROLLER_MSG" "${STREAM_CONTROLLER_ALLOWLIST[@]}"

# --- Rule 7: setState outside the widget layer ------------------------
# §spec:layer-purity-enforcement: a widget's own state stays in the
# widget layer, and what another layer holds reaches a widget through
# that layer's bloc or view model.
SET_STATE_ALLOWLIST=(
  'packages/rove_ui/lib/*'
)

SET_STATE_MSG="Only rove_ui widgets may call setState. Hold the state in a bloc or cubit in rove_application, or in a view model in rove_presentation, and rebuild the widget from it."

check_all_lib_rule '\bsetState\(' \
  "$SET_STATE_MSG" "${SET_STATE_ALLOWLIST[@]}"

# --- Summary -----------------------------------------------------------
if [[ $violations -gt 0 ]]; then
  echo ""
  echo "$violations restricted import/usage violation(s) found."
  exit 1
fi

echo "No restricted import violations."
