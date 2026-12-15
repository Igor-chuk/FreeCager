# Runtime GPU ray tracing acceptance

Use the editor or release-template executable compiled from the source under test, not the stock editor or a previous release. Run a real window. The fixture enables the root's **Ray tracing** mode on a small procedural scene with three actual nested PackedScenes. For every run, set an explicit expected backend. No feature or platform is qualified by this README alone.

## What fails the run

- Actual backend does not match the expected renderer or the expected driver filters. CPU-only adapters are never accepted as physical.
- The backend claims tracing but does not report composition to the real camera color buffer.
- An emissive red object entirely behind the camera does not change the untagged polished surface. No reflection probe. Geometry, camera, materials, lights, and exposure remain constant between the two frames; only the offscreen instance visibility changes. A raster-only row must not acquire that reflected red object.
- Turning off cast-shadow on four unchanged meshes does not produce a visible lighting gain in the floor region. The raster directional shadow range is limited to 0.35 m; the floor measurement region is about 4–9 m from the camera. The raster-only row requires no caster-induced gain in the same region, so ordinary raster cascades cannot pass the traced-shadow gate.
- Root Off or player Off leaves tracing active; player Off must win over the explicitly enabled root.
- A headless window, stock engine, incorrect executable type, missing output folder, or inability to save evidence occurs.

The resulting directory contains five PNGs, a result.json, and a one-line RT_QA_RESULT summary on stdout. Compare all PNGs and retain the actual driver, adapter and hardware/virtual status alongside each result. A negative/unsupported row is valid evidence that the game ran without RT; it is not evidence that the adapter supports RT. This scene does not qualify performance, water, other material classes, path tracing or physical DXR/Metal ray units.

## Example Linux calls

From the repository root, with paths resolved and the selected display working:

```sh
ENGINE=/absolute/path/to/FreeCager
PROJECT="$PWD/tests/freecager_render/rt_runtime"
mkdir -p "$PWD/qa-out/native" "$PWD/qa-out/forced" "$PWD/qa-out/compute" "$PWD/qa-out/compat"
CAGE_PROOF="$PWD/qa-out/native" CAGE_EXPECT_BACKEND=vulkan CAGE_EXPECT_DRIVER=vulkan \
  "$ENGINE" --path "$PROJECT" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy
CAGE_PROOF="$PWD/qa-out/forced" CAGE_EXPECT_BACKEND=compute CAGE_EXPECT_DRIVER=vulkan CAGE_EXPECT_FORCED=1 \
  "$ENGINE" --path "$PROJECT" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy -- --cage-force-compute-rt
CAGE_PROOF="$PWD/qa-out/compute" CAGE_EXPECT_BACKEND=compute CAGE_EXPECT_DRIVER=vulkan CAGE_EXPECT_NO_NATIVE=1 \
  "$ENGINE" --path "$PROJECT" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy
CAGE_PROOF="$PWD/qa-out/compat" CAGE_EXPECT_BACKEND=raster \
  "$ENGINE" --path "$PROJECT" --rendering-method gl_compatibility --audio-driver Dummy
```

The first two rows are for a physical Vulkan RT GPU; the third requires a physical Vulkan GPU that does **not** expose the necessary Vulkan RT features. A GPU that advertises RT but fails pipeline creation is a separate regression case; do not call the force-compute row proof of native initialization failure. Optional CAGE_EXPECT_ADAPTER_SUBSTRING prevents accidentally testing the wrong card on a multi-GPU system. To exercise location Auto separately, add CAGE_QA_LOCATION_AUTO=1 in a fresh run; omitting it uses explicit root Ray tracing to separate rendering backend selection from scene Auto policy.

Mesa software lab, if its Vulkan stack supports ordinary compute, is suitable for the forced compute test, not for hardware certification. Set expected backend to software-compute and use -- --allow-software-lab --cage-force-compute-rt. In a separate run with neither override and CAGE_EXPECT_BACKEND=raster, verify production never silently selects CPU RT. For native software regression only, if llvmpipe actually advertises both native flags, expected software-vulkan plus -- --allow-software-lab verifies the old native pipeline under lab conditions.

## Platform qualification matrix

