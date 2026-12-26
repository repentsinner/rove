import 'dart:async';

import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:collection/collection.dart' show ListEquality;
import 'package:gcode_core/gcode_core.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:rove_domain/rove_domain.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../blocs/program_execution/execution_cursor.dart';
import 'callout_stack.dart';
import 'camera_director_service.dart';
import 'held_model_bounds.dart';
import 'scene_composer.dart';
import 'scene_inputs.dart';
import 'scene_renderer_push.dart';
import 'spindle_arc_motion.dart';
import 'subject_lookahead.dart';
import 'timed_path_ahead.dart';
import 'toolpath_progress.dart';

export 'package:cnc_scene_description/cnc_scene_description.dart';

/// Centralized scene manager that composes scene categories and pushes them
/// directly to the rendering backend. Replaces the previous snapshot pipeline
/// (SceneDescription stream + version-based dirty detection).
final _log = Logger('SceneManager');

const _destinationListEquality = ListEquality<Destination>();

/// The dominant-axis max feed rate (mm/min) and max spindle speed (RPM)
/// the toolpath's vertex colors are normalised by. Zero turns that
/// encoding off.
typedef MachineLimits = ({double maxFeedRate, double maxSpindleSpeed});

class SceneManager {
  /// The scene's input sources. Each owns its subscription and delivers
  /// typed patches.
  final List<SceneInputContributor> _inputs;

  /// Values read on demand, outside any patch.
  final SceneSnapshots _snapshots;

  final CameraDirectorService _cameraDirectorService;
  final GCodeProcessingService _gCodeProcessingService;

  /// Sets label text in the renderer's typeface, so every label the scene
  /// composes arrives sized.
  final LabelTextResolver _labelText;

  /// The cursor of the run last reported, held through the states that
  /// keep a run's progress, and the program that run executes. Null with
  /// no run, or once a run's progress is cleared.
  ExecutionCursor? _runCursor;
  GCodeFile? _runProgram;

  /// The toolpath's execution progress, held with the inputs it read.
  final ToolpathProgressMemo _progress = ToolpathProgressMemo();

  /// Whether the run's program is the program drawn, held with the two
  /// programs compared, so a frame compares them by identity.
  ({GCodeFile run, GCodeFile drawn, bool same})? _runOnDrawn;

  /// The idle model's bounds, read from its file, or null without a
  /// reader. The scene composes the model's annotations from them, and
  /// holds the one result every consumer reads (§spec:model-bounds).
  late final HeldModelBounds? _modelBounds;

  /// Creates a scene manager. With [modelBounds], the idle model draws
  /// with the box, label, ground plane and dimensions of the bounds it
  /// reads; without, the model draws alone.
  SceneManager(
    this._inputs,
    this._snapshots,
    this._cameraDirectorService,
    this._gCodeProcessingService,
    this._labelText, {
    ModelBoundsReader? modelBounds,
  }) {
    _modelBounds = modelBounds == null
        ? null
        : HeldModelBounds(modelBounds, onSettled: _updateBackgroundCategory);

    // Initialize scene manager state - no separate initialize() call needed
    _initialized = true;
    _currentConfiguration = _currentConfiguration.withInitialized(true);

    // Listen to G-code processor events for automatic scene updates
    _processorSubscription = _gCodeProcessingService.events.listen(
      _onGCodeProcessingEvent,
    );

    // Follow every input source. Order is the order sources were first
    // subscribed in, which fixes the order same-tick changes apply.
    for (final input in _inputs) {
      input.attach(_onPatch);
    }

    // Initialize the scene (world axes - always visible)
    _initializeScene();
  }

  /// Initialize the scene asynchronously after construction
  void _initializeScene() {
    // Use Future.microtask to defer initialization until after constructor completes
    Future.microtask(() {
      // Initialize static category (world axes - always visible)
      _updateStaticCategory();

      // Check if processor already has a file to load
      final parsedData = _gCodeProcessingService.currentParsedData;
      if (_gCodeProcessingService.hasValidFile && parsedData != null) {
        final key = _gCodeProcessingService.currentParseKey;
        _gCodeKey = key;
        _currentConfiguration = _currentConfiguration.withGCode(
          parsedData,
          _currentConfiguration.jobEnvelope,
          newProgram: _toolpathProgram(key),
        );
        _updateGCodeCategory();
      }

      // Initialize background category for disconnected state
      _updateBackgroundCategory();
    });
  }

  bool _initialized = false;
  StreamSubscription<GCodeProcessingEvent>? _processorSubscription;

  /// The key of the parse the scene draws, or null while it draws none.
  GCodeParseKey? _gCodeKey;

  // Current scene configuration encapsulating all state
  SceneConfiguration _currentConfiguration = const SceneConfiguration.empty();

  /// Where a run of the loaded program stands, as the last execution patch
  /// gave it.
  RunPhase _runPhase = RunPhase.notRunning;

  /// The run start position the last execution patch published, by the
  /// owner's instance (§spec:pre-run-validation).
  Point? _runStartRead;

  /// Owns the rendering backend handle and the per-category replay cache.
  final SceneRendererPush _rendererPush = SceneRendererPush();

  /// The framing target last computed, with the facts it read.
  _HeldFramingTarget? _framing;

  /// The framing target: the region and the subject the camera keeps in
  /// view (§spec:framing-target).
  ///
  /// It is a pure function of the scene's facts, held with the facts it
  /// read (§spec:memoized-derivations). A read compares them with the
  /// current facts and computes again only when one differs, so the
  /// camera reads it every frame.
  FramingTarget get framingTarget {
    final configuration = _currentConfiguration;
    final boundsVersion = _modelBounds?.version ?? 0;
    final lookahead = _subjectLookahead(configuration);
    final held = _framing;
    if (held != null &&
        identical(held.lookahead, lookahead) &&
        held.readFrom(configuration, _runPhase, boundsVersion)) {
      return held.target;
    }
    final target = framingTargetOf(
      operational: configuration.isOperational,
      machinePosition: configuration.machinePosition,
      workEnvelope: configuration.workEnvelope?.bounds,
      jobEnvelope: _placedJobEnvelope(configuration),
      runPhase: _runPhase,
      idleModelBounds: _idleModelBounds(configuration),
      subjectLookahead: lookahead,
    );
    _framing = _HeldFramingTarget(
      configuration,
      _runPhase,
      boundsVersion,
      lookahead,
      target,
    );

    return target;
  }

  /// The timed path last derived, with the facts it read.
  _HeldTimedPath? _timedPath;

  /// How far past the active move the timed path reaches: the longer of
  /// the camera's horizon and the lookahead window's, so each finds every
  /// move it cuts at.
  static final Duration _timedPathReach =
      subjectLookaheadSpan > toolpathLookaheadHorizon
      ? subjectLookaheadSpan
      : toolpathLookaheadHorizon;

  /// The program's path ahead of the run's cursor, timed by the run time
  /// profile at the live overrides (§spec:machine-aware-toolpath-visualization,
  /// §spec:subject-framing). The tool's lookahead cuts it at the camera's
  /// horizon, and the toolpath's lookahead window at its own.
  ///
  /// It is held with the facts it read: the parse drawn, the run's program
  /// and its profile, the cursor's move and the feed and rapid overrides.
  /// The path carries no position on the active move, so it holds while
  /// the tool runs along one move. Null while no run is under way, with no
  /// cursor on the program drawn, while the profile is unknown, or when the
  /// profile times another parse than the one drawn.
  TimedPathAhead? _timedPathAhead(SceneConfiguration configuration) {
    if (!runUnderWay(_runPhase)) return null;
    final path = configuration.hasGCode ? configuration.gcodePath : null;
    final motionIndex = activeMotionIndexOf(_cursorOnDrawnProgram);
    final runProgram = _runProgram;
    if (path == null || motionIndex == null || runProgram == null) {
      return null;
    }
    // The cursor counts as on the program drawn only when the run's
    // program equals the drawn one, so the profile the owner holds for the
    // run's program times the drawn parse. Reading it for the run's
    // instance keeps the owner's one held profile, and the key holds that
    // instance.
    final profile = _snapshots.timeProfileFor(runProgram);
    if (profile == null) return null;
    final feed = _snapshots.feedOverridePercent;
    final rapid = _snapshots.rapidOverridePercent;
    final held = _timedPath;
    if (held != null &&
        held.readFrom(path, runProgram, profile, motionIndex, feed, rapid)) {
      return held.timedPath;
    }
    final timedPath = timedPathAheadOf(
      path: path,
      profile: profile,
      motionIndex: motionIndex,
      reach: _timedPathReach,
      feedOverridePercent: feed,
      rapidOverridePercent: rapid,
    );
    _timedPath = _HeldTimedPath(
      path,
      runProgram,
      profile,
      motionIndex,
      feed,
      rapid,
      timedPath,
    );

    return timedPath;
  }

  /// The tool's lookahead last derived, with the facts it read.
  _HeldLookahead? _lookahead;

