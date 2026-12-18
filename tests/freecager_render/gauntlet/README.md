# CAGE Gauntlet

Use one checkout of this runner for both binaries. It stages a temporary Studio project, fixes simulation time at 60 Hz and disables VSync. A run refuses an existing output directory. Set A, B and BASE to absolute paths for the baseline editor, candidate editor and unmodified baseline checkout. Use identical build flags and driver settings. Start at the repository root.

```bash
g=tests/freecager_render/gauntlet
python3 "$g/test_data.py" "$B"
python3 "$g/run.py" "$A" A-water --source "$BASE" --scene W --no-mirror --capture --build-name release
python3 "$g/run.py" "$B" B-water --scene W --no-mirror --capture --build-name release
python3 "$g/run.py" "$A" A-count --source "$BASE" --scene W --no-mirror --build-name release
python3 "$g/run.py" "$B" B-count --scene W --no-mirror --build-name release
python3 "$g/compare.py" A-water B-water --water-off A-count B-count
python3 "$g/run.py" "$B" B-on --scene W --frames 5 --expect-updates 5 --build-name release
python3 "$g/run.py" "$B" B-max --scene W --max-water --no-mirror --frames 5 --expect-updates 5 --build-name release
python3 "$g/run.py" "$B" B-m --scene M --mode rt --compute --profile --expect cage_compute_scene_rt --build-name release
```

For software lab testing append `--software`. This authorizes the existing software guard only for this process. A CPU Vulkan device can expose native ray tracing extensions. It does not qualify as physical hardware. Keep the existing rt_runtime device probe and its independent exported-game check. Use `--fixture-only` only to debug scene generation on upstream Godot. Never report such a run for qualification.

## Matrix

- F follows Studio. Fturn rotates ±90°. F25 repeats the MultiMesh stands on a 5 × 5 grid sharing resources and crosses boundaries. The non-scattered scenery remains the centre sector.
- M adds Kiln, a 16 × 16 array, four roughnesses and 17 maps. M32 and M256 isolate the node budget without those textures.
- W retains detail water, the regular orbit and boat. W64 adds a glass panel, a post and 64 lamps. Use --no-mirror with both builds for the zero-contribution pair. The Max variant keeps its original sampling policy.
- Run off, auto, rt and pt separately. Repeat with forced --compute and native Vulkan, and with --compat for raster. Use --profile on both sides for counters, repeat without it for overhead. Use --v2 only on builds implementing it. Check the actual backend, status, coverage and adapter in the outputs.
- Defaults are 1920x1080, 240 warmup and 720 hot frames. Repeat at 2560x1440 and 3840x2160. Pass --capture for poses at 0, 3, 6, 9 and 11.5 s, or --clip 720 for a complete flight. PNGs are display-referred. Linear pre-tonemap buffers, external power/clock/VRAM data, GPU timeline and physical validation must be collected separately. A short software run is a functional check only.
- Record OS, PCI ID, CPU, RAM, VRAM and ReBAR, driver/ICD, clocks, thermals and display session with each batch. Run five pairs in alternating AB, BA order and pass the directories in logical A B order to compare.py. Require the protocol thresholds in at least four pairs. Do not mix resolutions, profiling states or builds. Compare A to B disabled before comparing B disabled to enabled.

## Interpretation

run.json contains input hashes including the binary and fixture sources. manifest.json records device, projection, exposure, geometry and initial placements. JSONL joins delayed RD timestamps to a source marker issued before drawing. The Frame End stamp excludes presentation. Earlier binaries without it have null full-frame time. Viewport stamps identify actual planar draws. Disabled viewports can retain stale counters. Draw arrays are calls, primitives, objects as reported by the renderer. Shadow intervals retain the parallel GI label. CPU traversal and signature exclude the snapshot. Render prepare includes the CPU BVH subinterval. Do not add overlapping measurements. RSS is sampled every 100 ms. Reported video allocation is the rendering server counter, not a physical VRAM measurement.

In CageGraphicsSettings.get_status().runtime.coverage, scan is recomputed per traversal, snapshot describes the last materialized generation. Prefix excludes the hidden tail. Rejections are first-reason counts at each level, secondary reasons are non-additive. The surface/triangle denominator starts after early node selection. Visibility does not imply on-screen visibility. The default path does not request these counters or inject CAGE timestamp commands.

## Experimental instance snapshots

