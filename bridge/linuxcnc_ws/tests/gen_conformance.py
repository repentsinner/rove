"""Regenerates the cross-language serializer conformance vectors.

Each vector is one canonical wire frame per message type, emitted
through the daemon's production serialization path (generated types +
ProtoJSON). The Dart suite parses the checked-in vectors and asserts
typed equality, guarding serializer option mismatches (field-name
handling, default omission) that the schema alone cannot (SPEC §spec:wire-protocol).

Run from ``bridge/linuxcnc_ws``::

    uv run python -m tests.gen_conformance

CI regenerates and fails on drift (tools/ci/proto.sh); the vectors are
never edited by hand.
"""

import hashlib
from pathlib import Path

from google.protobuf import json_format

from linuxcnc_ws import protocol
from linuxcnc_ws.bridge import Bridge
from linuxcnc_ws.generated import linuxcnc_ws_pb2 as pb
from linuxcnc_ws.handlers import handle_command, handle_status
from linuxcnc_ws.server import handshake_reply

from .fakes import FakeCommand, FakeErrorChannel, FakeLinuxCnc, FakeStat
from .states import DRAINED_ERRORS, idle_state, running_state

CONFORMANCE_DIR = Path(__file__).resolve().parent.parent / "conformance"

# The validated program of the validation vectors and the key its
# request carries. The result's checksum is this program's.
VALIDATED_PROGRAM = b"G0 X0 Y0\nT5 M6\nM2\n"
VALIDATE_REQUEST_ID = "7"

# The parameter epoch the status vector carries.
STATUS_PARAMETER_EPOCH = 7

