# Primary lighting, real reflected content, temporal stability

Use a **drawn** viewport, not a headless software renderer. Start with the same camera, exposure, graphics settings, output size and quality preset on both builds. A 2560×1440 output does not imply the indirect trace is performed at 2560×1440. Record driver/device and the runtime's trace/compose/output sizes. Do not equate Mesa llvmpipe with hardware Vulkan RT or the performance of an Intel Arc.

## A reproducible 1440p comparison

Import the shipped Cartographer’s Room project (also in `examples/cage-studio`) once with the editor. Do **not** overwrite the user's own demo or profile. Set paths for each engine under test; scripts can be run by absolute path. Use distinct XDG data/config directories so saved game-graphics settings do not leak between tests. Example for Linux, inside an actual graphical session:

```sh
ENGINE=/path/to/freecager-editor
ROOM=/path/to/Cartographers-Room
QA=/path/to/engine-sources/tests/freecager_render/quality
PROOF=$PWD/proof
export XDG_DATA_HOME="$PROOF/data" XDG_CONFIG_HOME="$PROOF/config"
"$ENGINE" --headless --editor --path "$ROOM" --import
for m in raster rt path; do
  mkdir -p "$PROOF/$m"
  CAGE_TEST_QUALITY=1 CAGE_TEST_MODE="$m" CAGE_PROOF="$PROOF/$m" \
    "$ENGINE" --path "$ROOM" --rendering-method forward_plus --rendering-driver vulkan \
    --resolution 2560x1440 --audio-driver Dummy --script "$QA/compare_room.gd"
done
```

For deliberately software-only QA the final additional arguments are `-- --allow-software-lab`. To test the portable compute route explicitly pass `-- --cage-force-compute-rt` (add `--allow-software-lab` **only** on a software test host). Do not use either override to infer hardware qualification.

`compare_room.gd` saves the first composed image, three static frames with and without the real overhead lamp, and a known pure camera rotation. The fourth aligned image moves 1.65°. The four projected witnesses permit a homography which is valid at every depth for this rotation. `frames.json` records route, frame count, internal/compose/output dimensions and actual adapter; its last four timings include a GPU readback, not PNG encoding and not a gameplay FPS measurement. For comparable performance run the two engine builds **sequentially**, without concurrent load, ideally using native device timestamps.

```sh
python3 "$QA/compare.py" old/raster old/rt new/rt old/path new/path > comparison.json
```

The Python comparison needs NumPy, Pillow and SciPy. It reports stationary temporal RMS and p95, lamp-on minus lamp-off brightness, spatial high-frequency changes vs raster on the first frame, and frame-to-frame changes during camera rotation, with raster changes subtracted after reprojection. Units are display luma codes out of 255, not physical luminance; true reflected detail can also contribute to a high-pass or motion metric. Compare the lossless images at 100%.

## Independent functional witnesses

Substitute `light_contract.gd` for `compare_room.gd`, use a fresh output directory per mode. It builds a 640×360 scene with nine local lamps. The first eight cannot physically illuminate the receiver and only the ninth can. The same test toggles an offscreen emissive panel behind the camera: the matte receiver must now receive **additional diffuse light only in path mode**. The result is checked against drawn pixels as well as the actual runtime route.

Run the existing [RT runtime fixture](../rt_runtime/README.md) separately, with the editor **and a game exported with its corresponding release template**. Removing a fully offscreen post must remove its reflected pixels; disabling the casters beyond the directional shadow range must change the shadow pixels. Turning off RT at the root and in the player settings must return to the raster image. These tests are complementary: calm images alone are not proof that the rays do anything.

**Indirect denoising.** In global path mode four à-trous passes use receiver identity, projected depth planes, normals, reflected-hit identity and radiance variance. Diffuse radiance is divided by albedo before filtering and remodulated after it. Rough conductors have a shorter filter radius and sharp conductors keep the conservative resolver. The raw reprojected history is never replaced with the spatially filtered result. No such buffers/passes are added to ordinary Scene RT or raster; primary lighting, albedo edges and sky are not filtered. At Balanced 1440p the two 8-byte/sample scratch buffers use 26,219,520 bytes (~25.0 MiB). Status reports the actual bytes and whether the reconstruction was available.

## Multisampled Full Path and transmission

```sh
ENGINE=/path/to/FreeCager
QA="$PWD/tests/freecager_render/quality"
PROOF=$(mktemp -d)
CAGE_PROOF="$PROOF" "$ENGINE" --path "$QA/msaa_project" \
  --script "$QA/msaa_contract.gd" --rendering-method forward_plus \
  --rendering-driver vulkan --audio-driver Dummy --fixed-fps 24
```

This checks linear-light readback, not visual preference. An off-camera light
must illuminate a wall both with no MSAA and real 4× MSAA. The transparent pane
must transmit half the underlying light, the coverage at slanted edges must
survive, and halving exposure must apply once. The test covers water reflection,
resize and switching off. Optionally add `--write-movie "$PROOF/output.png"`
before any user arguments to exercise Movie Maker. For CPU Vulkan diagnostics
only, add `-- --allow-software-lab`; another run with `--cage-force-compute-rt`
tests FreeCager's portable path separately.

Only on a Vulkan device known to support 1× and 4× but not physical 2×, pass
`--expect-2x-to-1x` among the user arguments. The Viewport request must remain
2× while its actual render buffers use 1× and do not resolve a single sample.
