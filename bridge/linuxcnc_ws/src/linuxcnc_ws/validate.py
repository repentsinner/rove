"""Controller-interpreter validation (SPEC
§spec:controller-interpreter-validation).

Rove parses G-code with its own backend-neutral parser and cannot see
controller semantics — the tool table, tool-length offsets, O-word
subroutines, remaps, expressions. A program Rove renders and
geometrically validates cleanly can still fault the controller's
interpreter (e.g. an ``M6 Tn`` whose tool is absent from the tool
table). This module runs the selected program through standalone
``rs274`` — the controller's own RS274 interpreter — against the live
tool table and parameter file, so the fault surfaces at load instead of
~1000 lines into the run.

``rs274 -g`` (batch/go mode) interprets a file non-interactively. It
exits 0 when the whole program interprets cleanly and 1 on a fatal
interpreter error, printing the error message and the offending source
line to stderr (LinuxCNC src/emc/sai/driver.cc ``report_error``). The
subprocess runner is injected so the parsing and INI-resolution logic
is unit-testable without a LinuxCNC install.
"""

import os
import subprocess  # noqa: S404 — fixed argv, no shell; see _DEFAULT_RUNNER.
import tempfile
from collections.abc import Callable
from dataclasses import dataclass

from .bridge import Bridge
from .files import (
    UploadError,
    _resolve_under_prefix,
    program_prefix,
    read_program,
)
from .generated import linuxcnc_ws_pb2 as pb

# The standalone interpreter binary. On a LinuxCNC host it is on PATH
# (installed with the linuxcnc package).
RS274 = "rs274"

# Bound the interpreter run. A clean 10K-line program interprets in a few
# seconds; the timeout only stops a wedged interpreter (an O-word loop
# with no exit) from blocking the connection indefinitely.
_TIMEOUT_S = 30.0


@dataclass(frozen=True)
class _Run:
    """One finished subprocess: exit code and captured stderr/stdout."""

    returncode: int
    stdout: str
    stderr: str


# Runs the interpreter argv and returns its result. Injected so tests
# substitute a scripted runner; production uses the real subprocess.
Runner = Callable[[list[str]], _Run]


def _default_runner(argv: list[str]) -> _Run:
    # rs274 and the controller's milltask both create LinuxCNC's tool-data
    # map at $HOME/.tool.mmap (libtooldata, tooldata_mmap.cc). Run under the
    # controller's HOME, every validation rewrites the map the running task
    # has mapped, and the task dies. A HOME of its own per run gives rs274 a
    # private map, built from the tool table passed with -t.
    with tempfile.TemporaryDirectory(prefix="rs274-home-") as home:
        return _run_interpreter(argv, {**os.environ, "HOME": home})


def _run_interpreter(argv: list[str], env: dict[str, str]) -> _Run:
    try:
        completed = subprocess.run(  # noqa: S603 — argv is fixed, shell=False.
            argv,
            capture_output=True,
            text=True,
            timeout=_TIMEOUT_S,
            check=False,
            env=env,
        )
    except subprocess.TimeoutExpired:
        # A wedged interpreter (e.g. an O-word loop with no exit) is a
        # validation failure, not a crashed handler: report it as a fault
        # so Start stays blocked rather than dropping the connection on an
        # uncaught exception.
        return _Run(
            returncode=1,
            stdout="",
            stderr=f"validation timed out after {_TIMEOUT_S:.0f}s",
        )
    except OSError as exc:
        # rs274 not installed or not on PATH: a fault the operator must fix,
        # not a connection-dropping exception.
        return _Run(
            returncode=1,
            stdout="",
            stderr=f"could not run {RS274}: {exc}",
        )
    return _Run(completed.returncode, completed.stdout, completed.stderr)


def _ini_relative(bridge: Bridge, ini_path: str, section: str, key: str) -> str | None:
    """Resolve an INI path value (tool table, parameter file) to an
    absolute path.

    LinuxCNC resolves ``[EMCIO] TOOL_TABLE`` and ``[RS274NGC]
    PARAMETER_FILE`` relative to the directory holding the INI. Returns
    None when the key is absent, so the interpreter falls back to its
    own defaults rather than being handed a bogus path.
    """
    try:
        ini = bridge.linuxcnc.ini(ini_path)
    except Exception:  # noqa: BLE001 — untrusted path, never propagate raw.
        return None
    value = ini.find(section, key)
    if not value:
        return None
    if os.path.isabs(value):
        return value
    return os.path.join(os.path.dirname(ini_path), value)


