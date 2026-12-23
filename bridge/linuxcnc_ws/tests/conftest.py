import pytest

from linuxcnc_ws.bridge import Bridge

from .fakes import FakeCommand, FakeErrorChannel, FakeLinuxCnc, FakeStat
from .states import idle_state


@pytest.fixture
def fake_linuxcnc():
    return FakeLinuxCnc()


@pytest.fixture
def make_bridge(fake_linuxcnc):
    """Builds a Bridge around fakes; stat, errors, and the linuxcnc
    module (for INI reads) are injectable."""

    def _make(
        stat_fields=None,
        errors=(),
        serial=41,
        linuxcnc=None,
        tool_change=None,
        hal=None,
    ):
        return Bridge(
            linuxcnc=linuxcnc or fake_linuxcnc,
            stat=FakeStat(**(stat_fields or idle_state())),
            command=FakeCommand(serial=serial),
            error=FakeErrorChannel(errors),
            tool_change=tool_change,
            hal=hal,
        )

    return _make
