<div align="center">

<img src="docs/media/freecager.svg" alt="FreeCager · Public Engine Edition" width="100%">

**An open game-engine fork with a practical editor for 3D rendering, physics and native code.**

[English](README.md) · [Русский](README.ru.md)

[Quick start](#quick-start) · [Editor MCP](tools/editor_mcp/README.md) · [Capabilities](#capabilities) · [Build and export](#build-and-export) · [Current limits](#current-limits) · [License](#license-and-provenance)

<strong>Source edition</strong> · Linux x86_64 verified · Godot-based · MIT engine core

</div>

---

**FreeCager is the public edition of the engine.** This repository contains the engine and editor source, with the CAGE Studio workspace, optional ray-traced surfaces and scene path tracing, selective mesh deformation, the Cager scripting dialect, and an editor workflow for Rust and C++. The application still displays **CAGE Studio** in the editor.

It is a fork of Godot, not an engine written from scratch. Existing GDScript projects do not have to adopt the new rendering modes, nodes, or scripting language. Open a copy of an existing project before trying it in a different engine build.

**This source snapshot:** [quick guide to the revised tracing presets and native authoring](docs/START-HERE.md).

## Quick start

1. **Build the editor** using the commands in [Build and export](#build-and-export). This is the source repository; the first import does not include executables in Git.
2. **Open [the example project](examples/cage-studio/project.godot)** in the FreeCager editor. The Cartographer’s Workshop and Lantern Quay are editable scenes, not prerecorded previews.
3. Open **CAGE Studio** in the editor’s top bar. You can also find the same page in the project’s graphics settings.
4. Choose **Standard raster** first, then compare **Mirrors only** or **Global path tracing** from the same camera. Check the actual renderer and fallback reason before evaluating an image.
5. In your own scene, select a mesh and use **Mark selected mesh as Mirror**, or add a reflective water surface. The engine finds supported reflection targets without hand-maintained object lists.

<details>
<summary><strong>See the editor and an example scene</strong></summary>

| CAGE Studio | Lantern Quay |
| --- | --- |
| [![Studio panel, showing rendering and scene tools](docs/media/studio.png)](docs/media/studio.png) | [![Lantern Quay, a rendered example scene with reflective water](docs/media/lantern-quay.png)](docs/media/lantern-quay.png) |

These are captures from the engine. The rendering demonstration is not a hardware performance claim.

</details>

## Capabilities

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

## Build and export

The verified target for this source edition is **Linux x86_64**. You need Git, Python 3, SCons 4.4 or newer and a supported C/C++ toolchain. Install the system development dependencies described in the [upstream Linux build guide](https://docs.godotengine.org/en/latest/engine_details/development/compiling/compiling_for_linuxbsd.html). Rust development additionally needs `rustc` for the chosen target. It is not required simply to build the editor.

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

[Scene-wide tracing, AA profiles and trusted native render adapters](docs/RENDERING-LOCATION.md)

## Current limits

- Live tracing requires **Forward+ / Vulkan** and a GPU/driver exposing the required Vulkan ray-tracing features. On unsupported devices, the game keeps raster rendering and can use available reflection probes. Probes are approximate, not per-pixel ray tracing.
- The current path pass targets the main camera and supported opaque geometry. Arbitrary shaders, transparency, skinned or blend-shape geometry, particles, MultiMesh and XR are not fully traced. Limits include **256 instances**, **131,072 triangles**, **8 local lights** and up to **4 specialized water surfaces or reflection probes** in their respective paths.
- The quality presets set a trace-resolution budget, not a promise of a given FPS. Software Vulkan was used for functional image checks; results from that setup do **not** establish physical-GPU performance or parity with Unity HDRP or Unreal Engine.
- The editor and a separate Linux export were tested, including Cager calling Rust and C++, mesh deformation, and persistence of graphics settings. Other OS targets and hardware configurations are not release-verified here.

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
