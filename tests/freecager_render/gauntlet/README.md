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
