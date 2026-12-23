import 'dart:convert';

import 'fusion_tool_library.dart';
import 'tool_definition.dart';

/// Bundled default tool library for testing and fallback use.
///
/// Contains a small set of common hobbyist CNC tools in Autodesk Fusion
/// tool library v2 JSON format. The JSON is embedded as a string constant
/// so it works in all Dart contexts (Flutter, CLI, tests) without file I/O.
class DefaultTools {
  DefaultTools._();

  /// The default tool library as a Fusion v2 JSON string.
  ///
  /// This can be written to a file for import into Fusion 360 or other
  /// CAM software that supports the Fusion tool library format.
  static const String fusionJson = _json;

  /// Parsed [ToolDefinition] list from the default library, the first
  /// being the default tool.
  ///
  /// Lazily parsed on first access. All lengths are in mm.
  static List<ToolDefinition> get definitions =>
      _definitions ??= List.unmodifiable(entries.map((entry) => entry.tool));

  /// The default library's entries, each with its fixed `guid`.
  static List<ToolLibraryEntry> get entries => _entries ??=
      FusionToolLibrary.parse(jsonDecode(_json) as Map<String, dynamic>);

  /// The entry with [guid], or null when the library has none.
  static ToolLibraryEntry? byGuid(String guid) =>
      entries.where((entry) => entry.guid == guid).firstOrNull;

  static List<ToolDefinition>? _definitions;
  static List<ToolLibraryEntry>? _entries;
}

const String _json = '''
{
  "version": 2,
  "data": [
    {
      "description": "1/8in 2-flute flat end mill",
      "guid": "a72ed461-bbe2-4f9f-843a-484df6c3d18b",
      "type": "flat end mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.125,
        "OAL": 1.5,
        "LCF": 0.5,
        "SFDM": 0.125,
        "RE": 0,
        "TA": 0,
        "NOF": 2,
        "shoulder-length": 0.5,
        "shoulder-diameter": 0.125
      }
    },
    {
      "description": "1/4in 2-flute flat end mill",
      "guid": "87ced4ef-fc14-4eff-a28f-46a5be489619",
      "type": "flat end mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.25,
        "OAL": 2.5,
        "LCF": 0.75,
        "SFDM": 0.25,
        "RE": 0,
        "TA": 0,
        "NOF": 2,
        "shoulder-length": 0.75,
        "shoulder-diameter": 0.25
      }
    },
    {
      "description": "1/4in 2-flute ball end mill",
      "guid": "9e8b6bac-1bd7-4106-a1c4-87cf1b0843cf",
      "type": "ball end mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.25,
        "OAL": 2.5,
        "LCF": 0.75,
        "SFDM": 0.25,
        "RE": 0.125,
        "TA": 0,
        "NOF": 2,
        "shoulder-length": 0.75,
        "shoulder-diameter": 0.25
      }
    },
    {
      "description": "60-degree V-carve bit, 1/4in shank",
      "guid": "d8e3eaf1-c95e-4f69-9a57-2ad5f814a26b",
      "type": "chamfer mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.5,
        "OAL": 2.0,
        "LCF": 0.625,
        "SFDM": 0.25,
        "RE": 0,
        "TA": 0,
        "SIG": 60,
        "NOF": 2,
        "tip-diameter": 0,
        "shoulder-length": 0.625,
        "shoulder-diameter": 0.25
      }
    },
    {
      "description": "90-degree V-carve bit, 1/4in shank",
      "guid": "fe9d3401-c9a5-42ed-a29d-5a1293088a97",
      "type": "chamfer mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.5,
        "OAL": 2.0,
        "LCF": 0.5,
        "SFDM": 0.25,
        "RE": 0,
        "TA": 0,
        "SIG": 90,
        "NOF": 2,
        "tip-diameter": 0,
        "shoulder-length": 0.5,
        "shoulder-diameter": 0.25
      }
    },
    {
      "description": "1/16in 2-flute flat end mill, 1/8in shank",
      "guid": "a41acf3c-6fd4-45da-8702-532b7045d48f",
      "type": "flat end mill",
      "unit": "inches",
      "geometry": {
        "DC": 0.0625,
        "OAL": 1.5,
        "LCF": 0.1875,
        "SFDM": 0.125,
        "RE": 0,
        "TA": 0,
        "NOF": 2,
        "shoulder-length": 0.1875,
        "shoulder-diameter": 0.0625
      }
    }
  ]
}
''';
