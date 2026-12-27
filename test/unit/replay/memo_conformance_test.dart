import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gcode_core/gcode_core.dart';
import 'package:rove_application/rove_application.dart';
import 'package:rove_application/src/services/execution_time_profile_builder.dart';
import 'package:rove_application/src/services/scene_composer.dart'
    show SceneComposer;
import 'package:rove_application/src/services/toolpath_progress.dart'
    show activeMotionIndexOf;
import 'package:rove_domain/rove_domain.dart';
import 'package:rove_presentation/rove_presentation.dart';
import 'package:rove_ui/rove_ui.dart';
import 'package:tech_vis_renderer/tech_vis_renderer.dart' show ModelElement;
import 'package:vector_math/vector_math_64.dart' as vm;

import '../../utils/recorded_sessions.dart';
import '../../utils/scripted_app.dart';

/// What a memo held at one step, and what a fresh computation over the
/// inputs its owners hold at that step gives.
typedef _Reading = ({Object? memo, Object? fresh});

/// The memos the shell's widgets hold, fed what the widgets read from the
/// app's owners. The composed app has no widget tree, so the test holds
/// them for the overlay (§spec:memoized-derivations, Scope).
class _PresentationMemos {
  final lineErrors = LineErrorIndex();
  final spans = GCodeSyntaxSpanCache();
}

/// A token theme for the span cache. The cache keys every entry by the
/// theme, so any theme exercises it.
final TokenTheme _tokenTheme = TokenTheme.fromJson([
  {
    'scope': 'keyword.control',
    'settings': {'foreground': '#C678DD'},
  },
  {
    'scope': 'variable.parameter',
    'settings': {'foreground': '#E06C75'},
  },
  {
    'scope': 'comment',
    'settings': {'foreground': '#5C6370', 'fontStyle': 'italic'},
  },
], defaultForeground: const Color(0xFFABB2BF));

const TextStyle _baseStyle = TextStyle(fontSize: 12);

/// The power-on modes a program starts in when it assumes none.
final ({DistanceMode distance, UnitMode units}) _powerOnModes = (
  distance: const GCodeModalState().distanceMode,
  units: const GCodeModalState().units,
);

/// The modal fields a program's start modes come from.
const Set<ModalField> _startModeFields = {
  ModalField.distanceMode,
  ModalField.units,
};

/// Text that compares two run time profiles by value.
String? _profileText(ExecutionTimeProfile? profile) => profile == null
    ? null
    : '${profile.totalTime} ${profile.cumulativeTimeAtLine.join(',')}';

MachineDefinition? _definition(ScriptedApp app) =>
    switch (app.getIt<MachineConfigurationCubit>().state) {
      MachineConfigurationUpdated(:final definition) => definition,
      _ => null,
    };

/// The run time profile built from scratch over [program], parsed in the
/// start modes the processor names for it, or in the power-on modes when
/// the processor holds another program.
ExecutionTimeProfile? _freshProfile(ScriptedApp app, GCodeFile? program) {
  if (program == null) return null;
  final key = app.getIt<GCodeProcessingService>().currentParseKey;
  final parser = key != null && key.program.isSameProgramAs(program)
      ? GCodeParser(
          startDistanceMode: key.startDistanceMode,
          startUnits: key.startUnits,
        )
      : GCodeParser();
  return buildExecutionTimeProfile(
    commands: parser.parseString(program.content).motionCommands,
    definition: _definition(app),
  );
}

/// The configuration that describes the controller on the open link, or
/// null while the link is closed or none has arrived.
MachineConfiguration? _linkConfiguration(ScriptedApp app) =>
    app.lifecycle.state.lifecycle.isLinkOpen
    ? app.getIt<MachineConfigurationCubit>().currentConfiguration
    : null;

/// The Stage 1 view a validation state shows: the envelope findings by
/// line, the classification, and the start modes it was checked in.
typedef _Stage1View = ({
  GCodeFile program,
  String lines,
  ToolpathEnvelopeClassification? classification,
  DistanceMode? distance,
  UnitMode? units,
});

_Stage1View? _shownStage1(PreRunValidationState state) => switch (state) {
  PreRunValidationCompleted(
    :final program,
    :final report,
    :final envelopeClassification,
    :final startDistanceMode,
    :final startUnits,
  ) =>
    (
      program: program,
      lines: report.errors
          .where((e) => e.stage == ValidationStage.envelope)
          .map((e) => e.lineIndex)
          .join(','),
      classification: envelopeClassification,
      distance: startDistanceMode,
      units: startUnits,
    ),
  _ => null,
};

