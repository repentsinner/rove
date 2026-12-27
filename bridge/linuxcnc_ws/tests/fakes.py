"""Fakes for the ``linuxcnc`` Python binding.

Constant values mirror LinuxCNC's NML enums (src/emc/nml_intf/emc.hh,
src/emc/nml_intf/nml_oi.hh) so tests exercise real wire values.
"""

from types import SimpleNamespace


class FakeIni:
    """Stands in for a ``linuxcnc.ini(path)`` reader.

    ``find(section, key)`` returns the raw string value (as the real
    binding does) or None when the section/key is absent.
    """

    def __init__(self, values=None):
        # values: {(section, key): raw_string}.
        self._values = dict(values or {})

    def find(self, section, key):
        return self._values.get((section, key))


# INI values mirroring the sim machine (conformance_ci/sim_machine.inc):
# 100 mm/s per linear axis and trajectory. Raw strings, as the binding
# returns (SPEC §spec:linuxcnc-jog-control).
SIM_INI_VALUES = {
    ("AXIS_X", "MAX_VELOCITY"): "100",
    ("AXIS_Y", "MAX_VELOCITY"): "100",
    ("AXIS_Z", "MAX_VELOCITY"): "100",
    ("TRAJ", "MAX_LINEAR_VELOCITY"): "100",
}


class FakeLinuxCnc(SimpleNamespace):
    """Stands in for the imported ``linuxcnc`` module."""

    version = "2.9.8"

    def __init__(self, ini_values=None, ini_error=None):
        super().__init__()
        # Defaults to the sim machine's values; tests override or force
        # an open error.
        self._ini_values = SIM_INI_VALUES if ini_values is None else ini_values
        self._ini_error = ini_error

    def ini(self, path):
        """Mirrors ``linuxcnc.ini(path)``: returns a reader or raises."""
        if self._ini_error is not None:
            raise self._ini_error
        return FakeIni(self._ini_values)

    # EMC_TASK_STATE
    STATE_ESTOP = 1
    STATE_ESTOP_RESET = 2
    STATE_OFF = 3
    STATE_ON = 4

    # EMC_TASK_MODE
    MODE_MANUAL = 1
    MODE_AUTO = 2
    MODE_MDI = 3

    # EMC_TASK_INTERP
    INTERP_IDLE = 1
    INTERP_READING = 2
    INTERP_PAUSED = 3
    INTERP_WAITING = 4

    # NML / operator message kinds (nml_oi.hh)
    NML_ERROR = 1
    NML_TEXT = 2
    NML_DISPLAY = 3
    OPERATOR_ERROR = 11
    OPERATOR_TEXT = 12
    OPERATOR_DISPLAY = 13

    # RCS status
    RCS_DONE = 1
    RCS_EXEC = 2
    RCS_ERROR = 3

    # Trajectory (motion) modes
    TRAJ_MODE_FREE = 1
    TRAJ_MODE_COORD = 2
    TRAJ_MODE_TELEOP = 3

    # Jog modes (motion.h: JOG_STOP/JOG_CONTINUOUS/JOG_INCREMENT)
    JOG_STOP = 0
    JOG_CONTINUOUS = 1
    JOG_INCREMENT = 2

    # EMC_TASK_PLAN auto modes (emc.hh)
    AUTO_RUN = 1
    AUTO_PAUSE = 2
    AUTO_RESUME = 3
    AUTO_STEP = 4

    # Spindle directions (emc.hh: c.spindle(direction[, speed]))
    SPINDLE_FORWARD = 1
    SPINDLE_REVERSE = -1
    SPINDLE_OFF = 0
    SPINDLE_INCREASE = 2
    SPINDLE_DECREASE = 3
    SPINDLE_CONSTANT = 4

    # Coolant (emc.hh: c.flood(...)/c.mist(...))
    FLOOD_OFF = 0
    FLOOD_ON = 1
    MIST_OFF = 0
    MIST_ON = 1