  /// The timed path ahead of the run's cursor, placed as the toolpath is
  /// and cut at the camera's horizon (§spec:subject-framing).
  ///
  /// It is held with the facts it read, so a status report that moves the
  /// tool a little along the active move returns the held list, and the
  /// framing target keys on its identity. Empty without a timed path.
  ///
  /// The time the tool has spent in the active move counts in whole
  /// quanta ([moveElapsedQuanta]), so the list holds while the tool stays
  /// within one (§spec:frame-budget).
  List<FramingWaypoint> _subjectLookahead(SceneConfiguration configuration) {
    final timedPath = _timedPathAhead(configuration);
    final path = configuration.gcodePath;
    final cursor = _cursorOnDrawnProgram;
    if (timedPath == null || path == null || cursor == null) return const [];
    final fraction =
        (toolpathProgress.cursor ?? 0) * cursor.totalMotionCommands -
        timedPath.activeIndex;
    final quanta = moveElapsedQuanta(timedPath: timedPath, fraction: fraction);
    // The key holds the work offset, which the program translation the
    // lookahead is placed by derives from.
    final workOffset = configuration.workCoordinateOffset;
    final start = SceneComposer.startTranslation(configuration);
    final held = _lookahead;
    if (held != null && held.readFrom(timedPath, quanta, workOffset, start)) {
      return held.lookahead;
    }
    final lookahead = subjectLookaheadOf(
      path: path,
      timedPath: timedPath,
      workOffset: SceneComposer.programTranslation(configuration),
      startPosition: start,
      elapsedQuanta: quanta,
    );
    _lookahead = _HeldLookahead(
      timedPath,
      quanta,
      workOffset,
      start,
      lookahead,
    );

    return lookahead;
  }

  /// The job envelope where the scene draws it, in machine coordinates, or
  /// null with no program.
  static BoundingBox? _placedJobEnvelope(SceneConfiguration configuration) {
    final bounds = SceneComposer.jobEnvelopeBounds(configuration);
    if (bounds == null) return null;
    final placement = SceneComposer.programTranslation(configuration);

    return BoundingBox(
      minBounds: bounds.minBounds + placement,
      maxBounds: bounds.maxBounds + placement,
    );
  }

  /// The bounds of the idle model [configuration] composes, or null while
  /// it composes none or they are unknown.
  ///
  /// The scene draws the idle model only with no machine operational and
  /// no program loaded. Composing the background starts the bounds' read,
  /// so this reads the settled result and starts none.
  BoundingBox? _idleModelBounds(SceneConfiguration configuration) {
    final held = _modelBounds;
    if (held == null || configuration.isOperational || configuration.hasGCode) {
      return null;
    }
    final model = SceneComposer.createDefaultBackgroundModel(
      configuration,
    ).whereType<ModelElement>().firstOrNull;

    return model == null ? null : held.settledBounds(_modelBoundsKey(model));
  }

  /// The key the idle [model]'s bounds are read and held by.
  static ModelBoundsKey _modelBoundsKey(ModelElement model) => ModelBoundsKey(
    assetPath: model.assetPath,
    position: model.position,
    scale: model.scale,
  );

  bool get initialized => _initialized;

  /// Snapshot of the current scene state, assembled from cached categories.
  ///
  /// Useful for integration tests and debugging. Not part of the rendering
  /// pipeline.
  CncSceneDescription get sceneDescription => _rendererPush.sceneDescription;

  /// The current machine position, or null when none is known.
  vm.Vector3? get currentMachinePosition =>
      _currentConfiguration.machinePosition;

  /// The current work position (MPos - WCO), shown in the machine position
  /// callout.
  vm.Vector3? get currentWorkPosition {
    final mPos = _currentConfiguration.machinePosition;
    final wco = _currentConfiguration.workCoordinateOffset;
    if (mPos == null || wco == null) return null;

    return vm.Vector3(mPos.x - wco.x, mPos.y - wco.y, mPos.z - wco.z);
  }

  /// The current WCS label (e.g. "G54"), shown in the machine position
  /// callout.
  String? get currentWcsLabel => _snapshots.wcsLabel;

  /// The toolpath's execution progress: the cursor and the end of the
  /// lookahead window (§spec:derived-state).
  ///
  /// It is a function of the run's cursor, the program drawn, the machine
  /// position, the work offset and the timed path ahead of the cursor,
  /// held with the inputs it read (§spec:memoized-derivations), so the
  /// renderer reads it every frame. A cursor indexes the moves of the
  /// program its run executes, so it gives no progress while another
  /// program is drawn.
  ToolpathProgress get toolpathProgress => _progress.read(
    cursor: _cursorOnDrawnProgram,
    path: _currentConfiguration.gcodePath,
    machinePosition: _currentConfiguration.machinePosition,
    workOffset: _currentConfiguration.workCoordinateOffset,
    startPosition: SceneComposer.startPosition(_currentConfiguration),
    timedPath: _timedPathAhead(_currentConfiguration),
  );

  /// The run's cursor, or null while the program drawn is not the run's.
  ExecutionCursor? get _cursorOnDrawnProgram {
    final cursor = _runCursor;
    final run = _runProgram;
    final drawn = _gCodeKey?.program;
    if (cursor == null || run == null || drawn == null) return cursor;
    if (identical(run, drawn)) return cursor;
    final held = _runOnDrawn;
    if (held != null &&
        identical(held.run, run) &&
        identical(held.drawn, drawn)) {
      return held.same ? cursor : null;
    }
    // The controller opens its own copy of the program a run uploads,
    // so one program is compared by its name and text, once per pair.
    final same = run.isSameProgramAs(drawn);
    _runOnDrawn = (run: run, drawn: drawn, same: same);

    return same ? cursor : null;
  }

  /// Gives the renderer the values the scene reads each frame: the
  /// toolpath's execution progress and the text of each callout stack that
  /// follows the cursor. The 3D view calls it before the renderer prepares
  /// the frame.
  ///
  /// [elapsed] is the time since the frames began, which moves the
  /// spindle's rotation arcs (§spec:tool-activity-glyphs). A frame without
  /// it leaves them as they are.
  void prepareFrame([Duration? elapsed]) {
    _rendererPush.setToolpathProgress(toolpathProgress);
    if (elapsed != null) _advanceSpindleArcs(elapsed);
    _updateCalloutStackTexts();
  }

  /// The callout stacks whose text follows the cursor, with the program
  /// and destinations they were composed from.
  ({
    GCodePath? path,
    List<Destination> destinations,
    List<CalloutStack> stacks,
  })?
  _liveStacks;

  /// The stacks and the cursor line their texts were last pushed for.
  ({List<CalloutStack> stacks, int? line})? _pushedStackTexts;

  /// The callout stacks of the program drawn whose text follows the
  /// cursor, held until the program or the home-return destinations change.
  List<CalloutStack> get _calloutStacks {
    final path = _currentConfiguration.gcodePath;
    final held = _liveStacks;
    if (held != null &&
        identical(held.path, path) &&
        identical(held.destinations, _homeReturnDestinations)) {
      return held.stacks;
    }
    final stacks = SceneComposer.liveCalloutStacks(
      _currentConfiguration,
      destinations: _homeReturnDestinations,
    );
    _liveStacks = (
      path: path,
      destinations: _homeReturnDestinations,
      stacks: stacks,
    );

    return stacks;
  }

  /// Push each live callout stack's text for the line the cursor holds on
  /// the program drawn, when the line or the stacks have changed
  /// (§spec:coincident-callouts).
  void _updateCalloutStackTexts() {
    final stacks = _calloutStacks;
    final index = _cursorOnDrawnProgram?.activeLineIndex;
    // The cursor indexes file lines from 0, the stacks number them from 1.
    final line = index == null ? null : index + 1;
    final pushed = _pushedStackTexts;
    if (pushed != null &&
        identical(pushed.stacks, stacks) &&
        pushed.line == line) {
      return;
    }
    _pushedStackTexts = (stacks: stacks, line: line);
    for (final stack in stacks) {
      _rendererPush.updateCalloutText(stack.id, stack.textAt(line));
    }
  }

  /// Get current work envelope for renderer access (machine soft limits)
  WorkEnvelope? get currentWorkEnvelope => _currentConfiguration.workEnvelope;

  /// Get current job envelope for renderer access (G-code bounds)
  JobEnvelope? get currentJobEnvelope => _currentConfiguration.jobEnvelope;

  /// Register the rendering backend and replay current categories.
  ///
  /// Called by the visualizer after backend initialization. All cached
  /// categories are pushed to the backend so it matches the current state.
  void registerBackend(CncSceneRendererBackend backend) {
    _rendererPush
      ..attach(backend)
      ..replay();
  }

  /// Apply one patch from an input source.
  void _onPatch(ScenePatch patch) {
    switch (patch) {
      case RoutesPatch():
        _onRoutesChanged();
      case RoutesRebuiltPatch():
        _followCurrentRoutes();
      case MachineConfigurationPatch():
        _onMachineConfigurationChanged(patch);
      case MachineCoordinatesPatch():
        _onMachineCoordinatesChanged(patch);
      case LifecyclePatch():
        _onLifecycleChanged(patch);
      case ExecutionPatch():
        _onProgramExecutionChanged(patch);
      case ValidationPatch():
        _onValidationChanged(patch);
      case EffectiveEnvelopePatch():
        updateEffectiveEnvelope(patch.effectiveEnvelope);
      case ProfilePatch():
        _updateClearanceHeightOffset(patch.clearanceHeightOffset);
        _updateMachineFront(patch.machineFront);
      case SpindleActivityPatch(:final activity):
        _spindleActivity = activity;
      case ReportFreshnessPatch(:final overdue):
        _reportsOverdue = overdue;
        _updateToolCategory();
    }
  }

