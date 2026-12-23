# tool_geometry Specification

A pure Dart library that generates triangle mesh vertex data from CNC tool
and tool holder definitions. Consumes tool parameters (as found in Autodesk
Fusion tool library JSON) and produces indexed vertex buffers suitable for
3D rendering.

---

## Problem Statement §spec:tool-geometry-problem-statement

*Status: complete*

CNC sender applications need to visualize the cutting tool in the 3D
viewport. Tool geometry is defined parametrically (diameter, flute length,
corner radius, taper angle, etc.) in tool library files, not as mesh data.
No standalone library exists to convert these parametric definitions into
renderable triangle meshes.

The rendered tool and holder serve recognition, not machining. An operator
confirms from the viewport that the expected tool is in the spindle and
that its stickout matches the last measurement. Geometry shall carry the
features that distinguish one tool from another at viewport scale: flute
count, helix, cutting direction, tip shape, and holder or collet nut
shape. The tooth profile carries rake, relief, and a heel, so the flutes
read as cutting one way. End teeth, drill points, chip breakers, and the
straight edges of V-bits are out of scope.

---

## Scope §spec:tool-geometry-scope

*Status: complete*

The library is pure Dart with zero Flutter dependency. It operates on
numeric parameters and produces float lists. It does not handle:

- File I/O (callers load the JSON themselves)
- Rendering (callers consume vertex data with their own renderer)
- Tool library management (tool selection, persistence, UI)
- Assembly placement: where the holder sits relative to the tool tip
  (stickout) and where the assembly sits in machine space
- Cutting simulation or material removal

Every surface the library generates is star-shaped about the tool axis:
at each height, a ray from the axis crosses the surface exactly once.
Booleans, undercuts, and general solid modeling are out of scope.

---

## Input: Tool Parameters §spec:tool-parameters

*Status: in progress*

The library accepts tool definitions modeled after the Autodesk Fusion
tool library JSON geometry object. Field names use the Fusion conventions
for interoperability.

### Geometry Fields

The **Use** column names the consumer of each field. `profile` fields
shape the revolved envelope (§spec:supported-tool-types); `flutes` fields
shape the fluted section (§spec:fluted-cutters); `caller` fields are parsed
and exposed for the consuming application; `ignored` fields are not read.

| Field               | Type   | Description                              | Use     |
|---------------------|--------|------------------------------------------|---------|
| `type`              | String | Tool type identifier (§spec:supported-tool-types) | profile |
| `unit`              | String | `"inches"` or `"millimeters"`            | profile |
| `DC`                | double | Cutting diameter                         | profile |
| `OAL`               | double | Overall length                           | profile |
| `LCF`               | double | Length of cutting flutes                 | profile, flutes |
| `LB`                | double | Length below holder (stickout)           | caller  |
| `SFDM`              | double | Shank diameter                           | profile |
| `RE`                | double | Corner radius (0 = sharp corner)         | profile |
| `TA`                | double | Taper angle (degrees, 0 = no taper)      | profile |
| `SIG`               | double | Point angle, included (degrees)          | profile |
| `NOF`               | int    | Number of flutes                         | flutes  |
| `HAND`              | bool   | Cuts with clockwise spindle rotation     | flutes, caller |
| `assemblyGaugeLength` | double | Holder gauge line to tool tip          | caller  |
| `CSP`               | bool   | Coolant through spindle                  | ignored |
| `shoulder-length`   | double | Length from tip to shoulder              | profile |
| `shoulder-diameter` | double | Diameter at shoulder                     | profile |
| `tip-diameter`      | double | Diameter at tip                          | profile |
| `tip-length`        | double | Length of tip                            | profile |
| `tip-offset`        | double | Tip offset from center                   | ignored |

Geometry values are in the unit specified by the `unit` field. Fusion tool
library JSON stores a per-tool `"unit"` field (`"inches"` or
`"millimeters"`).

`ToolDefinition` shall carry `helixAngle` (degrees), `helixHand`, and
`fluteCount` alongside the Fusion fields. Fusion geometry carries no helix
angle or helix hand, so `helixAngle` takes the per-type default in
§spec:fluted-cutters and `helixHand` follows `HAND` unless the caller
supplies either. `fluteCount` reads `NOF`.

`HAND` is the cutting hand: the spindle rotation the tool cuts in. It is
not the helix hand. The two match on most end mills and differ on downcut
and compression router bits, which is why `helixHand` takes an override.

`assemblyGaugeLength` equals `LB` plus the holder's `gaugeLength`, each
converted to mm with its own entry's unit.

### Unit Handling

