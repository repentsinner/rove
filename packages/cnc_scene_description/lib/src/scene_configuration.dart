import 'package:cnc_machine_domain/cnc_machine_domain.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'toolpath_source.dart';

/// Immutable configuration object that encapsulates all state needed for scene building.
/// This serves as the single source of truth for what should be included in a scene.
class SceneConfiguration {
  /// G-code data if available (null means no G-code loaded)
  final GCodePath? gcodePath;

  /// The program [gcodePath] was parsed from, which the renderer's worker
  /// parses to build the toolpath (§spec:off-isolate-geometry). Null when
  /// no G-code is loaded.
  final ToolpathProgram? toolpathProgram;

  /// Work envelope defines machine boundaries (null means no machine limits)
  final WorkEnvelope? workEnvelope;

  /// Job envelope defines G-code boundaries (null means no job loaded)
  final JobEnvelope? jobEnvelope;

  /// Current machine position (null means no position data)
  final vm.Vector3? machinePosition;

  /// Work coordinate offset (WCO = MPos - WPos).
  ///
  /// When set, G-code coordinates are positioned in machine space by adding
  /// this offset: `renderedPosition = gcodePosition + workCoordinateOffset`.
  /// When null, WPos has not been established and G-code is rendered at machine
  /// origin.
  final vm.Vector3? workCoordinateOffset;

  /// Whether the scene system has been initialized
  final bool isInitialized;

  /// Machine profile name for envelope labeling (null when disconnected)
  final String? machineName;

  /// Loaded G-code filename for job envelope labeling
  final String? jobFileName;

  /// Clearance height offset from Z home (mm). When > 0, the work envelope
  /// is split into a clearance volume (top) and a work volume (bottom).
  final double clearanceHeightOffset;

  /// Whether to display world coordinate axes
  final bool showAxes;

  /// Custom axis length in mm (null uses default from SceneLayoutConstants)
  final double? axisLength;

  /// Effective envelope describing available WCS Z travel.
  ///
  /// Computed from WCO and max travel. When set, [SceneComposer] renders
  /// this as a WCS-anchored AABB — the primary visual reference once WCS
  /// is established. Null when WCO is not yet known.
  final EffectiveEnvelope? effectiveEnvelope;

  /// Envelope classification status for AABB wireframe styling.
  ///
  /// When set, the job envelope wireframe color reflects the classification:
  /// valid (neutral), warning (yellow), violation (red). When null, the
  /// wireframe uses default styling based on WPos availability.
  final EnvelopeStatus? envelopeStatus;

  /// Motion command indices that violate the machine envelope or
  /// spoilboard boundary. When non-empty, [SceneComposer] marks the
  /// corresponding toolpath lines with `ToolpathSegmentKey.isViolation`
  /// so the renderer tints them red.
  final Set<int> violatingMotionIndices;

  /// Whether clearance routes should render dimmed (reduced opacity).
  ///
  /// True when the machine is operational but `canJog` is unavailable
  /// (e.g., during program execution). Routes remain visible as spatial
  /// reference but muted to avoid implying they are actionable.
  final bool routesDimmed;

  /// Side of the machine the operator works from, from the active
  /// profile. The scene treats it as the front (§spec:camera-front-bias).
  final MachineFront machineFront;

  /// The machine position a run started from, held while the run goes
  /// (§spec:pre-run-validation). Null when no run holds one, so the
  /// toolpath's start-relative part follows [machinePosition].
  final vm.Vector3? runStartPosition;

  /// Whether a machine is connected and operational. The scene shows the
  /// idle model only while none is.
  final bool isOperational;

  const SceneConfiguration({
    this.gcodePath,
    this.toolpathProgram,
    this.workEnvelope,
    this.jobEnvelope,
    this.machinePosition,
    this.workCoordinateOffset,
    required this.isInitialized,
    this.machineName,
    this.jobFileName,
    this.clearanceHeightOffset = 0.0,
    this.showAxes = true,
    this.axisLength,
    this.effectiveEnvelope,
    this.envelopeStatus,
    this.violatingMotionIndices = const {},
    this.routesDimmed = false,
    this.machineFront = MachineFront.standard,
    this.runStartPosition,
    this.isOperational = false,
  });