  void _onValidationChanged(ValidationPatch patch) {
    final statusChanged =
        _currentConfiguration.envelopeStatus != patch.envelopeStatus;
    if (statusChanged) {
      _currentConfiguration = _currentConfiguration.withEnvelopeStatus(
        patch.envelopeStatus,
      );
    }

    // Per-segment violation indices for toolpath tinting
    // (§spec:work-envelope-protection).
    final violationsChanged =
        patch.violatingMotionIndices !=
        _currentConfiguration.violatingMotionIndices;
    if (violationsChanged) {
      _currentConfiguration = _currentConfiguration.withViolatingMotionIndices(
        patch.violatingMotionIndices,
      );
    }

    if (!_currentConfiguration.hasGCode) return;
    // The envelope status colors the job envelope wireframe.
    if (statusChanged) _updateJobEnvelopeCategory();
    // Violations tint toolpath vertices, which change color in place.
    if (violationsChanged) _recolorToolpath();
  }

  /// Holds the run's cursor and the program it executes, or lets them go
  /// when the run's progress clears. The progress is read from them
  /// ([toolpathProgress]).
  ///
  /// The toolpath's start-relative part stays at the position the run's
  /// owner says the run started from (§spec:pre-run-validation). With no
  /// start published it follows the machine position.
  void _onProgramExecutionChanged(ExecutionPatch patch) {
    _runPhase = patch.runPhase;
    // The owner holds one position per run, so a new instance is a new
    // start, and the scene's copy keeps its identity while the run lasts.
    final start = patch.runStartPosition;
    if (!identical(start, _runStartRead)) {
      _runStartRead = start;
      _followingStartBounds(
        () =>
            _currentConfiguration = _currentConfiguration.withRunStartPosition(
              start == null ? null : vm.Vector3(start.x, start.y, start.z),
            ),
      );
    }
    _followStart();

    // A run that stops short holds its cursor, so the operator sees where
    // it stopped.
    if (patch.cursor case final cursor?) {
      _runCursor = cursor;
      _runProgram = patch.program;
    } else if (patch.clearsProgress) {
      _runCursor = null;
      _runProgram = null;
    }
  }

  /// Tracks previous operational state for transition detection.
  bool _wasOperational = false;

  /// Tracks previous canJog availability for route dimming transitions.
  bool _hadCanJog = false;

  /// Handle lifecycle phase transitions and profile name changes.
  ///
  /// On entering operational: flush connection-dependent categories.
  /// On leaving operational: clear connection-dependent categories and
  /// machine limits so GPU assets don't linger.
  /// On canJog change: rebuild routes category with dimming state.
  /// On profile name change: rebuild machine category for envelope label.
  void _onLifecycleChanged(LifecyclePatch patch) {
    final isOperational = patch.isOperational;
    final canJog = patch.canJog;

    // Update machine name from the active profile
    final newMachineName = patch.machineName;
    final machineNameChanged =
        _currentConfiguration.machineName != newMachineName;
    if (machineNameChanged) {
      _currentConfiguration = _currentConfiguration.withMachineName(
        newMachineName,
      );
    }

    // Update route dimming: routes dim when operational but canJog unavailable.
    final shouldDim = isOperational && !canJog;
    if (_currentConfiguration.routesDimmed != shouldDim) {
      _currentConfiguration = _currentConfiguration.withRoutesDimmed(shouldDim);
    }

    if (isOperational && !_wasOperational) {
      // Entering operational — flush accumulated categories.
      // Re-evaluate machine configuration: config settings ($130-$132,
      // $110-$112) may have arrived during init before isOperational was
      // true, so _onMachineConfigurationChanged would have skipped them.
      _wasOperational = true;
      _hadCanJog = canJog;
      _currentConfiguration = _currentConfiguration.withOperational(true);
      _updateBackgroundCategory();
      _onMachineConfigurationChanged(patch.configuration);
      _updateMachineCategory();
      _composeRoutes();
      _updateWorkOriginCategory();
      _updateStaticCategory();
    } else if (!isOperational && _wasOperational) {
      // Leaving operational — clear connection-dependent categories
      _wasOperational = false;
      _hadCanJog = false;
      _updateMachineCategory();
      _composeRoutes();
      _updateWorkOriginCategory();
      _applyMachineLimits(machineLimits(null));
      // The idle model stands in again for the machine that left.
      _currentConfiguration = _currentConfiguration.withOperational(false);
      _updateBackgroundCategory();
    } else if (canJog != _hadCanJog && isOperational) {
      // canJog availability changed — update route line material alpha
      // in place. No entity lifecycle needed; only the visual dimming
      // state changes. Marker/billboard opacity is set at creation time
      // and stays until the next structural route rebuild.
      // Configuration already updated above (shouldDim block).
      _hadCanJog = canJog;
      _rendererPush.setCategoryOpacity(
        CncSceneDescription.routesCategoryName,
        CncLayoutConstants.routeOpacity(dimmed: shouldDim),
      );
    } else if (machineNameChanged && isOperational) {
      // Profile name changed while operational — update envelope label
      _updateMachineCategory();
    }
  }

  /// The structure the routes category was last composed from, or null
  /// before its first composition (§spec:memoized-derivations).
  _RouteStructure? _builtRoutes;

  /// Whether the route owner offers routes, as its state holds it now.
  bool get _routesLoaded => _snapshots.destinations != null;

  /// The routes drawn, keyed by [Destination.routeKey]. Only
  /// [_followCurrentRoutes] writes them.
  Map<String, ClearanceRoute> _routes = const {};

  /// The destinations their owner offers, read as the scene composes, so
  /// the scene holds no copy that outlives the offer (§spec:derived-state).
  List<Destination> get _destinations => _snapshots.destinations ?? const [];

  /// The route keys of the destinations offered, held with the list they
  /// were read from, or null before the first read
  /// (§spec:memoized-derivations).
  ({List<Destination> destinations, Set<String> keys})? _offeredRouteKeys;

  /// The [Destination.routeKey] of each destination offered. The owner
  /// holds one list while the destinations stand, so a status report reads
  /// the set built for it.
  Set<String> get _routeKeysOffered {
    final destinations = _destinations;
    final held = _offeredRouteKeys;
    if (held != null && identical(held.destinations, destinations)) {
      return held.keys;
    }
    final keys = {for (final destination in destinations) destination.routeKey};
    _offeredRouteKeys = (destinations: destinations, keys: keys);

    return keys;
  }

  /// Follows the route owner's state: the destinations it offers, or no
  /// routes at all.
  void _onRoutesChanged() {
    // Home-return travel ends at a machine destination.
    if (!_destinationListEquality.equals(
      _homeReturnDestinations,
      _destinations,
    )) {
      _updateHomeReturnCategory();
    }
    _followCurrentRoutes();
  }

  /// The route segments for the routes drawn and the destinations offered;
  /// none without either, or while the link is not operational.
  ///
  /// The lifecycle level is read from its owner as the scene composes, so
  /// the drawing does not depend on whether the routes or the lifecycle
  /// change arrived first.
  List<RouteSegmentData> _currentRouteSegments() =>
      _snapshots.isOperational &&
          _routesLoaded &&
          _routes.isNotEmpty &&
          _destinations.isNotEmpty
      ? _buildRouteSegments()
      : const [];

  /// The structure of the routes category composed now from [segments].
  _RouteStructure _routeStructure(List<RouteSegmentData> segments) => (
    operational: _snapshots.isOperational,
    loaded: _routesLoaded,
    routes: _routes,
    segments: segments,
    destinations: _destinations,
    hasMachinePosition: _currentConfiguration.hasMachinePosition,
    theme: _rendererPush.visualizerTheme,
  );

  /// Whether every fact [built] was composed from, apart from the routes
  /// and their segments, is the current one.
  ///
  /// It runs on every status report, so it compares in place and builds no
  /// key. The owner holds one destination list while the destinations
  /// stand, so the comparison usually ends at identity. The dimming is
  /// left out: a change of it sets the opacity of the category built.
  bool _routeFactsCurrent(_RouteStructure built) =>
      built.operational == _snapshots.isOperational &&
      built.loaded == _routesLoaded &&
      built.hasMachinePosition == _currentConfiguration.hasMachinePosition &&
      identical(built.theme, _rendererPush.visualizerTheme) &&
      _destinationListEquality.equals(built.destinations, _destinations);

  /// Whether [segments] hold the destination and slot of every segment of
  /// [drawn], in order, so they differ from them only in endpoints.
  static bool _sameSlots(
    List<RouteSegmentData> drawn,
    List<RouteSegmentData> segments,
  ) {
    if (drawn.length != segments.length) return false;
    for (var i = 0; i < drawn.length; i++) {
      if (drawn[i].segmentIndex != segments[i].segmentIndex ||
          drawn[i].destinationId != segments[i].destinationId) {
        return false;
      }
    }

    return true;
  }

  /// Push [category] as the routes category, composed from [segments]. A
  /// category that draws nothing pushes nothing while nothing is drawn.
  void _applyRoutesCategory(
    SceneCategory? category,
    List<RouteSegmentData> segments,
  ) {
    _builtRoutes = _routeStructure(segments);
    const name = CncSceneDescription.routesCategoryName;
    if (category == null && _rendererPush.category(name) == null) return;
    _applyCategory(name, category);
  }

