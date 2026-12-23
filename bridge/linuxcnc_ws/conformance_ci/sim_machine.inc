# Sim of the reference machine, shared by the conformance and dev INI
# variants via #INCLUDE (SPEC §spec:sim-development-loop). Only [DISPLAY] differs between
# modes — it lives in the including INI, never here.
#
# Shape mirrors the reference machine: trivkins YYXZ, four joints /
# three axes (tandem-Y gantry), the same envelope. This exercises
# the joint/axis asymmetry a generic XYZ sim hides — machine-level
# "homed" derives over four joints against a three-axis envelope.
# Stopgap until the machine config grows a sim variant consumed at a
# pinned ref (SPEC §spec:sim-development-loop).
#
# Axis limits are the reference envelope (mm): X/Y -1235..0,
# Z -150..0. The protocol round-trip pins the same values
# (conftest.py SIM_AXIS_LIMITS), as do the mock states
# (tests/states.py) and the Dart scenario builders
# (packages/linuxcnc_protocol/lib/testing.dart) — one shape
# everywhere; a change here must change there.
#
# Homing: zero search velocity (instant, no switches to simulate);
# the Y gantry pair squares via a shared negative HOME_SEQUENCE,
# following LinuxCNC's in-tree gantry sim (configs/sim/axis/gantry,
# v2.9.8). Z homes first, then X, then the Y pair.

[EMC]
VERSION = 1.1
MACHINE = rove-conformance-sim
DEBUG = 0

[TASK]
TASK = milltask
CYCLE_TIME = 0.010

[RS274NGC]
PARAMETER_FILE = sim.var

[EMCMOT]
EMCMOT = motmod
COMM_TIMEOUT = 4.0
BASE_PERIOD = 0
SERVO_PERIOD = 1000000

[HAL]
# LIB:core_sim.hal hardcodes a 3-joint loopback; this machine needs
# four (see sim_yyxz.hal).
HALFILE = sim_yyxz.hal

[TRAJ]
COORDINATES = Y Y X Z
LINEAR_UNITS = mm
ANGULAR_UNITS = degree
DEFAULT_LINEAR_VELOCITY = 20
MAX_LINEAR_VELOCITY = 100
NO_FORCE_HOMING = 1

[KINS]
KINEMATICS = trivkins coordinates=YYXZ kinstype=BOTH
JOINTS = 4

[AXIS_X]
MIN_LIMIT = -1235.0
MAX_LIMIT = 0.0
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0

[AXIS_Y]
MIN_LIMIT = -1235.0
MAX_LIMIT = 0.0
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0

[AXIS_Z]
MIN_LIMIT = -150.0
MAX_LIMIT = 0.0
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0

# Joint order is the YYXZ kinematics string: 0/1 = tandem-Y gantry,
# 2 = X, 3 = Z.

[JOINT_0]
TYPE = LINEAR
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0
MIN_LIMIT = -1235.0
MAX_LIMIT = 0.0
FERROR = 1.0
MIN_FERROR = 0.25
HOME = 0.0
HOME_OFFSET = 0.0
HOME_SEARCH_VEL = 0
HOME_LATCH_VEL = 0
HOME_SEQUENCE = -2

[JOINT_1]
TYPE = LINEAR
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0
MIN_LIMIT = -1235.0
MAX_LIMIT = 0.0
FERROR = 1.0
MIN_FERROR = 0.25
HOME = 0.0
HOME_OFFSET = 0.0
HOME_SEARCH_VEL = 0
HOME_LATCH_VEL = 0
HOME_SEQUENCE = -2

[JOINT_2]
TYPE = LINEAR
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0
MIN_LIMIT = -1235.0
MAX_LIMIT = 0.0
FERROR = 1.0
MIN_FERROR = 0.25
HOME = 0.0
HOME_OFFSET = 0.0
HOME_SEARCH_VEL = 0
HOME_LATCH_VEL = 0
HOME_SEQUENCE = 1

[JOINT_3]
TYPE = LINEAR
MAX_VELOCITY = 100
MAX_ACCELERATION = 1000.0
MIN_LIMIT = -150.0
MAX_LIMIT = 0.0
FERROR = 1.0
MIN_FERROR = 0.25
HOME = 0.0
HOME_OFFSET = 0.0
HOME_SEARCH_VEL = 0
HOME_LATCH_VEL = 0
HOME_SEQUENCE = 0

[EMCIO]
EMCIO = io
CYCLE_TIME = 0.100
TOOL_TABLE = tool.tbl
