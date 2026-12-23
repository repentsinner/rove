"""Controller-interpreter validation through rs274 (SPEC
§spec:controller-interpreter-validation).

The validate command runs the selected program through standalone
``rs274`` against the live tool table and parameter file. These tests
exercise INI resolution, argv assembly, and stderr parsing against a
fake INI, a temp program prefix, and a scripted subprocess runner —
no LinuxCNC install needed.
"""

import hashlib
import os
import subprocess

import pytest

from linuxcnc_ws import validate
from linuxcnc_ws.files import UploadError, fetch_program
from linuxcnc_ws.handlers import handle_validate
from linuxcnc_ws.validate import _default_runner, _Run

from .fakes import FakeLinuxCnc
from .wire import wire

# A clean program and a faulting one. rs274 reports the offending source
# line's text verbatim, so the fault test matches a real line in the file.
CLEAN_NGC = "G0 X0 Y0\nG1 X10 Y10 F100\nM2\n"
TOOL_NGC = "G0 X0 Y0\nT5 M6\nG1 X10 Y10 F100\nM2\n"

# Tool-absent fault as rs274 prints it (src/emc/sai/driver.cc
# report_error): the error message, then the offending source line. The
# "-g" banner "executing" precedes it on stderr.
TOOL_ABSENT_STDERR = "executing\nTool 5 not in tool table\nT5 M6\n"

# The key a client sends with a validate request and reads back on the reply.
REQUEST_ID = "7"

INI_VALUES = {
    ("DISPLAY", "PROGRAM_PREFIX"): None,  # set per-test to the temp dir
    ("EMCIO", "TOOL_TABLE"): "tool.tbl",
    ("RS274NGC", "PARAMETER_FILE"): "sim.var",
}


def _bridge(make_bridge, prefix, ini_path="/sim/sim.ini"):
    values = dict(INI_VALUES)
    values[("DISPLAY", "PROGRAM_PREFIX")] = str(prefix)
    return make_bridge(
        stat_fields={"ini_filename": ini_path},
        linuxcnc=FakeLinuxCnc(ini_values=values),
    )


def _scripted(run: _Run):
    """A runner that returns a fixed result and records the argv it saw."""
    seen: list[list[str]] = []

    def runner(argv: list[str]) -> _Run:
        seen.append(argv)
        return run

    return runner, seen


def test_clean_program_validates_ok(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, _ = _scripted(_Run(returncode=0, stdout="", stderr="executing\n"))

    result = validate.validate_program(bridge, "job.ngc", runner)

    assert result.type == "validation_result"
    assert result.ok is True
    assert result.error_text == ""
    assert result.line_number == 0


def test_tool_absent_reports_interpreter_line(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(TOOL_NGC)
    runner, _ = _scripted(_Run(returncode=1, stdout="", stderr=TOOL_ABSENT_STDERR))

    result = validate.validate_program(bridge, "job.ngc", runner)

    assert result.ok is False
    assert result.error_text == "Tool 5 not in tool table"
    assert result.line_text == "T5 M6"
    # "T5 M6" is line 2 in TOOL_NGC.
    assert result.line_number == 2


def test_argv_passes_ini_tool_table_and_var_file(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    validate.validate_program(bridge, "job.ngc", runner)

    argv = seen[0]
    assert argv[0] == validate.RS274
    assert "-g" in argv
    # INI, tool table, and parameter file are passed so the interpreter
    # sees the controller's machine. Tool table and var file are resolved
    # relative to the INI directory.
    assert argv[argv.index("-i") + 1] == "/sim/sim.ini"
    assert argv[argv.index("-t") + 1] == "/sim/tool.tbl"
    assert argv[argv.index("-v") + 1] == "/sim/sim.var"
    # The program path is last and resolved under PROGRAM_PREFIX.
    assert argv[-1] == str(tmp_path / "job.ngc")


def test_argv_omits_tool_table_when_ini_silent(make_bridge, tmp_path):
    bridge = make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(
            ini_values={("DISPLAY", "PROGRAM_PREFIX"): str(tmp_path)}
        ),
    )
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    validate.validate_program(bridge, "job.ngc", runner)

    argv = seen[0]
    # No tool table / var file in the INI: the interpreter falls back to
    # its own defaults rather than being handed a bogus path.
    assert "-t" not in argv
    assert "-v" not in argv
    assert argv[argv.index("-i") + 1] == "/sim/sim.ini"


def test_absolute_tool_table_path_is_passed_verbatim(make_bridge, tmp_path):
    values = {
        ("DISPLAY", "PROGRAM_PREFIX"): str(tmp_path),
        ("EMCIO", "TOOL_TABLE"): "/etc/linuxcnc/tool.tbl",
    }
    bridge = make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values=values),
    )
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    validate.validate_program(bridge, "job.ngc", runner)

    assert seen[0][seen[0].index("-t") + 1] == "/etc/linuxcnc/tool.tbl"


