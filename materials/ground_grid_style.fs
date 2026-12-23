// The ground grid's consumer style for tech_lines' line materials: fades
// each grid line per pixel with the ground plane's fade, and the pulse
// glow with it. tech_lines keeps the coverage, passes and depth, so a
// faded fragment still draws exactly once.
//
// The materials build appends this to ground_fade.fs, which defines
// groundFade, and builds the result with tech_lines'
// tools/compile_style.sh into ground_grid_body.filamat and
// ground_grid_edge.filamat, with the parameters in ground_fade.params.
void styleLine(inout ScreenLineStyle style, ScreenLineFragment fragment) {
    float fade = groundFade(fragment.worldPosition);
    style.alpha *= fade;
    style.glowScale *= fade;
}
