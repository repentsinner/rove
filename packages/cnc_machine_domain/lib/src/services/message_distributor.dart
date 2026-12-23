import '../entities/distributor_events.dart';
import '../entities/setting_metadata.dart';

/// Domain interface for a service that distributes parsed machine messages.
///
/// Infrastructure repositories depend on this interface to receive
/// typed message streams without importing the application layer.
///
/// All streams carry domain types — no protocol types cross this boundary.
abstract class MessageDistributor {
  // ── Realtime report streams ──────────────────────────────────────

  /// Stream of coordinate updates (MPos/WPos/WCO from realtime reports).
  Stream<CoordinateUpdate> get coordinateUpdates;

  /// Stream of machine status updates.
  Stream<StatusUpdate> get statusUpdates;

  /// Stream of feed rate updates.
  Stream<FeedUpdate> get feedUpdates;

  /// Stream of spindle state updates.
  Stream<SpindleUpdate> get spindleUpdates;

  /// Stream of buffer availability updates (Bf: field).
  Stream<BufferStatusUpdate> get bufferStatusUpdates;

  /// Stream of override percentage updates (Ov: field).
  Stream<OverrideUpdate> get overrideUpdates;

  /// Stream of backend-neutral safety projections
  /// (§spec:safety-systems-projection).
  Stream<SafetyProjectionUpdate> get safetyProjectionUpdates;

  /// Stream of executing-line updates from status reports (grbl `Ln:`,
  /// LinuxCNC `motion_line`), each with whether execution is held with
  /// motion drained.
  Stream<LineNumberUpdate> get lineNumberUpdates;

  /// Stream of loaded-program updates — the program the controller reports
  /// open (LinuxCNC `stat.file`, §spec:linuxcnc-program-execution).
  ///
  /// The loaded program is a projection of controller status, not of Rove's
  /// own selection: a program opened on the controller (by Rove, the native
  /// GUI, or a pendant) is reported here so Rove fetches and renders it. Each
  /// event carries the controller-absolute path, empty when the controller
  /// reports no program open. grblHAL never emits this —
  /// Rove is the executor there and owns the loaded program locally.
  Stream<LoadedProgramUpdate> get loadedProgramUpdates;

  /// Stream of whether the controller reported its units
  /// ([MachineUnitsUpdate]). grblHAL never emits this.
  Stream<MachineUnitsUpdate> get machineUnitsUpdates;

  /// Stream of interpreter read-frontier updates (LinuxCNC `read_line`).
  ///
  /// The line the controller's interpreter is currently reading, which
  /// leads the executing line. Drives the program-execution end-of-file
  /// completion test (§spec:linuxcnc-program-execution). Null means the
  /// controller reports no line being read. grblHAL never emits this — it
  /// carries no separate read-ahead line on the wire.
  Stream<int?> get interpreterReadLineUpdates;

  /// Stream of display-rate pinned-HAL-value samples (LinuxCNC
  /// `hal.get_value`). Each pinned HAL node name mapped to its value this
  /// frame, so the Status panel's pinned region refreshes the operator's
  /// watched values at display rate (§spec:live-introspection, Full-rate
  /// value sampling). grblHAL never emits this.
  Stream<Map<String, String>> get pinnedSampleUpdates;

  // ── Lifecycle streams ────────────────────────────────────────────

  /// Stream of alarm events.
  Stream<AlarmUpdate> get alarmUpdates;

  /// Stream of error events.
  Stream<ErrorUpdate> get errorUpdates;

  /// Stream of full configuration updates.
  Stream<ConfigurationUpdate> get configurationUpdates;

  /// Stream of individual configuration setting updates.
  Stream<ConfigurationSettingUpdate> get configurationSettingUpdates;

  /// Stream of system info updates from bracket messages.
  Stream<SystemInfoUpdate> get systemInfoUpdates;

  /// Stream of firmware welcome banners.
  Stream<FirmwareWelcomeUpdate> get firmwareWelcomeUpdates;

  /// Stream of plugin detection.
  Stream<PluginsDetectedUpdate> get pluginsDetectedUpdates;

  /// Stream of fixture offset updates from `$#` queries.
  Stream<FixtureOffsetUpdate> get fixtureOffsetUpdates;

  /// Stream of tool length offset updates from `$#` queries.
  Stream<TloOffsetUpdate> get tloOffsetUpdates;

  /// Stream of active G/M codes updates from `$G`.
  Stream<CodesUpdate> get codesUpdates;

  /// Stream of controller facts an answered line may have changed.
  Stream<FactsStaleUpdate> get factsStaleUpdates;

  /// Stream of the queries the app sent that the controller answered.
  Stream<QueryAnsweredUpdate> get queryAnsweredUpdates;

  /// Stream of the controller's answers to home commands (§spec:homing).
  Stream<HomeCommandAnswered> get homeCommandAnswers;

  /// Stream of the tool the controller reports as loaded.
  Stream<ToolUpdate> get toolUpdates;

  // ── Setting metadata streams (already compliant) ─────────────────

  /// Stream of setting metadata updates.
  Stream<SettingMetadataUpdate> get settingMetadataUpdates;

  /// Stream of setting group metadata updates.
  Stream<SettingGroupUpdate> get settingGroupUpdates;
}
