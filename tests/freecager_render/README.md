# Render acceptance projects

Use a FreeCager editor or development executable built from this tree. Use an empty writeable output directory for each run. These fixture scripts drive actual windows and the Forward+ Vulkan renderer, not a headless raster substitute.

```sh
ENGINE=/absolute/path/to/freecager
ROOT=$PWD/tests/freecager_render
export CAGE_PROOF="$PWD/proof"; mkdir -p "$CAGE_PROOF"
"$ENGINE" --path "$ROOT/policy" --resolution 480x270 --audio-driver Dummy --script gate.gd
"$ENGINE" --path "$ROOT/policy" --resolution 960x540 --audio-driver Dummy --script visual.gd
CAGE_APPLY_AUTO=1 "$ENGINE" --path "$ROOT/edges" --resolution 1920x1080 --audio-driver Dummy --script bench.gd
```

On a physical GPU the visual fixture requires Vulkan RT pipeline and buffer-address support. For an explicitly labeled software **test**, append `-- --allow-software-lab` only if the Vulkan software driver implements those extensions. The ordinary Auto policy still must not start gameplay RT on software.

**Provider gate:** compile [the small reference adapter](../../examples/render-providers/reference.cpp) as documented in [the guide](../../docs/RENDERING-LOCATION.md), put it inside a copy of the `provider` project, explicitly approve it in the editor UI and save the project. Open/run the project or export for Linux with a matching release template. Run `CAGE_EXPECT_NATIVE=1 ./exported-game` and check `$CAGE_PROOF/result.json`. Move the adapter out of `render_providers`, then repeat without `CAGE_EXPECT_NATIVE` for fallback. Restore it for the developer play/resize test:

```sh
CAGE_EXPECT_NATIVE=1 "$ENGINE" --path "$ROOT/provider" --resolution 480x270 --script probe.gd
CAGE_BAD_HASH=1 "$ENGINE" --path "$ROOT/provider" --resolution 480x270 --script probe.gd
"$ENGINE" --path "$ROOT/provider" --resolution 320x180 --script lifetime.gd
```

## Acceptance snapshot (software Vulkan, Mesa llvmpipe LLVM 19.1.7)

- 18 policy assertions: true scene instances, 2→3→2, manual overrides, legacy ownership, independent SubViewport, pure 2D→mixed 3D, real viewport SMAA and preserved manual AA.
- The [composed frame](../../docs/media/location-rt-composed.png) and the [identical shot with only the off-camera red post hidden](../../docs/media/location-rt-without-offscreen.png) differ by more than 25/255 in 5,023 pixels inside the untagged polished panel. No named mirrors. Root-level and instanced casters independently affected 1,720 and 1,684 shadow pixels. One transparent surface remained raster. These are actual 960×540 frames, not artist reconstructions.
- Native 1920×1080 opaque silhouette across 16 camera/object poses: RMS to the fitted geometric edge **0.289→0.062 px**, adjacent-frame residual **0.471→0.106 px** (raster off vs auto SMAA). Linear contrast **0.6253→0.6249**. This is one controlled calibration edge, not every game or every alpha texture.
- CPU Vulkan cost is substantial. In alternating A/B/B/A runs, 30 measured post-warmup samples per mode, the draw-wait p50/p95 were **42.7/79.4 ms** without AA vs **110.9/181.8 ms** with SMAA. Readbacks, software rendering and scheduler variation apply; these are neither GPU-only timings nor predictions for a player's hardware.
- On the first eight matched camera poses of the original 1080p mirror-rail scene, 8→16 Cinematic edge samples reduced RMS **0.0892→0.0816 px**, adjacent-frame residual **0.0580→0.0484**, median transition width **1.575→1.559 px**, and kept linear contrast **0.13717→0.13716**. Software median **2.70→3.46 s** per capture. No claim that perceptual stair-steps vanish universally.
- Changed render adapter, scene and dimensions 36 times; prior controller creation amplified retained GDScript allocations by about **955 KB/transition**. Compiling the scene controller once per lifetime removes the slope: cycles 5–36 held **49,536,219 B** measured engine memory, **12,053,952 B** reported graphics memory, and zero live external contexts at the settled phase. This is not a general leak-free certification. No benefit was established for rewriting the renderer in Rust.
- A genuinely exported Linux game completed 12 native adapter frames with 2 history resets. Removing only its sidecar yielded 12 built-in FSR2 frames and 0 external frames. Vendor hardware SDKs and Windows binaries have not been qualified.
