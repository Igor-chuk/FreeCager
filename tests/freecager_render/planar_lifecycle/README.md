# Live planar mirror lifecycle

This launches the normal game/runtime entrypoint of a FreeCager build with the
public `CageReflectionPlane3D` node. It needs a window, Forward+, Vulkan, and a
writeable output directory. With a software Vulkan adapter that implements the
required extensions, deliberately opt in with `-- --allow-software-lab` (never
count software as a hardware result).

```sh
export CAGE_PROOF="$(mktemp -d)"
ENGINE=/absolute/path/to/freecager-editor
"$ENGINE" --path tests/freecager_render/planar_lifecycle --resolution 2560x1440 \
  --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy
```

`CAGE_DIM=1440` additionally checks the full game viewport size. Use a new
output directory each time. The 1080p and 1440p ordered cases cover raster,
SSR, native hybrid (or SSR-only fallback), removal and reinsertion of the
strictly offscreen target without replacing the compositor, moving the plane
out of view, down-resizing and restoration, and turning the effect off. The
results include exact receiver statistics, scratch allocation sizes, and
lossless screenshots from the same camera. These track two intermediate
buffers, not total VRAM. `CAGE_CASE=bench` provides a static 30-frame timing
smoke; it measures frame wait, not just GPU work. Do not compare across
concurrent loads or extrapolate software numbers to physical GPUs.

For the scene-wide controller, use `CAGE_CASE=water` and (on a lab software
Vulkan adapter) `-- --allow-software-lab --cage-force-compute-rt`. This checks
that a water-only scene renders, retains history under a small camera drift,
resets history at a cut, stops tracing if the last visible water is hidden or
removed, and restarts if the water reappears. This is separate from the
[global runtime image and Vulkan validation fixture](../rt_runtime/).

Offline shader gate (`libshaderc1`): `python3 tests/freecager_render/planar_lifecycle/compile_planar.py`.
