# FreeCager: editor and editable examples

- Run `freecager-editor-linux-x86_64` after extracting the archive. The editor toolbar still labels its graphics hub **CAGE Studio**.
- Open the example project **Cartographer’s Room** to compare **1** raster, **2** mirrors and **3** path tracing with the same camera. Begin with **Balanced** and use **F10** to see actual support and render sizes. At a 1920×1080 3D viewport, the presets trace at 960×540, 1280×720, and native 1920×1080 respectively. Existing manually selected trace limits remain valid.
- Open **Native Workshop** for real Rust and C++ scene components. In your own project, select a node and choose **Attach Script**. Pick a native language or use a `.rs` or `.cpp` source path. Opened native source files use language-specific icons and syntax coloring.
- Select **Build Rust / C++** and explicitly approve compiling trusted sources. Python, a C++ toolchain, and `rustc` for Rust are development prerequisites. If prompted, reopen the project after the first registration. Authored properties live in the regular Inspector, and compiled code drives node behavior through the generated integration binding. Do not edit the generated binding instead of the native source.
- For a standalone Linux export, set the included Linux release template in **Custom Template → Release**. Keep the native libraries next to the executable if the exporter placed them there.

On unsupported devices the engine uses raster/probes, not automatic live CPU tracing. Hardware performance is not inferred from the functional tests on software Vulkan. This package targets Linux x86_64.