/// The Stage 1 view computed from scratch over the owners' facts: the
/// program the processor holds, the start position, the work offset, and
/// the work envelope of the open link (§spec:pre-run-validation).
///
/// The run's owner publishes where the run began. The oracle keeps one
/// fact no owner holds as such: the view last computed with the machine
/// at rest. [observe] records it, so a test calls it after every step.
class _Stage1Oracle {
  /// The position the run that holds the link began at, as its owner
  /// publishes it, or null while no run holds the link.
  Point? _runStart;
  bool _runHoldsLink = false;

  /// The view last computed with the machine at rest, for the program it
  /// names. While the machine moves, a shape that reads its start is not
  /// checked again, so the verdict is this one.
  _Stage1View? _atRest;

  /// Whether a step's view from the start position differed from the view
  /// with no start, so the comparison exercised the start position.
  bool startMattered = false;

  /// Records the run's start position and the view at rest as [app]
  /// stands now.
  void observe(ScriptedApp app) {
    final holdsLink = app.execution.state.holdsLink;
    _runStart = holdsLink ? app.execution.runStartPosition : null;
    _runHoldsLink = holdsLink;
    final view = _compute(app);
    if (view != null && !_moving(app)) _atRest = view.view;
  }

  /// The Stage 1 view a fresh computation gives as [app] stands now.
  _Stage1View? fresh(ScriptedApp app) {
    final computed = _compute(app);
    if (computed == null) return null;
    final (:view, :dependsOnStart) = computed;
    final held = _atRest;
    if (dependsOnStart &&
        !_runHoldsLink &&
        _moving(app) &&
        held != null &&
        identical(held.program, view.program)) {
      return held;
    }
    return view;
  }

  static bool _moving(ScriptedApp app) =>
      !app.lifecycle.state.lifecycle.isAtRest;

  static Point? _machinePosition(ScriptedApp app) =>
      app.getIt<MachineCoordinatesCubit>().state.machinePosition;

  ({_Stage1View view, bool dependsOnStart})? _compute(ScriptedApp app) {
    final processor = app.getIt<GCodeProcessingService>();
    final program = processor.currentFile;
    if (program == null || !processor.hasValidFile) return null;
    final configuration = _linkConfiguration(app);
    final envelope = configuration == null
        ? null
        : WorkEnvelope.fromConfiguration(configuration);
    if (envelope == null) {
      return (
        view: (
          program: program,
          lines: '',
          classification: null,
          distance: null,
          units: null,
        ),
        dependsOnStart: false,
      );
    }
    // The recorded programs set their distance mode and units before their
    // first move, so they start in the power-on modes whatever the
    // controller reports.
    final modes = _powerOnModes;
    final path = GCodeParser(
      startDistanceMode: modes.distance,
      startUnits: modes.units,
    ).parseString(program.content);
    final wco = switch (app.getIt<MachineCoordinatesCubit>().state) {
      MachineCoordinatesUpdated(:final workCoordinateOffsets?) =>
        workCoordinateOffsets,
      _ => Point.xyz(0, 0, 0),
    };
    final dependsOnStart = path.dependsOnStartPosition;
    final start = !dependsOnStart ? null : _runStart ?? _machinePosition(app);

    _Stage1View viewFrom(Point? start) {
      final report = EnvelopeViolationChecker().check(
        path: path,
        envelope: envelope,
        wco: wco,
        startPosition: start,
      );
      return (
        program: program,
        lines: report.violations.map((v) => v.lineNumber - 1).join(','),
        classification: ToolpathEnvelopeClassification.placed(
          path: path,
          machineEnvelope: envelope,
          wco: wco,
          start: start,
        ),
        distance: modes.distance,
        units: modes.units,
      );
    }

    final view = viewFrom(start);
    if (start != null && view != viewFrom(null)) startMattered = true;
    return (view: view, dependsOnStart: dependsOnStart);
  }
}

/// The framing target computed from scratch over the owners' facts: the
/// lifecycle, the machine position and work offset, the configuration's
/// work envelope, the processor's program, the run phase, and the idle
/// model's bounds as the model's file records them (§spec:framing-target).
///
/// The job envelope of a program that reads its start is placed from the
/// position the run started at, as the run's owner publishes it.
class _FramingOracle {
  _FramingOracle(this._idleModelBounds);

  /// The idle model's bounds, read from its file before the replay.
  final BoundingBox? _idleModelBounds;

  Point? _runStart;

