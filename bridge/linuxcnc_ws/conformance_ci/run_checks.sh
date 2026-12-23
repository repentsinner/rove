#!/usr/bin/env bash
# DISPLAY program for sim.ini (SPEC §spec:binding-conformance). The linuxcnc launcher
# invokes this in the foreground (cwd = INI directory) once
# task/io/motion are up, passing "-ini <inifile>" — ignored here —
# and exits with this script's exit code, so the pytest result is
# the conformance verdict.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "${CONFORMANCE_VENV:?}/bin/python" -m pytest -v "$HERE"
