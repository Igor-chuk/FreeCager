# Native dielectric water witness

Use a windowed runtime with the FreeCager native Cage module. A software
renderer is appropriate for the pixel assertions, not a graphics performance
claim. From source in the editor, open this folder's project and press F5
with the desired user arguments. For an editor CLI:

```sh
ENGINE=/absolute/path/to/FreeCager
DIR="$PWD/tests/freecager_render/quality/water_optics"
mkdir -p /tmp/dielectric-water
"$ENGINE" --path "$DIR" --resolution 480x270 --audio-driver Dummy \
  --rendering-method forward_plus --rendering-driver vulkan -- \
  --out=/tmp/dielectric-water --new-water
```

Omit `--new-water` for the legacy control. It renders from the same
source on an old build for an exact, same-pixel comparison. On the new
build, `--new-water` exercises the independently set roughness, dielectric
index, opacity, shared mesh identity, scene save and reopen, lighting from
the same direct local light, and actual painted pixels from an off-camera
emissive object supplied by a live mirrored view. No environment image or
reflection crop is baked into the fixture. The test also sees through the
transparent surface, confirms another foreground pane still composites,
and checks that the new composition does not use a legacy ray overlay.

## Use from the Inspector

1. Add **CageWaterSurface3D**. Set **Optics** to **Dielectric**. Existing
   nodes stay in **Legacy** and keep their original response.
2. **Surface Mesh** accepts an existing centered, Y-facing PlaneMesh,
   including its original subdivisions. Leave it empty for the built-in
   grid. The optical material is applied on the node only; the same mesh
   resource's own material remains unchanged.
3. Adjust **Surface Roughness**, **Index of Refraction** (water 1.333 is the
   default), **Water Color**, and **Surface Opacity**. The opaque path uses
   the ordinary depth pipeline; lower opacity uses native transparent
   compositing. Turn **Wave Amplitude** down to zero for an exact plane.
4. Without a **Reflection Texture**, this uses the usual environment and
   ReflectionProbe options. For a live planar source, put a second
   Camera3D in a SubViewport sharing the same world, use a camera
   transform reflected across the plane, and exclude the water layer
   using the camera cull mask. Assign a ViewportTexture with the matching
   viewport path. The default **Reflection Flip Y** expects the proper
   mirrored-camera convention used in this fixture. Assigning the same
   view as the receiver is not a valid reflection source.
5. For a non-HDR planar feed in Forward+ or Mobile, optionally enable
   **Color Mipmaps** with **Area (Linear Color)**. This lets roughness
   sample a filtered feed rather than a single sharp level. No extra
   camera or viewport is created automatically; align and animate the
   reflected camera as part of the authored shot.

The planar feed replaces only indirect radiance and leaves native scene
lighting, main depth, and other transparent objects in the ordinary
renderer. Approximate wave distortion, finite camera coverage, and the
presence of native transparent faces have the usual forward-rendering
limits. Opacity is tinted composition, not volumetric transmission or
ray-traced refraction. When Full Path is enabled for a scene, the
Dielectric mode remains on the material pipeline so that the legacy
analytic overlay cannot override that scene's light, reflection source,
or transparency. This does not add tracing of arbitrary shaders on
secondary intersections.
