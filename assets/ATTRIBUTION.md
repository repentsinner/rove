# Asset attribution

Rove's own code and assets are under the [BSD 3-Clause license](../LICENSE).
The assets below come from other authors and keep their own licenses. This
file ships in the app bundle beside them.

## Bonsai model

`models/bonsai.glb` is adapted from
["Bonsai"](https://sketchfab.com/3d-models/bonsai-8b73fd97545b468288cd9ba03c93d358)
by [Vermos](https://sketchfab.com/Vermos), licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

Changes: imported into Blender, moved so its origin sits on the ground
plane, given an extra cube mesh, and exported as binary glTF.

## Studio lighting

The files in `ibl/studio_small_09/` are generated from
["Studio Small 09"](https://polyhaven.com/a/studio_small_09) by Sergej
Majboroda, published by Poly Haven under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
`tools/build.sh generate-ibl` downloads the 1K HDR and converts it with
Filament's `cmgen`.

## Inconsolata font

The files matching `fonts/Inconsolata-*.ttf` are copyright 2006 The
Inconsolata Project Authors, licensed under the
[SIL Open Font License 1.1](fonts/OFL.txt).
