# Reflected scene lighting

Use a normally drawn Forward+ window (not the dummy/headless renderer) and a
current FreeCager editor or development template. Geometric hit checks require
Vulkan ray tracing, either physical hardware or a software test ICD that
implements ray tracing when explicitly allowed. Export `CAGE_PROOF` to an
existing, fresh output directory for each run. Module libraries/driver are not
modified by the fixture.

```sh
export CAGE_PROOF="$(mktemp -d)"
ENGINE=/absolute/path/to/freecager-editor
"$ENGINE" --path tests/freecager_render/reflect_lighting/planar \
  --rendering-method forward_plus --rendering-driver vulkan --resolution 2560x1440 \
  --audio-driver Dummy
```

On an opt-in software Vulkan lab append `-- --allow-software-lab` (never infer
hardware performance). With Khronos validation installed, also pass
`--gpu-validation` and enable synchronization validation if available.

- **Planar:** an offscreen neutral block is black without ambient/light and
  gains the distinct colors of independently toggled omni, spot, and sun lights.
  A separate raster witness changes independently. Tests cover a sky-only
  directional source, receiver mask, a shadows-only occluder, caster masks,
  live geometry generation, authored emissive color and SSR-only fallback.
- **Global:** use `--path tests/freecager_render/reflect_lighting/global` and
  `CAGE_MODE=scene_rt`, `path`, or `mirrors`. Test a single real light and the
  same lamp behind 12 lights whose small ranges overlap no captured geometry;
  the raster witness and reflected lighting should match. Verify spot and sun
  separately. Add only `--cage-force-compute-rt` after `--` to cover the portable
  compute path when the platform supports it (keep lab flag on software CPU).

Every phase saves the raw full-size PNG and measured linear-after-tonemapping
screen colors as stored RGB, plus runtime route and geometry telemetry. The
fixture checks visual behavior and API safety, not photometric agreement across
all materials or platforms. The dedicated planar path still uses tagged,
supported opaque mesh/materials, up to 4 directional and 12 local lights;
only geometry inside that reflected set can cast its secondary shadows.
