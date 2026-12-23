# tool_geometry

Generates triangle mesh vertex data from parametric CNC tool definitions.
Consumes Autodesk Fusion tool library geometry and produces indexed vertex
buffers for 3D rendering.

## Features

- Parametric tool profiles for flat, ball, and bull nose end mills,
  chamfer mills (V-bits), and drills
- Lathe revolution to an indexed triangle mesh, with tunable radial and
  arc resolution, and hard edges wherever two surfaces meet
- Helical flutes from the flute count and cutting hand, fading out where
  the flute length ends
- Vertex and triangle budget estimates before generating geometry
- Tool holder geometry from stacked segments, and a cylindrical spindle
  nose
- Bundled default tools, and standard and mini ER collet nuts, both
  exportable as Fusion JSON
- Zero external dependencies

## Usage

```dart
import 'package:tool_geometry/tool_geometry.dart';

// A 6 mm flat end mill.
final tool = ToolDefinition(
  type: ToolType.flatEndMill,
  diameter: 6.0,
  overallLength: 50.0,
  fluteLength: 20.0,
  shankDiameter: 6.0,
);

final generator = ToolMeshGenerator();
final mesh = generator.generateTool(tool);

// Vertex data for GPU upload, in millimeters, tool tip at Z = 0.
final positions = mesh.positions; // Float32List [x,y,z, x,y,z, ...]
final normals = mesh.normals;     // Float32List [nx,ny,nz, ...]
final indices = mesh.indices;     // Uint16List, CCW triangles
```

To read a tool from a Fusion tool library, pass one entry of its `data`
array to `ToolDefinition.fromFusionJson`. Inch libraries convert to
millimeters at parse time.

## License

[BSD 3-Clause](LICENSE)