  /// Records the run's start position as [app] stands now.
  void observe(ScriptedApp app) => _runStart = app.execution.runStartPosition;

  static Point? _machinePosition(ScriptedApp app) =>
      switch (app.getIt<MachineCoordinatesCubit>().state) {
        MachineCoordinatesUpdated(:final machinePosition) => machinePosition,
        _ => null,
      };

  static vm.Vector3? _workOffset(ScriptedApp app) => switch (app
      .getIt<MachineCoordinatesCubit>()
      .state) {
    MachineCoordinatesUpdated(:final workCoordinateOffsets?) => vm.Vector3(
      workCoordinateOffsets.x,
      workCoordinateOffsets.y,
      workCoordinateOffsets.z,
    ),
    MachineCoordinatesUpdated(:final machinePosition?, :final workPosition?) =>
      vm.Vector3(
        machinePosition.x - workPosition.x,
        machinePosition.y - workPosition.y,
        machinePosition.z - workPosition.z,
      ),
    _ => null,
  };

  /// The framing target a fresh computation gives as [app] stands now,
  /// with the run's cursor [progress] recorded.
  FramingTarget fresh(ScriptedApp app, _ProgressOracle progress) {
    final operational = app.lifecycle.state.lifecycle.isOperational;
    final configuration = operational
        ? app.getIt<MachineConfigurationCubit>().currentConfiguration
        : null;
    WorkEnvelope? envelope;
    if (configuration != null) {
      try {
        envelope = WorkEnvelope.fromConfiguration(configuration);
      } on Exception {
        envelope = null;
      }
    }
    final position = _machinePosition(app);

    return framingTargetOf(
      operational: operational,
      machinePosition: position == null
          ? null
          : vm.Vector3(position.x, position.y, position.z),
      workEnvelope: envelope?.bounds,
      jobEnvelope: _job(app, position),
      runPhase: runPhaseOf(app.execution.state),
      idleModelBounds: _idleModelBounds,
      subjectLookahead: _lookahead(app, progress, position),
    );
  }

  /// The drawn program's path ahead of the run's cursor, placed as the
  /// toolpath is and timed by the run time profile its owner holds.
  List<FramingWaypoint> _lookahead(
    ScriptedApp app,
    _ProgressOracle progress,
    Point? position,
  ) {
    final processor = app.getIt<GCodeProcessingService>();
    final path = processor.hasValidFile ? processor.currentParsedData : null;
    final drawn = processor.currentParseKey?.program;
    final program = progress._program;
    final onDrawn = drawn == null || program == null || drawn == program;
    final offset = _workOffset(app) ?? vm.Vector3.zero();
    final start = _runStart ?? position;
    final cursor = onDrawn ? progress._cursor : null;
    final motionIndex = activeMotionIndexOf(cursor);
    if (path == null || cursor == null || motionIndex == null) {
      return const [];
    }
    final timedPath = _timedPathAhead(app, path, program, motionIndex);
    if (timedPath == null) return const [];
    // The tool's progress along the active move, as the toolpath shows it.
    final along = progress.fresh(app).cursor ?? 0;
    return subjectLookaheadOf(
      path: path,
      timedPath: timedPath,
      workOffset: offset,
      startPosition: start == null
          ? offset
          : vm.Vector3(start.x, start.y, start.z),
      elapsedQuanta: moveElapsedQuanta(
        timedPath: timedPath,
        fraction: along * cursor.totalMotionCommands - motionIndex,
      ),
    );
  }

  BoundingBox? _job(ScriptedApp app, Point? position) {
    final processor = app.getIt<GCodeProcessingService>();
    final path = processor.currentParsedData;
    if (!processor.hasValidFile || path == null) return null;
    final offset = _workOffset(app) ?? vm.Vector3.zero();
    final start = _runStart ?? position;
    if (!path.dependsOnStartPosition || start == null) {
      return BoundingBox(
        minBounds: path.bounds.minBounds + offset,
        maxBounds: path.bounds.maxBounds + offset,
      );
    }
    return ToolpathEnvelopeClassification.placedBounds(
      path,
      wco: Point.xyz(offset.x, offset.y, offset.z),
      start: start,
    );
  }
}

/// The toolpath's execution progress computed from scratch over the
/// owners' facts: the run's cursor, the program the processor holds, the
/// machine position and the work offset (§spec:derived-state).
///
/// A run that stops short shows the cursor it reached, which its state no
/// longer carries. [observe] records the last cursor and the run's program
/// until a state clears them, as the scene's execution input does.
class _ProgressOracle {
  ExecutionCursor? _cursor;
  GCodeFile? _program;
  Point? _runStart;

