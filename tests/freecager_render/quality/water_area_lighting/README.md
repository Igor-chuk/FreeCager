# Native area lighting and spectral water

This windowed fixture uses no planar capture or indirect probe. It demonstrates
direct, finite-area specular response from one real **AreaLight3D** on a
**CageWaterSurface3D**. Set a water node's **Optics** to **Dielectric**;
**Wave Spectrum → Wind Spectrum** enables the new dynamic slope model,
with **Wind Direction Degrees** measured from local +X toward +Z. The
existing **Two Waves** and **Legacy** modes remain unchanged unless opted in.
A real local AreaLight illuminates the material through the ordinary native
pipeline; no list of hand-painted highlight positions is needed.

An area light is one-sided: turn its local -Z toward the water, assign an
appropriate size/range in metres, and set its energy, color and **Specular**
as for any other material. A mesh's visible emission and that light's
radiometric intensity are separate concepts. Shadow/texture limits follow
the chosen backend, and the fixture does not test shadow accuracy or
physical GPU throughput.

```sh
ENGINE=/absolute/path/to/FreeCager
CASE="$PWD/tests/freecager_render/quality/water_area_lighting"
OUT=/tmp/freecager-area-water
mkdir -p "$OUT"
"$ENGINE" --path "$CASE" --resolution 480x270 --audio-driver Dummy \
  --rendering-method forward_plus --rendering-driver vulkan -- \
  --out="$OUT" --wind
```

Omit `--wind` for the previous two-wave source. Switch `forward_plus`
to `mobile` to exercise the other Vulkan renderer. The fixture toggles
only the direct light's specular contribution and measures its color.
Turning the same rectangle through 90° at constant area/energy changes
the spatial footprint. With `--wind` it also verifies mesh RID preservation,
the scene's stored mode/direction, nontrivial changes with clock and wind
direction, bit-exact replay on rewind, and bit-exact agreement between
flat water in either wave mode. Use an editor/imported project or an exported
PCK; engine templates cannot open an unexported project.

The largest three waves displace the mesh; the fine bands affect normals
only. Footprint filtering suppresses frequencies the current pixel cannot
resolve, but is not a full ocean-fluid simulation or a substitute for
anti-aliasing. A planar reflection, if configured, retains the visibility
limits described in the related `water_optics` fixture.