All output vertex data is in **millimeters**. When the input `unit` is
`"inches"`, the `fromFusionJson` factory converts all length fields to mm
(× 25.4) at parse time. Internal representation and all downstream code
operates exclusively in mm.

### Holder Geometry

Fusion tool libraries define holder geometry as an ordered list of
segments, each with `height`, `lower-diameter`, and `upper-diameter`. The
holder sits above the shank (higher Z). The library accepts an optional
holder definition and generates a separate `ToolMesh` for it.

| Field              | Type   | Description                              |
|--------------------|--------|------------------------------------------|
| `height`           | double | Vertical extent of segment               |
| `lower-diameter`   | double | Diameter at bottom of segment            |
| `upper-diameter`   | double | Diameter at top of segment               |

Segments are stacked bottom-to-top in `segments` array order, from the
holder base: the holder's lowest point, the surface `LB` is measured from.
For an ER collet nut, the base is the nut's front face, and the collet's
face sits inside the nut's front bore.

A `HolderDefinition` may carry a front bore, a diameter and a depth: an
opening in the base whose floor is the collet's face. The holder profile
then starts on the axis at the bore floor and runs down the bore wall to
the base. Fusion holders have no bore; catalog nuts carry one.

A `HolderDefinition` may also mark that its segments above the gauge
line wrap the spindle nose instead of sitting inside the spindle, as a
collet nut's body wraps the threaded nose it screws onto. Its visible
part is then the whole holder; otherwise it is the part below the gauge
line. A holder may also set the spindle nose's diameter, as a collet nut
does with its thread, the nose it screws onto, and record the ER collet
size it takes, which a Fusion holder does not.

An `ErCollet` gives one ER size's collet as interior detail: from its
face, recessed into the nut, a front cone over `l4` from `d5` to `d6`,
then the 8° taper to its maximum length `l1` (ISO 15488:2003 Table 1). It
never changes a holder's outline or gauge line. The catalog nuts take
their bore, recess, and gauge length from it.

A holder carries its own `unit`, independent of the tools it holds,
because the collet adapts the holder's bore to the tool's shank: a metric
holder takes inch tools through inch collets.
`HolderDefinition.fromFusionJson` shall convert segment lengths and
`gaugeLength` to mm with the holder's own `unit`, never the tool's.

| Field         | Type   | Description                                    |
|---------------|--------|------------------------------------------------|
| `unit`        | String | `"inches"` or `"millimeters"`                  |
| `gaugeLength` | double | Height of the gauge line above the holder base |

The **gauge line** is the plane where the holder seats against the
spindle reference. Segments above it (the taper, a retention knob or pull
stud) sit inside the spindle. `HolderDefinition` shall carry
`gaugeLength`. Fusion holder `expressions` number segments from the top,
opposite to the array order; the parser reads the `segments` array and
`gaugeLength` and ignores the expressions.

Fusion holder segments are round. A `HolderSegment` shall also accept an
optional cross-section (§spec:holder-sections) so the library's own holder
catalog can describe hex and slotted collet nuts.

### Fusion JSON Parsing

`ToolDefinition.fromFusionJson(Map<String, dynamic>)` maps a single Fusion
tool entry (the object inside the `data` array) to the internal
representation. It reads both the top-level fields (`type`, `unit`) and
the nested `geometry` object. Unknown fields are silently ignored.

`HolderDefinition.fromFusionJson(Map<String, dynamic>)` parses the holder
`segments` array if present. Returns null when no holder data exists.

A Fusion library's `data` array mixes cutters with standalone holder
entries (`"type": "holder"`). The library loader, `FusionToolLibrary.parse`,
shall parse only the cutter types in §spec:supported-tool-types and skip
every other entry.
Each cutter entry embeds its own copy of its holder under `holder`.

### Degenerate Input

When required fields are missing or zero:

- Missing `DC` or `OAL`: throws `ArgumentError`.
- Missing `SFDM`: defaults to `DC` (no shank transition).
- Missing `LCF`: defaults to `OAL` (all-flute, no shank).
- Missing `shoulder-length`: defaults to `LCF`.
- Missing `RE`, `TA`, `SIG`: defaults to 0.
- Missing `NOF`: defaults to 2.
- Missing `HAND`: defaults to clockwise.
- Missing holder `gaugeLength`: defaults to the sum of segment heights.
- Missing `unit`: defaults to `"millimeters"`.
- Zero `DC` or `OAL`: throws `ArgumentError`.
- Unrecognized `type`: parses as flat end mill.

---

## Supported Tool Types §spec:supported-tool-types

*Status: complete*