  /// Apply route segments via full category update with entity lifecycle.
  ///
  /// The routes category, with its destination markers, draws only while
  /// the link is operational and the route owner offers routes.
  void _applyRouteSegments(List<RouteSegmentData> segments) {
    if (!_snapshots.isOperational || !_routesLoaded) {
      _applyRoutesCategory(null, segments);
      return;
    }
    final routeObjects = SceneComposer.createRoutePaths(
      _currentConfiguration,
      _labelText,
      destinations: _destinations,
    );

    final category = routeObjects.isNotEmpty || segments.isNotEmpty
        ? SceneCategory(
            name: 'routes',
            elements: [
              ...routeObjects,
              if (segments.isNotEmpty)
                SceneComposer.routeSegments(
                  segments,
                  dimmed: _currentConfiguration.routesDimmed,
                ),
            ],
          )
        : null;

    _applyRoutesCategory(category, segments);
  }

  /// Handle machine configuration changes for work envelope updates
  void _onMachineConfigurationChanged(MachineConfigurationPatch patch) {
    // The configuration describes the controller only while the link is
    // operational.
    final configuration = patch.isOperational ? patch.configuration : null;
    // A laser in place of a spindle has nothing that turns.
    _laserMode = configuration?.getBoolean(_laserModeSetting) ?? false;

    WorkEnvelope? workEnvelope;
    if (configuration != null) {
      try {
        workEnvelope = WorkEnvelope.fromConfiguration(configuration);
      } on Exception catch (e) {
        _log.warning('Failed to create work envelope from configuration: $e');
      }
    }

    _applyMachineLimits(machineLimits(configuration));
    updateWorkEnvelope(workEnvelope);
  }

  /// No feedrate or spindle encoding.
  static const MachineLimits noMachineLimits = (
    maxFeedRate: 0,
    maxSpindleSpeed: 0,
  );

  /// Returns the feedrate and spindle limits that [configuration] gives
  /// the toolpath's vertex colors, or [noMachineLimits] when there is no
  /// configuration.
  ///
  /// The feed limit is the dominant axis's max rate, and needs all three
  /// axis rates ($110–$112); they arrive one by one during the connection
  /// handshake, so a partial set gives no limits. Spindle max RPM ($30) is
  /// optional, and a machine without one has no spindle encoding.
  static MachineLimits machineLimits(MachineConfiguration? configuration) {
    final xRate = configuration?.xMaxRate;
    final yRate = configuration?.yMaxRate;
    final zRate = configuration?.zMaxRate;
    if (xRate == null || yRate == null || zRate == null) {
      return noMachineLimits;
    }

    return (
      maxFeedRate: [xRate, yRate, zRate].reduce((a, b) => a > b ? a : b),
      maxSpindleSpeed: configuration?.spindleMaxRpm ?? 0.0,
    );
  }

  /// The theme and machine limits every toolpath category is built in. A
  /// build reads them from the style it is handed, so this is the key
  /// component the built toolpath is compared by
  /// (§spec:memoized-derivations).
  ToolpathStyle _toolpathStyle = const ToolpathStyle();

  /// The theme and machine limits the toolpath is built in.
  @visibleForTesting
  ToolpathStyle get toolpathStyle => _toolpathStyle;

  /// Makes [limits] the ones the toolpath encodes, and recolors a loaded
  /// toolpath when they differ from the ones it was colored with.
  void _applyMachineLimits(MachineLimits limits) {
    final style = _toolpathStyle.withLimits(
      maxFeedRate: limits.maxFeedRate,
      maxSpindleSpeed: limits.maxSpindleSpeed,
    );
    if (style == _toolpathStyle) return;
    _toolpathStyle = style;

    // Feedrate and spindle encoding live in the vertex colors.
    if (_rendererPush.category(CncSceneDescription.gcodeCategoryName) != null) {
      _recolorToolpath();
    }
  }

  /// Rebuilds every drawn category in the renderer, so each label
  /// rasterizes again. The app calls it when the display's pixel ratio
  /// changes, which changes no label's layout but every label's texture.
  void redrawLabels() => _rendererPush.replay();

  /// Compose the scene in [theme] from now on (§spec:theming).
  ///
  /// The theme resolves the toolpath's per-vertex colors (violation,
  /// through-cut, feedrate, spindle) and line weights, and the text style
  /// every label is sized in. The renderer re-resolves the colors of what
  /// it draws, so a new theme rebuilds a loaded toolpath and every
  /// category that draws a label. The categories that hold a memo key it
  /// by the theme, so each composes again.
  ///
  /// The renderer gets the theme first, so the rebuilt categories' batch
  /// colors come from the same theme as their per-vertex colors.
  void setVisualizerTheme(CncSceneTheme theme) {
    if (identical(theme, _rendererPush.visualizerTheme)) return;
    _toolpathStyle = _toolpathStyle.withTheme(theme);
    _rendererPush.setVisualizerTheme(theme);
    if (_rendererPush.category(CncSceneDescription.gcodeCategoryName) != null) {
      _updateToolpathCategory();
      _updateMachineFrameToolpath();
      _updateSignatureToolpaths();
      _updateSpanningToolpath();
    }
    _updateStaticCategory();
    _updateMachineCategory();
    _updateBackgroundCategory();
    _composeRoutes();
    _updateWorkOriginCategory();
    if (_currentConfiguration.hasGCode) {
      _updateJobEnvelopeCategory();
      _updateHomeReturnCategory();
    }
  }

  /// Runs [change], then rebuilds the job envelope when the bounds test
  /// from the start ([SceneComposer.placedFromStart]) shows another
  /// finding, another status or another overage on an axis, or when the
  /// box placed from the start ([SceneComposer.jobEnvelopeBounds]) moved.
  /// A move that changes none of them rebuilds nothing.
  void _followingStartBounds(void Function() change) {
    final before = (_startBoundsFinding(), _jobEnvelopeBox());
    change();
    if (_currentConfiguration.hasGCode &&
        (_startBoundsFinding(), _jobEnvelopeBox()) != before) {
      _updateJobEnvelopeCategory();
    }
  }

  /// The job envelope's corners, by value, so two boxes compare equal when
  /// their corners do.
  (double, double, double, double, double, double)? _jobEnvelopeBox() =>
      switch (SceneComposer.jobEnvelopeBounds(_currentConfiguration)) {
        null => null,
        BoundingBox(:final minBounds, :final maxBounds) => (
          minBounds.x,
          minBounds.y,
          minBounds.z,
          maxBounds.x,
          maxBounds.y,
          maxBounds.z,
        ),
      };

  ({EnvelopeStatus status, double x, double y, double z})?
  _startBoundsFinding() =>
      switch (SceneComposer.placedFromStart(_currentConfiguration)) {
        null => null,
        final placed => (
          status: placed.status,
          x: placed.xOverage,
          y: placed.yOverage,
          z: placed.zOverage,
        ),
      };

  /// Handle machine coordinates changes for camera targeting and WPos tracking
  void _onMachineCoordinatesChanged(MachineCoordinatesPatch patch) =>
      _followingStartBounds(() => _applyMachineCoordinates(patch));

  void _applyMachineCoordinates(MachineCoordinatesPatch patch) {
    updateMachinePosition(patch.machinePosition);
    // The work offset places the program in machine space.
    updateWorkCoordinateOffset(patch.workCoordinateOffset);

    // Once both are applied, so a report redraws the callout once.
    _updateMachinePositionCalloutText();

    // Once the position, the work offset and the work coordinate system
    // are applied, so a report recomposes the routes and the work origin
    // once.
    _composeRoutes();
    _updateWorkOriginCategory();
  }

  /// Brings the drawn routes to the routes their owner holds now.
  ///
  /// This is the scene's one reader of [SceneSnapshots.currentRoutes]. It
  /// runs on the owner's state ([RoutesPatch]) and each time the owner
  /// builds its routes again ([RoutesRebuiltPatch]), which covers every
  /// input the routes read: the position, the destinations, the profile
  /// and the configuration (§spec:memoized-derivations).
  ///
  /// The owner builds no route while it knows no start point. An empty
  /// result leaves the routes drawn, so a state emitted then, such as a
  /// change of the drive refusal, does not clear the preview. The routes
  /// drawn are shown only for destinations still offered.
  ///
  /// The routes category then follows them through [_composeRoutes].
  void _followCurrentRoutes() {
    if (!_routesLoaded) {
      _routes = const {};
    } else {
      final latest = _snapshots.currentRoutes;
      if (latest.isNotEmpty) _routes = latest;
    }
    _composeRoutes();
  }

  /// Brings the routes category to the facts it is composed from: the
  /// scene's one compare-then-rebuild-or-move step.
  ///
  /// A category composed from the current facts and routes is left as it
  /// is, with no segment built. One whose structure differs is composed
  /// again. One of the same structure over routes the owner built again
  /// moves its segments to their new endpoints, with no entity lifecycle.
  void _composeRoutes() {
    final built = _builtRoutes;
    final factsCurrent = built != null && _routeFactsCurrent(built);
    // The owner builds a new map each time an input changes, so the same
    // map has the endpoints already drawn.
    if (factsCurrent && identical(built.routes, _routes)) return;

    final segments = _currentRouteSegments();
    if (!factsCurrent || !_sameSlots(built.segments, segments)) {
      // Full entity lifecycle: rebuilds the sphere and callout positions.
      _applyRouteSegments(segments);
    } else {
      if (segments.isNotEmpty) _moveRouteSegments(segments);
      _builtRoutes = _routeStructure(segments);
    }
  }

