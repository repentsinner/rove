import 'package:tech_vis_renderer/tech_vis_renderer.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import 'toolpath_source.dart';

/// The coordinate frame a category's geometry is built in.
enum CategoryFrame {
  /// Machine coordinates, the renderer's world space.
  machine,

  /// Program coordinates, the frame the G-code is written in. The work
  /// offset places it in machine space.
  program,

  /// Program coordinates with each axis in the frame a [FrameSignature]
  /// names. A translation composed per axis from those frames places it in
  /// machine space.
  signature,

  /// Tool coordinates, with the tool tip at the origin. The machine
  /// position places it in machine space.
  tool,
}

/// CNC scene description: the categories the scene composes, by name
/// (gcode, job envelope, home return, machine, routes).
class CncSceneDescription {
  /// The frame each category is built in. Every category the description
  /// names is listed, so a new one declares its frame here.
  static const _frames = {
    staticCategoryName: CategoryFrame.machine,
    gcodeCategoryName: CategoryFrame.program,
    gcodeMachineCategoryName: CategoryFrame.machine,
    gcodeSpanCategoryName: CategoryFrame.machine,
    jobEnvelopeCategoryName: CategoryFrame.program,
    homeReturnCategoryName: CategoryFrame.machine,
    machineCategoryName: CategoryFrame.machine,
    routesCategoryName: CategoryFrame.machine,
    workOriginCategoryName: CategoryFrame.machine,
    backgroundCategoryName: CategoryFrame.machine,
    toolCategoryName: CategoryFrame.tool,
  };

  /// The names of the categories built in [frame], which one transform
  /// places in machine space.
  static List<String> categoriesIn(CategoryFrame frame) => [
    for (final MapEntry(key: name, value: built) in _frames.entries)
      if (built == frame) name,
  ];

  /// The frame the category named [categoryName] is built in.
  ///
  /// Asserts that the description names the category: a category with no
  /// declared frame would otherwise render in machine coordinates even if
  /// it were built in program coordinates.
  static CategoryFrame frameOf(String categoryName) {
    if (categoryName.startsWith(signatureCategoryPrefix)) {
      return CategoryFrame.signature;
    }
    if (categoryName.startsWith(spindleStreakCategoryPrefix)) {
      return CategoryFrame.tool;
    }
    final frame = _frames[categoryName];
    assert(frame != null, 'category "$categoryName" declares no frame');

    return frame ?? CategoryFrame.machine;
  }

  /// Name of the category holding the world axes, [staticCategory].
  static const staticCategoryName = 'static';

  /// Name of the category holding the work envelope and the machine
  /// position callout, [machineCategory].
  static const machineCategoryName = 'machine';

  /// Name of the category holding the named destinations and their routes,
  /// [routesCategory].
  static const routesCategoryName = 'routes';

  /// Name of the category holding the marker and callout of the active
  /// work origin, [workOriginCategory].
  static const workOriginCategoryName = 'workOrigin';

  /// Name of the category holding the idle model shown when no program is
  /// loaded, [backgroundCategory].
  static const backgroundCategoryName = 'background';

  /// Name of the category holding the tool and spindle nose that mark the
  /// machine position, [toolCategory].
  static const toolCategoryName = 'tool';

  /// Prefix of the categories holding the streaks that orbit the tool
  /// while the spindle turns (§spec:tool-activity-glyphs), one per slot, in
  /// [spindleStreakCategories]. Each is built in tool coordinates, and its
  /// own transform lifts it to its height and turns it about the tool axis,
  /// so it is not placed with the tool frame.
  static const spindleStreakCategoryPrefix = 'spindleStreak:';

  /// Name of the category holding the streak in [slot].
  static String spindleStreakCategoryName(int slot) =>
      '$spindleStreakCategoryPrefix$slot';

  /// Name of the category holding the loaded program's toolpath and points
  /// of interest, [gcodeCategory].
  static const gcodeCategoryName = 'gcode';

  /// Name of the category holding the program's bounding box and label,
  /// [jobEnvelopeCategory].
  static const jobEnvelopeCategoryName = 'jobEnvelope';

  /// Name of the category holding the travel of the program's home
  /// returns, [homeReturnCategory].
  static const homeReturnCategoryName = 'homeReturn';

  /// Name of the category holding the toolpath's segments with both ends
  /// in machine coordinates, [gcodeMachineCategory].
  static const gcodeMachineCategoryName = 'gcodeMachine';

  /// The start of the name of each frame signature's toolpath category,
  /// [gcodeSignatureCategories]. [FrameSignature.categoryName] spells the
  /// rest.
  static const signatureCategoryPrefix = 'gcode:';

  /// Name of the category holding the toolpath's segments whose ends are
  /// in two frames, [gcodeSpanCategory].
  static const gcodeSpanCategoryName = 'gcodeSpan';