Each tool type defines a 2D profile, the **envelope**, that is revolved
around the tool axis (Z-up, tool tip at Z=0, shank extends in +Z). The
envelope bounds the tool; flutes cut into it (§spec:fluted-cutters).

The neck applies to every type. When `shoulder-length` exceeds the flute
top, the profile shall step to `shoulder-diameter` at the flute top (no
step when it equals the flute diameter), run to `shoulder-length`, and
step to `SFDM` there. A shoulder at full diameter extends the cutting
body without flutes.

### Flat End Mill (`flat end mill`) §spec:flat-end-mill

A cylinder with a flat bottom. Optional corner radius (bull nose) when
`RE > 0 && RE < DC/2`. Optional taper when `TA > 0`.

Profile (from tip upward):

1. Flat bottom edge at radius `DC/2`, optionally with corner arc of
   radius `RE`
2. Flute wall for length `LCF`. When `TA > 0`, the wall radius grows by
   `tan(TA)` per unit height from `DC/2` at the tip.
3. Shoulder transition to shank diameter `SFDM`
4. Shank cylinder to `OAL`

### Ball End Mill (`ball end mill`)

A cylinder with a hemispherical tip. `RE` equals `DC/2`.

Profile:

1. Hemisphere arc from center to radius `DC/2`
2. Straight flute wall for length `LCF - RE`
3. Shoulder transition to shank
4. Shank cylinder to `OAL`

### Bull Nose End Mill (`bull nose end mill`)

Flat bottom with radiused corners. `0 < RE < DC/2`.

Profile: Same as flat end mill (§spec:flat-end-mill) with corner arc.

### Chamfer Mill / V-Bit and Counter Sink (`chamfer mill`, `counter sink`) §spec:chamfer-mill

Conical cutting geometry defined by `SIG`, the included point angle: a
90° V-bit or countersink has `SIG` = 90. Both types share this profile.

Profile:

1. Tip point or small flat (`tip-diameter`)
2. Conical wall at half-angle `SIG/2`, from radius `tip-diameter/2` at
   Z=0 to radius `DC/2` at Z = `(DC - tip-diameter) / (2 tan(SIG/2))`
3. Cylindrical wall at `DC/2` from the top of the cone to `LCF`, when the
   cone ends below `LCF`
4. Shoulder transition to shank
5. Shank cylinder to `OAL`

The cone height derives from `SIG` and `DC`, never from `LCF`. When the
cone height exceeds `LCF`, the cone shall still reach `DC/2`, and the
profile continues from the cone's top.

### Drill (`drill`)

Pointed tip with conical geometry.

Profile:

1. Point (or chisel edge at `tip-diameter`)
2. Conical tip for `tip-length` to reach `DC`
3. Straight flute wall for `LCF - tip-length`
4. Shank cylinder to `OAL`

---

## Output: Mesh Data §spec:mesh-output

*Status: complete*

### ToolMesh

The library produces a `ToolMesh` containing:

- `Float32List positions` — interleaved XYZ vertex positions (mm)
- `Float32List normals` — interleaved XYZ vertex normals (unit vectors)
- `Uint16List indices` — triangle index buffer (CCW winding)
- `int vertexCount` — number of vertices
- `int triangleCount` — number of triangles

The mesh is a closed solid (bottom cap + body + top cap) suitable for
rendering without backface artifacts.

### Coordinate Convention

- **Z-up**: tool axis aligns with Z. Tool tip at Z=0, shank extends
  in +Z. Matches CNC/grblHAL convention.
- **Right-handed** coordinate system.
- Profile is revolved around the Z axis.

### Resolution Parameters

| Parameter        | Default | Description                             |
|------------------|---------|-----------------------------------------|
| `radialSegments` | 32      | Subdivisions around the revolution axis |
| `arcSegments`    | 8       | Subdivisions per 90° arc (corners, hemispheres) |

Both parameters are caller-tunable. The caller balances fidelity against
generation and rendering cost empirically.

### Mesh Budget

Vertex and triangle counts are deterministic from the profile point count
and resolution parameters. The library provides a method to compute
expected counts without generating geometry:

```dart
MeshBudget estimateToolBudget(
  ToolDefinition tool, {
  int radialSegments = 32,
  int arcSegments = 8,
});
```

Where `MeshBudget` contains `vertexCount` and `triangleCount`. This lets
callers decide resolution before paying generation cost.

**Formula**: For a profile with `P` points:

- Body vertices: `P × radialSegments`
- Cap vertices: up to `radialSegments + 1` per cap (if radius > 0)
- Body triangles: `(P - 1) × radialSegments × 2`
- Cap triangles: up to `radialSegments` per cap

