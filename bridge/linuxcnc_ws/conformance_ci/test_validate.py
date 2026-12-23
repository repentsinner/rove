"""Interpreter validation against the live sim over a real WebSocket
(SPEC §spec:controller-interpreter-validation).

The unit suite scripts the interpreter. This runs the installed
``rs274`` over programs stored through the HTTP data-plane and asserts
each reply names the request it answers and the bytes it read, which is
what lets a client tell one program's verdict from another's.
"""

import hashlib
import json

from conftest import DAEMON_HOST, DAEMON_PORT
from test_file_upload import _put
from test_round_trip import _recv, _session

CLEAN_PROGRAM = b"G21 G90\nG0 X10 Y10\nG1 X20 Y20 F100\nM2\n"

# G12345 is no G-code, so the interpreter faults on the second line.
FAULTING_LINE = "G12345 X1"
FAULTING_PROGRAM = f"G21 G90\n{FAULTING_LINE}\nM2\n".encode()
FAULTING_LINE_NUMBER = 2

# Two keys a client would send on consecutive requests.
FIRST_REQUEST_ID = "1"
SECOND_REQUEST_ID = "2"

# rs274 starts a process per request; the daemon bounds it at 30 s.
VALIDATE_TIMEOUT_S = 40.0


def _store(name: str, body: bytes) -> str:
    """Stores a program on the controller and returns its validate path."""
    status, result = _put(f"http://{DAEMON_HOST}:{DAEMON_PORT}/files/{name}", body)
    assert status == 200, result
    return f"rove/{name}"


def _validate(ws, path: str, request_id: str) -> dict:
    ws.send(json.dumps({"type": "validate", "path": path, "request_id": request_id}))
    return json.loads(ws.recv(timeout=VALIDATE_TIMEOUT_S))


def test_each_verdict_names_its_request_and_the_bytes_read(daemon_url):
    clean = _store("validate_clean.ngc", CLEAN_PROGRAM)
    faulting = _store("validate_faulting.ngc", FAULTING_PROGRAM)

    with _session(daemon_url) as ws:
        accepted = _validate(ws, clean, FIRST_REQUEST_ID)
        refused = _validate(ws, faulting, SECOND_REQUEST_ID)

    assert accepted["type"] == "validation_result", accepted
    assert accepted["ok"] is True, accepted
    assert accepted["request_id"] == FIRST_REQUEST_ID
    assert accepted["sha256"] == hashlib.sha256(CLEAN_PROGRAM).hexdigest()

    assert refused["type"] == "validation_result", refused
    assert refused["ok"] is False, refused
    assert refused["error_text"]
    assert refused["line_text"] == FAULTING_LINE
    assert refused["line_number"] == FAULTING_LINE_NUMBER
    assert refused["request_id"] == SECOND_REQUEST_ID
    assert refused["sha256"] == hashlib.sha256(FAULTING_PROGRAM).hexdigest()


def test_a_refused_request_names_its_request(daemon_url):
    with _session(daemon_url) as ws:
        reply = _validate(ws, "rove/absent.ngc", FIRST_REQUEST_ID)
        # The session serves on after the refusal.
        ws.send(json.dumps({"type": "status"}))
        status = _recv(ws)

    assert reply["type"] == "error", reply
    assert reply["error"] == "invalid_command_args"
    assert reply["request_id"] == FIRST_REQUEST_ID
    assert status["type"] == "status"