class FakeStat:
    """A ``linuxcnc.stat()`` channel preloaded with one machine state."""

    def __init__(self, **fields):
        self.poll_count = 0
        for name, value in fields.items():
            setattr(self, name, value)

    def poll(self):
        self.poll_count += 1


class FakeCommand:
    """A ``linuxcnc.command()`` channel recording dispatched calls.

    Every dispatched NML message increments ``serial``, mirroring the
    real channel's serial-number behavior.
    """

    def __init__(self, serial=0):
        self.serial = serial
        self.calls = []
        # Runs when task synchronises the interpreter, as the real task
        # writes the parameter file then. None writes nothing.
        self.on_synch = None

    def _record(self, name, *args):
        self.serial += 1
        self.calls.append((name, *args))

    def state(self, state):
        self._record("state", state)

    def mode(self, mode):
        self._record("mode", mode)

    def home(self, joint):
        self._record("home", joint)

    def unhome(self, joint):
        self._record("unhome", joint)

    def abort(self):
        self._record("abort")

    def teleop_enable(self, enable):
        self._record("teleop_enable", enable)

    def jog(self, *args):
        self._record("jog", *args)

    def program_open(self, path):
        self._record("program_open", path)

    def auto(self, *args):
        self._record("auto", *args)

    def mdi(self, command):
        self._record("mdi", command)

    def feedrate(self, scale):
        self._record("feedrate", scale)

    def rapidrate(self, scale):
        self._record("rapidrate", scale)

    def spindleoverride(self, *args):
        self._record("spindleoverride", *args)

    def override_limits(self, *args):
        self._record("override_limits", *args)

    def spindle(self, *args):
        self._record("spindle", *args)

    def flood(self, state):
        self._record("flood", state)

    def mist(self, state):
        self._record("mist", state)

    def task_plan_synch(self):
        self._record("task_plan_synch")
        if self.on_synch is not None:
            self.on_synch()

    def wait_complete(self, *args):
        # Blocks on the real channel until the queued command settles; it
        # queues no NML message, so it does not advance the serial. Records
        # the call so dispatch ordering (mode/teleop must settle before the
        # motion command) is assertable. Returns RCS_DONE like the binding.
        self.calls.append(("wait_complete",))
        return FakeLinuxCnc.RCS_DONE


class FakeHalComponent:
    """Stands in for a ``hal.component`` with subscript pin access.

    Pins are a plain dict; ``newpin``/``ready`` are no-ops that record the
    declared pins so a test can assert the component was built correctly.
    """

    def __init__(self, **pins):
        self._pins = dict(pins)
        self.declared = []
        self.ready_called = False

    def newpin(self, name, pin_type, direction):
        self.declared.append((name, pin_type, direction))
        self._pins.setdefault(name, 0)

    def ready(self):
        self.ready_called = True

    def __getitem__(self, name):
        return self._pins[name]

    def __setitem__(self, name, value):
        self._pins[name] = value


class FakeHal:
    """Stands in for the ``hal`` module: constants plus ``component``."""

    HAL_BIT = 1
    HAL_S32 = 2
    HAL_IN = 16
    HAL_OUT = 32
    HAL_IO = 48

    def __init__(self):
        self.last_component = None

    def component(self, name):
        self.last_component = FakeHalComponent()
        self.last_component.name = name
        return self.last_component


class FakeSamplingHal:
    """Stands in for the ``hal`` module's by-name value reader.

    ``get_value(name)`` mirrors the real binding: it returns the live value
    of any pin/signal/param, or raises when the name is not in the graph
    (the binding raises for an unknown name). The display-rate pinned
    sampler reads through this (§spec:live-introspection).
    """

    def __init__(self, values=None):
        self._values = dict(values or {})

    def get_value(self, name):
        return self._values[name]


class FakeErrorChannel:
    """A ``linuxcnc.error_channel()`` with destructive-read semantics."""

    def __init__(self, messages=()):
        self._messages = list(messages)

    def post(self, kind, text):
        self._messages.append((kind, text))

    def poll(self):
        if self._messages:
            return self._messages.pop(0)
        return None
