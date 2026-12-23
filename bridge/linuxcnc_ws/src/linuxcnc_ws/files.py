"""Program-file upload storage (SPEC §spec:linuxcnc-program-execution).

The HTTP ``PUT /files/{name}`` data-plane writes an uploaded program into
a Rove-namespaced subdirectory of the controller's program directory and
reports the stored path, checksum, and size. The bulk bytes travel over
HTTP; this module owns where they land and how they are named — kept off
the WebSocket control plane (SPEC §spec:wire-protocol,
§spec:linuxcnc-program-execution).
"""

import hashlib
import os

from .bridge import Bridge
from .generated import linuxcnc_ws_pb2 as pb

# Subdirectory of the controller's PROGRAM_PREFIX that holds Rove uploads,
# kept separate from operator files placed there by other means.
ROVE_SUBDIR = "rove"


class UploadError(Exception):
    """An upload could not be stored — an unsafe name, or no resolvable
    program directory."""


def program_prefix(bridge: Bridge) -> str:
    """The controller's program directory (``[DISPLAY] PROGRAM_PREFIX``).

    Read from the INI named by ``stat.ini_filename`` — the same source the
    machine definition uses (SPEC
    §spec:machine-definition-status-split). Raises [UploadError] when it
    cannot be resolved: without a destination there is nowhere to store.
    """
    ini_path = getattr(bridge.stat, "ini_filename", None)
    if not ini_path:
        raise UploadError("no INI filename: cannot resolve the program directory")
    try:
        ini = bridge.linuxcnc.ini(ini_path)
    except Exception as exc:  # noqa: BLE001 — untrusted path, never propagate raw.
        raise UploadError(f"cannot open INI {ini_path!r}") from exc
    prefix = ini.find("DISPLAY", "PROGRAM_PREFIX")
    if not prefix:
        raise UploadError("INI carries no [DISPLAY] PROGRAM_PREFIX")
    return prefix


def _safe_name(name: str) -> str:
    """The upload's bare filename, rejecting path traversal.

    The client supplies the name; only a plain filename is honored. Any
    directory component (``../``, ``a/b``, an absolute path), empty name,
    or dot-name is refused, so an upload can never escape the Rove
    subdirectory.
    """
    if os.path.basename(name) != name or name in ("", ".", ".."):
        raise UploadError(f"unsafe upload name: {name!r}")
    return name


def _resolve_under_prefix(prefix: str, rel_path: str) -> str:
    """Resolve ``rel_path`` to an absolute path under ``prefix``,
    rejecting any escape.

    Unlike [_safe_name] (a bare filename), fetch addresses nested files,
    so a relative path with ``/`` separators is honored. Containment is
    proven by realpath: the joined target's canonical path must sit
    inside the prefix's canonical path. This defeats ``..`` segments,
    absolute paths, and symlinks pointing outside the tree. Raises
    [UploadError] on any escape, empty, or dot-name input.
    """
    if rel_path in ("", ".", "..") or os.path.isabs(rel_path):
        raise UploadError(f"unsafe path: {rel_path!r}")
    root = os.path.realpath(prefix)
    target = os.path.realpath(os.path.join(root, rel_path))
    if target != root and not target.startswith(root + os.sep):
        raise UploadError(f"path escapes program directory: {rel_path!r}")
    return target


def list_programs(bridge: Bridge) -> pb.FileListing:
    """Enumerate every regular file under the controller's program
    directory (SPEC §spec:program-library).

    Walks ``PROGRAM_PREFIX`` recursively — directories nest (both
    ``nc_files`` and CAM output folders), so the listing is a tree
    flattened to one [pb.FileEntry] per file, each tagged with its path
    relative to the root (``/`` separators) and size. Everything is
    enumerated, including the Rove upload subdir: operators may have
    placed files anywhere. Symlinks are not followed, so the walk cannot
    leave the tree.
    """
    root = program_prefix(bridge)
    entries: list[pb.FileEntry] = []
    for dirpath, _dirnames, filenames in os.walk(root, followlinks=False):
        for name in filenames:
            absolute = os.path.join(dirpath, name)
            if not os.path.isfile(absolute) or os.path.islink(absolute):
                continue  # Skip symlinks and non-regular entries.
            rel = os.path.relpath(absolute, root)
            entries.append(
                pb.FileEntry(
                    path=rel.replace(os.sep, "/"),
                    size=os.path.getsize(absolute),
                )
            )
    entries.sort(key=lambda entry: entry.path)
    return pb.FileListing(type="file_listing", root=root, entries=entries)


def read_program(path: str) -> tuple[bytes, str]:
    """Reads the program at the resolved ``path``.

    Returns ``(bytes, sha256_hex)``: the file's raw contents and their
    lowercase-hex SHA-256. The fetch and the validation both read through
    here, so the checksum a client compares between them is computed one
    way. Raises [FileNotFoundError] when ``path`` names no regular file. A
    directory fails the read and a FIFO or a device blocks it, so neither
    is opened. An unreadable file raises the [OSError] of the open.
    """
    if not os.path.isfile(path):
        raise FileNotFoundError(path)
    with open(path, "rb") as handle:
        body = handle.read()
    return body, hashlib.sha256(body).hexdigest()


def fetch_program(bridge: Bridge, rel_path: str) -> tuple[bytes, str]:
    """Read a program file by its path relative to ``PROGRAM_PREFIX``.

    Returns ``(bytes, sha256_hex)``; the bytes are the file's raw
    contents and the checksum is their lowercase-hex SHA-256, so the
    caller can confirm the bytes fetched equal the bytes stored (SPEC
    §spec:linuxcnc-program-execution). The path is resolved through
    [_resolve_under_prefix], so it cannot escape the program directory.
    Raises [UploadError] on an unsafe path and [FileNotFoundError] when
    the file is absent.
    """
    return read_program(_resolve_under_prefix(program_prefix(bridge), rel_path))


def store_upload(bridge: Bridge, name: str, body: bytes) -> pb.FileUploadResult:
    """Write ``body`` to ``<PROGRAM_PREFIX>/rove/<name>`` and describe it.

    The returned [pb.FileUploadResult] carries the controller-absolute
    path (for a subsequent program-open) and a SHA-256 the sender checks
    against its local copy.
    """
    safe = _safe_name(name)
    rove_dir = os.path.join(program_prefix(bridge), ROVE_SUBDIR)
    os.makedirs(rove_dir, exist_ok=True)
    path = os.path.join(rove_dir, safe)
    with open(path, "wb") as handle:
        handle.write(body)
    return pb.FileUploadResult(
        type="file_upload_result",
        path=path,
        sha256=hashlib.sha256(body).hexdigest(),
        size=len(body),
    )
