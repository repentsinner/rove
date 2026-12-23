"""Wire-frame helper: replies as the client sees them."""

import json

from google.protobuf.message import Message

from linuxcnc_ws import protocol


def wire(reply: Message) -> dict:
    """Serializes a reply through the production path, then decodes it."""
    return json.loads(protocol.to_wire(reply))