  /// Moves the built route segments to the endpoints of [segments], which
  /// keep the built count and order.
  void _moveRouteSegments(List<RouteSegmentData> segments) =>
      _rendererPush.updateLineEndpoints(
        CncSceneDescription.routesCategoryName,
        [for (final segment in segments) (segment.start, segment.end)],
      );

  /// The facts the work origin was last composed from, or null before its
  /// first composition (§spec:memoized-derivations).
  ({
    bool operational,
    vm.Vector3? workOffset,
    String? wcsLabel,
    CncSceneTheme? theme,
  })?
  _workOriginBuilt;

  /// Compose the work origin's marker and callout while the link is
  /// operational with a work offset, and remove them otherwise.
  ///
  /// It runs on every status report, so it composes again only when the
  /// lifecycle level, the work offset or the work coordinate system
  /// differs from what it was composed from. The scene takes a new work
  /// offset only when its value changes, so the offset compares by
  /// identity.
  void _updateWorkOriginCategory() {
    final operational = _snapshots.isOperational;
    final wco = _currentConfiguration.workCoordinateOffset;
    final wcsLabel = _snapshots.wcsLabel;
    final theme = _rendererPush.visualizerTheme;
    final built = _workOriginBuilt;
    if (built != null &&
        built.operational == operational &&
        identical(built.workOffset, wco) &&
        built.wcsLabel == wcsLabel &&
        identical(built.theme, theme)) {
      return;
    }
    _workOriginBuilt = (
      operational: operational,
      workOffset: wco,
      wcsLabel: wcsLabel,
      theme: theme,
    );

    const name = CncSceneDescription.workOriginCategoryName;
    if (!operational || wco == null) {
      if (_rendererPush.category(name) != null) _applyCategory(name, null);
      return;
    }
    final label =
        'WCO (${wcsLabel ?? 'WCS'}): '
        '${wco.x.toStringAsFixed(1)}, '
        '${wco.y.toStringAsFixed(1)}, '
        '${wco.z.toStringAsFixed(1)}';
    _applyCategory(
      name,
      SceneCategory(
        name: name,
        elements: SceneComposer.createWorkOriginMarker(
          wcoPosition: wco,
          wcsLabel: label,
          text: _labelText,
        ),
      ),
    );
  }

  /// Push a category to the backend and cache it for replay.
  void _applyCategory(String name, SceneCategory? category) =>
      _rendererPush.applyCategory(name, category);

  /// Build route segment endpoint data for persistent backend rendering.
  ///
  /// Iterates fixed slots: lift, liftBlend[], traverse, traverseBlend[],
  /// descend. Each slot maps to a RouteSegmentData with start/end pairs.
  /// The backend receives pure geometry — no domain roles.
  List<RouteSegmentData> _buildRouteSegments() {
    final segments = <RouteSegmentData>[];
    for (final entry in _routes.entries) {
      final destinationId = entry.key;
      final route = entry.value;

      // A route is drawn only to a destination still offered.
      if (!_routeKeysOffered.contains(destinationId)) continue;

      // Iterate all fixed slots in order
      var index = 0;
      void addSlot(Segment seg) {
        segments.add(
          RouteSegmentData(
            destinationId: destinationId,
            segmentIndex: index++,
            start: vm.Vector3(seg.start.x, seg.start.y, seg.start.z),
            end: vm.Vector3(seg.end.x, seg.end.y, seg.end.z),
          ),
        );
      }

      addSlot(route.lift);
      for (final seg in route.liftBlend) {
        addSlot(seg);
      }
      addSlot(route.traverse);
      for (final seg in route.traverseBlend) {
        addSlot(seg);
      }
      addSlot(route.descend);
    }

    return segments;
  }

  /// Rebuild every category the loaded program draws, and place it.
  void _updateGCodeCategory() {
    _applyProgramTranslation();
    _placeSignatures();
    _updateToolpathCategory();
    _updateMachineFrameToolpath();
    _updateSignatureToolpaths();
    _updateSpanningToolpath();
    _updateJobEnvelopeCategory();
    _updateHomeReturnCategory();
  }

  GCodePath? _framedProgram;
  ToolpathFrameSegments _framedSegments = .none;

  /// The loaded program's segments outside its work frame, sorted once per
  /// program, so a work-offset change rebuilds only the spanning segments.
  ToolpathFrameSegments get _toolpathFrames {
    final program = _currentConfiguration.hasGCode
        ? _currentConfiguration.gcodePath
        : null;
    if (!identical(program, _framedProgram)) {
      _framedProgram = program;
      _framedSegments = program == null
          ? .none
          : GCodeVisualizationService.frameSegments(program);
    }

    return _framedSegments;
  }

  /// Rebuild the toolpath's machine-frame segments, or with [recolor]
  /// rewrite only their colors.
  void _updateMachineFrameToolpath({bool recolor = false}) =>
      _applyFrameToolpath(CncSceneDescription.gcodeMachineCategoryName, [
        ...SceneComposer.createMachineFrameToolpath(
          _currentConfiguration,
          _toolpathFrames,
          style: _toolpathStyle,
        ),
        ...SceneComposer.createPointsOfInterest(
          _currentConfiguration,
          _labelText,
          signature: FrameSignature.machine,
        ),
      ], recolor: recolor);

  /// The names of the frame-signature categories drawn for the loaded
  /// program.
  final Set<String> _signatureCategories = {};

  /// Rebuild the toolpath of each frame signature other than the work and
  /// machine ones, or with [recolor] rewrite only their colors, and remove
  /// the categories of signatures the program no longer has. Each goes as
  /// its source, which the renderer builds off the UI isolate
  /// (§spec:off-isolate-geometry).
  void _updateSignatureToolpaths({bool recolor = false}) {
    final drawn = <String>{};
    for (final signature in _toolpathFrames.signatures.keys) {
      final toolpath = SceneComposer.toolpathSource(
        _currentConfiguration,
        style: _toolpathStyle,
        signature: signature,
      );
      if (toolpath == null) continue;
      final name = signature.categoryName;
      drawn.add(name);
      final category = _toolpathCategory(
        name,
        toolpath,
        SceneComposer.createPointsOfInterest(
          _currentConfiguration,
          _labelText,
          signature: signature,
        ),
      );
      if (recolor && _rendererPush.category(name) != null) {
        _rendererPush.recolorCategory(name, category);
      } else {
        _applyCategory(name, category);
      }
    }
    for (final name in _signatureCategories.difference(drawn)) {
      _applyCategory(name, null);
    }
    _signatureCategories
      ..clear()
      ..addAll(drawn);
  }

  /// Rebuild the toolpath's segments that span two frames, or with
  /// [recolor] rewrite only their colors. They are placed by the work
  /// offset and the start position, so a change of either rebuilds them.
  void _updateSpanningToolpath({bool recolor = false}) => _applyFrameToolpath(
    CncSceneDescription.gcodeSpanCategoryName,
    SceneComposer.createSpanningToolpath(
      _currentConfiguration,
      _toolpathFrames,
      style: _toolpathStyle,
    ),
    recolor: recolor,
  );

  /// Push [elements] as the category [name]. Skips the push when there is
  /// nothing to draw and nothing was drawn, so a program in one frame
  /// costs no further category.
  void _applyFrameToolpath(
    String name,
    List<SceneElement> elements, {
    required bool recolor,
  }) {
    final drawn = _rendererPush.category(name);
    if (elements.isEmpty) {
      if (drawn != null) _applyCategory(name, null);

      return;
    }
    final category = SceneCategory(name: name, elements: elements);
    if (recolor && drawn != null) {
      _rendererPush.recolorCategory(name, category);
    } else {
      _applyCategory(name, category);
    }
  }

  /// Move the program frame to the current work offset, taking every
  /// category built in it along (§spec:reference-frame-transforms). Moves
  /// geometry already built; nothing is rebuilt or uploaded again.
  void _applyProgramTranslation() => _placeFrame(
    CategoryFrame.program,
    SceneComposer.programTranslation(_currentConfiguration),
  );

  /// The start position the frame signatures were last placed from.
  vm.Vector3? _placedStart;

  /// Give each frame-signature category its translation, composed per axis
  /// from the work offset and the start position. Moves geometry already
  /// built; nothing is rebuilt or uploaded again.
  void _placeSignatures() {
    _placedStart = SceneComposer.startTranslation(_currentConfiguration);
    for (final signature in _toolpathFrames.signatures.keys) {
      _rendererPush.setCategoryTransform(
        signature.categoryName,
        vm.Matrix4.translation(
          SceneComposer.signatureTranslation(_currentConfiguration, signature),
        ),
      );
    }
  }

  /// Follow a move of the start position: move the frame-signature
  /// categories and rebuild the spanning segments with a start-relative
  /// end. During a run the start is held, so nothing moves
  /// (§spec:pre-run-validation). A program with no start-relative axis
  /// does nothing, so an all-absolute program costs nothing on a jog.
  void _followStart() {
    if (!_currentConfiguration.hasGCode) return;
    final frames = _toolpathFrames;
    final placedByStart =
        frames.spansStart ||
        frames.signatures.keys.any((signature) => signature.hasStartRelative);
    if (!placedByStart) return;
    final start = SceneComposer.startTranslation(_currentConfiguration);
    if (start == _placedStart) return;
    _placeSignatures();
    if (frames.spansStart) _updateSpanningToolpath();
    // A home return's travel leaves from a point the start may place.
    _updateHomeReturnCategory();
  }