  /// Creates a configuration representing an empty/default state
  const SceneConfiguration.empty()
    : this(
        gcodePath: null,
        toolpathProgram: null,
        workEnvelope: null,
        jobEnvelope: null,
        machinePosition: null,
        workCoordinateOffset: null,
        isInitialized: false,
        machineName: null,
        jobFileName: null,
        clearanceHeightOffset: 0.0,
        showAxes: true,
        axisLength: null,
        effectiveEnvelope: null,
        envelopeStatus: null,
        violatingMotionIndices: const {},
        routesDimmed: false,
        machineFront: MachineFront.standard,
        runStartPosition: null,
        isOperational: false,
      );

  /// Convenience getters for common state checks
  bool get hasGCode => gcodePath != null;
  bool get hasWorkEnvelope => workEnvelope != null;
  bool get hasJobEnvelope => jobEnvelope != null;
  bool get hasMachinePosition => machinePosition != null;
  bool get hasWorkCoordinateOffset => workCoordinateOffset != null;
  bool get hasMachineName => machineName != null && machineName!.isNotEmpty;
  bool get hasJobFileName => jobFileName != null && jobFileName!.isNotEmpty;
  bool get hasClearanceZone => clearanceHeightOffset > 0.0;
  bool get hasEffectiveEnvelope => effectiveEnvelope != null;
  bool get hasCustomAxisLength => axisLength != null;
  bool get hasViolatingMotionIndices => violatingMotionIndices.isNotEmpty;

  /// Work offset mapping G-code work coordinates into machine coordinates.
  ///
  /// When [workCoordinateOffset] is available (WPos has been established by
  /// the machine), this returns the actual WCO so that G-code is positioned
  /// relative to the active work origin.
  ///
  /// When WPos is not available (machine disconnected or no work coordinate
  /// system active), returns [vm.Vector3.zero] so G-code is rendered at the
  /// machine origin.
  vm.Vector3 get defaultWorkOffset {
    if (hasWorkCoordinateOffset) return workCoordinateOffset!;

    return vm.Vector3.zero();
  }

  /// Creates a new configuration with updated effective envelope.
  SceneConfiguration withEffectiveEnvelope(
    EffectiveEnvelope? newEffectiveEnvelope,
  ) {
    return _copyWith(
      effectiveEnvelope: newEffectiveEnvelope,
      clearEffectiveEnvelope: newEffectiveEnvelope == null,
    );
  }

  /// Creates a new configuration with updated envelope status.
  SceneConfiguration withEnvelopeStatus(EnvelopeStatus? newEnvelopeStatus) {
    return _copyWith(envelopeStatus: newEnvelopeStatus);
  }

  /// Creates a new configuration holding [position] as the run's start, or
  /// following the machine position when it is null.
  SceneConfiguration withRunStartPosition(vm.Vector3? position) => _copyWith(
    runStartPosition: position,
    clearRunStartPosition: position == null,
  );

  /// Creates a new configuration with updated violating motion indices.
  SceneConfiguration withViolatingMotionIndices(Set<int> indices) {
    return _copyWith(violatingMotionIndices: indices);
  }

