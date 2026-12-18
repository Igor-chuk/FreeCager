# Final offline CPU rendering

Build FreeCager with GDScript and the bundled TinyEXR module. The new ClassDB type is inactive unless a caller creates a job. It never replaces a game camera, compositor, settings or player mode. Capture on the main thread once the scene, camera and animations are ready. For example, from a Node script with a Camera3D child,

```gdscript
func film():
    var job := CageFinalRenderer.new()
    var cfg := {"width":1920,"height":1080,"samples":256,"depth":6,"noise":.02,"seed":7450}
    var file := "user://take.fcfilm"
    if job.begin(self,$Camera3D,cfg) != OK: return
    print(job.get_status())
    if FileAccess.file_exists(file) and job.resume(file) != OK:
        push_error("Resume rejected, preserve this file and inspect the scene")
        return
    var last := Time.get_ticks_msec()
    while not job.step(32):
        var stop := Input.is_key_pressed(KEY_ESCAPE)
        if stop or Time.get_ticks_msec() - last > 60000:
            if job.checkpoint(file) != OK:
                push_error("Could not save accumulation")
                return
            last = Time.get_ticks_msec()
            if stop: return
        await get_tree().process_frame
    for layer in ["beauty","denoised","error","samples","albedo","normal","depth"]:
        if job.save_exr("user://take-" + layer + ".exr",layer) != OK:
            push_error("EXR write failed for " + layer)
```

Each call advances up to the requested number of 8 × 8 tiles. Keep access to a job serial. It holds a frozen copy of V2 streams and a two-level BVH. No changes after begin affect a job. Use a distinct file per job on a local filesystem with atomic replacement. A successful checkpoint replaces the previous file only after writing and flushing the sibling temporary file. The previous checkpoint survives an interrupted write. Keep a backup against disk failure. Version 1 stores native CPU accumulators for the same build and architecture, plus scene and payload digests. Rebuild the same frame and options before resuming. Incompatible, truncated or modified state is rejected before replacing the live estimate.

Linear scene-referred RGB is accumulated in double precision. Camera exposure, tone mapping and display transfer are left to grading. The default 6 interactions use Lambert diffuse and GGX reflection, analytic lights, emissive triangles, an environment hemisphere and power-heuristic MIS with the reciprocal BSDF-hit weights. Diffuse and glossy rays use roulette after three interactions. Optional aperture radius and focus distance are in world units. Perspective and orthogonal projections are supported. Set linear Color options sky and ground to replace the background approximation.

The error pass gives a luminance standard error from running moments. A positive noise option tests standard error relative to mean luminance with a 0.02 floor every eight samples from sample 16, requiring two consecutive passes. A zero value always runs the fixed sample count. Rare paths can undermine early estimates. Use fixed samples for reference renders. Denoising applies three edge-aware à trous passes with first-hit normal, depth, albedo and variance guides in separate storage. Beauty always retains the original estimate. Samples and depth are scalar RGB passes. The distance guide is measured along the ray from the near plane.

Review skipped surfaces, proxies, masks and ignored lights in get_status before accepting a frame. V2 texture limits apply. Unsupported custom shaders, participating media, negative lights, transparency and refraction are not reconstructed. The emitter importance table covers up to two million triangles. Others remain visible to BSDF rays. Allow about 80 bytes per pixel for accumulation alone, plus geometry, images and scratch storage. Independent tiles run on the engine worker pool. Set parallel to false to use the calling thread only.

## Cross-process regression

Run in a temporary project with an absolute editor path in ENGINE and this directory as the working directory.

```bash
export FILM_DIR="$(mktemp -d)"
echo 'config_version=5' >"$FILM_DIR/project.godot"
cp check.gd "$FILM_DIR/"
"$ENGINE" --headless --path "$FILM_DIR" --script res://check.gd -- --interrupt
"$ENGINE" --headless --path "$FILM_DIR" --script res://check.gd -- --verify
cat "$FILM_DIR/report.json"
```

This checks a mid-pass restart against a continuous render, invalid state rejection, HDR EXR round trip, adaptive stopping and denoising against an independent 128-sample reference. No new library is linked. The in-tree TinyEXR notices in COPYRIGHT.txt and thirdparty/tinyexr apply. Integrator and filter are original code under the project license.

## Authored displacement

A ShaderMaterial may provide a PackedFloat32Array in `cage_final_waves`. Each group of eight floats gives world frequencies kx, kz, angular speed, local amplitude xyz, second-harmonic coefficient and UV.y exponent (0, 1 or 2). The phase uses the shader's time uniform. Final evaluates the authored sum of sine terms minus their second-harmonic cosine terms before BVH construction, recomputes geometric normals and uses analytic slopes for vertical waves on planar surfaces. The safety budget is two million deformed faces. Check wave_overflow and proxy_bindings. In interactive extended RT the proxy keeps the undeformed mesh. The raster shader is unchanged.

## Rendering a saved scene

Set PROJECT to an absolute project directory, ENGINE to the built executable and the working directory to the repository root. Start in an empty output directory. With a fixed simulation speed the same settle count reproduces a deterministic scene, provided the project uses deterministic inputs.

```bash
runner="$PWD/tests/freecager_render/gauntlet/final/render.gd"
"$ENGINE" --headless --path "$PROJECT" --fixed-fps 60 --script "$runner" -- \
  --scene=res://shot.tscn --out=/tmp/shot-01 --width=1920 --height=1080 \
  --samples=256 --depth=6 --noise=0.02 --seed=7450 --settle=3 --interval=60
```

Create a file named STOP in the output directory to checkpoint and stop at the next batch boundary. Remove STOP and repeat with `--resume`. The `--pause-after-batch` flag exercises an intentional interruption. Use `--serial` to disable the worker pool and `--camera=path/to/camera` to override the active camera. Preserve completed files in their own directory. Overwriting a previous beauty output requires `--replace`. Checkpoints store unfiltered linear moments. An abrupt termination can lose work since the most recent checkpoint.

For a custom sky, use the same command with a window and Forward+ in place of `--headless`. A live rendering device is needed to bake a 512 × 256 radiance panorama before starting the CPU integrator. A flat color or the explicit linear sky/ground options work without it. Inspect baked_sky and approximate_sky in the report. Color ambient fill is used for secondary directions without a panorama. Exponential fog attenuates the camera segment and adds the environment fog color. This is an aerial perspective approximation, without volumetric light transport. The angular diameter of directional lights controls soft shadow sampling.

Final also recognizes the built-in opaque CageWaterSurface3D. The local two-wave displacement uses the current phase, wavelength and amplitude, even if the surface is rotated. Its analytic gradients and the legacy tint, metallic and roughness controls are captured independently of the game compositor. The translucent dielectric mode with external reflection feeds remains outside this adapter.
