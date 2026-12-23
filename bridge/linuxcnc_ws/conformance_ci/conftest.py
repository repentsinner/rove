"""Fixtures for the binding-conformance suite (SPEC §spec:binding-conformance).

Runs only inside the conformance container against a live LinuxCNC
sim — the ``linuxcnc`` binding exists nowhere else, so imports of it
stay inside fixtures. The unit suite (``../tests``) is untouched:
``pyproject.toml`` scopes pytest to ``tests`` and this directory is
collected only by the container's explicit invocation
(``run_checks.sh``).
"""

import os
import socket
import subprocess
import sys
import time

import pytest

DAEMON_HOST = "127.0.0.1"
DAEMON_PORT = 5710
STARTUP_TIMEOUT_S = 30.0

# Per-axis limits authored in sim_machine.inc ([AXIS_*]
# MIN_LIMIT/MAX_LIMIT, mm) — the reference envelope shared with
# tests/states.py and the Dart scenario builders (SPEC
# §spec:sim-development-loop). Pinned
# here so the live binding and the daemon snapshot are asserted
# against the INI's values, not against each other.
SIM_AXIS_LIMITS = [
    (-1235.0, 0.0),
    (-1235.0, 0.0),
    (-150.0, 0.0),
]

# JOINTS in sim_machine.inc: YYXZ tandem-Y gantry — four joints over
# the three-axis envelope above.
SIM_JOINTS = 4


def expected_linuxcnc_version() -> str:
    """The pin from tools/versions.yaml, exported by conformance.sh."""
    return os.environ["LINUXCNC_EXPECTED_VERSION"]


def _retry(action, timeout_s=STARTUP_TIMEOUT_S, interval_s=0.5):
    deadline = time.monotonic() + timeout_s
    while True:
        try:
            return action()
        except Exception:
            if time.monotonic() >= deadline:
                raise
            time.sleep(interval_s)


@pytest.fixture(scope="session")
def linuxcnc_mod():
    # Importable only on a LinuxCNC host (cf. linuxcnc_ws.__main__).
    import linuxcnc

    return linuxcnc


@pytest.fixture(scope="session")
def stat(linuxcnc_mod):
    """A polled live status channel; retries while task comes up."""

    def connect():
        channel = linuxcnc_mod.stat()
        channel.poll()
        return channel

    return _retry(connect)


@pytest.fixture(scope="session")
def daemon_url(stat):
    """The bridge daemon, running against the live sim.

    Depends on ``stat`` so the daemon starts only once the NML
    channels are known to be up.
    """
    process = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "linuxcnc_ws",
            "--host",
            DAEMON_HOST,
            "--port",
            str(DAEMON_PORT),
        ]
    )

    def connectable():
        with socket.create_connection((DAEMON_HOST, DAEMON_PORT), timeout=1.0):
            return True

    try:
        _retry(connectable)
    except Exception:
        process.terminate()
        raise
    yield f"ws://{DAEMON_HOST}:{DAEMON_PORT}"
    process.terminate()
    process.wait(timeout=10)