  /// Records the run's cursor and start position as [app] stands now.
  void observe(ScriptedApp app) {
    _runStart = app.execution.runStartPosition;
    final state = app.execution.state;
    final cursor = resolveExecutionCursor(state);
    if (cursor != null) {
      _cursor = cursor;
      _program = _runProgram(state);
    } else if (!state.keepsRun) {
      _cursor = null;
      _program = null;
    }
  }

  static GCodeFile? _runProgram(ProgramRunState state) => switch (state) {
    ProgramRunning(:final programFile) ||
    ProgramRunPaused(:final programFile) ||
    ProgramRunToolChange(:final programFile) ||
    ProgramRunAborting(:final programFile) => programFile,
    _ => null,
  };

  /// The progress a fresh computation gives as [app] stands now.
  ToolpathProgress fresh(ScriptedApp app) {
    final processor = app.getIt<GCodeProcessingService>();
    final drawn = processor.currentParseKey?.program;
    final program = _program;
    final onDrawn = drawn == null || program == null || drawn == program;
    final position = _FramingOracle._machinePosition(app);
    final cursor = onDrawn ? _cursor : null;
    final path = processor.hasValidFile ? processor.currentParsedData : null;
    final motionIndex = activeMotionIndexOf(cursor);
    // The window reads the path ahead only while the run is under way.
    final timedPath =
        path == null ||
            motionIndex == null ||
            !runUnderWay(runPhaseOf(app.execution.state))
        ? null
        : _timedPathAhead(app, path, program, motionIndex);
    return toolpathProgressOf(
      cursor: cursor,
      path: processor.currentParsedData,
      machinePosition: position == null
          ? null
          : vm.Vector3(position.x, position.y, position.z),
      workOffset: _FramingOracle._workOffset(app),
      // The scene places a start-relative move from the run's start, or
      // from the machine position with no run holding one.
      startPosition: switch (_runStart ?? position) {
        final start? => vm.Vector3(start.x, start.y, start.z),
        null => null,
      },
      timedPath: timedPath,
    );
  }
}

/// The program [path] ahead of the move at [motionIndex], timed by the
/// run time profile the owner holds for [program] at the overrides the
/// controller last reported, out to the longer of the camera's and the
/// lookahead window's horizons. Null while the profile is unknown.
TimedPathAhead? _timedPathAhead(
  ScriptedApp app,
  GCodePath path,
  GCodeFile? program,
  int motionIndex,
) {
  final profile = app.execution.timeProfileFor(program);
  if (profile == null) return null;
  final overrides = switch (app.getIt<MachinePerformanceCubit>().state) {
    MachinePerformanceUpdated(:final overrides) => overrides,
    _ => null,
  };
  return timedPathAheadOf(
    path: path,
    profile: profile,
    motionIndex: motionIndex,
    reach: subjectLookaheadSpan > toolpathLookaheadHorizon
        ? subjectLookaheadSpan
        : toolpathLookaheadHorizon,
    feedOverridePercent: overrides?.feedOverride ?? fullOverridePercent,
    rapidOverridePercent: overrides?.rapidsOverride ?? fullOverridePercent,
  );
}

/// A framing target as text to the micrometre. The scene places a job
/// envelope by taking the work offset off and putting it back, which can
/// move a corner by a rounding residue.
String _framingText(FramingTarget target) {
  String point(vm.Vector3? p) => p == null
      ? '-'
      : [
          p.x,
          p.y,
          p.z,
        ].map((v) => v.toStringAsFixed(_framingDecimals)).join(',');
  final region = target.region;
  final lookahead = [
    for (final waypoint in target.lookahead)
      '${point(waypoint.position)}@${waypoint.after.inMicroseconds}',
  ].join(' ');
  return 'region ${region == null ? '-' : '${point(region.minBounds)} '
                '${point(region.maxBounds)}'} subject ${point(target.subject)} '
      'lookahead $lookahead';
}

/// Decimal places of a millimetre the framing comparison reads.
const _framingDecimals = 3;

/// The idle model's bounds as its file records them, read through the
/// app's reader the way the scene reads them.
Future<BoundingBox?> _readIdleModelBounds(ScriptedApp app) {
  final model = SceneComposer.createDefaultBackgroundModel(
    const SceneConfiguration.empty(),
  ).whereType<ModelElement>().single;
  return app.getIt<ModelBoundsReader>().read(
    ModelBoundsKey(
      assetPath: model.assetPath,
      position: model.position,
      scale: model.scale,
    ),
  );
}

