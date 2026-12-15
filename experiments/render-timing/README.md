# GPU timing instrumentation (optional)

`git apply experiments/render-timing/gpu-markers.patch` adds Vulkan timestamp markers bracketing FreeCager drawing. Build the instrumented engine separately. The span includes all views and the resolving blit, excludes present and the desktop compositor, and is not interchangeable with CPU-side wall time or FPS. Use only a physical device for hardware claims. The optional patch has no effect on a normal build of this branch.

This repository contains the engine-side instrumentation only, not the Pirateship project, benchmark scene, or binaries.
