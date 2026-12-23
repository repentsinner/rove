"""Stored parameters: every work offset, G28 and G30 from the parameter
file, and the epoch that says when to read them again (SPEC
§spec:linuxcnc-backend)."""

import os

import pytest

from linuxcnc_ws.handlers import handle_parameters, handle_status
from linuxcnc_ws.parameters import parse_parameter_file

from .fakes import SIM_INI_VALUES, FakeLinuxCnc
from .states import idle_state, running_state
from .wire import wire

PARAMETER_FILE = "sim.var"

# The first parameter of G54's block, the stride to the next system's, and
# the systems G54 to G59.3.
G54_FIRST = 5221
SYSTEM_STRIDE = 20
WORK_SYSTEMS = 9

# The first parameter of the stored G28 and G30 positions.
G28_FIRST = 5161
G30_FIRST = 5181


def _var_text(values: dict[int, float]) -> str:
    """A parameter file as the interpreter writes it: one tab-separated
    number and value per line, every persistent parameter present."""
    lines = []
    for number in sorted({**_zeroed(), **values}):
        lines.append(f"{number}\t{({**_zeroed(), **values})[number]:.6f}")
    return "\n".join(lines) + "\n"


def _zeroed() -> dict[int, float]:
    numbers = [*range(G28_FIRST, G28_FIRST + 9), *range(G30_FIRST, G30_FIRST + 9)]
    for system in range(WORK_SYSTEMS):
        first = G54_FIRST + system * SYSTEM_STRIDE
        numbers += range(first, first + 10)
    numbers.append(5220)
    return dict.fromkeys(numbers, 0.0)


@pytest.fixture
def machine(tmp_path, make_bridge):
    """A bridge whose INI names a parameter file in [tmp_path]."""

    def _make(stat_fields=None, values=None):
        ini = tmp_path / "sim.ini"
        ini.write_text("")
        var = tmp_path / PARAMETER_FILE
        var.write_text(_var_text(values or {}))
        lc = FakeLinuxCnc(
            ini_values={
                **SIM_INI_VALUES,
                ("RS274NGC", "PARAMETER_FILE"): PARAMETER_FILE,
            }
        )
        fields = {**(stat_fields or idle_state()), "ini_filename": str(ini)}
        return make_bridge(stat_fields=fields, linuxcnc=lc), var

    return _make


def _write(var, values, bump_mtime=True):
    """Rewrites the parameter file, as the interpreter does when it
    synchronises, and moves its modification time on."""
    var.write_text(_var_text(values))
    if bump_mtime:
        stamp = os.stat(var).st_mtime_ns + 1_000_000_000
        os.utime(var, ns=(stamp, stamp))


def test_parse_reads_tab_separated_numbers():
    parsed = parse_parameter_file("5221\t12.500000\n5222\t-3.000000\n\n")

    assert parsed == {5221: 12.5, 5222: -3.0}


def test_parse_skips_lines_that_are_not_a_number_and_a_value():
    parsed = parse_parameter_file("5221 1.0\ngarbage\n5222\tx\n5223 2.0 extra\n")

    assert parsed == {5221: 1.0}


def test_reply_carries_every_work_offset_in_order(machine):
    bridge, _ = machine(
        values={
            G54_FIRST: -100.0,
            G54_FIRST + SYSTEM_STRIDE: 12.5,
            G54_FIRST + SYSTEM_STRIDE + 1: -3.0,
            G54_FIRST + SYSTEM_STRIDE + 9: 30.0,
            G54_FIRST + 8 * SYSTEM_STRIDE + 2: -7.0,
        }
    )

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert reply["type"] == "parameters"
    offsets = reply["work_offsets"]
    assert len(offsets) == WORK_SYSTEMS
    assert offsets[0]["offset"][:3] == [-100.0, 0.0, 0.0]
    assert offsets[1]["offset"][:3] == [12.5, -3.0, 0.0]
    assert len(offsets[1]["offset"]) == 9
    assert offsets[1]["rotation"] == 30.0
    assert offsets[8]["offset"][:3] == [0.0, 0.0, -7.0]


def test_reply_carries_stored_g28_and_g30(machine):
    bridge, _ = machine(
        values={
            G28_FIRST: -5.0,
            G30_FIRST: -100.0,
            G30_FIRST + 1: -50.0,
            G30_FIRST + 2: -10.0,
        }
    )

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert reply["g28"][:3] == [-5.0, 0.0, 0.0]
    assert reply["g30"][:3] == [-100.0, -50.0, -10.0]
    assert len(reply["g30"]) == 9


def test_reply_carries_the_machine_units(machine):
    bridge, _ = machine(stat_fields=idle_state(linear_units=1 / 25.4))

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert reply["linear_units"] == pytest.approx(1 / 25.4)


def test_idle_interpreter_synchronises_before_the_read(machine):
    # The interpreter writes the file when it synchronises, not when a G10
    # or G30.1 runs, so the bridge asks for the write first.
    bridge, var = machine()
    bridge.command.on_synch = lambda: _write(var, {G30_FIRST: -100.0})

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert ("task_plan_synch",) in bridge.command.calls
    assert reply["g30"][0] == -100.0