# The stored parameters the parameters vector carries: G55 set and
# rotated, and a G30 position, of nine axes each.
G55_OFFSET = [12.5, -3.25, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
G55_ROTATION = 30.0
STORED_G30 = [-100.0, -50.0, -10.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
UNSET = [0.0] * 9
G55_INDEX = 1
WORK_SYSTEMS = 9

# The key a home request carries, which its acks and its completion
# answer echo (SPEC §spec:homing).
HOME_REQUEST_ID = "home-1"

COMMAND_HOME = {
    "type": "command",
    "name": "home",
    "args": {"joint": -1},
    "request_id": HOME_REQUEST_ID,
}


def _bridge(state: dict, errors: list | None = None) -> Bridge:
    """A bridge over a canned machine state."""
    return Bridge(
        linuxcnc=FakeLinuxCnc(),
        stat=FakeStat(**state),
        command=FakeCommand(serial=41),
        error=FakeErrorChannel(errors or []),
    )


def vectors() -> dict[str, str]:
    """Builds every canonical frame, keyed by vector file name."""
    rejected, _ = handshake_reply({"type": "select_version", "protocol_version": 99})
    # Status covers the fat case: program running, spindle on, drained
    # errors. The command ack dispatches from manual mode (no mode
    # switch), so the ack serial is the dispatch itself.
    status_bridge = _bridge(running_state(), errors=list(DRAINED_ERRORS))
    # A non-zero epoch pins the uint32 field's wire shape.
    status_bridge.parameter_watch.epoch = STATUS_PARAMETER_EPOCH
    return {
        "hello.json": protocol.to_wire(protocol.hello(_bridge(idle_state()))),
        "select_version.json": protocol.to_wire(
            json_format.ParseDict(
                {"type": "select_version", "protocol_version": 1},
                pb.SelectVersion(),
            )
        ),
        "version_selected.json": protocol.to_wire(protocol.version_selected(1)),
        "error.json": protocol.to_wire(rejected),
        # The request carries the operator's pinned HAL node names
        # (§spec:live-introspection, Full-rate value sampling); the bridge
        # samples each by name and returns them in the snapshot's
        # sampled_values. Two names pin the repeated-string field shape.
        "status_request.json": protocol.to_wire(
            pb.StatusRequest(
                type="status",
                pinned_names=["joint.0.pos-fb", "spindle-speed"],
            )
        ),
        "status.json": protocol.to_wire(
            handle_status(status_bridge, {"type": "status"})
        ),
        "command.json": protocol.to_wire(
            json_format.ParseDict(COMMAND_HOME, pb.CommandRequest())
        ),
        "command_ack.json": protocol.to_wire(
            handle_command(_bridge(idle_state()), COMMAND_HOME)
        ),
        # The completion answer to a keyed home: the same frame type as the
        # dispatch ack, with `completed` set.
        "command_completed.json": protocol.to_wire(
            pb.CommandAck(
                type="command_ack",
                command="home",
                serial=42,
                request_id=HOME_REQUEST_ID,
                completed=True,
            )
        ),
        # The HTTP file-upload data-plane returns this structured result on
        # the schema, even though the bytes travel over HTTP
        # (SPEC §spec:linuxcnc-program-execution).
        "file_upload_result.json": protocol.to_wire(
            pb.FileUploadResult(
                type="file_upload_result",
                path="/var/lib/linuxcnc/nc_files/rove/job.ngc",
                sha256=(
                    "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
                ),
                size=2048,
            )
        ),
        # The HTTP directory-listing data-plane returns this on the schema
        # (SPEC §spec:program-library). Two entries — one at the root, one
        # nested — pin the relative-path tree shape and int64 `size`.
        "file_listing.json": protocol.to_wire(
            pb.FileListing(
                type="file_listing",
                root="/home/cnc/nc_files",
                entries=[
                    pb.FileEntry(path="part.ngc", size=512),
                    pb.FileEntry(path="rove/job.ngc", size=2048),
                ],
            )
        ),
        # Controller-interpreter validation (SPEC
        # §spec:controller-interpreter-validation). The request names a
        # resident program; the failing result pins the interpreter's
        # error text and the faulting line citation. Both carry the
        # request key, and the result the checksum of the bytes read.
        "validate.json": protocol.to_wire(
            pb.ValidateRequest(
                type="validate",
                path="rove/job.ngc",
                request_id=VALIDATE_REQUEST_ID,
            )
        ),
        "validation_result.json": protocol.to_wire(
            pb.ValidationResult(
                type="validation_result",
                ok=False,
                error_text="Tool 5 not in tool table",
                line_text="T5 M6",
                line_number=2,
                request_id=VALIDATE_REQUEST_ID,
                sha256=hashlib.sha256(VALIDATED_PROGRAM).hexdigest(),
            )
        ),
        # Live HAL introspection (SPEC §spec:live-introspection). The
        # request is bare; the reply carries one of each node kind — a
        # pin (TYPE + DIRECTION), a signal (TYPE, no DIRECTION), and a
        # parameter (DIRECTION, no TYPE) — pinning the optional-direction
        # shape and the verbatim string value.
        "hal_introspect_request.json": protocol.to_wire(
            pb.HalIntrospectRequest(type="hal_introspect")
        ),
        "hal_introspect.json": protocol.to_wire(
            pb.HalIntrospectReply(
                type="hal_introspect",
                nodes=[
                    pb.HalNode(
                        name="joint.0.pos-fb",
                        type=2,
                        direction=32,
                        value="12.5",
                        kind="pin",
                    ),
                    pb.HalNode(
                        name="spindle-speed",
                        type=2,
                        value="0.0",
                        kind="signal",
                    ),
                    pb.HalNode(
                        name="joint.0.home-offset",
                        direction=192,
                        value="1.0",
                        kind="param",
                    ),
                ],
            )
        ),
        # Stored parameters (SPEC §spec:linuxcnc-backend). The request is
        # bare; the reply pins the nine work offsets in order, each with
        # its rotation, and the stored G28 and G30 positions.
        "parameters_request.json": protocol.to_wire(
            pb.ParametersRequest(type="parameters")
        ),
        "parameters.json": protocol.to_wire(
            pb.ParametersReply(
                type="parameters",
                work_offsets=[
                    pb.WorkOffsetParameters(offset=G55_OFFSET, rotation=G55_ROTATION)
                    if system == G55_INDEX
                    else pb.WorkOffsetParameters(offset=UNSET)
                    for system in range(WORK_SYSTEMS)
                ],
                g28=UNSET,
                g30=STORED_G30,
                linear_units=1.0,
            )
        ),
    }


def main() -> None:
    CONFORMANCE_DIR.mkdir(exist_ok=True)
    frames = vectors()
    for name, frame in frames.items():
        (CONFORMANCE_DIR / name).write_text(frame + "\n")
    print(f"wrote {len(frames)} vectors to {CONFORMANCE_DIR}")


if __name__ == "__main__":
    main()