/// The routes a route management cubit built now over the app's owners
/// computes. It holds no memo yet, so it computes from scratch.
Map<String, ClearanceRoute> _freshRoutes(ScriptedApp app) {
  final cubit = RouteManagementCubit(
    machineCoordinatesCubit: app.getIt<MachineCoordinatesCubit>(),
    machineConfigurationCubit: app.getIt<MachineConfigurationCubit>(),
    profileRepository: app.getIt<ProfileRepository>(),
    fixtureTableCubit: app.getIt<FixtureTableCubit>(),
    systemLifecycleCubit: app.lifecycle,
    joggingBloc: app.jogging,
    routeBuilder: app.getIt<RouteBuilder>(),
    eventJournal: EventJournal(),
  );
  final routes = cubit.currentRoutes;
  // Closing waits on nothing the comparison reads.
  // ignore: discarded_futures
  cubit.close();
  return routes;
}

/// Each route segment's id, which names its destination and slot, in the
/// scene's routes category: the structure the scene keys its rebuild on.
String _sceneRouteStructure(SceneManager scene) => [
  ...?scene.sceneDescription.routesCategory?.routeSegments?.segments.map(
    (segment) => segment.id,
  ),
].join(',');

/// The route structure built from scratch over the route owner's current
/// routes, the destinations its state offers and the lifecycle's
/// operational level.
String _freshRouteStructure(ScriptedApp app) {
  final owner = app.getIt<RouteManagementCubit>();
  final routes = owner.state;
  if (!app.lifecycle.state.lifecycle.isOperational ||
      routes is! RouteManagementLoaded) {
    return '';
  }
  final ids = {for (final d in routes.destinations) d.routeKey};
  return [
    for (final MapEntry(key: id, value: route) in owner.currentRoutes.entries)
      if (ids.contains(id))
        for (
          var slot = 0;
          slot < 3 + route.liftBlend.length + route.traverseBlend.length;
          slot++
        )
          'route_${id}_seg_$slot',
  ].join(',');
}

/// The machine limits the scene's toolpath was colored with, or null while
/// no toolpath is drawn.
MachineLimits? _toolpathLimits(SceneManager scene) {
  final style = scene.sceneDescription.gcodeCategory?.toolpath?.style;
  if (style == null) return null;
  return (
    maxFeedRate: style.maxFeedRate,
    maxSpindleSpeed: style.maxSpindleSpeed,
  );
}