Enable Project Settings → Rendering → Cage → Path View → Experimental Snapshot V2 before starting a project, or append `-- --cage-snapshot-v2` to an engine invocation. The option only selects the geometry representation when the existing tracing policy permits it. Restart without the flag and with the setting disabled for V1. No scene migration or saved resource changes are needed. Direct RenderingServer/GPU-written transforms are outside the MultiMesh resource revision contract. Use resource setters or refresh via MultiMesh.set_buffer.

Use the same binary for the following checks, from the repository root with a real display. The dummy headless renderer returns identity for MultiMesh transforms. test_data.py requests Forward+ for that case.

```bash
pv=modules/cage_rt_preview/pathview
python3 "$pv/embed.py"
git diff --exit-code -- modules/cage_rt_preview/cage_path_view_source.gen.h
python3 "$pv/tests/compile_stages.py" /tmp/cage-stages
python3 "$pv/tests/query_v2.py" "$ENGINE"
python3 tests/freecager_render/gauntlet/test_data.py "$ENGINE"
g=tests/freecager_render/gauntlet/instances
mkdir -p proof/{v1,native,compute}
CAGE_PROOF="$PWD/proof/v1" CAGE_EXPECT_BACKEND=cage_compute_scene_rt "$ENGINE" --path "$g" --audio-driver Dummy -- --cage-force-compute-rt --cage-rt-profile
CAGE_PROOF="$PWD/proof/native" CAGE_EXPECT_BACKEND=vulkan_scene_rt "$ENGINE" --path "$g" --audio-driver Dummy -- --cage-snapshot-v2 --cage-rt-profile
CAGE_PROOF="$PWD/proof/compute" CAGE_EXPECT_BACKEND=cage_compute_scene_rt "$ENGINE" --path "$g" --audio-driver Dummy -- --cage-snapshot-v2 --cage-force-compute-rt --cage-rt-profile
```

For software exercises only, prepend software_ to the expected backend and append --allow-software-lab. Inspect result.json and the engine log together. The test compares colored off-camera instances, a negative nonuniform transform, movement, a tint change, a singular placement, empty and full prefixes, high layers, removal and Off. A transform must increase the top build count once. A color change must leave both build counts unchanged.

A prototype is one local surface at its authored resolution. Each record maps a placement and surface to one prototype, so a multi-surface mesh produces several records. A record stores full light layers, an opaque material binding, inverse basis and world origin, instance tint, orientation and a stable surface tag. Native traversal returns integer instance and primitive IDs. Compute traverses a world tree followed by local trees. Translations are subtracted before inverse scaling to preserve shared corners. Both pathways retain the existing bounded atlas. The limits are 65,536 surface placements, 2,048 candidate nodes and 131,072 unique triangles globally (32,768 locally). Unsupported resources and budgets are reported in snapshot_v2.reasons. Resource observation overflow triggers a conservative full refresh. Skinned, blended and unrecognized shader geometry retains its raster appearance.

### V2 cutouts, material revisions and lifetime

The last two fields of each 160-byte record are a tagged union. Positive z is one plus the absolute uint offset to a linear page (uint width and height followed by RGBA8). Its w is the effective cutoff. Zero denotes an opaque surface. Negative z stores negative grain density for Brushed v1 and w stores grain strength. Linear mask pages follow the 128² color atlas. Up to 16 linear pages share a 16 MiB budget. Sampling uses mip zero at the source dimensions with nearest or bilinear filtering. Coverage is tested before accepting a shadow or shrinking the closest interval. Transparent blending, vertex-alpha scissor and triplanar masks are excluded. Changing an in-use texture invalidates both caches.

Only the shipped shader revisions of Boughs Cutout and Forge Brushed are recognized by SHA-256 and checked uniform types. Boughs uses static card positions, vertex tint, green-channel shading, alpha and optional emission. Wind, backlight and derivative-selected mip levels differ from raster. Brushed estimates the grain footprint from hit distance. Do not treat either adapter as exact raster parity. Check snapshot_v2.adapters, rest_pose_boughs, mask_bytes and reasons.

The instance fixture also tests changes between opaque, half-covered, fully open, and fully covered cards, with a farther hit through the hole. The row upload test checks a 160-byte edit. Run this additional camera and allocation check on both backends using the same environment variables and flags as above. For compute, add --cage-force-compute-rt and change the expected backend. Use a fresh output directory for each run.

```bash
mkdir -p proof/reload-native
CAGE_PROOF="$PWD/proof/reload-native" CAGE_EXPECT_BACKEND=vulkan_scene_rt "$ENGINE" --path "$g" --audio-driver Dummy --script res://reload.gd -- --cage-snapshot-v2
```

