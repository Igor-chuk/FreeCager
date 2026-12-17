# Compatibility aerial perspective

An independent 3D fixture for the existing **Environment → Fog → Aerial
Perspective** control. It renders two near grey panels and two much farther
grey panels under red and blue sides of a single colored sky. Ambient and
reflected sky lighting are disabled to isolate the atmosphere; all panels
and camera positions stay unchanged while the fog control changes.

On a fixed **Compatibility** windowed runtime:

```sh
ENGINE=/absolute/path/to/FreeCager
CASE="$PWD/tests/freecager_render/quality/aerial_fog"
OUT=/tmp/freecager-aerial-fog
mkdir -p "$OUT"
"$ENGINE" --path "$CASE" --resolution 640x360 --audio-driver Dummy \
  --rendering-method gl_compatibility --rendering-driver opengl3 -- \
  --out="$OUT"
```

With a pre-change Compatibility runtime, add `--expect-inactive`.
Before the change both geometric fog color frames match exactly; on the
new runtime the far geometry picks up directional sky color, the near
geometry changes less, and rotating the same sky swaps the two hues.
Turning aerial perspective off restores the original pixels.
Keeping the sky resource attached but switching to a solid-color
background verifies that this control does not affect a non-sky scene.
For a release template, use a packed project; an editor/imported project
can use the command as written. Forward+ and Mobile already have
directional aerial perspective and are not changed by this patch.

This is single-scattering-style atmospheric color for the standard fog
layer, not volumetric shadows or light shafts. It samples the same native
sky cubemap used for illumination and uses linear-light blending before
the final tonemapping. The fog density, sky fog amount, and illumination
remain independent artistic controls; they are not changed by default.