/// Each memo in the scope of §spec:memoized-derivations, by its owner and
/// derivation, read at one step. A reading of null means the memo holds no
/// result at that step to compare.
Map<String, _Reading? Function(ScriptedApp app)> _memos(
  _PresentationMemos presentation,
  _Stage1Oracle stage1,
  _FramingOracle framing,
  _ProgressOracle progress, {
  required MachineSystemInfoState Function() buildInfoForThisController,
}) => {
  'ProgramRunBloc run time profile of the selected program': (app) {
    final program = app.files.state.selectedFile;
    return (
      memo: _profileText(app.execution.timeProfileFor(program)),
      fresh: _profileText(_freshProfile(app, program)),
    );
  },
  // The run state carries no profile. The pane reads the owner's memo for
  // the program a run holds, or for the selection, so the figure shown is
  // checked where the operator reads it.
  _paneEstimate: (app) {
    final state = app.execution.state;
    final program = state is ProgramRunning
        ? state.programFile
        : app.files.state.selectedFile;
    return (
      memo: app.getIt<RunJobViewCubit>().state.estimatedTotalTime,
      fresh: _freshProfile(app, program)?.totalTime,
    );
  },
  // The file repository owns the selected program (§spec:derived-state).
  // The file state and the Run Job pane show its instance, the one the
  // start gate reads.
  'FileManagementBloc selected program': (app) {
    final held = app.getIt<FileRepository>().selectedFile;
    final shown = app.files.state.selectedFile;
    final pane = app.getIt<RunJobViewCubit>().state.selectedFile;
    if (held == null && shown == null && pane == null) return null;
    int? instance(GCodeFile? file) =>
        file == null ? null : identityHashCode(file);
    return (
      memo: [instance(shown), instance(pane)],
      fresh: [instance(held), instance(held)],
    );
  },
  _runProjection: (app) {
    final state = app.execution.state;
    // The run's state names no pacing, so the link says whether its
    // controller paces a run.
    final link = app.connection.state;
    if (state is! ProgramRunning ||
        link is! CncConnected ||
        link.backend.programPacing != ProgramPacing.controller) {
      return null;
    }
    // A run of a program the app holds no bytes for shows no lines.
    return (
      memo: state.programLines.join('\n'),
      fresh: state.programFile.content,
    );
  },
  'PreRunValidationCubit Stage 1 report': (app) {
    final shown = _shownStage1(app.getIt<PreRunValidationCubit>().state);
    if (shown == null) return null;
    return (memo: shown, fresh: stage1.fresh(app));
  },
  'PreRunValidationGate published verdict': (app) {
    final gate = app.getIt<PreRunValidationGate>();
    final validation = app.getIt<PreRunValidationCubit>().state;
    return (
      memo: (state: gate.state, program: gate.validatedProgram),
      fresh: (state: validation, program: validation.program),
    );
  },
  'GCodeOverlay line-error index': (app) {
    final validation = app.getIt<PreRunValidationCubit>().state;
    final report = validation is PreRunValidationCompleted
        ? validation.report
        : null;
    final shown = app.getIt<GCodeOverlayViewCubit>().state.program;
    return (
      memo: presentation.lineErrors.lookup(
        report: report,
        validated: validation.program,
        shown: shown,
      ),
      fresh: indexLineErrors(
        report: report,
        validated: validation.program,
        shown: shown,
      ),
    );
  },
  'GCodeSyntaxSpanCache syntax spans': (app) {
    final lines = app.getIt<GCodeOverlayViewCubit>().state.lines;
    final fresh = GCodeSyntaxSpanCache();
    List<String> spans(GCodeSyntaxSpanCache cache) => [
      for (final line in lines)
        cache.spans(line, _tokenTheme, _baseStyle).join('|'),
    ];
    return (memo: spans(presentation.spans), fresh: spans(fresh));
  },
  'RouteManagementCubit current clearance routes': (app) => (
    memo: app.getIt<RouteManagementCubit>().currentRoutes,
    fresh: _freshRoutes(app),
  ),
  'MachineSystemInfoCubit controller build info': (app) => (
    memo: app.getIt<MachineSystemInfoCubit>().state,
    fresh: app.lifecycle.state.lifecycle.isLinkOpen
        ? buildInfoForThisController()
        : const MachineSystemInfoInitial(),
  ),
  'SceneManager route structure': (app) => (
    memo: _sceneRouteStructure(app.getIt<SceneManager>()),
    fresh: _freshRouteStructure(app),
  ),
  'SceneManager framing target': (app) => (
    memo: _framingText(app.getIt<SceneManager>().framingTarget),
    fresh: _framingText(framing.fresh(app, progress)),
  ),
  'SceneManager toolpath execution progress': (app) {
    final held = app.getIt<SceneManager>().toolpathProgress;
    final expected = progress.fresh(app);
    // Before a run there is no progress on either side to compare.
    if (held == noToolpathProgress && expected == noToolpathProgress) {
      return null;
    }
    return (memo: held, fresh: expected);
  },
  'ZReferenceChainCubit effective envelope': (app) => (
    memo: app.getIt<ZReferenceChainCubit>().state.effectiveEnvelope,
    fresh: EffectiveEnvelope.derive(
      wcoZ: switch (app.getIt<MachineCoordinatesCubit>().state) {
        MachineCoordinatesUpdated(:final workCoordinateOffsets) =>
          workCoordinateOffsets?.z,
        _ => null,
      },
      configuration: _linkConfiguration(app),
    ),
  ),
  'SceneManager maximum feed rate and spindle speed': (app) {
    final held = _toolpathLimits(app.getIt<SceneManager>());
    if (held == null) return null;
    final configuration = app.lifecycle.state.lifecycle.isOperational
        ? app.getIt<MachineConfigurationCubit>().currentConfiguration
        : null;
    return (memo: held, fresh: SceneManager.machineLimits(configuration));
  },
};

const _runProjection =
    'ProgramExecutionUseCase controller-paced run projection';

const _paneEstimate =
    'ProgramRunBloc run time profile shown in the Run Job pane';

bool _same(Object? memo, Object? fresh) => switch ((memo, fresh)) {
  (final Map<Object?, Object?> a, final Map<Object?, Object?> b) => mapEquals(
    a,
    b,
  ),
  (final List<Object?> a, final List<Object?> b) => listEquals(a, b),
  _ => memo == fresh,
};