This changes scenes twelve times, checks actual center hits and weak references and records RenderingServer buffer usage. The 1 MiB tail spread guard catches large drift on this small fixture. It does not certify long-run physical VRAM behavior. The two production-kernel queries in query_v2.py test opaque and masked closest and shadow rays against independent CPU intersections. For the existing color fixtures set CAGE_PROOF to a writable directory and run the editor with --path tests/freecager_render/quality/rt_material --script res://probe.gd -- --cage-snapshot-v2. Repeat with authored_srgb.

### Physical device matrix (Linux)

Check out the baseline in a separate worktree. Build both editors with identical optimized SCons options, using Python 3.11+ and Pillow for the runner. Set A, B and BASE as above. Pick a fresh directory for each run. Without --execute this only prints the plan.

```bash
g=tests/freecager_render/gauntlet
python3 "$g/hardware.py" "$A" "$B" "$BASE" results --build-name linux-speed --execute
python3 "$g/hardware.py" "$A" "$B" "$BASE" profiles --build-name linux-speed --profile --execute
```

This runs one capture and five timed triplets per scene, resolution and path, with alternating order. B-off and B-on mean V2 disabled and enabled under the same tracing policy. Select --paths off compute on a system without native RT. Run native separately if the baseline lacks support. The runner stops on an unexpected adapter or backend. A missing metric or a coverage change disqualifies a speed comparison. Keep the hardware metadata and external measurements listed above. The matrix alone cannot certify release.

### Static scatter experiment

CageGraphicsSettings.partition_static_multimesh(source, cell_size, displacement = 0.0, max_cells = 128) makes a local XZ grid once, without changing source. On success each dictionary in cells has coord, multimesh and source_indices in source order. The shared mesh stays shared. Keep the original in your document. Use new nodes with the same parent transform, layers, shadow mode and material overrides. Do not mount both sets. Undo by restoring the original nodes. An empty cells array has a reason and requires retaining the original. The API rejects partial prefixes, custom source bounds, 2D and oversized inputs. It assumes static transforms, a local displacement margin that bounds all animated vertices and a material independent of INSTANCE_ID. Do not use this for physics-interpolated or GPU-written instances. Rebuild when source, geometry or displacement changes. Budget the extra scene nodes including the 2,048-node tracing limit.

Studio only opts in for static grass via --cage-forest-cells. The 4 m choice is an experiment. It increases draw calls and can make performance worse. All cameras, shadow cascades and reflection passes keep their own culling. No main-camera visibility prefix is applied. Test F, Fturn and F25 with the same candidate and raster Off. F25 in split mode exceeds the RT node budget and is a raster stress test only.

```bash
g=tests/freecager_render/gauntlet
for scene in F Fturn F25; do
  python3 "$g/run.py" "$B" "$scene-plain" --scene "$scene" --build-name release --capture
  python3 "$g/run.py" "$B" "$scene-cells" --scene "$scene" --build-name release --capture --cells
  python3 "$g/compare_cells.py" "$scene-plain" "$scene-cells"
done
```

The comparison checks the multiset of stamped placement buffers, mesh and shader inputs, layers and shadow flags before comparing camera poses, raster pixels and renderer counters. Use additional uncaptured, interleaved runs for timing. No timing threshold has been met by the experiment.

### Secondary lights and conservative history

With V2, opt in independently using --cage-secondary-lights and --cage-stable-history (Project Settings under Rendering → Cage → Path View, experimental_secondary_lights and experimental_stable_history). Both are disabled by default. In run.py use --v2 --secondary-lights --stable-history. These settings never enable tracing by themselves.

The original list remains active for up to eight lights. Above that, the spatial mode keeps up to 128 ranked eligible local lights, subdivides their world-space centers into bounded groups and tests the actual secondary hit against each group's conservative range. Layers, spot cones, negative energy, fades, per-light shadows and the sun retain their policies. The raster primary never receives a second local-light evaluation. Inspect secondary_candidates, secondary_groups and secondary_overflow. Above 128 the remaining candidates are still omitted.

The history option keys a generation on the camera, world, geometry, attributes, material bindings, transforms, texture contents and light revisions. Repeating an unchanged resource setter can keep history. Actual movement, changes to visibility, surfaces, lighting and camera cuts still use the conservative full reset. No moving-object reprojection or adaptive sampling is implied.

Use the reload.gd command with lights.gd instead. First run without the new options. Repeat in fresh directories with both options, once with native and once with forced compute. The fixture has sixteen strong local lights on a distant object and a seventeenth on the reflected target. It checks mask exclusion, a live intensity change, a single-light reference, a no-op transform and actual displacement. Restoring both options to false and restarting with no experimental flags restores the original behavior.

