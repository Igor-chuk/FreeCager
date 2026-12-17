# Compatibility camera render clip plane

Run a **windowed** FreeCager desktop OpenGL build from this tree. Headless/dummy rendering cannot run the pixel fixture.

```sh
ENGINE=/absolute/path/to/FreeCager
DIR="$PWD/tests/freecager_render/camera_clip_plane"
export CAGE_PROOF=/absolute/path/to/writable/empty/output
"$ENGINE" --path "$DIR" --resolution 640x384 --audio-driver Dummy --script probe.gd
```

The test uses ordinary opaque and transparent materials. Two cameras share the gallery but clipping is applied to only one. It verifies fragment-accurate clipping of a mesh that straddles the plane, depth removal in front of a retained background object, transparency, the untouched camera, viewport restoration, ray/projection invariants, moving the camera with a fixed plane and scene serialization.

In a planar reflection scene, use `Camera3D.render_clip_plane = Plane(Vector3.UP, 0.0)` on the mirrored camera to keep the positive half-space. A zero normal restores legacy behavior. Compatible rescalings of the normal and offset keep the same geometry. Non-finite or unrepresentable distances are rejected without changing the stored or rendered plane. The fixture logs expected errors for these deliberately invalid input tests. This is a visual clipping operation, not a change to the camera projection or shadow maps; it does not widen the reflection image or add a physically coupled water surface.