/// Whether [result] is a result worth comparing: something other than
/// the empty result a memo holds before its inputs arrive.
bool _isResult(Object? result) => switch (result) {
  null || MachineSystemInfoInitial() => false,
  String(:final isEmpty) ||
  Map(:final isEmpty) ||
  Iterable(:final isEmpty) => !isEmpty,
  _ => true,
};

/// Reads every memo at each step it is asked to check, and records where
/// a memo's result differs from a fresh computation.
class _Conformance {
  _Conformance(this._memos);

  final Map<String, _Reading? Function(ScriptedApp app)> _memos;

  /// Each divergence, naming the memo, the step, and both results.
  final List<String> diverged = [];

  /// The memos that held a result at some step, so a comparison of theirs
  /// was not of two empty results.
  final Set<String> compared = {};

  /// The memos this conformance reads.
  Iterable<String> get names => _memos.keys;

  /// Compares every memo with a fresh computation as [app] stands [step].
  void check(ScriptedApp app, String step) {
    for (final MapEntry(key: name, value: read) in _memos.entries) {
      final reading = read(app);
      if (reading == null) continue;
      if (_isResult(reading.memo)) compared.add(name);
      if (!_same(reading.memo, reading.fresh)) {
        diverged.add(
          '$name $step\n  memo:  ${reading.memo}\n  fresh: ${reading.fresh}',
        );
      }
    }
  }
}

/// The memos whose reader returns the memo's own result, by the name
/// [_memos] gives each. A memo returns the result it holds while its
/// inputs are equal, so a second read with nothing changed between gives
/// the same instance, and a new one means it computed again.
Map<String, Object? Function(ScriptedApp app)> _heldResults(
  _PresentationMemos presentation,
) => {
  'ProgramRunBloc run time profile of the selected program': (app) =>
      app.execution.timeProfileFor(app.files.state.selectedFile),
  'GCodeOverlay line-error index': (app) {
    final validation = app.getIt<PreRunValidationCubit>().state;
    return presentation.lineErrors.lookup(
      report: validation is PreRunValidationCompleted
          ? validation.report
          : null,
      validated: validation.program,
      shown: app.getIt<GCodeOverlayViewCubit>().state.program,
    );
  },
  'RouteManagementCubit current clearance routes': (app) =>
      app.getIt<RouteManagementCubit>().currentRoutes,
  'SceneManager toolpath execution progress': (app) =>
      app.getIt<SceneManager>().toolpathProgress,
};

/// Reads every memo in [heldResults] twice as [app] stands [step], and
/// returns each one that computed again on the second read.
List<String> _recomputed(
  Map<String, Object? Function(ScriptedApp app)> heldResults,
  ScriptedApp app,
  String step,
) => [
  for (final MapEntry(key: name, value: read) in heldResults.entries)
    if (!identical(read(app), read(app))) '$name $step',
];

/// Memos whose result stays empty through a recording, by session. The
/// recorded programs fit the envelope and draw no finding, so the overlay
/// has no line to mark. The LinuxCNC recording carries no machine
/// definition, so no axis rate gives a run time estimate. The controller
/// paces no run on grblHAL, so no run is projected there.
const Map<String, Set<String>> _emptyThroughout = {
  'grblhal_square': {'GCodeOverlay line-error index', _runProjection},
  'linuxcnc_square': {
    'GCodeOverlay line-error index',
    'ProgramRunBloc run time profile of the selected program',
    _paneEstimate,
  },
};

/// The recorded session whose program is drawn in G91, so its Stage 1
/// report reads the start position.
const _incrementalSession = 'grblhal_square';

