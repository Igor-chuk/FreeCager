# Portable RT query tests

These tools exercise the compact GPU BVH independently of the full renderer. Run the separate [camera and export fixture](../../../../tests/freecager_render/rt_runtime/) as well: a query test or a shader compile does not prove that the correct pixels reach the game.

## Shader and traversal

* `python3 compile_stages.py /tmp/freecager-stages` compiles the **actual** embedded GLSL for native raygen, hit, any-hit, miss, compute tracing, indirect irradiance reconstruction, edge coverage and composition. It needs Python and libshaderc (no Godot or GPU).
* `python3 query_conformance.py /path/to/FreeCager --driver vulkan --require-integrated-builder` requires a working graphics display and a RenderingDevice editor build. Use `--driver metal` or `--driver d3d12` on a build that supports that driver. Do not pass `--headless`. Removes temporary test projects on exit. On an older engine, omit `--require-integrated-builder` to validate the GPU shader only with an **independently packed reference BVH**.
* All 3,576 query results are checked against an independent brute-force float64 Möller–Trumbore oracle: closest primitive, distance, barycentrics, occlusion, reversed/parallel/negative-zero directions, clipped inclusive endpoints, exact duplicate distance, masks, and shadows-only/non-casting meshes. For any-hit, multiple legal blockers are permitted, but the actual returned blocker must pass the oracle on both visibility and distance. Readback is test-only. Scene fixtures cover compositor output, not performance or physics.

The production fallback uses a single engine-owned rendering device, not a second EGL context. An immutable CPU-built BVH is uploaded once per scene snapshot; **per-ray traversal, shading, shadows, reflections and composition stay on that rendering device**. A software Vulkan device is still software and must never be reported as a physical-GPU result.

## Offline Metal syntax translation

Compile the portable stages to SPIR-V, then use the same SPIRV-Cross implementation bundled in the engine to generate macOS Metal Shading Language source. From the repository root, paste into Bash:

```bash
T=modules/cage_rt_preview/pathview/tests
X=thirdparty/spirv-cross
D=$(mktemp -d)
python3 "$T/compile_stages.py" "$D"
c++ -std=c++17 -O0 -I"$X" -Ithirdparty/spirv-headers/include/spirv/unified1 \
    "$T/metal_translation.cpp" "$X"/{spirv_msl,spirv_glsl,spirv_cross,spirv_parser,spirv_cross_parsed_ir,spirv_cfg}.cpp -o "$D/to_msl"
for stage in COMPUTE_TRACE DIFFUSE MASK COMPOSE; do
    for tier in tier1 tier2; do
        "$D/to_msl" "$D/$stage.spv" "$tier" "$D/$stage.$tier.metal" || exit 1
    done
done
```

This checks generated **source only**, not the Apple Metal compiler, driver bindings, resource limits or performance. Platform qualification still requires real Metal dispatch and saved game output.