  final SceneCategory? staticCategory;
  final SceneCategory? gcodeCategory;
  final SceneCategory? machineCategory;

  /// The named destinations, their callouts, and the route segments to
  /// them as a [MovableSegmentsElement].
  final SceneCategory? routesCategory;

  /// The active work origin's marker and its callout, which names the work
  /// coordinate system and its offset. It draws while the link is
  /// operational with a work offset, whether or not routes are offered.
  final SceneCategory? workOriginCategory;
  final SceneCategory? backgroundCategory;

  /// The tool and spindle nose, in tool coordinates. The machine position
  /// places them, so a jog moves them without rebuilding them.
  final SceneCategory? toolCategory;

  /// The rotation streaks about the tool by category name, one per slot
  /// a streak holds; empty while the spindle rests.
  final Map<String, SceneCategory> spindleStreakCategories;

  /// The loaded program's bounding box and its label, in program
  /// coordinates like [gcodeCategory].
  final SceneCategory? jobEnvelopeCategory;

  /// The travel of the program's G28/G30 home returns to their
  /// destinations, in machine coordinates. The travel leaves the program
  /// and ends at a destination the controller reports, so it spans both
  /// frames and depends on the work offset and the destinations.
  final SceneCategory? homeReturnCategory;

  /// The toolpath's segments with both ends named by `G53`, in machine
  /// coordinates. No transform places them, so a work-offset change
  /// leaves them where they are.
  final SceneCategory? gcodeMachineCategory;

  /// The toolpath of each frame signature other than the work and machine
  /// ones, by category name. Each is placed by its signature's
  /// translation, so a jog or a work-offset change moves it without
  /// rebuilding it.
  final Map<String, SceneCategory> gcodeSignatureCategories;

  /// The toolpath's segments whose ends are in two frames, such as a
  /// `G53` park move from a work position. They are in machine
  /// coordinates and depend on the work offset, like
  /// [homeReturnCategory].
  final SceneCategory? gcodeSpanCategory;

  const CncSceneDescription({
    this.staticCategory,
    this.gcodeCategory,
    this.gcodeMachineCategory,
    this.gcodeSignatureCategories = const {},
    this.gcodeSpanCategory,
    this.jobEnvelopeCategory,
    this.homeReturnCategory,
    this.machineCategory,
    this.routesCategory,
    this.workOriginCategory,
    this.backgroundCategory,
    this.toolCategory,
    this.spindleStreakCategories = const {},
  });

  /// All categories (including nulls) for generic iteration.
  Iterable<MapEntry<String, SceneCategory?>> get allCategories sync* {
    yield MapEntry(staticCategoryName, staticCategory);
    yield MapEntry(gcodeCategoryName, gcodeCategory);
    yield MapEntry(gcodeMachineCategoryName, gcodeMachineCategory);
    yield* gcodeSignatureCategories.entries;
    yield MapEntry(gcodeSpanCategoryName, gcodeSpanCategory);
    yield MapEntry(jobEnvelopeCategoryName, jobEnvelopeCategory);
    yield MapEntry(homeReturnCategoryName, homeReturnCategory);
    yield MapEntry(machineCategoryName, machineCategory);
    yield MapEntry(routesCategoryName, routesCategory);
    yield MapEntry(workOriginCategoryName, workOriginCategory);
    yield MapEntry(backgroundCategoryName, backgroundCategory);
    yield MapEntry(toolCategoryName, toolCategory);
    yield* spindleStreakCategories.entries;
  }
}

/// The CNC content of a scene category that the renderer reads as neutral
/// elements.
extension CncCategoryContent on SceneCategory {
  /// The toolpath this category draws, held as one of its elements, or
  /// null when it draws none. A toolpath category of the program holds one
  /// (§spec:reference-frame-transforms).
  ToolpathSource? get toolpath =>
      elements.whereType<ToolpathSource>().firstOrNull;

  /// The route segments this category draws, held as one of its elements,
  /// or null when it draws none. Only the routes category holds them.
  MovableSegmentsElement? get routeSegments =>
      elements.whereType<MovableSegmentsElement>().firstOrNull;
}

/// Endpoint data for a single route segment, from which the scene builds
/// the routes category's movable segments and their endpoint updates.
///
/// Holds identity and geometry, and no domain knowledge such as roles,
/// traversal planes, or destination endpoints.
class RouteSegmentData {
  /// Destination ID this segment belongs to
  final String destinationId;

  /// Segment index within the route (0 = first segment from machine position)
  final int segmentIndex;

  /// Start point in CNC machine coordinates
  final vm.Vector3 start;

  /// End point in CNC machine coordinates
  final vm.Vector3 end;

  const RouteSegmentData({
    required this.destinationId,
    required this.segmentIndex,
    required this.start,
    required this.end,
  });
}
