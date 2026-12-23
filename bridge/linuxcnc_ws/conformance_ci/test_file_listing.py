"""Directory listing and file fetch over the HTTP data-plane against the
live sim (SPEC §spec:program-library, §spec:linuxcnc-program-execution).

The daemon serves the HTTP file routes on the same port as the WebSocket
control plane. This PUTs a program, then GET-lists the program directory
(asserting the upload appears at its relative path) and GET-fetches it
back (asserting the bytes fetched equal the bytes stored, checksum in the
``X-Rove-Sha256`` header) — the directory round-trip that proves the
listing and fetch data-planes end to end.
"""

import hashlib
import json
import urllib.error
import urllib.request

from conftest import DAEMON_HOST, DAEMON_PORT

PROGRAM = b"G0 X10 Y10\nG1 X20 Y20\nM2\n"

HTTP_TIMEOUT_S = 10.0


def _put(url: str, body: bytes) -> tuple[int, dict]:
    request = urllib.request.Request(url, data=body, method="PUT")
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT_S) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read())


def _get(url: str) -> tuple[int, bytes, dict]:
    request = urllib.request.Request(url, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=HTTP_TIMEOUT_S) as response:
            return response.status, response.read(), dict(response.headers)
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read(), dict(exc.headers)


def test_listing_and_fetch_round_trip(daemon_url):
    base = f"http://{DAEMON_HOST}:{DAEMON_PORT}"

    put_status, upload = _put(f"{base}/files/listme.ngc", PROGRAM)
    assert put_status == 200, upload
    rel_path = "rove/listme.ngc"

    # GET /files lists the program directory; the upload appears at its
    # path relative to PROGRAM_PREFIX.
    list_status, list_body, _ = _get(f"{base}/files")
    assert list_status == 200, list_body
    listing = json.loads(list_body)
    assert listing["type"] == "file_listing"
    # The listing reports its root — the sim's PROGRAM_PREFIX — so the client
    # can label the Explorer with the directory name (SPEC §spec:program-library).
    assert listing["root"] == "/home/cnc/nc_files"
    entry = next(e for e in listing["entries"] if e["path"] == rel_path)
    assert int(entry["size"]) == len(PROGRAM)

    # GET /files/<rel_path> returns the raw bytes; bytes fetched equal
    # bytes stored, checksum in the X-Rove-Sha256 header.
    fetch_status, fetched, headers = _get(f"{base}/files/{rel_path}")
    assert fetch_status == 200, fetched
    assert fetched == PROGRAM
    assert headers["X-Rove-Sha256"] == hashlib.sha256(PROGRAM).hexdigest()
