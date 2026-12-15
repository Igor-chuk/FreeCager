# Scene rendering in FreeCager

## Pick the scope, not the objects

Select the **root of the edited 3D scene → Scene rendering · Ray tracing**. No controller node is required. The setting is stored in the scene and supports Undo. If the root is a plain Node with 3D children, it also gets the selector.

| Root override | What the main viewport requests |
|---|---|
| Use project mode | Existing project/player configuration. A legacy authored path node keeps ownership; a second compositor is not added. |
| Auto | With **three or more actual instanced scenes** in this 3D world, request RT shadows and reflections on a compatible physical GPU with Forward+. Vulkan RT takes precedence; CAGE GPU Compute is the fallback where the active RenderingDevice supports it. Zero through two do not qualify. Plain nodes, the root itself and other SubViewport worlds do not count. Removing the third instance reverses the decision. |
| Off | Disable the global pass and suspend local legacy path controllers for this scene. |
| Scene ray tracing | Request RT for this world even below the threshold. Includes direct meshes on the root and meshes in instanced children. Uses traced off-screen specular reflection and extends the first directional light's shadow beyond its native cascade range. Inside the range and on local lights the primary surface retains its native shadow. Does not enable diffuse path tracing. |
| Full path tracing | Camera-wide hybrid: authored primary lighting plus path-traced indirect diffuse/specular light on supported surfaces. Not an offline reference integrator. |

An explicit player Off vetoes the corresponding effect. An explicit root override suspends legacy controllers without editing them. Existing projects default to their original project configuration; new projects created in this editor start with Auto. The **editor**, not the player, posts a notice at eligibility. No hardware RT device means raster fallback, not CPU gameplay tracing. Inspect `CageGraphicsSettings.get_status()` to see the request **and actual backend**; a request is not proof of hardware execution.

The scene RT path includes supported opaque PBR triangles and reflects eligible objects behind the camera without a mirror tag. Ordinary surfaces weight their reflection using roughness, metallic and Fresnel; a matte floor is not a mirror. A named Mirror remains available for an ideal mirror. The analytic water path supports up to four specialized water surfaces. Transparent/custom-shaded, skinned/morphed surfaces, particles, MultiMesh, other camera worlds and XR are not all traced. Such surfaces use raster rendering and may be absent from reflected content. Frame limits: 256 selected meshes, 131,072 triangles, one directional and up to eight local lights **for shading secondary ray hits**. Native primary lighting is not limited to this light list. Special ideal mirrors and water are shaded from traced hits. Global path mode adds indirect light, so check interactions with pre-existing probes/SSR/baked GI; this is not a universal estimator of exclusive light transport. The render status reports skipped geometry, primary lighting and maximum secondary sample budget.

In global path mode indirect lighting alone uses a multiscale variance- and geometry-guided reconstruction. The albedo texture, direct highlights and the full-resolution raster image are not spatially smoothed. Rough metallic surfaces get a smaller reconstruction footprint than matte receivers. Check `diffuse_filter_active` and `diffuse_filter_bytes` in the runtime status; the ordinary Scene RT mode does not allocate these buffers.

## Native-resolution defaults

**Project → Game Graphics → Quality → Optimization profile** offers Existing, Auto, 2D, 3D, Off and Custom. In a pure 2D scene Auto skips unused main-viewport 3D without filtering text or pixel art. In 3D on RenderingDevice, with no explicit AA or upscaler and original resolution, it uses spatial SMAA; authored occluders can enable occlusion culling. It does not silently reduce resolution, textures or physics accuracy. Project-specific FXAA/MSAA/TAA/upscaling wins. Off releases settings owned by the profile; Custom leaves them to the author.

SMAA is a quality trade-off, **not an FPS optimization on every device**. On a low-power device compare Off/Custom with the native AA modes. Optical aliasing and subpixel transparency cannot be guaranteed to vanish in every scene. Ray-only edge refinement follows the quality tier and affects a separate subset of pixels; primary raster AA and RT sampling are not interchangeable.

## Frame reconstruction and native adapters

Use **Game Graphics → Quality → Frame reconstruction**: native/bilinear, built-in AMD FSR 1/2 or trusted native adapter. Render scale remains author controlled. FSR2 and external adapters use Forward+; a non-RT screen reconstruction adapter does not enable RTX ray tracing.

**Choose / replace native adapter** selects a versioned FreeCager ABI adapter, not an arbitrary commercial DLL. Verify the origin and SHA-256, then approve. Changing projects or library content requires fresh local trust; editor previews never execute the library. Press Play to run it. Export copies the trusted adapter into `render_providers/` next to the executable; no default scan of the current directory and no driver or swapchain hooking. Only accept libraries whose code and dependencies you trust: native code runs with game-process permissions. Missing/replaced, incompatible or declining adapters fall back. The runtime exposes why and separate frame/reset counters.

See the [C ABI](../modules/cage_rt_preview/provider/cage_render_v1.h) and [working Vulkan reference](../examples/render-providers/reference.cpp). Build the latter on Linux x86_64 from the source tree:

```sh
c++ -O2 -std=c++17 -shared -fPIC -Ithirdparty/vulkan/include examples/render-providers/reference.cpp -o reference.cagerp.so
```

Copy it into your test project, then explicitly select it. It records a real nearest-neighbour blit in a host-provided Vulkan command buffer; deliberately coarse output is useful for testing replacement. It is not a neural upscaler. For a compute adapter the host lends sampled HDR, reverse-Z depth and motion, writable HDR output, input/output dimensions, temporal jitter, reprojection, reset and timing. Never retain a command buffer, submit/present it or change the device. Acquire private state in create and release it in destroy. A rejected frame must not partially write; the engine initializes output and falls back on subsequent frames. Mono, Vulkan, Windows/Linux x86_64 is the v1 adapter contract. Only Linux was tested here.

| Technology | Status in this change |
|---|---|
| AMD FSR 1 / FSR 2 | Built-in engine paths; FSR2 camera-cut resets and correct AMD time/FOV units. Not FSR 3/4 or frame generation. |
| NVIDIA RTX RT | Existing Vulkan RT device capability, independent of DLSS. Actual GPU/driver must support the requested pipeline and buffer addresses. |
| [NVIDIA Streamline / DLSS](https://github.com/NVIDIA-RTX/Streamline), [Intel XeSS](https://github.com/intel/xess) | No bundled or qualified vendor adapter. Raw SDK DLLs are not drop-in renderers. Each requires SDK-specific glue, device requirements and testing on supported systems. |
| [AMD FidelityFX SDK](https://gpuopen.com/manuals/fidelityfx_sdk/getting-started/migrating-to-fsr-3-1/) | Newer versions are **not** implied by the existing FSR2 backend. |
| [Apex ANR](https://github.com/apex-compute/ANR) | No native SR/RR/FG integration is claimed. The public FG beta targets an OptiScaler-compatible path; ABI v1 does not own presentation, generates no intermediate frames, and does not hook vendor DLLs. |

Reproducible project fixtures are in [tests/freecager_render](../tests/freecager_render). Hardware and software results should be reported separately.
