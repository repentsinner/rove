import 'package:tech_vis_renderer/tech_vis_renderer.dart';

import 'semantic_types.dart';

/// CNC scene theme: the palette and line weights the scene is drawn with.
///
/// Every primitive in the CNC scene carries a [LineCategory] key (a
/// toolpath segment carries one inside its `ToolpathSegmentKey`), and the
/// theme resolves the key to a color and a line style. `tech_vis` holds no
/// palette.
abstract interface class CncSceneTheme implements SceneStyleResolver {}