/// @spec §spec:memoized-derivations — each recorded session replays
/// through the composed application with only the link scripted. After
/// every recorded message, after the link is cut there, and after the
/// reconnect, every memo in the spec's scope table equals a fresh
/// computation over the inputs its owners hold.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final session in recordedSessions) {
    group('the ${session.name} session', () {
      late Directory documents;
      late MachineSystemInfoState freshBuildInfo;
      BoundingBox? idleModelBounds;

      setUpAll(() async {
        documents = Directory.systemTemp.createTempSync('rove-memo-replay');
        final bench = await SessionBench.start(session, documents);
        try {
          idleModelBounds = await _readIdleModelBounds(bench.app);
          await bench.open();
          freshBuildInfo = bench.app.getIt<MachineSystemInfoCubit>().state;
        } finally {
          await bench.dispose();
        }
      });

      tearDownAll(() => documents.deleteSync(recursive: true));

      test('the clearance routes have one owner', () async {
        final bench = await SessionBench.start(session, documents);
        try {
          expect(
            bench.app.getIt<RouteManagementCubit>(),
            same(bench.app.getIt<RouteManagementCubit>()),
            reason:
                'the routes panel and the scene each read their own '
                'route management cubit, so each holds its own memo',
          );
        } finally {
          await bench.dispose();
        }
      });

      test('every memo matches a fresh computation after each recorded '
          'message', () async {
        final bench = await SessionBench.start(session, documents);
        final stage1 = _Stage1Oracle();
        final framing = _FramingOracle(idleModelBounds);
        final progress = _ProgressOracle();
        final conformance = _Conformance(
          _memos(
            _PresentationMemos(),
            stage1,
            framing,
            progress,
            buildInfoForThisController: () => freshBuildInfo,
          ),
        );
        void step(ScriptedApp app, String name) {
          stage1.observe(app);
          framing.observe(app);
          progress.observe(app);
          conformance.check(app, name);
        }

        try {
          expect(
            [
              for (final warning in analyzeImplicitState(
                bench.trace.program.split('\n'),
              ))
                if (_startModeFields.contains(warning.field)) warning.field,
            ],
            isEmpty,
            reason: 'the fresh Stage 1 report reads the power-on modes',
          );
          step(bench.app, 'before connecting');
          await bench.open();
          step(bench.app, 'after the opening');
          await bench.selectProgram();
          step(bench.app, 'after selecting the program');
          await bench.playThrough(
            bench.messages.length - 1,
            afterEach: (app, index) => step(app, 'after message ${index + 1}'),
          );
        } finally {
          await bench.dispose();
        }
        expect(
          conformance.diverged,
          isEmpty,
          reason: conformance.diverged.join('\n'),
        );
        expect(
          conformance.compared,
          conformance.names.toSet().difference(
            _emptyThroughout[session.name] ?? const {},
          ),
          reason: 'a memo that holds no result at any step is not checked',
        );
        final program = GCodeParser().parseString(bench.trace.program);
        if (session.name == _incrementalSession) {
          expect(program.dependsOnStartPosition, isTrue);
        }
        if (program.dependsOnStartPosition) {
          expect(
            stage1.startMattered,
            isTrue,
            reason:
                'the Stage 1 comparison of a program that reads its start '
                'compared a start position that changed the result',
          );
        }
      });

      test('every memo computes once across reads of equal inputs, after '
          'each recorded message', () async {
        final bench = await SessionBench.start(session, documents);
        final heldResults = _heldResults(_PresentationMemos());
        final recomputed = <String>[];
        void step(ScriptedApp app, String name) =>
            recomputed.addAll(_recomputed(heldResults, app, name));

        try {
          step(bench.app, 'before connecting');
          await bench.open();
          step(bench.app, 'after the opening');
          await bench.selectProgram();
          step(bench.app, 'after selecting the program');
          await bench.playThrough(
            bench.messages.length - 1,
            afterEach: (app, index) => step(app, 'after message ${index + 1}'),
          );
        } finally {
          await bench.dispose();
        }
        expect(recomputed, isEmpty, reason: recomputed.join('\n'));
      });

      final steps = session.messageCount;
      for (var step = 0; step < steps; step++) {
        test('every memo matches a fresh computation across a cut after '
            'message ${step + 1} of $steps and the reconnect', () async {
          final bench = await SessionBench.start(session, documents);
          final stage1 = _Stage1Oracle();
          final framing = _FramingOracle(idleModelBounds);
          final progress = _ProgressOracle();
          final conformance = _Conformance(
            _memos(
              _PresentationMemos(),
              stage1,
              framing,
              progress,
              buildInfoForThisController: () => freshBuildInfo,
            ),
          );
          void observe(ScriptedApp app) {
            stage1.observe(app);
            framing.observe(app);
            progress.observe(app);
          }

          void check(String name) {
            observe(bench.app);
            conformance.check(bench.app, name);
          }

          try {
            await bench.open();
            observe(bench.app);
            await bench.selectProgram();
            observe(bench.app);
            await bench.playThrough(step, afterEach: (app, _) => observe(app));
            check('after message ${step + 1}');
            bench.app.socket.cut();
            await bench.app.settle();
            check('after the cut at message ${step + 1}');
            await bench.open();
            check('after the reconnect at message ${step + 1}');
          } finally {
            await bench.dispose();
          }
          expect(
            conformance.diverged,
            isEmpty,
            reason: conformance.diverged.join('\n'),
          );
        });
      }
    });
  }
}