def test_missing_program_raises(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    runner, _ = _scripted(_Run(returncode=0, stdout="", stderr=""))

    with pytest.raises(UploadError):
        validate.validate_program(bridge, "absent.ngc", runner)


def test_path_escape_raises(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    runner, _ = _scripted(_Run(returncode=0, stdout="", stderr=""))

    with pytest.raises(UploadError):
        validate.validate_program(bridge, "../escape.ngc", runner)


def test_fault_with_no_message_still_reports(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, _ = _scripted(_Run(returncode=1, stdout="", stderr="executing\n"))

    result = validate.validate_program(bridge, "job.ngc", runner)

    assert result.ok is False
    assert result.error_text != ""
    assert result.line_number == 0


def test_timeout_is_a_validation_fault_not_a_crash(monkeypatch):
    # A wedged interpreter must surface as a fault, not an uncaught
    # exception that drops the WebSocket connection.
    def _raise(*args, **kwargs):
        raise subprocess.TimeoutExpired(cmd="rs274", timeout=validate._TIMEOUT_S)

    monkeypatch.setattr(subprocess, "run", _raise)

    run = _default_runner(["rs274", "-g", "/tmp/job.ngc"])

    assert run.returncode == 1
    assert "timed out" in run.stderr


def _capture_run(monkeypatch):
    """Replace subprocess.run with a clean exit, recording each call's
    environment and whether its HOME existed while the call ran."""
    calls = []

    def _run(argv, **kwargs):
        env = kwargs.get("env")
        home = None if env is None else env.get("HOME")
        calls.append(
            {"env": env, "home_existed": home is not None and os.path.isdir(home)}
        )
        return subprocess.CompletedProcess(argv, 0, stdout="", stderr="")

    monkeypatch.setattr(subprocess, "run", _run)
    return calls


def test_interpreter_runs_under_a_home_of_its_own(monkeypatch, tmp_path):
    # rs274 and milltask both create LinuxCNC's tool-data map at
    # $HOME/.tool.mmap. Sharing the controller's HOME rewrites the map
    # under the running task and kills it, so the interpreter gets a HOME
    # that exists for the run and is not the bridge's.
    monkeypatch.setenv("HOME", str(tmp_path))
    calls = _capture_run(monkeypatch)

    _default_runner(["rs274", "-g", "/tmp/job.ngc"])

    (call,) = calls
    assert call["env"] is not None
    assert call["env"]["HOME"] != str(tmp_path)
    assert call["home_existed"]


def test_interpreter_home_is_removed_after_the_run(monkeypatch, tmp_path):
    monkeypatch.setenv("HOME", str(tmp_path))
    calls = _capture_run(monkeypatch)

    _default_runner(["rs274", "-g", "/tmp/job.ngc"])

    assert not os.path.exists(calls[0]["env"]["HOME"])


def test_each_run_gets_its_own_home(monkeypatch, tmp_path):
    monkeypatch.setenv("HOME", str(tmp_path))
    calls = _capture_run(monkeypatch)

    _default_runner(["rs274", "-g", "/tmp/a.ngc"])
    _default_runner(["rs274", "-g", "/tmp/b.ngc"])

    assert calls[0]["env"]["HOME"] != calls[1]["env"]["HOME"]


def test_interpreter_keeps_the_rest_of_the_environment(monkeypatch, tmp_path):
    # rs274 finds its libraries and the INI's tools through PATH and the
    # LinuxCNC variables, so only HOME changes.
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("PATH", "/usr/bin:/bin")
    monkeypatch.setenv("EMC2_HOME", "/usr")
    calls = _capture_run(monkeypatch)

    _default_runner(["rs274", "-g", "/tmp/job.ngc"])

    env = calls[0]["env"]
    assert env["PATH"] == "/usr/bin:/bin"
    assert env["EMC2_HOME"] == "/usr"


# ── Handler integration (validate message type) ────────────────────


def test_handle_validate_returns_result(make_bridge, tmp_path, monkeypatch):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(TOOL_NGC)
    monkeypatch.setattr(
        validate,
        "_default_runner",
        lambda argv: _Run(returncode=1, stdout="", stderr=TOOL_ABSENT_STDERR),
    )

    reply = wire(handle_validate(bridge, {"type": "validate", "path": "job.ngc"}))

    assert reply["type"] == "validation_result"
    assert reply["ok"] is False
    assert reply["error_text"] == "Tool 5 not in tool table"
    assert reply["line_text"] == "T5 M6"
    assert reply["line_number"] == 2
    # The handler polls so stat.ini_filename is populated before INI reads.
    assert bridge.stat.poll_count >= 1


def test_handle_validate_requires_a_path(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)

    reply = wire(handle_validate(bridge, {"type": "validate"}))

    assert reply["type"] == "error"
    assert reply["error"] == "invalid_command_args"


def test_handle_validate_missing_file_is_invalid_args(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)

    reply = wire(handle_validate(bridge, {"type": "validate", "path": "nope.ngc"}))

    assert reply["type"] == "error"
    assert reply["error"] == "invalid_command_args"


# ── Reply keys (SPEC §spec:controller-interpreter-validation) ──────


def _accepting(monkeypatch):
    """Scripts the interpreter to accept whatever program it is given."""
    monkeypatch.setattr(
        validate,
        "_default_runner",
        lambda argv: _Run(returncode=0, stdout="", stderr=""),
    )


def test_result_carries_the_checksum_of_the_bytes_interpreted(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, _ = _scripted(_Run(returncode=0, stdout="", stderr=""))

    result = validate.validate_program(bridge, "job.ngc", runner)

    assert result.sha256 == hashlib.sha256(CLEAN_NGC.encode()).hexdigest()


def test_fault_carries_the_checksum_of_the_bytes_interpreted(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(TOOL_NGC)
    runner, _ = _scripted(_Run(returncode=1, stdout="", stderr=TOOL_ABSENT_STDERR))

    result = validate.validate_program(bridge, "job.ngc", runner)

    assert result.sha256 == hashlib.sha256(TOOL_NGC.encode()).hexdigest()


def test_handle_validate_echoes_the_request_id(make_bridge, tmp_path, monkeypatch):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    _accepting(monkeypatch)

    reply = wire(
        handle_validate(
            bridge,
            {"type": "validate", "path": "job.ngc", "request_id": REQUEST_ID},
        )
    )

    assert reply["type"] == "validation_result"
    assert reply["request_id"] == REQUEST_ID


def test_handle_validate_without_a_request_id_echoes_an_empty_one(
    make_bridge, tmp_path, monkeypatch
):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    _accepting(monkeypatch)

    reply = wire(handle_validate(bridge, {"type": "validate", "path": "job.ngc"}))

    assert reply["request_id"] == ""


@pytest.mark.parametrize(
    "request_fields",
    [
        pytest.param({"path": "nope.ngc"}, id="missing-file"),
        pytest.param({}, id="missing-path"),
        pytest.param({"path": 7}, id="malformed-path"),
        pytest.param({"path": "../escape.ngc"}, id="unsafe-path"),
    ],
)
def test_handle_validate_error_echoes_the_request_id(
    make_bridge, tmp_path, request_fields
):
    bridge = _bridge(make_bridge, tmp_path)

    reply = wire(
        handle_validate(
            bridge,
            {"type": "validate", "request_id": REQUEST_ID, **request_fields},
        )
    )

    assert reply["type"] == "error"
    assert reply["request_id"] == REQUEST_ID


def test_handle_validate_error_without_a_request_id_echoes_an_empty_one(
    make_bridge, tmp_path
):
    bridge = _bridge(make_bridge, tmp_path)

    reply = wire(handle_validate(bridge, {"type": "validate"}))

    assert reply["request_id"] == ""


def test_handle_validate_ignores_a_request_id_that_is_not_text(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)

    reply = wire(handle_validate(bridge, {"type": "validate", "request_id": 7}))

    assert reply["type"] == "error"
    assert reply["request_id"] == ""


# ── The file the interpreter is given ──────────────────────────────


def test_a_directory_is_not_a_program(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "jobs").mkdir()
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    with pytest.raises(UploadError, match="program not found"):
        validate.validate_program(bridge, "jobs", runner)
    assert seen == []


def test_a_fifo_is_not_a_program_and_is_not_opened(make_bridge, tmp_path):
    # Opening a FIFO for reading blocks until a writer appears, which
    # would stall the connection's handler.
    bridge = _bridge(make_bridge, tmp_path)
    os.mkfifo(tmp_path / "pipe.ngc")
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    with pytest.raises(UploadError, match="program not found"):
        validate.validate_program(bridge, "pipe.ngc", runner)
    assert seen == []


@pytest.mark.skipif(os.geteuid() == 0, reason="root reads any file")
def test_an_unreadable_program_says_so(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    program = tmp_path / "job.ngc"
    program.write_text(CLEAN_NGC)
    program.chmod(0)
    runner, seen = _scripted(_Run(returncode=0, stdout="", stderr=""))

    with pytest.raises(UploadError, match="program not readable"):
        validate.validate_program(bridge, "job.ngc", runner)
    assert seen == []


def test_the_checksum_is_the_one_the_fetch_reports(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "job.ngc").write_text(CLEAN_NGC)
    runner, _ = _scripted(_Run(returncode=0, stdout="", stderr=""))

    result = validate.validate_program(bridge, "job.ngc", runner)
    _, fetched = fetch_program(bridge, "job.ngc")

    assert result.sha256 == fetched