### Extended coverage (experimental)

Use `--v2 --extended` in run.py, or `--cage-snapshot-v2 --cage-extended-rt` after the engine's `--` separator. No project settings are changed. This permits 128 albedo pages, 128 mask pages within the existing byte budget, 131072 bindings, 16384 nodes and 524288 unique triangles (up to 524288 per surface). Skinned triangle ArrayMeshes and standalone blend shapes use the current pose. Validate combined morph and skin stacks on the target rig. Compare after the skeleton has updated. For ShaderMaterial, a project can explicitly set `material.set_meta("cage_rt_material", pbr)` with a BaseMaterial3D for secondary rays. The proxy uses mesh geometry, must be maintained by its author and appears in proxy_bindings. There is no automatic conversion of arbitrary shader code. Report proxy and deformed counts with accepted instances, surface rejections and triangles.

Extended snapshots pack indexed geometry into V2 streams on the CPU. The pose palette uses named or indexed skin binds and current global bone poses, avoiding asynchronous skeleton readback. The extended path also evaluates multiplicative emission. Recheck custom rigs with corrective modifiers against the authored frame. The analytical two-wave solver in V2 exits only on an exact floating-point fixed point. Run `python3 water_iterations.py` with NumPy for the deterministic algorithm check. It measures function calls, not GPU time. Quay uses its own shader and planar view, so this change does not accelerate its live reflection.

### ARC A770 — unverified physical lab

The restored P1.4 tree is the control for this series. Use a Linux machine with Intel ARC A770, a Vulkan driver, git, Python 3, Pillow, SCons and the usual FreeCager build dependencies. From a clean checkout of this branch run the following. Choose the A770 index printed by the engine (default 0).

```bash
git worktree add --detach ../fc-arc-base 448837f17b56f4e8d5692a5abb3ae188de08f597
export BASE="$(cd ../fc-arc-base && pwd)"
for tree in "$BASE" "$PWD"; do
  (cd "$tree" && scons platform=linuxbsd target=editor dev_build=no optimize=speed debug_symbols=no -j8)
done
export A="$BASE/bin/godot.linuxbsd.editor.x86_64"
export B="$PWD/bin/godot.linuxbsd.editor.x86_64"
g=tests/freecager_render/gauntlet
python3 "$g/hardware.py" "$A" "$B" "$BASE" ../arc-results --arc-a770 --gpu-index 0 --build-name linux-speed > ../arc-plan.json
python3 "$g/hardware.py" "$A" "$B" "$BASE" ../arc-results --arc-a770 --gpu-index 0 --build-name linux-speed --execute
python3 "$g/hardware.py" "$A" "$B" "$BASE" ../arc-profile --arc-a770 --gpu-index 0 --build-name linux-speed --profile --execute
```

All three arms stage identical Studio sources from the candidate. A runs P1.4. B-off uses the candidate without extended coverage. B-on enables extended coverage for the RT paths. All three use V2 with secondary lights and stable history when tracing. The off path is raster for all arms. The launcher rejects CPU devices, a non-A770 name and unexpected backends. If native RT is missing, record it as untested and generate a separate series with `--paths off compute`. Use a new output directory. Capture temperatures, clocks and peak dedicated memory independently. The renderer memory counter and host RSS are separate quantities. Never derive speedup from coverage changes.

### Final captures

See [Final usage](final/README.md). To take a frozen frame without mixing CPU offline work into timings, run a separate capture. On llvmpipe add `--software` and remove the A770 device requirement. This command produces game PNGs, linear EXRs, display-only PNGs and a Final report per scene.

```bash
for scene in F M W; do
  python3 "$g/run.py" "$B" "../final-$scene" --build-name linux-speed --scene "$scene" --mode rt --compute --v2 --extended --stable-history --secondary-lights --capture --warmup 3 --size 384x216 --trace-side 112 --final-samples 12 --final-size 192x108 --final-pose 180 --require-device A770
done
```

For the large instancing check, run the following against the candidate. Keep cells off in this RT series. Inspect snapshot_v2, coverage.main_us.snapshot, skipped counts and acceleration_v2 on each frame before comparing the two builds.

```bash
python3 "$g/run.py" "$B" ../arc-large --build-name linux-speed --scene F25 --mode rt --compute --v2 --extended --stable-history --secondary-lights --profile --warmup 1 --frames 2 --size 256x144 --trace-side 80 --require-device A770
```