A generator shall throw `ArgumentError` when the budget exceeds the
vertex count the `Uint16List` index buffer can address (65,536 vertices).

---

## Algorithm §spec:mesh-algorithm

*Status: complete*

### Profile Generation

Each tool type implements a `List<ProfilePoint> buildProfile(ToolDefinition)`
method that returns an ordered list of 2D points `(radius, height)` with
associated normal directions. Arcs (corner radii, hemispheres) are
tessellated into line segments using `arcSegments` per 90°.

The profile proceeds bottom-to-top (tip at Z=0 → shank at Z=OAL).

A profile point's normal is perpendicular to the surface it bounds. Where
two surfaces meet at a hard edge (a cap meeting a wall, a cone meeting a
cylinder), the profile shall carry two points at that position, one with
each surface's normal, so shading does not blend across the edge.

### Surface of Revolution §spec:surface-of-revolution

Given the 2D profile, the revolution algorithm:

1. For each profile point, generate `radialSegments` vertices around the
   Z axis at the point's height and radius.
2. Compute normals by revolving the 2D profile normal around the Z axis.
3. Generate triangle indices connecting adjacent rings (two triangles per
   quad, CCW winding).
4. Cap the top (shank end) and bottom (tip) with triangle fans when the
   profile has nonzero radius at those endpoints.

This is equivalent to Three.js `LatheGeometry` with a Z-up axis.

### Holder Mesh Generation

The holder segments define a piecewise-linear profile (no arcs). Each
segment contributes two rings (bottom and top), each normal perpendicular
to that segment's conical wall. The revolution and capping logic is
identical to §spec:surface-of-revolution, with hard edges at every
segment boundary and cap. The holder mesh is returned separately from
the tool mesh so callers can render them with different materials or
visibility.

### Spindle Nose Mesh Generation

`generateSpindleNose` revolves a capped cylinder of a given outer
diameter and height, Z from 0 to `height`, with hard edges at both caps.

---

## Swept Sections §spec:swept-sections

*Status: complete*

A swept section generalizes the surface of revolution
(§spec:surface-of-revolution) from a radius per height to a radius per
height and angle:

```text
r(θ, z) = envelope(z) × section(θ − twist(z), z)
```

- `envelope(z)` is the revolved profile radius at height `z`.
- `section(φ, z)` is the cross-section shape as a fraction of the
  envelope, in `(0, 1]`. A circle is the constant 1.
- `twist(z)` rotates the section with height, in radians. A straight
  extrusion has `twist(z) = 0`.

The mesh keeps the revolution's grid topology: one ring per profile row,
one column per angle, and the same index generation. The profile shall
start and end on the axis, so degenerate fans close the mesh without
separate caps.

Normals follow analytically from the profile normal and the section's
slopes with angle and height, so a circle section reproduces the surface
of revolution exactly, normals included. Where the profile carries a hard
edge, rows stay duplicated as in §spec:mesh-algorithm. A section may
declare crease angles. The generator shall place a pair of columns at
each crease, one taking the slope from each side, so faceted sections
(§spec:holder-sections) shade flat. A section may also declare feature
angles, where the slope is continuous but the shape turns sharply, such
as where a flat face meets a curve. The generator shall place one column
at each, so the uniform columns do not cut the corner.

Under twist, a quad spanning more rotation than one column's angle is far
from planar. The generator shall add rows, interpolating position and
normal along the profile segment they divide, until consecutive rows
turn by at most `2π / radialSegments`. Twist may stop at a given height;
above it the section holds its angle and no rows are added.

The budget counts `radialSegments` uniform columns, less any that fall on
a crease or feature, plus two per crease and one per feature, and the
profile rows plus those twist adds. The index-range check in §spec:mesh-output applies.

Every section function shall return a positive value for every `φ`, which
keeps the surface star-shaped (§spec:tool-geometry-scope).

---

## Fluted Cutters §spec:fluted-cutters

*Status: complete*

The tool mesh shall carry `fluteCount` helical flutes over the flute
length, built as a swept section (§spec:swept-sections) on the tool's
envelope. A tool with no flutes is the plain surface of revolution.

### Section

The fluted section has `fluteCount` evenly spaced teeth. Each tooth's
land spans 0.27 of the flute pitch at the periphery, centered on a
multiple of the pitch starting at angle 0; its flute takes the rest.
Every part of the profile is a function of angle, so each ray from the
axis crosses the surface once (§spec:swept-sections).

Around one tooth, in the direction the tool turns:

