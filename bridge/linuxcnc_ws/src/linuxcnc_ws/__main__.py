"""Daemon entry point: ``linuxcnc-ws`` or ``python -m linuxcnc_ws``.

Runs on the LinuxCNC host as an ordinary userspace process; a crash or
disconnect leaves realtime motion and local control unaffected.
"""

import argparse
import asyncio
import logging

from .bridge import Bridge
from .server import run

DEFAULT_HOST = "0.0.0.0"
DEFAULT_PORT = 5710


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(
        prog="linuxcnc-ws",
        description="WebSocket bridge exposing LinuxCNC status, command, "
        "and error channels.",
    )
    parser.add_argument(
        "--host",
        default=DEFAULT_HOST,
        help=f"bind address (default: {DEFAULT_HOST})",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=DEFAULT_PORT,
        help=f"listen port (default: {DEFAULT_PORT})",
    )
    parser.add_argument(
        "--verbose",
        action="store_true",
        help="enable debug logging",
    )
    args = parser.parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    # Imported here: the linuxcnc binding exists only on a LinuxCNC host
    # and requires a running LinuxCNC instance to connect its channels.
    import linuxcnc

    from .tool_change import ToolChange

    # The HAL binding (§spec:linuxcnc-display-supplant tool-change handshake,
    # §spec:live-introspection bulk enumeration). `hal` exists only on a
    # LinuxCNC host; when it (or HAL itself) is unavailable the handshake is
    # inert, an M6 falls to the host's own HAL nets, and introspection
    # replies empty. A missing module must not stop the bridge serving.
    hal_module = None
    tool_change = None
    try:
        import hal

        hal_module = hal
        tool_change = ToolChange.create(hal)
    except Exception:  # noqa: BLE001 — degrade gracefully, never fail to serve.
        logging.getLogger("linuxcnc_ws").warning(
            "HAL unavailable; manual tool changes fall to the host's own "
            "HAL handshake and live introspection replies empty.",
        )

    bridge = Bridge(
        linuxcnc=linuxcnc,
        stat=linuxcnc.stat(),
        command=linuxcnc.command(),
        error=linuxcnc.error_channel(),
        tool_change=tool_change,
        hal=hal_module,
    )
    try:
        asyncio.run(run(bridge, args.host, args.port))
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
