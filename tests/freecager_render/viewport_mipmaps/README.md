# Live SubViewport mipmaps

Run a **windowed** FreeCager binary built from this tree. Headless/dummy mode cannot perform this pixel test; dummy **audio** is fine.

```sh
ENGINE=/absolute/path/to/FreeCager
DIR="$PWD/tests/freecager_render/viewport_mipmaps"
export CAGE_PROOF=/absolute/path/to/writable/empty/output
"$ENGINE" --path "$DIR" --resolution 512x128 --audio-driver Dummy --script probe.gd
```

The same nested viewport and retained ViewportTexture proxy feed four screen tiles: explicit LOD 0, LOD 1, LOD 5 and a non-mip LOD 5 control. The fixture toggles the new native setting without replacing any shader or mesh. It verifies legacy sample parity, two mip scales, same-frame changes visible in the parent, UPDATE_ONCE retention, non-power-of-two sizing and transparency, HDR fallback, and serializing/reopening the opt-in. The optional output focuses on the mip effect, not on visual equivalence to a complete game scene.

In a scene, enable **SubViewport > Render Target > Color Mipmaps** and use a mipmapped sampler on the consumer. Use explicit LOD or the sampler's minification path; the setting does not generate reflections, change the scene, or add spatial detail. Use the smallest target and refresh rate the scene needs. This build path generates levels in the Compatibility renderer after final writes and before the parent view, not by reading pixels back into scripts.

To run the same contract against RenderingDevice on desktop, use
`--rendering-method forward_plus --rendering-driver vulkan` instead of the
GL options. Always use an actual drawing window, not headless rendering.
The default remains level zero, and linear-HDR / externally managed /
multiview targets do not opt into this pyramid. Reading screenshots or
Movie Maker returns base-level pixels, not the downsampled texture.

The probe also toggles real 2D MSAA and checks untampered level-zero readback,
same-frame resolved color, and alpha coverage. Set `CAGE_PROOF_REQUIRE_4X=1`
on a backend known to support 4×, and `CAGE_PROOF_EXPECT_2X_FALLBACK=1`
when testing an RD device with 1× and 4× but no 2× support. The latter is not
expected on all GPUs. Run `override/project.godot` in a windowed Forward+ or
Mobile build for the native mono XR-override lifecycle and pixel contract; no
physical headset is required.

Run `area/project.godot` to check the optional **Render Target > Color
Mipmap Filter**. Legacy preserves existing behavior. Area (Data) conserves
numeric values including odd edges; use an untyped data sampler. Area
(Linear Color) decodes the stored sRGB RGB channels, computes an
area-weighted linear mean, then encodes RGB back to sRGB. Use
`source_color` on a mipmapped sampler for a linear-light consumer,
otherwise the raw sample is still sRGB encoded. Alpha has no transfer
curve. The filter averages the existing associated RGB and coverage
independently; it does not reinterpret or re-premultiply the source's
LOD0. Physical/scRGB HDR is not filtered by this feature. Switching the
filter changes the next rendered update, not the current image.

The fixture includes nested texture transfer, black/white and distinct raw
vs tagged samples, premultiplied transparent coverage, 3×2 and 2×3 edges,
the last corner through two NPOT reductions, and switching, saving/reopening,
MSAA, and HDR fallback. The area modes require Forward+ or Mobile;
Compatibility keeps its existing downsampler (platform-dependent at odd
extents). Off and legacy projects retain the old images. More than a
bilinear tap and up to nine texel reads are used for each generated area mip
pixel; time depends on target size, pixel format and device.