- **Cutting edge:** the only point of the tooth on the envelope.
- **Rake face:** ahead of the edge, a straight face leaning forward from
  the radial line by the radial rake angle. The rake angle shall be
  positive, because a radial or negative face would meet some ray twice.
- **Fillet:** a circular arc tangent to the rake face and to the core
  circle, forming the flute bottom.
- **Flute back:** from the flute bottom, a rise to the previous tooth's
  heel, level at the bottom and steeper than the secondary relief at the
  heel, so the heel reads as a corner.
- **Primary relief:** behind the edge, a face at a constant clearance
  angle from the circle, `r = exp(−tan α × t)` for angle `t` behind the
  edge.
- **Secondary relief:** a steeper constant clearance from the end of the
  primary relief to the heel.
- **Heel:** where the land meets the next flute's back.

The edge, the end of the primary relief, and the heel are creases. The
rake face's foot and the flute bottom are features.

The edge leads its land as the tool turns, so `HAND` places it: a
clockwise tool's teeth move toward decreasing angle, which puts each edge
at its land's low-angle end, and a counterclockwise tool's at the
high-angle end.

A Fusion library carries none of the tooth dimensions, so the section
uses these defaults:

| Dimension | Default |
|---|---|
| Core diameter | 0.55 × `DC` for 2 flutes or fewer, 0.60 for 3, 0.65 for 4, 0.70 for 5 or more |
| Radial rake | 8° |
| Primary relief | 10°, over 0.06 × `DC` or half the land, whichever is less |
| Secondary relief | 20° |
| Fillet radius | 0.12 × `R` per radian of flute pitch |
| Flute back | a cubic rise from the flute bottom to the heel |

A flute count that leaves no room for the flute between teeth throws
`ArgumentError`.

### Twist

The helix angle `ψ` sets the twist rate at the cutting radius `R = DC/2`:

```text
twist(z) = z × tan(ψ) / R
```

The helix hand is `helixHand`, which follows `HAND` by default: a
clockwise-cutting tool gets a right-hand helix. Default `helixAngle` per
type:

| Type                | Default ψ |
|---------------------|-----------|
| Flat end mill       | 30°       |
| Ball end mill       | 30°       |
| Bull nose end mill  | 30°       |
| Drill               | 30°       |
| Chamfer mill        | 0°        |
| Counter sink        | 0°        |

### Extent and Runout

Flutes run from the tip to the flute top: `LCF`, or the top of a tip
feature that rises above it. Over a runout length of `DC/2`, the section
shall ease to the circle along a smoothstep, so the flutes blend into the
body. The runout sits above the flute top when the neck or shank there
continues at full diameter, and below it otherwise, because a runout
above it would cut flutes into a narrower neck or shank. Above the
runout, the section is the circle, and the twist stops, so the shank
needs no twist rows.

At the tip, the section scales with the envelope, so flutes taper into
a ball nose, a V tip, or a corner radius without a separate rule.

### Resolution

A fluted tool shall default to at least 16 columns per flute, rounded up
to a multiple of twice the flute count so a column falls on every land
center, and enough rows along the flutes that adjacent rows
differ in twist by no more than one column's angle
(§spec:swept-sections). The mesh budget check in §spec:mesh-output
applies.

---

## Spinning Tool §spec:spinning-tool

*Status: in progress*

A spindle at 18,000 RPM turns 300 times a second, so a viewer sees the
tool's average over each turn, not its flutes. No mesh draws that
average. The library shall instead describe a fluted tool's material for
a renderer to ray-cast: a fragment of a bounding mesh tests its view ray
against the fluted surface at many rotation angles and averages what it
finds. The renderer is out of scope (§spec:tool-geometry-scope).

### Occupancy

At rotation `ρ`, a point at radius `r`, angle `θ` and height `z` in tool
coordinates lies in the tool when `0 ≤ z ≤ castHeight` and

```text
r ≤ envelope(z) × (1 − fade(z) × (1 − s(θ − twist(z) − ρ)))
```

- `s(φ)` is the fluted section at full depth (§spec:fluted-cutters).
- `fade(z)` is the section's runout fade: 1 below `runoutStart`, 0 above
  `runoutEnd`, and a smoothstep between.
- `twist(z)` is `twistPerMm × min(z, twistTop)`.
- `castHeight` is `runoutEnd`, the height above which the tool is the
  plain surface of revolution.

At `ρ = 0` this is the surface `generateTool` sweeps, so a fluted mesh
vertex lies on the occupancy boundary.

### Output

`ToolMeshGenerator.generateSpinningTool` shall return a
`SpinningToolMesh`, or null for a tool without flutes:

