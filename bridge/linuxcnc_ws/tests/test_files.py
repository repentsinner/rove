"""Program-file upload storage (SPEC §spec:linuxcnc-program-execution).

The HTTP data-plane writes uploaded programs into a Rove-namespaced
subdirectory of the controller's program directory. These tests exercise
the storage logic against a fake INI and a temp program prefix.
"""

import hashlib

import pytest

from linuxcnc_ws import files
from linuxcnc_ws.files import UploadError

from .fakes import FakeLinuxCnc


def _bridge(make_bridge, prefix):
    return make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values={("DISPLAY", "PROGRAM_PREFIX"): str(prefix)}),
    )


def test_stores_under_rove_subdir_with_checksum(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    body = b"G0 X10 Y10\nG1 X20 Y20\n"

    result = files.store_upload(bridge, "part.ngc", body)

    stored = tmp_path / "rove" / "part.ngc"
    assert stored.read_bytes() == body
    assert result.path == str(stored)
    assert result.sha256 == hashlib.sha256(body).hexdigest()
    assert result.size == len(body)
    assert result.type == "file_upload_result"


def test_overwrites_existing_upload(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    files.store_upload(bridge, "part.ngc", b"old")

    result = files.store_upload(bridge, "part.ngc", b"new-contents")

    assert (tmp_path / "rove" / "part.ngc").read_bytes() == b"new-contents"
    assert result.size == len(b"new-contents")


@pytest.mark.parametrize(
    "name", ["../escape.ngc", "sub/part.ngc", "/abs.ngc", "", ".", ".."]
)
def test_rejects_path_traversal(make_bridge, tmp_path, name):
    """Any name with a directory component or a dot-name is refused, so an
    upload can never escape the Rove subdirectory."""
    bridge = _bridge(make_bridge, tmp_path)
    with pytest.raises(UploadError):
        files.store_upload(bridge, name, b"x")


def test_errors_without_program_prefix(make_bridge, tmp_path):
    bridge = make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values={}),
    )
    with pytest.raises(UploadError):
        files.store_upload(bridge, "part.ngc", b"x")


def test_errors_without_ini_filename(make_bridge, tmp_path):
    bridge = make_bridge(stat_fields={})
    with pytest.raises(UploadError):
        files.store_upload(bridge, "part.ngc", b"x")


# ── Directory listing (GET /files) ─────────────────────────────────


def test_list_programs_walks_nested_tree(make_bridge, tmp_path):
    """Every regular file under PROGRAM_PREFIX is enumerated with its
    relative path and size, including nested subdirectories (SPEC
    §spec:program-library)."""
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "top.ngc").write_bytes(b"G0\n")
    (tmp_path / "rove").mkdir()
    (tmp_path / "rove" / "job.ngc").write_bytes(b"G1 X1\n")
    (tmp_path / "cam" / "out").mkdir(parents=True)
    (tmp_path / "cam" / "out" / "part.ngc").write_bytes(b"M2")

    listing = files.list_programs(bridge)

    assert listing.type == "file_listing"
    by_path = {e.path: e for e in listing.entries if not e.is_directory}
    assert by_path["top.ngc"].size == len(b"G0\n")
    assert by_path["rove/job.ngc"].size == len(b"G1 X1\n")
    assert by_path["cam/out/part.ngc"].size == len(b"M2")


def test_list_programs_empty_prefix(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    listing = files.list_programs(bridge)
    assert listing.type == "file_listing"
    assert [e for e in listing.entries if not e.is_directory] == []


def test_list_programs_errors_without_program_prefix(make_bridge, tmp_path):
    bridge = make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values={}),
    )
    with pytest.raises(UploadError):
        files.list_programs(bridge)


# ── File fetch (GET /files/{path}) ─────────────────────────────────


def test_fetch_program_round_trips_bytes_and_checksum(make_bridge, tmp_path):
    """Bytes fetched equal bytes stored, with a matching SHA-256 (SPEC
    §spec:linuxcnc-program-execution)."""
    bridge = _bridge(make_bridge, tmp_path)
    body = b"G0 X10 Y10\nG1 X20 Y20\nM2\n"
    (tmp_path / "rove").mkdir()
    (tmp_path / "rove" / "job.ngc").write_bytes(body)

    data, sha = files.fetch_program(bridge, "rove/job.ngc")

    assert data == body
    assert sha == hashlib.sha256(body).hexdigest()


@pytest.mark.parametrize(
    "rel", ["../escape.ngc", "/abs.ngc", "rove/../../escape.ngc", "", ".", ".."]
)
def test_fetch_program_rejects_path_traversal(make_bridge, tmp_path, rel):
    bridge = _bridge(make_bridge, tmp_path)
    with pytest.raises(UploadError):
        files.fetch_program(bridge, rel)


def test_fetch_program_missing_file(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    with pytest.raises(FileNotFoundError):
        files.fetch_program(bridge, "rove/missing.ngc")


def test_fetch_program_of_a_directory_is_a_missing_file(make_bridge, tmp_path):
    bridge = _bridge(make_bridge, tmp_path)
    (tmp_path / "rove").mkdir()
    with pytest.raises(FileNotFoundError):
        files.fetch_program(bridge, "rove")


def test_fetch_program_errors_without_program_prefix(make_bridge, tmp_path):
    bridge = make_bridge(
        stat_fields={"ini_filename": "/sim/sim.ini"},
        linuxcnc=FakeLinuxCnc(ini_values={}),
    )
    with pytest.raises(UploadError):
        files.fetch_program(bridge, "rove/job.ngc")
