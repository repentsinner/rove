"""Program-file upload over the HTTP data-plane against the live sim
(SPEC §spec:linuxcnc-program-execution).

The daemon serves the HTTP file routes on the same port as the WebSocket
control plane. This PUTs a program and asserts it lands on the controller
at the reported path, with a matching checksum and size — the file
round-trip that proves the data-plane end to end.
"""

import hashlib
import json
import urllib.request

from conftest import DAEMON_HOST, DAEMON_PORT

PROGRAM = b"G0 X10 Y10\nG1 X20 Y20\nM2\n"

PUT_TIMEOUT_S = 10.0


def _put(url: str, body: bytes) -> tuple[int, dict]:
    request = urllib.request.Request(url, data=body, method="PUT")
    try:
        with urllib.request.urlopen(request, timeout=PUT_TIMEOUT_S) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read())


def test_upload_round_trip(daemon_url):
    base = f"http://{DAEMON_HOST}:{DAEMON_PORT}"

    status, result = _put(f"{base}/files/roundtrip.ngc", PROGRAM)

    assert status == 200, result
    assert result["type"] == "file_upload_result"
    assert result["sha256"] == hashlib.sha256(PROGRAM).hexdigest()
    assert int(result["size"]) == len(PROGRAM)
    assert result["path"].endswith("/rove/roundtrip.ngc")

    # The bytes are stored on the controller at the reported path.
    with open(result["path"], "rb") as handle:
        assert handle.read() == PROGRAM