- **Bound:** a closed cylinder about the axis from `z = 0` to
  `castHeight`, of radius `boundRadius`, 2% beyond the envelope's
  largest radius over that span, so every point in the tool below
  `castHeight` lies inside it. A renderer draws its front faces and
  traces from them.
- **Body:** the tool above `castHeight`, the revolved profile closed by
  a disc at `castHeight`, drawn as an ordinary solid.
- **Core:** a closed solid over `[0, castHeight]` of radius
  `envelope(z) × (1 − fade(z) × (1 − min s))`, inset by 1%, which every
  rotation fills. A renderer draws it opaque, so the cast's interior
  holds depth whatever order translucent geometry draws in.
- **Section table:** `s` and its slope `ds/dφ` per radian at 2048 evenly
  spaced angles over one flute pitch, sampled at texel centers, so a
  renderer reads them as one row of a float texture.
- **Envelope table:** `envelope(z)` at 512 evenly spaced heights over
  `[0, castHeight]`, sampled at texel centers.
- **Scalars:** `fluteCount`, `twistPerMm`, `twistTop`, `runoutStart`,
  `runoutEnd`, `castHeight` and `boundRadius`, in mm and radians.

The tables carry the section at full depth, so the renderer applies
`fade(z)` itself and the runout stays continuous in height.

---

## Holder Sections §spec:holder-sections

*Status: not started*

A `HolderSegment` accepts an optional section (§spec:swept-sections) with
no twist. The library provides three section shapes:

| Section    | Parameters                          | Shape |
|------------|-------------------------------------|-------|
| `circle`   | none                                | Round, the default |
| `polygon`  | side count, across-flats size       | Regular polygon intersected with the envelope circle; a hex nut is 6 sides |
| `slotted`  | slot count, slot width, slot depth  | Circle with evenly spaced rectangular notches, as on a spanner-driven nut |

A polygon section declares a crease at each corner; a slotted section
declares creases at each slot wall. These sections serve nuts with hex flats
or spanner slots, a drive form ISO 15488 leaves to the maker.

## Built-in Catalog §spec:tool-geometry-catalog

*Status: complete*

The library bundles tools and holders for a machine profile to default
to when no tool library entry applies. Every entry carries a fixed
`guid`, so a profile refers to built-in and library entries the same
way.

### Tools

The bundled tools are the entries of `DefaultTools`, in Fusion JSON. The
2-flute flat end mills are the defaults a profile picks from:

| Tool | `DC` | `LCF` | `OAL` | `SFDM` |
|---|---|---|---|---|
| 1/16 in flat end mill | 0.0625 in | 0.1875 in | 1.5 in | 0.125 in |
| 1/8 in flat end mill | 0.125 in | 0.5 in | 1.5 in | 0.125 in |
| 1/4 in flat end mill | 0.25 in | 0.75 in | 2.5 in | 0.25 in |

The 1/16 in tool steps from the flute diameter to its 1/8 in shank at
`LCF`, as a reduced-diameter tool does.

### ER Collet Nuts

ISO 15488:2003 standardizes the ER collet, the holder's collet pocket,
and one nut per size, the standard nut. It leaves out the nut's drive
form and the holder body, and makers sell a second family, the mini
nut, which takes the same collet on a smaller thread and a slimmer
holder nose. The library shall bundle a round nut of each family:
standard nuts from ER11 to ER40, and mini nuts from ER8 to ER25. Each
nut is a `HolderDefinition` of round segments.

Standard nuts, from ISO 15488:2003 Tables 1 to 3:

| Size | Nut diameter `d9` | Nut length `l8` | Front bore `d10` | Collet recess `l9` | Thread `d7` | Largest shank |
|---|---|---|---|---|---|---|
| ER11 | 19 | 11.3 | 12.1 | 3.1 | M14×0.75 | 7 |
| ER16 | 32 | 17.5 | 17.71 | 4.7 | M22×1.5 | 10 |
| ER20 | 35 | 19 | 21.76 | 5.5 | M25×1.5 | 13 |
| ER25 | 42 | 20 | 26.64 | 5.7 | M32×1.5 | 16 |
| ER32 | 50 | 22.5 | 33.57 | 6.2 | M40×1.5 | 20 |
| ER40 | 63 | 25.5 | 41.86 | 7.7 | M50×1.5 | 26 |

Mini nuts, from a maker's published mini nut table:

| Size | Nut diameter | Nut length | Thread |
|---|---|---|---|
| ER8 | 12 | 11 | M10×0.75 |
| ER11 | 16 | 12 | M13×0.75 |
| ER16 | 22 | 18 | M19×1 |
| ER20 | 28 | 19.5 | M24×1 |
| ER25 | 35 | 21 | M30×1 |

