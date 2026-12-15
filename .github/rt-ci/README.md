# RT runtime platform CI

Push the candidate to `rt-runtime/platform-ci`. This workflow does not modify
the default branch, a release, or a tag. It builds the editor and release
template from the workflow's exact commit, exports a PCK, deletes the imported
project, and verifies that the native template can open the exported scene and
find the tracing classes. The PCK is next to the executable and has the same
base name, as in a desktop export. CI artifacts contain both executables, the
test pack, provenance, licenses and SHA-256.

The matrix covers Vulkan builds on Windows x86_64, Metal on Apple Silicon,
and OpenGL Compatibility on macOS Intel. The last row is a no-RT safety
check, not Intel Mac GPU tracing support. A GPU-capable Intel Mac build
needs a compatible RenderingDevice driver; the native Metal driver in this
checkout is ARM-only.

For a real render, unpack the job artifact, use the game executable next to
its PCK, and follow `GPU-FIXTURE.md` (omit `--path` for the packaged game).
On macOS Apple Silicon use Forward+ with `--rendering-driver metal` and
`CAGE_EXPECT_BACKEND=compute`. On Windows use Forward+ with
`--rendering-driver vulkan`. Save `result.json` and the rendered PNGs.
The headless job deliberately does not claim that a GPU produced reflections
or shadows.