  /// Internal copy helper. Null means "keep existing"; use a wrapper
  /// type if a field genuinely needs to be set to null.
  SceneConfiguration _copyWith({
    GCodePath? gcodePath,
    bool clearGcodePath = false,
    WorkEnvelope? workEnvelope,
    bool clearWorkEnvelope = false,
    JobEnvelope? jobEnvelope,
    bool clearJobEnvelope = false,
    vm.Vector3? machinePosition,
    bool clearMachinePosition = false,
    vm.Vector3? workCoordinateOffset,
    bool clearWorkCoordinateOffset = false,
    bool? isInitialized,
    String? machineName,
    bool clearMachineName = false,
    String? jobFileName,
    bool clearJobFileName = false,
    double? clearanceHeightOffset,
    bool? showAxes,
    double? axisLength,
    EffectiveEnvelope? effectiveEnvelope,
    bool clearEffectiveEnvelope = false,
    EnvelopeStatus? envelopeStatus,
    bool clearEnvelopeStatus = false,
    Set<int>? violatingMotionIndices,
    bool? routesDimmed,
    MachineFront? machineFront,
    vm.Vector3? runStartPosition,
    bool clearRunStartPosition = false,
    bool? isOperational,
  }) {
    return SceneConfiguration(
      gcodePath: clearGcodePath ? null : (gcodePath ?? this.gcodePath),
      toolpathProgram: clearGcodePath ? null : toolpathProgram,
      workEnvelope: clearWorkEnvelope
          ? null
          : (workEnvelope ?? this.workEnvelope),
      jobEnvelope: clearJobEnvelope ? null : (jobEnvelope ?? this.jobEnvelope),
      machinePosition: clearMachinePosition
          ? null
          : (machinePosition ?? this.machinePosition),
      workCoordinateOffset: clearWorkCoordinateOffset
          ? null
          : (workCoordinateOffset ?? this.workCoordinateOffset),
      isInitialized: isInitialized ?? this.isInitialized,
      machineName: clearMachineName ? null : (machineName ?? this.machineName),
      jobFileName: clearJobFileName ? null : (jobFileName ?? this.jobFileName),
      clearanceHeightOffset:
          clearanceHeightOffset ?? this.clearanceHeightOffset,
      showAxes: showAxes ?? this.showAxes,
      axisLength: axisLength ?? this.axisLength,
      effectiveEnvelope: clearEffectiveEnvelope
          ? null
          : (effectiveEnvelope ?? this.effectiveEnvelope),
      envelopeStatus: clearEnvelopeStatus
          ? null
          : (envelopeStatus ?? this.envelopeStatus),
      violatingMotionIndices:
          violatingMotionIndices ?? this.violatingMotionIndices,
      routesDimmed: routesDimmed ?? this.routesDimmed,
      machineFront: machineFront ?? this.machineFront,
      runStartPosition: clearRunStartPosition
          ? null
          : (runStartPosition ?? this.runStartPosition),
      isOperational: isOperational ?? this.isOperational,
    );
  }

