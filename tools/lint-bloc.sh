#!/usr/bin/env bash
# bloc_lint's recommended rules over the packages that hold blocs and
# cubits (§spec:code-quality-static-analysis). Each package turns the rules
# on in its analysis_options.yaml.
#
# A bloc's public surface is its events and its state. A query that stays
# on a bloc or a cubit carries an `ignore:` comment naming the rule, on the
# line above it.
#
# Usage: bash tools/lint-bloc.sh
set -euo pipefail

SCAN_DIRS=(
  lib
  packages/rove_application/lib
  packages/rove_presentation/lib
  packages/rove_ui/lib
)

# The linter skips every file whose absolute path has a segment that starts
# with a dot, so it finds no file in a worktree under .claude/. It reads the
# tree through a link whose path has none.
link_dir="$(mktemp -d)"
trap 'rm -rf "$link_dir"' EXIT
root="$link_dir/rove"
ln -s "$PWD" "$root"

# Its report names each file by its path through the link; the sed names it
# by its path in the repository.
dart run bloc_tools:bloc lint "${SCAN_DIRS[@]/#/$root/}" |
  sed "s#[^ ]*${root#/}/##"
