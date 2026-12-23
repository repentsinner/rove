import 'dart:ui' show Color;

import 'package:tech_vis_renderer/tech_vis_renderer.dart' show SceneColor;
import 'package:tech_vis_thermion/tech_vis_thermion.dart' show linearRgbOf;

/// Convert a Flutter [Color] (sRGB) to linear RGB channel values.
///
/// Returns `(linearR, linearG, linearB)`. Alpha is **not** converted
/// because the sRGB transfer function applies only to RGB channels —
/// alpha is always linear in both colour spaces.
(double r, double g, double b) colorToLinearRgb(Color color) =>
    linearRgbOf(SceneColor(color.r, color.g, color.b, color.a));

/// Returns [color], an sRGB scene color, as a Flutter [Color].
Color flutterColorOf(SceneColor color) =>
    Color.from(alpha: color.a, red: color.r, green: color.g, blue: color.b);