Dimensions are in mm. The largest shank is the top of the standard's
form B clamping range, which a mini nut shares because it takes the
same collet. Makers' standard nuts vary in diameter around the ISO
value, so a catalog nut is representative; a tool library's holder
carries a specific nut's geometry.

From the base up, a nut is the collet's front face, an annulus inside
the front bore recessed by `l9`; the nut's front face; and the nut body
to its top. The mini table gives no front bore or recess, so a mini nut
uses the standard nut's `d10` and `l9` for its size, and ER8 those of
ER11 scaled by 8/11.

The gauge line is the holder face the collet pocket opens on, where the
nut threads on. Its height above the nut's front face, the gauge
length, is approximated as `l1 − l7 + l9`: the collet's maximum length
less the pocket's minimum depth, which is how far the collet stands out
of the pocket, plus the collet's recess in the nut. Both nut families
share it, because the collet and pocket are the same. The nut body
above the gauge line wraps the threaded nose it screws onto, so a
catalog nut marks those segments as outside the spindle, and they stay
drawn.

That gauge line is the spindle's reference only on an ER-direct
spindle, whose shaft carries the collet pocket, so the collet seat and
the spindle reference coincide. A taper holder, such as ISO20 or BT30,
puts its gauge line on the taper, and its body runs between the collet
seat and the taper. A catalog nut has no body, so on a taper spindle it
draws the spindle nose too low by the body's length; there the default
holder should be a tool library holder that includes the body.

| Size | Collet length `l1` | Pocket depth `l7` | Gauge length |
|---|---|---|---|
| ER11 | 18 | 17 | 4.1 |
| ER16 | 27.5 | 22 | 10.2 |
| ER20 | 31.5 | 26.5 | 10.5 |
| ER25 | 34 | 29 | 10.7 |
| ER32 | 40 | 34 | 12.2 |
| ER40 | 46 | 38 | 15.7 |

ER8 falls outside the standard; its gauge length is ER11's scaled by
8/11, 3.0 mm.

---

## API Surface §spec:tool-geometry-api

*Status: in progress*

