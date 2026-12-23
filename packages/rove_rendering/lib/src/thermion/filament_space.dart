import 'package:cnc_scene_description/cnc_scene_description.dart';
import 'package:tech_vis_thermion/tech_vis_thermion.dart';

/// The render boundary between CNC machine coordinates, the space
/// [cncConvention] declares, and Filament (§spec:coordinate-system).
final cncFilamentSpace = FilamentSpace(cncConvention);
