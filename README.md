# FreeCager

[Русский](README.ru.md) · [Download 0.0.1-beta.2](https://github.com/Igor-chuk/FreeCager/releases/tag/0.0.1-beta.2) · [Quick start](#quick-start) · [Try Forge](#make-your-first-prop-in-forge) · [Connect an AI assistant](tools/editor_mcp/README.md)

**FreeCager is an independent fork of Godot for building games and modeling 3D props in the same editor.** Use the optional Forge add-on to shape a prop, switch to the 3D scene and press **F6** to test it in context. Your existing GDScript still works. AI tools are optional.

[![Lumen 17, a green portable work light with a curved housing and metal trim, rendered in FreeCager](docs/media/forge-lumen17.png)](docs/media/forge-lumen17.png)

*Lumen 17 was modeled in Forge and rendered in FreeCager. [See the housing in the Forge preview](docs/media/forge-rail-preview.png).*

## Download

[**0.0.1-beta.2 · pre-release**](https://github.com/Igor-chuk/FreeCager/releases/tag/0.0.1-beta.2) includes the editor and a matching release export template. Choose your platform:

- [Windows x64](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/FreeCager-0.0.1-beta.2-windows-x86_64.zip)
- [Linux x64](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/FreeCager-0.0.1-beta.2-linuxbsd-x86_64.zip)
- macOS: [Apple Silicon](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/FreeCager-0.0.1-beta.2-macos-arm64.zip) or [Intel](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/FreeCager-0.0.1-beta.2-macos-x86_64.zip)

[Forge and Editor MCP add-ons](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/FreeCager-0.0.1-beta.2-Forge-MCP.zip) · [SHA-256 checksums](https://github.com/Igor-chuk/FreeCager/releases/download/0.0.1-beta.2/SHA256SUMS.txt)

The Windows beta is unsigned. The macOS apps are ad-hoc signed, not notarized. Try an existing project on a copy first. Project and extension compatibility follows Godot 4.7.2.

## Quick start

1. Extract the editor for your platform and launch it. No compiler is needed.
2. Download the [source ZIP for this release](https://github.com/Igor-chuk/FreeCager/archive/refs/tags/0.0.1-beta.2.zip) and extract it. In the project manager, import [`examples/cage-studio/project.godot`](examples/cage-studio/project.godot). Keep the entire example folder together.
3. Press **F5** to explore the Cartographer’s Room. Use **1** for raster, **2** for mirrors or **3** for path tracing. Press **F10** to see which mode your hardware actually runs.
4. Open [`waterfront.tscn`](examples/cage-studio/waterfront.tscn), press **F6** and change the ripples. Back in the editor, move the lighthouse and run the scene again.

[![Lantern Quay demo with a lighthouse, jetty and their reflections in the water](docs/media/lantern-quay.png)](docs/media/lantern-quay.png)

*Lantern Quay is an editable scene. The screenshot illustrates the effect, not a hardware benchmark.*

## Make your first prop in Forge

With the editor closed, copy [`addons/cage_forge`](tools/editor_mcp/addons/cage_forge) from the add-on package or source tree into your project’s `addons/` folder. Enable **CAGE Forge** in **Project Settings → Plugins**. No Python or AI client is needed for manual modeling.

Open a 3D scene with a **Node3D** root. Select **Forge → + Box**, press **2**, click a face, then press **I** to inset and **E** to extrude. Switch to **3D** to see the same mesh in your scene. Save the scene to keep it editable; export **GLB** for use elsewhere.

[Forge controls](tools/editor_mcp/FORGE.md) · [Curved profiles, edge fillets and preview](tools/editor_mcp/FORGE-WORKFLOW.md)

## Work with an AI assistant

[Editor MCP](tools/editor_mcp/README.md) connects a local client to the open editor. Start with read-only access. Ask it to *“Show the current scene and a screenshot. Find the floor material and explain which objects share it. Don’t edit anything.”* Grant editing, running or scripting permissions only when needed and only for a trusted project.

## More tools

[![CAGE Studio panel with rendering modes, reflection controls and scene tools](docs/media/studio.png)](docs/media/studio.png)

*CAGE Studio reports the active renderer and explains fallbacks. Editor captures here predate the beta version label.*

- **Rendering:** mark a mesh as a mirror, add water and compare raster with optional ray tracing. [Rendering guide](docs/RENDERING-LOCATION.md)
- **Physics:** choose a project profile and make a deformable copy of a selected mesh.
- **Scripting:** keep GDScript or try Cager. Build trusted Rust and C++ components from the editor. [Native authoring and examples](docs/START-HERE.md)

[Build and export](#build-and-export) · [Current limits](#current-limits) · [Repository map](#repository-map) · [License](#license-and-provenance)

<details>
<summary><strong>Feature reference and Cager example</strong></summary>

| Feature | What it does |
| --- | --- |
| **CAGE Studio** | One editor entry for rendering, mirror/water setup, physics profiles, Cager, and native source tools. Reports the available backend and why a requested mode falls back. |
| **Mirrors and water** | Mirrors can be marked in the editor (a mesh named `Mirror` is also recognized); supported off-screen objects can appear in reflections without a target list. `CageWaterSurface3D` provides a finite moving wave surface with reflection controls and wave presets. It does not replace existing custom ocean shaders. |
| **Scene-wide path tracing** | Optional hybrid camera rendering: it preserves native Forward+ primary lighting and traces indirect light across supported geometry. Unsupported surfaces retain raster output where applicable. A separate offline CPU capture is explicitly requested, never silently substituted during gameplay. |
| **Player graphics settings** | Developers can expose an optional **F10** menu or open it from their own UI via `CageGraphicsSettings.open_menu()`. Ray-traced reflections and path tracing have separate **Off / Auto / On when supported** policies. User settings can be saved separately from project defaults. |
| **Physics profiles and deformation** | Choose a project physics profile and create a deformable copy of a selected mesh when needed. The local lattice works alongside the existing physics backend; it is not a replacement for every rigid body or collider. |
| **Cager** | A GDScript-based dialect using `.cager`, with constructs such as `fn` and mutable `let`. Existing `.gd` scripts still work without conversion. |
| **Rust and C++** | Create native source from Attach Script, edit Rust and C++ in the editor, and explicitly build trusted code. Authored properties appear in the ordinary Inspector. The resulting libraries are GDExtensions built for the target platform. |

### Cager in a few lines

```gdscript
extends Node3D

let visits: int = 0

fn _ready() -> void:
    visits += 1
    print("Scene visits: ", visits)

fn show_graphics_menu() -> void:
    CageGraphicsSettings.open_menu()
```

Save as `.cager`, not `.gd`. Existing GDScript and Cager scripts can live in the same project. For Rust and C++, use the **Rust / C++** panel to create a named class, edit its source, and approve a build. Opening a project does not build untrusted native code automatically.

</details>

## Build and export

These commands build **Linux x86_64** from source. You need Git, Python 3, SCons 4.4 or newer and a supported C/C++ toolchain. Install the system development dependencies described in the [upstream Linux build guide](https://docs.godotengine.org/en/latest/engine_details/development/compiling/compiling_for_linuxbsd.html). Rust development additionally needs `rustc` for the chosen target. It is not required simply to build the editor.

```sh
git clone https://github.com/Igor-chuk/FreeCager.git
cd FreeCager

# Editor: the verified X11/XWayland build profile.
scons platform=linuxbsd arch=x86_64 target=editor dev_build=no optimize=debug debug_symbols=no wayland=no accesskit=no -j6

# Matching Linux release template for exported games.
scons platform=linuxbsd arch=x86_64 target=template_release dev_build=no optimize=speed debug_symbols=no wayland=no accesskit=no -j6
```

The editor and template appear in `bin/`. With the flags above, the build outputs normally retain the upstream `godot.linuxbsd.editor.x86_64` and `godot.linuxbsd.template_release.x86_64` filenames; the installed editor UI is branded CAGE. Reduce `-j6` if compilation runs out of RAM.

```sh
./bin/godot.linuxbsd.editor.x86_64 --editor --path examples/cage-studio
```

To export a game, create a **Linux** preset and select the template built from this tree under **Custom Template → Release**. The stock Godot template does not contain FreeCager’s classes. Build Rust/C++ for the export target first, then distribute the exported executable with any libraries and data files copied alongside it.

## Current limits

- Live tracing requires **Forward+ / Vulkan** and a GPU/driver exposing the required Vulkan ray-tracing features. On unsupported devices, the game keeps raster rendering and can use available reflection probes. Probes are approximate, not per-pixel ray tracing.
- The current path pass targets the main camera and supported opaque geometry. Arbitrary shaders, transparency, skinned or blend-shape geometry, particles, MultiMesh and XR are not fully traced. Limits include **256 instances**, **131,072 triangles**, **8 local lights** and up to **4 specialized water surfaces or reflection probes** in their respective paths.
- The quality presets set a trace-resolution budget, not a promise of a given FPS. Software Vulkan was used for functional image checks; results from that setup do **not** establish physical-GPU performance or parity with Unity HDRP or Unreal Engine.
- The editor and a separate Linux export were tested, including Cager calling Rust and C++, mesh deformation, and persistence of graphics settings. The four beta builds passed automated launch and export checks; that does not cover every GPU or driver.

## Repository map

| Path | Contents |
| --- | --- |
| [`editor/`](editor) | Editor UI, including CAGE Studio and scene workflows |
| [`modules/cage_rt_preview/`](modules/cage_rt_preview) | Ray/path rendering, reflective water and runtime graphics settings |
| [`modules/cage_deformation/`](modules/cage_deformation) | Physics profiles and opt-in deformation |
| [`modules/cage_native/`](modules/cage_native) | Native class workflows and the Rust/C++ SDK |
| [`modules/gdscript/`](modules/gdscript) | GDScript implementation, including Cager compatibility |
| [`examples/cage-studio/`](examples/cage-studio) | Editable Workshop and Lantern Quay demos |
| [`docs/STUDIO.ru.md`](docs/STUDIO.ru.md) | Detailed Studio guide in Russian |

For bugs, include the FreeCager revision, platform, renderer and GPU/driver, expected versus actual behavior, and a minimal project if possible. For rendering reports, include the **actual backend**, output and internal trace resolution, and whether the problem persists with raster rendering.

## License and provenance

The engine core retains the [MIT license](LICENSE.txt), [upstream authorship](AUTHORS.md) and [third-party notices](COPYRIGHT.txt). Bundled dependencies can have their own terms. See the [original upstream README](README.upstream.md) and [Godot Engine](https://github.com/godotengine/godot) for provenance. FreeCager is an independent fork, not an official Godot distribution.
