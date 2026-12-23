"""Machine-definition INI extraction (SPEC §spec:linuxcnc-jog-control,
§spec:machine-definition-status-split).

The per-axis maximum velocity a discrete jog needs is absent from the
status channel and read from the INI. These tests exercise the reader
against fakes that mirror the sim machine's INI and its failure modes.
"""

from linuxcnc_ws.definition import read_definition

from .fakes import FakeIni, FakeLinuxCnc


def test_reads_sim_axis_and_traj_velocities(make_bridge):
    """The sim INI reports 100 mm/s per axis and trajectory."""
    definition = read_definition(make_bridge())

    assert definition is not None
    assert list(definition.axis_max_velocity) == [100.0, 100.0, 100.0]
    assert definition.HasField("traj_max_velocity")
    assert definition.traj_max_velocity == 100.0


def test_omits_axes_with_no_ini_entry(make_bridge):
    """An axis whose MAX_VELOCITY is absent is omitted; the list shortens."""
    bridge = make_bridge(
        linuxcnc=FakeLinuxCnc(
            ini_values={
                ("AXIS_X", "MAX_VELOCITY"): "100",
                ("TRAJ", "MAX_LINEAR_VELOCITY"): "120",
            }
        )
    )
    definition = read_definition(bridge)

    assert definition is not None
    # Y absent → reading stops at X to keep pose-index alignment.
    assert list(definition.axis_max_velocity) == [100.0]
    assert definition.traj_max_velocity == 120.0


def test_skips_non_numeric_values(make_bridge):
    """A non-numeric INI value is dropped, not propagated."""
    bridge = make_bridge(
        linuxcnc=FakeLinuxCnc(
            ini_values={
                ("AXIS_X", "MAX_VELOCITY"): "fast",
                ("TRAJ", "MAX_LINEAR_VELOCITY"): "80",
            }
        )
    )
    definition = read_definition(bridge)

    assert definition is not None
    assert list(definition.axis_max_velocity) == []
    assert definition.traj_max_velocity == 80.0


def test_returns_none_when_ini_open_fails(make_bridge):
    """An INI that cannot be opened degrades to no definition, not an error."""
    bridge = make_bridge(linuxcnc=FakeLinuxCnc(ini_error=OSError("no such file")))

    assert read_definition(bridge) is None


def test_returns_none_when_nothing_numeric(make_bridge):
    """No numeric axis or trajectory value → no definition."""
    bridge = make_bridge(linuxcnc=FakeLinuxCnc(ini_values={}))

    assert read_definition(bridge) is None


def test_returns_none_when_ini_filename_blank(make_bridge):
    """A blank ini_filename (no machine loaded) → no definition."""
    bridge = make_bridge(stat_fields={"ini_filename": ""})

    assert read_definition(bridge) is None


def test_traj_only_when_no_axis_velocities(make_bridge):
    """Trajectory velocity alone still yields a definition."""
    bridge = make_bridge(
        linuxcnc=FakeLinuxCnc(ini_values={("TRAJ", "MAX_LINEAR_VELOCITY"): "150"})
    )
    definition = read_definition(bridge)

    assert definition is not None
    assert list(definition.axis_max_velocity) == []
    assert definition.traj_max_velocity == 150.0


def test_find_failure_on_one_key_omits_only_that_key(make_bridge):
    """A reader raising on one find degrades that key, keeps the rest."""

    class FlakyIni(FakeIni):
        def find(self, section, key):
            if section == "AXIS_X":
                raise RuntimeError("flaky read")
            return super().find(section, key)

    flaky = FakeLinuxCnc()
    flaky.ini = lambda path: FlakyIni({("TRAJ", "MAX_LINEAR_VELOCITY"): "90"})
    definition = read_definition(make_bridge(linuxcnc=flaky))

    assert definition is not None
    assert list(definition.axis_max_velocity) == []
    assert definition.traj_max_velocity == 90.0