def _build_argv(bridge: Bridge, ngc_path: str) -> list[str]:
    """Assemble the ``rs274`` argv for ``ngc_path``.

    ``-g`` runs in batch mode (interpret to completion, no prompts). The
    live INI, tool table, and parameter file are passed so the
    interpreter sees the same machine the controller executes with;
    each is omitted when the INI does not name it.
    """
    argv = [RS274, "-g"]
    ini_path = getattr(bridge.stat, "ini_filename", None)
    if ini_path:
        argv += ["-i", ini_path]
        tool_table = _ini_relative(bridge, ini_path, "EMCIO", "TOOL_TABLE")
        if tool_table:
            argv += ["-t", tool_table]
        var_file = _ini_relative(bridge, ini_path, "RS274NGC", "PARAMETER_FILE")
        if var_file:
            argv += ["-v", var_file]
    argv.append(ngc_path)
    return argv


def _line_number(ngc_path: str, line_text: str) -> int:
    """Best-effort 1-based line number of ``line_text`` within the file.

    ``rs274`` cites the offending source line's *text*, not its number;
    matching it back against the file recovers the number for the
    operator-facing citation. Returns 0 when the file cannot be read or
    the line is not found uniquely.
    """
    stripped = line_text.strip()
    if not stripped:
        return 0
    try:
        with open(ngc_path, encoding="utf-8", errors="replace") as handle:
            lines = handle.read().splitlines()
    except OSError:
        return 0
    for index, line in enumerate(lines, start=1):
        if line.strip() == stripped:
            return index
    return 0


def _parse_error(stderr: str, ngc_path: str) -> tuple[str, str, int]:
    """Extract ``(error_text, line_text, line_number)`` from rs274 stderr.

    ``report_error`` prints the error message on one line and the
    offending source line on the next (src/emc/sai/driver.cc); ``-g``
    mode also emits a leading ``executing`` line. The error block is the
    tail of stderr, so the message and source line are recovered from
    the last non-empty lines.
    """
    lines = [line for line in stderr.splitlines() if line.strip()]
    # Drop the leading "executing" banner rs274 prints before interpreting.
    lines = [line for line in lines if line.strip() != "executing"]
    if not lines:
        return ("rs274 reported a fault with no message", "", 0)
    error_text = lines[0].strip()
    line_text = lines[1].strip() if len(lines) > 1 else ""
    line_number = _line_number(ngc_path, line_text) if line_text else 0
    return (error_text, line_text, line_number)


def validate_program(
    bridge: Bridge, rel_path: str, runner: Runner | None = None
) -> pb.ValidationResult:
    """Validate the program at ``rel_path`` through ``rs274``.

    ``rel_path`` is relative to the controller's ``PROGRAM_PREFIX`` (the
    same address space as the fetch data-plane), resolved through
    [_resolve_under_prefix] so it cannot escape the program directory.
    Runs the interpreter against the live tool table and parameter file;
    on a clean exit the result is ``ok``, otherwise it carries the
    interpreter's error message and the faulting line (SPEC
    §spec:controller-interpreter-validation). Either result carries the
    SHA-256 of the program bytes, read before the interpreter runs, so the
    client can tell a verdict on a file changed since it fetched the
    program. Raises [UploadError] on an
    unsafe path, an unresolvable program directory, or a path that
    names no readable regular file. ``runner`` defaults to
    the real subprocess; tests inject a scripted one.
    """
    if runner is None:
        runner = _default_runner
    ngc_path = _resolve_under_prefix(program_prefix(bridge), rel_path)
    try:
        _, checksum = read_program(ngc_path)
    except FileNotFoundError as exc:
        raise UploadError(f"program not found: {rel_path!r}") from exc
    except OSError as exc:
        raise UploadError(f"program not readable: {rel_path!r}") from exc
    argv = _build_argv(bridge, ngc_path)
    run = runner(argv)
    if run.returncode == 0:
        return pb.ValidationResult(type="validation_result", ok=True, sha256=checksum)
    error_text, line_text, line_number = _parse_error(run.stderr, ngc_path)
    return pb.ValidationResult(
        type="validation_result",
        ok=False,
        error_text=error_text,
        line_text=line_text,
        line_number=line_number,
        sha256=checksum,
    )
