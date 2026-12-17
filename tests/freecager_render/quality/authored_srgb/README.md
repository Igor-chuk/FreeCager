# Authoring display RGB without changing the project's color space

Use `render_mode authored_srgb;` **only** on a shader whose final spatial
`ALBEDO` or final sky `COLOR` is authored as display/sRGB values. Typical use:
a hand-painted procedural gradient ported from Compatibility to Forward+.
This is not a switch for the whole viewport or project, and the renderer's
linear defaults are unchanged.

```glsl
shader_type spatial;
render_mode unshaded, authored_srgb;
void fragment() {
    ALBEDO = mix(vec3(0.10, 0.21, 0.35), vec3(0.71, 0.29, 0.50), UV.y);
}
```

```glsl
shader_type sky;
render_mode authored_srgb;
void sky() {
    COLOR = mix(vec3(0.72, 0.48, 0.54), vec3(0.23, 0.32, 0.54), max(0.0, EYEDIR.y));
}
```

On RenderingDevice, the final RGB value is decoded once before lighting,
sky brightness, fog, exposure and tonemapping. The sky's intermediate
half/quarter passes are not decoded by the flag; the final visible and
radiance passes are. Compatibility already does the display transfer;
the flag adds no extra conversion. Alpha, normals, roughness, emission
and custom data are not changed by the flag. Keep HDR emission in the
renderer’s ordinary emission path. A bright display gradient is not an
accurate radiometric model.

**Do not stack conversions.** For new materials, prefer linear math and
`source_color` on color uniforms/textures, with the flag **off**. A tagged
texture is already decoded when sampled in Forward+. A shader mixing
linear samples, scene lighting, HDR buffers or a linear procedural term
with display constants must convert only the display inputs before
mixing, rather than decode the whole result. `OUTPUT_IS_SRGB` can select
that conversion in a spatial shader; sky shaders do not expose that
constant. The flag cannot infer the encoding of intermediate operations.
A non-HDR planar viewport sampled *without* a color hint is not the same
as a color-tagged or floating-point linear buffer.

This aids portability, not backend identity. Shadow, reflection, temporal
filtering, exposure and available effect settings may still differ.

## Rendering the witness

From a graphical session, keep the same output dimensions (480×270) and run
the project with `--script res://probe.gd` on both Compatibility and Forward+.
Use an existing, separate `CAGE_PROOF` directory for each backend. The probe
checks spatial color, alpha, emission, display-authored sky and intermediate
sky passes. `--script res://view.gd` isolates a non-HDR planar texture. Treat
different backends' analytical exposures separately from comparing the authoring.