  /// Creates a new configuration with updated G-code data: [newGCodePath],
  /// parsed from [newProgram].
  SceneConfiguration withGCode(
    GCodePath? newGCodePath,
    JobEnvelope? newJobEnvelope, {
    required ToolpathProgram? newProgram,
  }) {
    return SceneConfiguration(
      gcodePath: newGCodePath,
      toolpathProgram: newGCodePath == null ? null : newProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: newJobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated work envelope
  SceneConfiguration withWorkEnvelope(WorkEnvelope? newWorkEnvelope) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: newWorkEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated machine position
  SceneConfiguration withMachinePosition(vm.Vector3? newMachinePosition) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: newMachinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated work coordinate offset
  SceneConfiguration withWorkCoordinateOffset(
    vm.Vector3? newWorkCoordinateOffset,
  ) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: newWorkCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated initialization state
  SceneConfiguration withInitialized(bool newInitialized) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: newInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated machine name
  SceneConfiguration withMachineName(String? newMachineName) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: newMachineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated job file name
  SceneConfiguration withJobFileName(String? newJobFileName) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: newJobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with updated clearance height offset
  SceneConfiguration withClearanceHeightOffset(double newOffset) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: newOffset,
      showAxes: showAxes,
      axisLength: axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  /// Creates a new configuration with the operator on [front].
  SceneConfiguration withMachineFront(MachineFront front) {
    return _copyWith(machineFront: front);
  }

  /// Creates a new configuration with updated route dimming state.
  SceneConfiguration withRoutesDimmed(bool dimmed) {
    return _copyWith(routesDimmed: dimmed);
  }

  /// Creates a new configuration with [operational] as the machine's state.
  SceneConfiguration withOperational(bool operational) {
    return _copyWith(isOperational: operational);
  }

  /// Creates a new configuration with updated axis display settings
  SceneConfiguration withAxes({bool? showAxes, double? axisLength}) {
    return SceneConfiguration(
      gcodePath: gcodePath,
      toolpathProgram: toolpathProgram,
      workEnvelope: workEnvelope,
      jobEnvelope: jobEnvelope,
      machinePosition: machinePosition,
      workCoordinateOffset: workCoordinateOffset,
      isInitialized: isInitialized,
      machineName: machineName,
      jobFileName: jobFileName,
      clearanceHeightOffset: clearanceHeightOffset,
      showAxes: showAxes ?? this.showAxes,
      axisLength: axisLength ?? this.axisLength,
      effectiveEnvelope: effectiveEnvelope,
      envelopeStatus: envelopeStatus,
      violatingMotionIndices: violatingMotionIndices,
      routesDimmed: routesDimmed,
      machineFront: machineFront,
      runStartPosition: runStartPosition,
      isOperational: isOperational,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is SceneConfiguration &&
        other.gcodePath == gcodePath &&
        other.toolpathProgram == toolpathProgram &&
        other.workEnvelope == workEnvelope &&
        other.jobEnvelope == jobEnvelope &&
        other.machinePosition == machinePosition &&
        other.workCoordinateOffset == workCoordinateOffset &&
        other.isInitialized == isInitialized &&
        other.machineName == machineName &&
        other.jobFileName == jobFileName &&
        other.clearanceHeightOffset == clearanceHeightOffset &&
        other.showAxes == showAxes &&
        other.axisLength == axisLength &&
        other.effectiveEnvelope == effectiveEnvelope &&
        other.envelopeStatus == envelopeStatus &&
        other.violatingMotionIndices.length == violatingMotionIndices.length &&
        other.violatingMotionIndices.containsAll(violatingMotionIndices) &&
        other.routesDimmed == routesDimmed &&
        other.machineFront == machineFront &&
        other.runStartPosition == runStartPosition &&
        other.isOperational == isOperational;
  }

  @override
  int get hashCode {
    return Object.hash(
      gcodePath,
      workEnvelope,
      jobEnvelope,
      machinePosition,
      workCoordinateOffset,
      isInitialized,
      machineName,
      jobFileName,
      clearanceHeightOffset,
      showAxes,
      axisLength,
      effectiveEnvelope,
      envelopeStatus,
      Object.hashAll(violatingMotionIndices),
      routesDimmed,
      machineFront,
      runStartPosition,
      isOperational,
    );
  }

  @override
  String toString() {
    return 'SceneConfiguration('
        'hasGCode: $hasGCode, '
        'hasWorkEnvelope: $hasWorkEnvelope, '
        'hasJobEnvelope: $hasJobEnvelope, '
        'hasMachinePosition: $hasMachinePosition, '
        'hasWorkCoordinateOffset: $hasWorkCoordinateOffset, '
        'isInitialized: $isInitialized, '
        'machineName: $machineName, '
        'jobFileName: $jobFileName, '
        'clearanceHeightOffset: $clearanceHeightOffset, '
        'showAxes: $showAxes, '
        'axisLength: $axisLength, '
        'hasEffectiveEnvelope: $hasEffectiveEnvelope, '
        'envelopeStatus: $envelopeStatus, '
        'violatingMotionIndices: ${violatingMotionIndices.length}, '
        'routesDimmed: $routesDimmed, '
        'machineFront: ${machineFront.name}, '
        'runStartPosition: $runStartPosition, '
        'isOperational: $isOperational)';
  }
}