  /// Give every category built in [frame] the transform that places the
  /// frame's origin at [origin] in machine space.
  void _placeFrame(CategoryFrame frame, vm.Vector3 origin) {
    final transform = vm.Matrix4.translation(origin);
    for (final name in CncSceneDescription.categoriesIn(frame)) {
      _rendererPush.setCategoryTransform(name, transform);
    }
  }

  /// grblHAL's laser mode setting: on, the spindle output drives a laser.
  static const _laserModeSetting = 32;

  /// Opacity of a streak's head at no strength; full strength draws it
  /// opaque.
  static const _streakMinOpacity = 0.35;

  /// The steps a streak's fade and the strength's brightness quantize to:
  /// a streak rebuilds when it crosses one, rather than every frame.
  static const _streakFadeSteps = 3;
  static const _streakBrightnessSteps = 4;

  /// The spindle as the controller last reported it.
  SpindleActivity _spindleActivity = SpindleActivity.unknown;

  /// The streaks' strength and direction from frame to frame.
  final SpindleArcMotion _spindleArcMotion = SpindleArcMotion();

  /// The streaks that come and go about the tool.
  final SpindleStreakField _spindleStreaks = SpindleStreakField.forSpan(
    SceneComposer.spindleStreakSpan.high - SceneComposer.spindleStreakSpan.low,
  );

  /// Whether the controller runs in laser mode.
  bool _laserMode = false;

  /// The frame time the streaks last moved at.
  Duration? _spindleArcFrame;

  /// The streaks' strength from which the tool draws spinning
  /// (§spec:tool-activity-glyphs "Spinning tool").
  static const _spinningStrength = 0.5;

  /// Whether the tool should draw spinning, and whether its category was
  /// last built spinning.
  bool _toolSpinning = false;
  bool? _toolDrawnSpinning;

  /// Whether status reports are overdue, and whether the tool category was
  /// last built to show it.
  bool _reportsOverdue = false;
  bool? _toolDrawnOverdue;

  /// What each slot's category was last built from, by slot.
  final Map<int, ({int id, int fade, int brightness, bool clockwise})>
  _builtStreaks = {};

  /// Moves the spindle's rotation streaks to the frame at [elapsed]
  /// (§spec:tool-activity-glyphs). Eases their strength, lets streaks come
  /// and go, rebuilds a slot when its streak is born or crosses a fade
  /// step, and lifts and turns each slot with its own transform at the
  /// machine position.
  void _advanceSpindleArcs(Duration elapsed) {
    final last = _spindleArcFrame;
    _spindleArcFrame = elapsed;
    final step = last == null || elapsed < last
        ? Duration.zero
        : elapsed - last;
    _spindleArcMotion.advance(step, _spindleActivity);
    final clockwise = _spindleArcMotion.clockwise;
    final strength = _spindleArcMotion.strength;
    _spindleStreaks.advance(step, strength: strength, clockwise: clockwise);

    final spinning = strength >= _spinningStrength && !_laserMode;
    if (spinning != _toolSpinning) {
      _toolSpinning = spinning;
      _updateToolCategory();
    }

    final position = _currentConfiguration.machinePosition;
    final shown =
        position != null &&
        !_laserMode &&
        _rendererPush.category(CncSceneDescription.toolCategoryName) != null;
    final live = shown
        ? {for (final streak in _spindleStreaks.streaks) streak.slot: streak}
        : const <int, SpindleStreak>{};

    for (final slot in [..._builtStreaks.keys]) {
      if (!live.containsKey(slot)) {
        _builtStreaks.remove(slot);
        _applyCategory(
          CncSceneDescription.spindleStreakCategoryName(slot),
          null,
        );
      }
    }
    if (!shown) return;

    final span = SceneComposer.spindleStreakSpan;
    final brightness = (strength * _streakBrightnessSteps).ceil();
    for (final MapEntry(key: slot, value: streak) in live.entries) {
      final name = CncSceneDescription.spindleStreakCategoryName(slot);
      final z = span.low + (span.high - span.low) * streak.height;
      final fade = (streak.presence * _streakFadeSteps).ceil();
      final built = (
        id: streak.id,
        fade: fade,
        brightness: brightness,
        clockwise: clockwise,
      );
      if (_builtStreaks[slot] != built) {
        _builtStreaks[slot] = built;
        _applyCategory(
          name,
          fade == 0
              ? null
              : SceneCategory(
                  name: name,
                  // The arc orbits the tool, so it draws in the tool's
                  // order: last from above, first from below.
                  standsAboveOrigin: true,
                  elements: SceneComposer.createSpindleStreak(
                    radius: SceneComposer.spindleStreakRadiusAt(
                      z,
                      spread: streak.spread,
                    ),
                    sweep: streak.sweep * strength,
                    opacity:
                        (_streakMinOpacity +
                            (1 - _streakMinOpacity) *
                                brightness /
                                _streakBrightnessSteps) *
                        fade /
                        _streakFadeSteps,
                    clockwise: clockwise,
                  ),
                ),
        );
      }
      _rendererPush.setCategoryTransform(
        name,
        vm.Matrix4.translation(position + vm.Vector3(0, 0, z))
          ..rotateZ(streak.angle),
      );
    }
  }

  /// The toolpath and points of interest, in program coordinates, or null
  /// when no program is loaded. The toolpath goes as its source: the
  /// renderer derives and packs it off the UI isolate
  /// (§spec:off-isolate-geometry).
  SceneCategory? _composeToolpathCategory() {
    final toolpath = SceneComposer.toolpathSource(
      _currentConfiguration,
      style: _toolpathStyle,
    );
    if (toolpath == null) return null;

    return _toolpathCategory(
      CncSceneDescription.gcodeCategoryName,
      toolpath,
      SceneComposer.createPointsOfInterest(_currentConfiguration, _labelText),
    );
  }

  /// The toolpath category [name], which draws [toolpath] and its
  /// [pointsOfInterest]. The toolpath goes as one of its elements, which
  /// the renderer builds off the UI isolate.
  static SceneCategory _toolpathCategory(
    String name,
    ToolpathSource toolpath,
    Iterable<SceneElement> pointsOfInterest,
  ) => SceneCategory(name: name, elements: [toolpath, ...pointsOfInterest]);

  void _updateToolpathCategory() => _applyCategory(
    CncSceneDescription.gcodeCategoryName,
    _composeToolpathCategory(),
  );

  /// Rewrite the toolpath's vertex colors in place. The colors encode
  /// violations, feedrate, and spindle state; the geometry is unchanged.
  ///
  /// The points of interest depend only on the program, so a category
  /// built from the same program keeps its elements and takes the new
  /// toolpath source.
  void _recolorToolpath() {
    final toolpath = SceneComposer.toolpathSource(
      _currentConfiguration,
      style: _toolpathStyle,
    );
    if (toolpath == null) return;
    _updateMachineFrameToolpath(recolor: true);
    _updateSignatureToolpaths(recolor: true);
    _updateSpanningToolpath(recolor: true);
    final built = _rendererPush.category(CncSceneDescription.gcodeCategoryName);
    final pointsOfInterest =
        built != null && identical(built.toolpath?.program, toolpath.program)
        ? built.elements.where((element) => element is! ToolpathSource)
        : SceneComposer.createPointsOfInterest(
            _currentConfiguration,
            _labelText,
          );
    _rendererPush.recolorCategory(
      CncSceneDescription.gcodeCategoryName,
      _toolpathCategory(
        CncSceneDescription.gcodeCategoryName,
        toolpath,
        pointsOfInterest,
      ),
    );
  }

  /// Rebuild the job envelope wireframe and label, in program coordinates.
  void _updateJobEnvelopeCategory() {
    final elements = [
      ...SceneComposer.createJobEnvelope(_currentConfiguration),
      ...SceneComposer.createJobEnvelopeLabel(
        _currentConfiguration,
        _labelText,
      ),
    ];
    _applyCategory(
      CncSceneDescription.jobEnvelopeCategoryName,
      elements.isEmpty
          ? null
          : SceneCategory(
              name: CncSceneDescription.jobEnvelopeCategoryName,
              elements: elements,
            ),
    );
  }

  /// The destinations the home-return travel was last composed with.
  List<Destination> _homeReturnDestinations = const [];

  /// Rebuild the travel of the program's home returns, which depends on
  /// the work offset and the destinations offered. Skips the push when
  /// there is none now and none was drawn.
  void _updateHomeReturnCategory() {
    _homeReturnDestinations = _destinations;
    final elements = SceneComposer.createHomeReturnTravel(
      _currentConfiguration,
      _labelText,
      destinations: _homeReturnDestinations,
    );
    if (elements.isEmpty &&
        _rendererPush.category(CncSceneDescription.homeReturnCategoryName) ==
            null) {
      return;
    }
    _applyCategory(
      CncSceneDescription.homeReturnCategoryName,
      elements.isEmpty
          ? null
          : SceneCategory(
              name: CncSceneDescription.homeReturnCategoryName,
              elements: elements,
            ),
    );
  }

