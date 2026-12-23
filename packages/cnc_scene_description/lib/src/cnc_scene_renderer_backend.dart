import 'package:tech_vis_renderer/tech_vis_renderer.dart';

/// Renderer backend for the CNC scene: the [SceneRenderer] the scene
/// pushes its categories to.
///
/// It reports nothing about the scene's content. The scene reads the idle
/// model's bounds from its file (§spec:renderer-interface,
/// §spec:model-bounds).
abstract class CncSceneRendererBackend implements SceneRenderer {}