```dart
enum ToolType {
  flatEndMill,
  ballEndMill,
  bullNoseEndMill,
  chamferMill,
  counterSink,
  drill,
}

enum HelixHand { right, left }

class ToolDefinition {
  final ToolType type;
  final double diameter;          // DC, mm
  final double overallLength;     // OAL, mm
  final double fluteLength;       // LCF, mm
  final double? lengthBelowHolder; // LB, mm; null when absent
  final double shankDiameter;     // SFDM, mm
  final double cornerRadius;      // RE, mm
  final double taperAngle;        // TA, degrees
  final double signatureAngle;    // SIG, included, degrees
  final bool clockwise;           // HAND
  final HelixHand helixHand;      // follows HAND unless overridden
  final double? assemblyGaugeLength; // mm; null when absent
  final int fluteCount;           // NOF
  final double helixAngle;        // degrees; per-type default
  final double tipDiameter;       // tip-diameter, mm
  final double tipLength;         // tip-length, mm
  final double shoulderLength;    // shoulder-length, mm
  final double shoulderDiameter;  // shoulder-diameter, mm

  factory ToolDefinition.fromFusionJson(Map<String, dynamic> json);
}

class HolderSegment {
  final double height;         // mm
  final double lowerDiameter;  // mm
  final double upperDiameter;  // mm
  final HolderSection section; // circle by default
}

class HolderBore {
  final double diameter; // mm
  final double depth;    // mm, floor above the holder base
}

class HolderDefinition {
  final List<HolderSegment> segments; // mm, base upward
  final double gaugeLength;           // mm, gauge line above base
  final HolderBore? bore;             // front bore; null for a solid base
  final bool wrapsSpindleNose;        // segments above the gauge line show
  final double? noseDiameter;         // mm; a nut's thread, else null
  final int? colletSize;              // ER size it takes; null if unknown

  HolderDefinition visiblePart();    // whole, or belowGaugeLine()
  HolderDefinition belowGaugeLine(); // drops what sits inside the spindle

  static HolderDefinition? fromFusionJson(Map<String, dynamic>? json);
}

class ToolLibraryEntry {
  final String description;
  final String? guid;             // Fusion `guid`; null when absent
  final ToolDefinition tool;
  final HolderDefinition? holder; // the entry's embedded holder
}

class HolderLibraryEntry {
  final String description;
  final String guid;
  final HolderDefinition holder;
}

class DefaultTools {
  static const String fusionJson;
  static List<ToolLibraryEntry> get entries;
  static List<ToolDefinition> get definitions; // first is the default
  static ToolLibraryEntry? byGuid(String guid);
}

class ErCollet {
  final int size;               // ER size
  final HolderDefinition shape; // outline from its face upward, mm
  final double recess;          // face above the nut's front face, mm
  final double nutBore;         // nut front bore, mm
  final double standOut;        // out of the holder pocket, mm

  factory ErCollet.forSize(int size); // ER8 scales ER11
}

class DefaultHolders {
  static List<HolderLibraryEntry> get entries; // standard, then mini
  static HolderLibraryEntry get defaultEntry;  // ER16 mini
  static HolderLibraryEntry standard(int size);
  static HolderLibraryEntry mini(int size);
  static HolderLibraryEntry? byGuid(String guid);
  static String get fusionJson;                // holders, for Fusion
}

class FusionToolLibrary {
  static List<ToolLibraryEntry> parse(Map<String, dynamic> json);
}

class ToolMesh {
  final Float32List positions;  // XYZ, mm
  final Float32List normals;    // XYZ, unit vectors
  final Uint16List indices;     // CCW triangles
  int get vertexCount;
  int get triangleCount;
}

class MeshBudget {
  final int vertexCount;
  final int triangleCount;
}

class ToolMeshGenerator {
  ToolMesh generateTool(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  });

  ToolMesh? generateHolder(
    HolderDefinition? holder, {
    required double baseHeight, // holder base above the tool tip
    int radialSegments = 32,
  });

  ToolMesh generateSpindleNose({
    required double outerDiameter,
    required double height,
    int radialSegments = 32,
  });

  MeshBudget estimateToolBudget(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  });

  SpinningToolMesh? generateSpinningTool(
    ToolDefinition tool, {
    int radialSegments = 32,
    int arcSegments = 8,
  });
}

class SpinningToolMesh {
  final ToolMesh bound;            // cylinder over [0, castHeight]
  final ToolMesh body;             // the tool above castHeight
  final ToolMesh core;             // solid every rotation fills
  final Float32List section;       // s(φ), one flute pitch
  final Float32List sectionSlope;  // ds/dφ, per radian
  final Float32List envelope;      // envelope(z), mm, over [0, castHeight]
  final int fluteCount;
  final double twistPerMm;         // radians per mm
  final double twistTop;           // mm
  final double runoutStart;        // mm
  final double runoutEnd;          // mm
  final double castHeight;         // mm
  final double boundRadius;        // mm
}
```

---

## Testing Strategy §spec:tool-geometry-testing

*Status: in progress*

Unit tests cover:

- Profile generation for each tool type (correct point count and sequence)
- Revolution geometry (vertex count, index count match budget estimate)
- Winding order (all triangles CCW when viewed from outside)
- Normal correctness (unit length, outward-facing)
- Fusion JSON parsing (valid input, missing optional fields, unknown types)
- Unit conversion (inches input → mm output, mm passthrough), for tool
  and holder fields
- Degenerate input (missing required fields throw, zero values throw)
- Holder mesh generation (segment stacking, separate mesh output)
- Edge cases: zero corner radius, zero taper, ball nose RE = DC/2
- Budget estimation matches actual generated mesh counts
- Chamfer cone height matches `SIG` (included) and `DC` for every bundled
  V-bit and countersink
- A synthesized Fusion library parses: an inch cutter with a millimeter
  holder yields holder segments and `gaugeLength` in mm; a standalone
  holder entry is skipped; `assemblyGaugeLength` equals `LB` plus the
  holder's `gaugeLength`; `HAND` false yields a left-hand helix
- Taper: wall radius at `LCF` equals `DC/2 + LCF × tan(TA)`
- Swept sections: every vertex radius stays within `(0, envelope(z)]`;
  crease columns carry distinct normals
- Flutes: the section at height `z` is the tip section rotated by
  `twist(z)`; the section is the circle above the runout
- Tooth profile: the cutting edge is the only point of a tooth on the
  envelope, the rake face leans forward by the rake angle, and the land
  falls monotonically from the edge to the heel
- Spinning tool: the section table matches the fluted section at its
  texel centers; the envelope table matches the profile radius; every
  `generateTool` vertex below `castHeight` lies on the occupancy
  boundary at `ρ = 0`; the bound encloses the envelope; the body starts
  at `castHeight`; the core stays inside the narrowest rotation's surface
  and reaches `castHeight`; a tool without flutes returns null
- Budget overflow throws before allocation

No Flutter test runner needed — `dart test` suffices.