  /// Update only the background category: the idle model and the
  /// annotations composed from its bounds.
  ///
  /// The model waits for its bounds to settle, so the category reaches the
  /// renderer once, with its annotations, and the renderer loads the model
  /// file once. While a new model's bounds are pending, the category on
  /// screen stays until they settle.
  void _updateBackgroundCategory() {
    final elements = SceneComposer.createDefaultBackgroundModel(
      _currentConfiguration,
    ).toList();
    final model = elements.whereType<ModelElement>().firstOrNull;
    final held = _modelBounds;
    if (model != null && held != null) {
      final result = held.request(_modelBoundsKey(model));
      if (result == null) return;
      elements.addAll(
        SceneComposer.createModelAnnotations(model, result.bounds, _labelText),
      );
    }
    final category = elements.isNotEmpty
        ? SceneCategory(name: 'background', elements: elements)
        : null;

    _applyCategory('background', category);
  }

  /// Update only the static category (world axes)
  void _updateStaticCategory() {
    final staticObjects = SceneComposer.createWorldAxes(
      _currentConfiguration,
      _labelText,
    );
    final category = SceneCategory(name: 'static', elements: staticObjects);

    _applyCategory('static', category);
  }

  /// Update the machine category, and the tool category beside it. Both
  /// describe the connected machine, so they draw only while the link is
  /// operational, as its owner holds the lifecycle when they compose
  /// (§spec:derived-state).
  void _updateMachineCategory() {
    _updateToolCategory();
    final machineObjects = _snapshots.isOperational
        ? [
            ...SceneComposer.createWorkEnvelope(_currentConfiguration),
            ...SceneComposer.createMachineGround(_currentConfiguration),
            ...SceneComposer.createWorkEnvelopeLabel(
              _currentConfiguration,
              _labelText,
            ),
            ...SceneComposer.createEffectiveEnvelope(_currentConfiguration),
          ]
        : const <SceneElement>[];
    final category = machineObjects.isNotEmpty
        ? SceneCategory(name: 'machine', elements: machineObjects)
        : null;

    _applyCategory('machine', category);
  }

  /// The theme the tool's callout was sized in (§spec:memoized-derivations).
  CncSceneTheme? _toolTheme;

  /// Build the tool, spindle nose and machine position callout while the
  /// link is operational with a machine position, and remove them
  /// otherwise. A category already built is kept while the theme it was
  /// sized in stands: the machine position moves it, and redraws the
  /// callout's text in place. It is built again, faded, while status
  /// reports are overdue, because the position it stands at is then the
  /// last known one.
  void _updateToolCategory() {
    const name = CncSceneDescription.toolCategoryName;
    final drawn = _rendererPush.category(name) != null;
    final shown =
        _snapshots.isOperational && _currentConfiguration.hasMachinePosition;
    final theme = _rendererPush.visualizerTheme;
    final current =
        identical(_toolTheme, theme) &&
        _toolDrawnSpinning == _toolSpinning &&
        _toolDrawnOverdue == _reportsOverdue;
    if (drawn == shown && (!drawn || current)) return;
    if (!shown) {
      _clearToolCategory();
      return;
    }
    _toolTheme = theme;
    _toolDrawnSpinning = _toolSpinning;
    _toolDrawnOverdue = _reportsOverdue;
    final elements = [
      ...SceneComposer.createMachinePositionIndicator(
        _currentConfiguration,
        spinning: _toolSpinning,
        overdue: _reportsOverdue,
      ),
      ...SceneComposer.createMachinePositionCallout(
        _currentConfiguration,
        _labelText,
        wcsLabel: currentWcsLabel,
        overdue: _reportsOverdue,
      ),
    ];
    _applyCategory(
      name,
      elements.isEmpty
          ? null
          // The tool stands over the work: its tip is the category's
          // origin, and the toolpath lies below it.
          : SceneCategory(
              name: name,
              elements: elements,
              standsAboveOrigin: true,
            ),
    );
  }

  /// Show the current machine and work positions in the machine position
  /// callout (§spec:live-label-textures).
  void _updateMachinePositionCalloutText() {
    final mPos = currentMachinePosition;
    if (mPos == null) return;
    final wco = _currentConfiguration.workCoordinateOffset;
    final wcsLabel = currentWcsLabel;
    final toolCategory = _rendererPush.category(
      CncSceneDescription.toolCategoryName,
    );
    if (identical(toolCategory, _calloutTextCategory) &&
        _vector3Equal(mPos, _calloutTextMachinePosition) &&
        _vector3Equal(wco, _calloutTextWorkOffset) &&
        wcsLabel == _calloutTextWcsLabel) {
      return;
    }
    _calloutTextCategory = toolCategory;
    _calloutTextMachinePosition = mPos.clone();
    _calloutTextWorkOffset = wco?.clone();
    _calloutTextWcsLabel = wcsLabel;
    _rendererPush.updateCalloutText(
      SceneComposer.machinePositionCalloutId,
      SceneComposer.machinePositionCalloutText(
        mPos,
        workPosition: currentWorkPosition,
        wcsLabel: currentWcsLabel,
      ),
    );
  }

  // The inputs the machine-position callout text was last formatted from,
  // and the tool category it was formatted for. Status reports arrive at
  // up to 125 Hz while the machine stands still, so a report that changes
  // none of them formats nothing (§spec:frame-budget). A rebuilt or
  // removed tool category is another key, so no path has to clear the
  // memo (§spec:memoized-derivations).
  SceneCategory? _calloutTextCategory;
  vm.Vector3? _calloutTextMachinePosition;
  vm.Vector3? _calloutTextWorkOffset;
  String? _calloutTextWcsLabel;

  /// Remove the tool category, when it is drawn.
  void _clearToolCategory() {
    const name = CncSceneDescription.toolCategoryName;
    if (_rendererPush.category(name) != null) _applyCategory(name, null);
  }

  /// Takes [machinePosition] as the scene's machine position, or no
  /// position for null. Moves the tool there, builds or removes it as the
  /// position arrives or is lost, and moves the toolpath placed from the
  /// start with it while no run holds the start
  /// (§spec:pre-run-validation).
  void updateMachinePosition(Point? machinePosition) {
    vm.Vector3? newPosition;
    if (machinePosition != null) {
      newPosition = vm.Vector3(
        machinePosition.x,
        machinePosition.y,
        machinePosition.z,
      );
    }

    _currentConfiguration = _currentConfiguration.withMachinePosition(
      newPosition,
    );

    // The tool is built about its tip, so the position is its transform.
    if (newPosition != null) _placeFrame(CategoryFrame.tool, newPosition);
    _updateToolCategory();
    _followStart();
  }

  /// Update the work envelope from machine configuration changes
  /// This method provides reactive updates when machine settings change
  void updateWorkEnvelope(WorkEnvelope? workEnvelope) {
    if (_currentConfiguration.workEnvelope != workEnvelope) {
      _followingStartBounds(
        () => _currentConfiguration = _currentConfiguration.withWorkEnvelope(
          workEnvelope,
        ),
      );
      // Rebuild machine category so work envelope scene objects are created
      _updateMachineCategory();
    }
  }

  /// Update the effective envelope (WCS-anchored available Z travel).
  ///
  /// Triggers a machine category rebuild so the effective envelope AABB
  /// renders alongside the work envelope.
  void updateEffectiveEnvelope(EffectiveEnvelope? effectiveEnvelope) {
    if (_currentConfiguration.effectiveEnvelope != effectiveEnvelope) {
      _currentConfiguration = _currentConfiguration.withEffectiveEnvelope(
        effectiveEnvelope,
      );
      _updateMachineCategory();
    }
  }

  /// Update the work coordinate offset from machine coordinate changes.
  ///
  /// When non-null, G-code is positioned relative to the active work origin
  /// and the job envelope renders in green. When null, G-code stays at
  /// machine origin and the job envelope renders in muted yellow.
  ///
  /// The program's geometry moves by one transform; only the job envelope,
  /// when its color changes, and the home-return travel are rebuilt
  /// (§spec:reference-frame-transforms).
  void updateWorkCoordinateOffset(vm.Vector3? workCoordinateOffset) {
    if (!_vector3Equal(
      _currentConfiguration.workCoordinateOffset,
      workCoordinateOffset,
    )) {
      final hadOffset = _currentConfiguration.hasWorkCoordinateOffset;
      _currentConfiguration = _currentConfiguration.withWorkCoordinateOffset(
        workCoordinateOffset,
      );
      if (_currentConfiguration.hasGCode) {
        _applyProgramTranslation();
        _placeSignatures();
        if (hadOffset != _currentConfiguration.hasWorkCoordinateOffset) {
          _updateJobEnvelopeCategory();
        }
        _updateSpanningToolpath();
        _updateHomeReturnCategory();
      }
    }
  }

  /// Update the clearance height offset from the active profile.
  ///
  /// When > 0, the work envelope is split into clearance (top, blue) and
  /// work (bottom, red) volumes. When 0, a single red cube is rendered.
  void _updateClearanceHeightOffset(double offset) {
    if (_currentConfiguration.clearanceHeightOffset != offset) {
      _currentConfiguration = _currentConfiguration.withClearanceHeightOffset(
        offset,
      );
      _updateMachineCategory();
    }
  }

  /// Side of the machine the operator works from, which the scene treats
  /// as its front.
  MachineFront get machineFront => _currentConfiguration.machineFront;

