# Live SubViewport mipmaps (Compatibility)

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
