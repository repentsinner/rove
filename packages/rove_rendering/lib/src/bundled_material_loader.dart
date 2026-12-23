import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:tech_lines/tech_lines.dart' show assertFilamatCompatible;

/// Returns the bytes of the material asset [key] from the app's asset
/// bundle, the loader the composition root gives the renderer.
///
/// Throws a `FilamatVersionException` or `FilamatFormatException` for a
/// package this build's Filament cannot parse. Filament panics on such a
/// package, which would abort the render thread, so the check runs here,
/// where the error is catchable.
Future<Uint8List> loadBundledMaterial(String key) async {
  final data = await rootBundle.load(key);
  final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  assertFilamatCompatible(bytes, key);

  return bytes;
}