  /// Update the operator's side from the active profile.
  ///
  /// Rebuilds the background model, whose dimensions read from the front,
  /// and turns the camera's default views toward the operator
  /// (§spec:camera-front-bias).
  void _updateMachineFront(MachineFront front) {
    if (_currentConfiguration.machineFront == front) return;
    _currentConfiguration = _currentConfiguration.withMachineFront(front);
    _cameraDirectorService.setOperatorFront(front.axis.unitVector);
    _updateBackgroundCategory();
  }

  /// Handles G-code processor events.
  ///
  /// The scene draws a parse only while its key is the processor's current
  /// one (§spec:memoized-derivations). A parse started from other inputs
  /// supersedes the one drawn, and a result that a newer parse superseded
  /// is never drawn.
  void _onGCodeProcessingEvent(GCodeProcessingEvent event) {
    switch (event) {
      case GCodeProcessingCompleted(:final key, :final parsedData)
          when key == _gCodeProcessingService.currentParseKey:
        _showProgram(
          key,
          parsedData,
          JobEnvelope(
            bounds: parsedData.bounds,
            jobName: key.program.filename,
            totalOperations: parsedData.totalOperations,
          ),
        );
      case GCodeProcessingCompleted():
        break;
      // The parse of another program clears the one drawn. The controller's
      // copy of the program drawn is the same program, so the scene keeps
      // drawing it, and a run's cursor keeps its move, until the copy's
      // parse ends.
      case GCodeProcessingParsing(:final key)
          when _gCodeKey != null &&
              key != _gCodeKey &&
              !_isSameParse(key, _gCodeKey!):
        _showProgram(null, null, null);
      case GCodeProcessingCleared _:
        _showProgram(null, null, null);
      case final GCodeProcessingFailed failedEvent:
        _log.severe('G-code processing failed: ${failedEvent.error}');
        _showProgram(null, null, null);
      case GCodeProcessingStarted():
      case GCodeProcessingParsing():
        break;
    }
  }

  /// Whether [a] and [b] read the same program from the same modes, so
  /// they parse to the same path.
  static bool _isSameParse(GCodeParseKey a, GCodeParseKey b) =>
      a.startDistanceMode == b.startDistanceMode &&
      a.startUnits == b.startUnits &&
      a.program.isSameProgramAs(b.program);

  /// Draws [parsedData], the parse of [key], or no program when [key] is
  /// null.
  void _showProgram(
    GCodeParseKey? key,
    GCodePath? parsedData,
    JobEnvelope? jobEnvelope,
  ) {
    _gCodeKey = key;
    _currentConfiguration = _currentConfiguration
        .withGCode(parsedData, jobEnvelope, newProgram: _toolpathProgram(key))
        .withJobFileName(key?.program.filename);
    // A toolpath takes the progress cached when it is pushed, so the cache
    // reads the new program before its categories go out.
    prepareFrame();
    _updateGCodeCategory();
    _updateBackgroundCategory();
  }

  /// The program the parse of [key] read, which the renderer parses again
  /// off the UI isolate to build the toolpath (§spec:off-isolate-geometry).
  static ToolpathProgram? _toolpathProgram(GCodeParseKey? key) => switch (key) {
    null => null,
    GCodeParseKey(
      :final program,
      :final startDistanceMode,
      :final startUnits,
    ) =>
      ToolpathProgram(
        text: program.content,
        startDistanceMode: startDistanceMode,
        startUnits: startUnits,
      ),
  };

  /// Value-based equality for nullable Vector3 (Vector3 uses identity).
  static bool _vector3Equal(vm.Vector3? a, vm.Vector3? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;

    return a.x == b.x && a.y == b.y && a.z == b.z;
  }

  /// Dispose of resources
  void dispose() {
    _processorSubscription?.cancel();
    for (final input in _inputs) {
      input.dispose();
    }
  }
}

/// The facts a routes category is composed from, apart from its dimming:
/// whether the link is operational and the route owner offers routes, the
/// routes its segments were built from and the destination and slot of
/// each segment, the destinations marked, whether the machine position is
/// known, and the theme its labels were sized in. Two categories that differ only in the routes, with
/// the same slots, differ only in segment endpoints.
typedef _RouteStructure = ({
  bool operational,
  bool loaded,
  Map<String, ClearanceRoute> routes,
  List<RouteSegmentData> segments,
  List<Destination> destinations,
  bool hasMachinePosition,
  CncSceneTheme? theme,
});

/// A framing target held with the facts it was computed from
/// (§spec:memoized-derivations).
///
/// The machine position is compared by value, because every status report
/// carries a new one. The other facts are compared by identity, because
/// the scene takes a new instance of each only when its value changes, so
/// a status report that moves nothing compares equal without allocating.
/// The tool's [lookahead] is compared by identity too, because its own
/// memo returns the list it holds while its facts stand.
final class _HeldFramingTarget {
  _HeldFramingTarget(
    SceneConfiguration configuration,
    this._runPhase,
    this._boundsVersion,
    this.lookahead,
    this.target,
  ) : _operational = configuration.isOperational,
      _hasPosition = configuration.machinePosition != null,
      _x = configuration.machinePosition?.x ?? 0,
      _y = configuration.machinePosition?.y ?? 0,
      _z = configuration.machinePosition?.z ?? 0,
      _runStart = configuration.runStartPosition,
      _workOffset = configuration.workCoordinateOffset,
      _workEnvelope = configuration.workEnvelope,
      _program = configuration.gcodePath;

  final FramingTarget target;

  final bool _operational;
  final bool _hasPosition;
  final double _x;
  final double _y;
  final double _z;
  final vm.Vector3? _runStart;
  final vm.Vector3? _workOffset;
  final WorkEnvelope? _workEnvelope;
  final GCodePath? _program;
  final RunPhase _runPhase;
  final int _boundsVersion;

  /// Whether [target] was computed from the facts [configuration],
  /// [runPhase] and [boundsVersion] hold.
  bool readFrom(
    SceneConfiguration configuration,
    RunPhase runPhase,
    int boundsVersion,
  ) {
    final position = configuration.machinePosition;

    return configuration.isOperational == _operational &&
        (position == null
            ? !_hasPosition
            : _hasPosition &&
                  position.x == _x &&
                  position.y == _y &&
                  position.z == _z) &&
        identical(configuration.runStartPosition, _runStart) &&
        identical(configuration.workCoordinateOffset, _workOffset) &&
        identical(configuration.workEnvelope, _workEnvelope) &&
        identical(configuration.gcodePath, _program) &&
        runPhase == _runPhase &&
        boundsVersion == _boundsVersion;
  }

  /// The tool's lookahead [target] was computed with.
  final List<FramingWaypoint> lookahead;
}

/// The timed path ahead of the cursor held with the facts it was derived
/// from (§spec:memoized-derivations): the parse drawn, the run's program
/// and its run time profile, the cursor's move, and the feed and rapid
/// overrides.
///
/// The parse, the program and the profile are compared by identity,
/// because their owners make a new instance only on a change. The cursor's
/// move and the overrides are compared by value.
final class _HeldTimedPath {
  _HeldTimedPath(
    this._path,
    this._program,
    this._profile,
    this._motionIndex,
    this._feedOverride,
    this._rapidOverride,
    this.timedPath,
  );

  final GCodePath _path;
  final GCodeFile _program;
  final ExecutionTimeProfile _profile;
  final int _motionIndex;
  final int _feedOverride;
  final int _rapidOverride;

  /// The timed path derived from the facts above.
  final TimedPathAhead? timedPath;

  /// Whether [timedPath] was derived from these facts.
  bool readFrom(
    GCodePath path,
    GCodeFile program,
    ExecutionTimeProfile profile,
    int motionIndex,
    int feedOverride,
    int rapidOverride,
  ) =>
      identical(path, _path) &&
      identical(program, _program) &&
      identical(profile, _profile) &&
      motionIndex == _motionIndex &&
      feedOverride == _feedOverride &&
      rapidOverride == _rapidOverride;
}

/// The tool's lookahead held with the facts it was derived from
/// (§spec:memoized-derivations): the timed path ahead of the cursor, the
/// quanta spent in its active move, the work offset and the start
/// position.
///
/// The start position is compared by value, because with no run start
/// held it is the machine position, which every status report carries
/// anew. The timed path and the work offset are compared by identity,
/// because their owners make a new instance only on a change.
final class _HeldLookahead {
  _HeldLookahead(
    this._timedPath,
    this._elapsedQuanta,
    this._workOffset,
    vm.Vector3 start,
    this.lookahead,
  ) : _startX = start.x,
      _startY = start.y,
      _startZ = start.z;

  final TimedPathAhead _timedPath;
  final int _elapsedQuanta;

  // The program translation that places the lookahead derives from the
  // work offset, so the offset stands for it in the key.
  final vm.Vector3? _workOffset;
  final double _startX;
  final double _startY;
  final double _startZ;

  /// The lookahead derived from the facts above.
  final List<FramingWaypoint> lookahead;

  /// Whether [lookahead] was derived from these facts.
  bool readFrom(
    TimedPathAhead timedPath,
    int elapsedQuanta,
    vm.Vector3? workOffset,
    vm.Vector3 start,
  ) =>
      identical(timedPath, _timedPath) &&
      elapsedQuanta == _elapsedQuanta &&
      identical(workOffset, _workOffset) &&
      start.x == _startX &&
      start.y == _startY &&
      start.z == _startZ;
}
