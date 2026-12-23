// Per-pixel fade of the ground plane, shared by the ground grid's line
// style (ground_grid_style.fs) and ground_fill.mat, so the fill fades out
// exactly where the grid does. It is not a material itself: ground_fill.mat
// includes it, and the materials build puts it ahead of the grid style,
// which tech_lines' compile_style.sh builds from one source.
//
// The including material declares the parameters in ground_fade.params:
//   float3 fadeCenter   center of the fade, API-level (user) world space
//   float3 fadeU, fadeV unit axes of the ground plane, in that space
//   float  fadeRadius   in-plane distance at which the plane has faded out
//   float2 horizonFade  start and end of the horizon fade
//
// Two fades multiply, each 1 - smoothstep over its range:
//   radial  r = in-plane distance from fadeCenter / fadeRadius, over [0, 1],
//           as tech_vis's GroundFade computes it for a circular patch. The
//           point projects onto the plane first, so the depth bias, which
//           moves a grid line toward the camera, leaves its fade unchanged.
//   horizon h = (distance from camera - camera's distance to fadeCenter)
//               / fadeRadius, over [horizonFade.x, horizonFade.y].
// h measures how far a fragment lies beyond the fade center along the view.
// It stays near zero across the patch when the camera looks down at it and
// reaches r on the far side at grazing angles, so the horizon fade softens
// the far half of the plane only where it crowds toward the horizon.
// horizonFade.y <= horizonFade.x turns the horizon fade off.
//
// Filament's shading world space is shifted by the camera for precision, so
// the fade works in API-level (user) world space, where fadeCenter lives.

float groundFade(highp vec3 world) {
    float radius = max(materialParams.fadeRadius, 1e-6);
    highp vec3 center = materialParams.fadeCenter;
    highp vec3 d = world - center;
    float r = length(vec2(dot(d, materialParams.fadeU),
        dot(d, materialParams.fadeV))) / radius;
    float fade = 1.0 - smoothstep(0.0, 1.0, r);

    vec2 horizon = materialParams.horizonFade;
    if (horizon.y > horizon.x) {
        highp vec3 eye = (getUserWorldFromWorldMatrix() *
            vec4(getWorldCameraPosition(), 1.0)).xyz;
        float h = (distance(world, eye) - distance(center, eye)) / radius;
        fade *= 1.0 - smoothstep(horizon.x, horizon.y, h);
    }
    return fade;
}
