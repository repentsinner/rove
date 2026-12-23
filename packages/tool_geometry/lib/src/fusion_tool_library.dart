import 'holder_definition.dart';
import 'tool_definition.dart';
import 'tool_type.dart';

/// One cutter from a Fusion tool library, with the holder it is set in.
class ToolLibraryEntry {
  /// The library's description of the cutter.
  final String description;

  /// The entry's Fusion `guid`, which survives renumbering; null when the
  /// entry has none.
  final String? guid;

  final ToolDefinition tool;

  /// The holder embedded in the cutter's entry; null when it has none.
  final HolderDefinition? holder;

  const ToolLibraryEntry({
    required this.description,
    required this.tool,
    this.guid,
    this.holder,
  });
}

/// One holder from a tool library or the built-in catalog.
class HolderLibraryEntry {
  /// The entry's description, such as `ER20 collet nut`.
  final String description;

  /// The entry's `guid`, by which a profile refers to it.
  final String guid;

  final HolderDefinition holder;

  const HolderLibraryEntry({
    required this.description,
    required this.guid,
    required this.holder,
  });
}

/// Reads Autodesk Fusion tool library JSON.
class FusionToolLibrary {
  FusionToolLibrary._();

  /// The cutters in a Fusion tool library document.
  ///
  /// A library's `data` array mixes cutters with standalone holder entries
  /// and cutter types this library does not draw; only the types in
  /// [ToolType] are kept. Each cutter's embedded `holder` is parsed in its
  /// own unit.
  static List<ToolLibraryEntry> parse(Map<String, dynamic> json) {
    final data = json['data'] as List<dynamic>? ?? const [];
    return List.unmodifiable([
      for (final item in data.whereType<Map<String, dynamic>>())
        if (ToolType.fromFusion(item['type'] as String? ?? '') != null)
          ToolLibraryEntry(
            description: item['description'] as String? ?? '',
            guid: item['guid'] as String?,
            tool: ToolDefinition.fromFusionJson(item),
            holder: HolderDefinition.fromFusionJson(
              item['holder'] as Map<String, dynamic>?,
            ),
          ),
    ]);
  }
}