| Host / target | Physical rows to run from editor and from exported game | Current distribution caveat |
| --- | --- | --- |
| Linux x86_64 | Vulkan RT supported; real Vulkan graphics adapter without RT features; Compatibility safety | Linux Forward+ needs a Vulkan graphics driver, but compute does not need its RT extension. Compute using the existing RD does not install a separate OpenGL renderer. |
| Windows x86_64 | Vulkan RT supported; real Vulkan without RT; Compatibility safety; D3D12 compute as an independent optional distribution | 0.0.1-beta.1 omits D3D12. If validating a D3D12-capable build, set --rendering-driver d3d12, CAGE_EXPECT_DRIVER=d3d12 and CAGE_EXPECT_NO_NATIVE=1. The source branch's D3D12 driver does not advertise native RT. |
| macOS Apple Silicon | Metal Forward+, explicit root RT and scene Auto, released arm64 app; Compatibility safety | Set --rendering-driver metal, CAGE_EXPECT_DRIVER=metal and CAGE_EXPECT_NO_NATIVE=1. Metal uses SPIR-V translation via RD; a feature flag or Linux shader compile cannot replace a native pixel test. |
| macOS Intel | Real GPU with a supported RD backend, then Compatibility safety | In 0.0.1-beta.1 the Intel app is OpenGL Compatibility only. The source disables native Metal on Intel in platform/macos/detect.py; this artifact cannot run the compute effect. Qualify an Intel-compatible Vulkan/MoltenVK build separately rather than marking this row passed. |
| No physical adapter / software | Raster (no --allow-software-lab); optional force-compute software proof | Software result is never hardware certification or production fallback. |

On macOS open the actual executable inside FreeCager.app/Contents/MacOS. On Windows set environment variables with PowerShell `$env:CAGE_EXPECT_BACKEND='compute'` and similar assignments; use an existing absolute output path. Do not copy the CLI environment syntax from the POSIX commands verbatim to PowerShell.

## Export-origin check

Install the **matching** release template(s), create normal Linux, Windows Desktop or macOS export presets, and export this project as a release (editor may use --headless --export-release when packaging, not when running the result). Use the same project files and export options on each build host, with no checked-in per-machine backend preference. Record the source commit, the host that performed export, the target architecture, executable/package SHA-256, and renderer command-line flags. Then run the shipped game/Contents/MacOS executable from a clean directory, with the original project and source checkout inaccessible. Set CAGE_EXPECT_EXPORTED=1 for the game run and keep the result.json plus PNGs.

A Linux x86_64 convenience exporter uses the provided matching template and emits a game with embedded project data; no sidecar or temporary project survives. Its SHA-256 is printed for reproducibility:

```sh
bash "$PROJECT/export-linux.sh" "$ENGINE" /absolute/path/linux_release.x86_64 /absolute/path/fcrt-acceptance
CAGE_PROOF=/absolute/existing/proof-dir CAGE_EXPECT_EXPORTED=1 CAGE_EXPECT_BACKEND=compute CAGE_EXPECT_DRIVER=vulkan \
  /absolute/path/fcrt-acceptance --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy
```

For proof of runtime selection rather than export origin, run the **same Linux or Windows bundle bytes** on two physical target systems, one with native Vulkan RT and one without native RT but with a suitable graphics compute backend. Native must win on the former with no forcing; compute must win on the latter with no forcing. Exporting on Linux vs macOS is not itself a test: executable and renderer availability on the machine that runs the export are what matter.

## Source and build pointers

- Public 0.0.1-beta.1 distribution specs: https://github.com/Igor-chuk/FreeCager/releases/tag/0.0.1-beta.1
- Linux SCons build options in CAGE-BUILD-RU.txt in the repository root.
- Native Vulkan requires both SUPPORTS_RAYTRACING_PIPELINE and SUPPORTS_BUFFER_DEVICE_ADDRESS. See drivers/vulkan/rendering_device_driver_vulkan.cpp.
- drivers/metal/rendering_device_driver_metal.cpp and drivers/d3d12/rendering_device_driver_d3d12.cpp do not advertise native Vulkan RT. Their GLSL-to-SPIR-V path and platform translation can support compute, but test it with the platform matrix above.

## Fixture calibration (before the portable GPU integration)

The exact public Linux 0.0.1-beta.1 archive was checked against its published SHA-256. With the released executable on Vulkan llvmpipe + Xvfb, **software-vulkan** + lab opt-in passed with 2,128 reflected red pixels and 1,370 isolated shadow pixels at 640×360. The same fixture with neither lab override remained raster and measured 0/0. Headless checks of the project and fixture GDScript use official 4.7.2 only for parsing, not as graphics evidence. The convenience exporter also packed the final fixture with a single embedded-pack executable and no editor feature. On the same exported bytes, software Vulkan RT again produced 2,128/1,370, whereas OpenGL Compatibility produced 0/0. These baseline samples are a fixture control, **not** portable compute qualification.
