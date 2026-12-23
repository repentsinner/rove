/// What a journey can need of a target, and what each target has
/// (§spec:backend-agnostic-journeys).
///
/// This file imports nothing, so a CI job reads it without building the
/// app (`tools/journey_excluded_tags.dart`).
library;

/// Tags a live test that needs homing switches: a homing cycle that seeks,
/// latches and pulls off, and the positions and states it leaves.
///
/// A CI job against a target without them excludes the tag. The bench has
/// them and runs every test.
const String needsHomingSwitches = 'needs-homing-switches';

/// Something a controller may or may not be able to do. A journey that
/// needs one carries its [tag], and a target's CI job excludes the tags of
/// the capabilities the target lacks.
enum JourneyCapability {
  /// A homing cycle that seeks, latches and pulls off.
  homingSwitches(needsHomingSwitches),

  /// A work envelope: the travel the controller reports, which the app
  /// checks jogs and programs against whether or not the controller
  /// enforces it. grblHAL reports a range only for the axes its homing
  /// cycles home.
  workEnvelope('needs-work-envelope'),

  /// A jog the app can tell from a machine at rest.
  jogActivity('needs-jog-activity'),

  /// A table of stored work offsets the app reads, every work system's and
  /// not the active one's alone.
  offsetTable('needs-offset-table'),

  /// The controller's modal state the app reads: the program's units among
  /// it.
  modalState('needs-modal-state'),

  /// A stored G30 position the app reads, and routes the tool-change
  /// destination to.
  storedG30('needs-stored-g30'),

  /// A controller still running a program whose link closed, which the app
  /// joins when it connects again.
  joinRunning('needs-join-running');

  const JourneyCapability(this.tag);

  /// The test tag a journey that needs the capability carries.
  final String tag;
}

/// A controller the journeys run against.
enum JourneyTargetKind {
  /// The grblHAL simulator (`sim/grblhal`). It simulates no limit switches,
  /// so its homing cycles home no axis, and grblHAL reports no travel.
  grblHalSim(
    label: 'grblhal-sim',
    tag: 'hardware',
    capabilities: {
      JourneyCapability.jogActivity,
      JourneyCapability.offsetTable,
      JourneyCapability.modalState,
      JourneyCapability.storedG30,
      JourneyCapability.joinRunning,
    },
    parityGaps: {JourneyCapability.joinRunning},
  ),

  /// The dev-mode LinuxCNC sim. Its joints home where they stand.
  linuxCncSim(
    label: 'linuxcnc-sim',
    tag: 'linuxcnc-sim',
    capabilities: {
      JourneyCapability.workEnvelope,
      JourneyCapability.jogActivity,
      JourneyCapability.offsetTable,
      JourneyCapability.modalState,
      JourneyCapability.storedG30,
      JourneyCapability.joinRunning,
    },
    parityGaps: {JourneyCapability.jogActivity, JourneyCapability.storedG30},
  ),

  /// A grblHAL machine.
  grblHalMachine(
    label: 'grblhal-machine',
    tag: 'hardware',
    capabilities: {
      JourneyCapability.workEnvelope,
      JourneyCapability.homingSwitches,
      JourneyCapability.jogActivity,
      JourneyCapability.offsetTable,
      JourneyCapability.modalState,
      JourneyCapability.storedG30,
      JourneyCapability.joinRunning,
    },
    parityGaps: {JourneyCapability.joinRunning},
  ),

  /// A LinuxCNC machine running the bridge.
  linuxCncMachine(
    label: 'linuxcnc-machine',
    tag: 'linuxcnc-sim',
    capabilities: {
      JourneyCapability.workEnvelope,
      JourneyCapability.homingSwitches,
      JourneyCapability.jogActivity,
      JourneyCapability.offsetTable,
      JourneyCapability.modalState,
      JourneyCapability.storedG30,
      JourneyCapability.joinRunning,
    },
    parityGaps: {JourneyCapability.jogActivity, JourneyCapability.storedG30},
  );

  const JourneyTargetKind({
    required this.label,
    required this.tag,
    required this.capabilities,
    this.parityGaps = const {},
  });

  /// The name a CI job names the target by. A sim and a machine of one
  /// backend share a tag, so the label tells them apart.
  final String label;

  /// The tag the target's journeys carry, which its CI job selects
  /// (`dart_test.yaml`).
  final String tag;

  /// What the controller can do. A journey that needs more fails on it.
  final Set<JourneyCapability> capabilities;

  /// What the controller can do and Rove's backend for it cannot yet: a
  /// parity gap, not a lack of the controller's. Rove's LinuxCNC backend
  /// keeps no record of the motion the app's own commands put on the
  /// controller, so the app shows the machine at rest from a jog or a
  /// console move until a status snapshot shows the motion. A jog leaves
  /// the pre-run verdict standing for that while, and a console move
  /// shows as idle, which the jog-activity and G30 journeys catch.
  /// grblHAL answers
  /// status while it runs what a closed link left it, and Rove's grblHAL
  /// backend reads its unanswered build-info probe as another sender and
  /// refuses the link until the controller is done. The change
  /// that closes a gap removes it here, and the journeys that needed it
  /// are that change's acceptance test (§spec:backend-agnostic-journeys).
  final Set<JourneyCapability> parityGaps;

  /// The capabilities the target lacks, which its CI job excludes by tag.
  Iterable<JourneyCapability> get lacks => JourneyCapability.values.where(
    (capability) => !capabilities.contains(capability),
  );
}