def test_busy_interpreter_reads_the_file_without_synchronising(machine):
    # Task refuses the synch while a program reads, and a synch while an
    # MDI line runs re-reads the interpreter's world model mid-line.
    bridge, _ = machine(stat_fields=running_state(), values={G30_FIRST: -1.0})

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert ("task_plan_synch",) not in bridge.command.calls
    assert reply["g30"][0] == -1.0


def test_idle_interpreter_in_auto_mode_reads_the_file_without_synchronising(
    machine,
):
    # Task refuses the synch in auto mode with the interpreter idle, where
    # a program leaves it, and reports the refusal as an operator error.
    # Task synchronises on the next change of mode, which writes the file.
    bridge, _ = machine(
        stat_fields=idle_state(task_mode=FakeLinuxCnc.MODE_AUTO),
        values={G30_FIRST: -1.0},
    )

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert ("task_plan_synch",) not in bridge.command.calls
    assert reply["g30"][0] == -1.0


def test_unreadable_file_replies_with_no_values(machine):
    bridge, var = machine()
    var.unlink()

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert reply["type"] == "parameters"
    assert reply["work_offsets"] == []
    assert reply["g28"] == []
    assert reply["g30"] == []


def test_ini_without_a_parameter_file_replies_with_no_values(make_bridge):
    bridge = make_bridge()

    reply = wire(handle_parameters(bridge, {"type": "parameters"}))

    assert reply["work_offsets"] == []


def _epoch(bridge) -> int:
    return wire(handle_status(bridge, {"type": "status"}))["parameter_epoch"]


def test_epoch_holds_while_nothing_changes(machine):
    bridge, _ = machine()
    first = _epoch(bridge)

    assert _epoch(bridge) == first


@pytest.mark.parametrize(
    ("field", "value"),
    [
        # A command reached task: an MDI line from any client, a native
        # GUI's touch-off included.
        ("echo_serial_number", 99),
        ("task_mode", FakeLinuxCnc.MODE_MDI),
        ("task_state", FakeLinuxCnc.STATE_ESTOP),
        ("interp_state", FakeLinuxCnc.INTERP_READING),
        ("exec_state", 3),
    ],
)
def test_epoch_moves_when_the_controller_may_have_changed_them(machine, field, value):
    bridge, _ = machine()
    first = _epoch(bridge)

    setattr(bridge.stat, field, value)

    assert _epoch(bridge) != first


def test_epoch_moves_when_task_writes_the_file(machine):
    # Task synchronises on its own (an abort, a mode change out of MDI), and
    # the write shows what the interpreter holds.
    bridge, var = machine()
    first = _epoch(bridge)

    _write(var, {G54_FIRST: 1.0})

    assert _epoch(bridge) != first


def test_epoch_ignores_the_bridges_own_read(machine):
    # The read's synch advances the echoed serial and rewrites the file; a
    # client that read again on that would read forever.
    bridge, var = machine()

    def synch():
        bridge.stat.echo_serial_number = bridge.command.serial
        _write(var, {})

    bridge.command.on_synch = synch
    first = _epoch(bridge)

    handle_parameters(bridge, {"type": "parameters"})

    assert _epoch(bridge) == first


def test_epoch_moves_for_a_command_that_reached_task_before_a_read(machine):
    # A read observes nothing of what came before it. An MDI line that
    # reached task since the last snapshot is the controller's change, and
    # every connection hears of it.
    bridge, _ = machine()
    first = _epoch(bridge)

    bridge.stat.echo_serial_number = 99
    handle_parameters(bridge, {"type": "parameters"})

    assert _epoch(bridge) != first


def test_epoch_moves_for_a_command_that_follows_the_reads_synch(machine):
    # The serial task echoes after the synch is another command's, so what
    # moved is not the read's alone.
    bridge, _ = machine()

    def synch():
        bridge.stat.echo_serial_number = bridge.command.serial + 1

    bridge.command.on_synch = synch
    first = _epoch(bridge)

    handle_parameters(bridge, {"type": "parameters"})

    assert _epoch(bridge) != first


def test_epoch_moves_when_a_read_finds_values_no_reply_has_carried(machine):
    # The read's synch writes what a G10 left in the interpreter. The
    # snapshot's epoch is how the other connections learn of it.
    bridge, var = machine()
    handle_parameters(bridge, {"type": "parameters"})
    first = _epoch(bridge)

    def synch():
        bridge.stat.echo_serial_number = bridge.command.serial
        _write(var, {G54_FIRST: 1.0})

    bridge.command.on_synch = synch
    handle_parameters(bridge, {"type": "parameters"})

    assert _epoch(bridge) != first


def test_epoch_settles_once_a_read_has_carried_the_values(machine):
    # A client that reads on each advance comes to rest: the second read
    # finds the values the first carried.
    bridge, var = machine()

    def synch():
        bridge.stat.echo_serial_number = bridge.command.serial
        _write(var, {G54_FIRST: 1.0})

    bridge.command.on_synch = synch
    handle_parameters(bridge, {"type": "parameters"})
    settled = _epoch(bridge)

    handle_parameters(bridge, {"type": "parameters"})

    assert _epoch(bridge) == settled
