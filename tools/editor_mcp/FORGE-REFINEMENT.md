# Forge refinement: comparison baseline

Observed on the actual first Forge workspace and four native orthographic captures, cfe3548. Compared with the supplied 1448 × 1086 four-view sheet and the Nightjar baseline; no Nightjar geometry is authored into the replacement.

- **Front:** the old intake was a bright flat wheel with exposed blades and a rivet-like gold hub. The reference has a recessed, nearly black fan inside a metallic narrow rolled edge; dark braces connect its upper corners to a broad, deeper faceted nose. The blocky extensions need four **flush red reflectors** per side, rather than one white and one gold button.
- **Rear:** the old asset presents a filled circular disk, and the orange tail marker is tiny. The reference presents a tapered recess with shadowed interior, segmented metal lip and full-width red slit. The rear spoiler follows the inward-sloping saddle and the tip has a cut underside.
- **Sides:** old ski tips are symmetric in drop height with a lot of blue; the original's front runners hang noticeably lower and project further forward. The old elongated round pod masks the diagonal segmented panels, saddle reads like an angular hard panel, and pale/bronze broad stripes dominate. Reference body is graphite; expose brushed rings/short rigid supports and make slim plate edges visible without bright stripes. Nightjar resolves these the most closely so far.
- **UI:** 1364 px screenshot, first Forge stage is about 612 px wide, ~45% of window. The docks and internal parts list compete with the model. 127 unfiltered machine names, several single-letter buttons, and an amount spinner doing several jobs. Important contract for the new UI: the viewport dominates; tool discovery, part filtering, dimensions and axes do not require guessing. Preserve safe deletion and native undo.
- **Renderer:** prior evidence reports actual OpenGL 4.5 core / Mesa llvmpipe, Compatibility. No hardware GPU exposed by the current Linux computer. The new preview must say this rather than advertising RT; it should use the actual running FreeCager renderer with separate editor-only look controls. No changes to project or player settings.

## Refinement quick start

In a closed trusted FreeCager project use the existing installer twice, first
with --forge and then without it to install the optional MCP bridge.
For previous installs use --update with each respective command. Enable
CAGE Forge in Project Settings → Plugins; enable FreeCager MCP only if needed.
Open a 3D scene, click Forge. The dockless layout is the default when you first
enter Forge. **Docks** toggles the stock editor panels, **Sidebar** hides
Forge's panel. Both are view choices, not changes to your project.

- **Model:** Add a box and click it in the viewport. The part library shows
  grouped names (use Group__Part in recipes), filters by group or name, and
  follows viewport selection. Choose Part/Face/Edge/Vertex in the list or with
  1/2/3/4. The selected component controls Extrude/Inset/Bevel/Delete Part;
  Delete and Shift+Delete do not remove shapes in component modes. Set separate
  snap and tool values. Set exact Move/Rotate/Scale inputs in the labelled XYZ
  fields and use Apply XYZ (or Enter). Move is relative; rotation is degrees;
  scale is a factor. Existing shortcut X/Y/Z toggles axis constraint for drags.
- **Reference:** choose a cropped local PNG for the intended view, pick Front,
  Rear, Side or Other side, use **Overlay** to set opacity and size and
  **Alt + left-drag** over the viewport to align. It is a session overlay, not
  baked into the model, native screenshot or GLB. Export separate comparison
  frames with the same orthographic scale. The tutorial uses the four supplied
  viewpoints; it does not pretend the image is a metric drawing.
- **Recipe:** place [vanta.json](examples/vanta.json) in the project. Open it
  with Recipe to author the whole editable Vanta in one undo action. The script
  [vanta_recipe.py](examples/vanta_recipe.py) is its original bounded geometry
  source. No Nightjar geometry, textures, executable script or external DCC
  enters the tool or the asset. The side blocks only carry opaque reflectors.
  Ctrl+S writes the editable TSCN. GLB is a mesh/material transfer format.
- **Render:** switch using the top toolbar. Native scene camera and the same
  mesh/materials, no pasted image. Try the Neutral, Warm or Overcast preset;
  change exposure, key direction and strength, shadows, and ground. Forward+
  screen-space effects are requested only against the real Forward+ backend;
  the compatibility preview uses native raster lighting and shadows. **Save
  render scene…** exports a new self-contained TSCN with current camera,
  lights, ground and the mesh; F6 opens it as an actual rendered scene. Optional
  **GPU Auto in saved shot** adds the FreeCager native runtime camera node.
  It is unavailable in the editor and falls back when the runtime device
  does not support it. No RT user preference or project policy is rewritten.

### MCP authoring and render

Existing forge_edit stays atomic; its typed schema adds:
- profile: a simple counter-clockwise XY outline, positive Z depth and
  optional XY sweep; concave polygons are triangulated on the caps only.
- lathe: ordered [x, positive_radius] stations with 3–64 angular sides and
  optional one material per band; axial returns can form a recess. The last
  cap must be right of the first. Crossed profiles are rejected.

forge_render with no args reports backend, device, actual shadow/effects
booleans and runtime trace capability. Pass settings and current scene_id +
version to change only the editor preview. forge_view supports explicit
orthographic frame_size in units and target XYZ; forge_capture gives the
native frame. forge_shot requires a new project-local .tscn path, scene_id/version,
edit permission and confirm=true. Optional trace=true is runtime-only GPU
Auto; use existing graphics/play tools to verify whether a run actually
composes traced camera color. The editor never advertises raster as RT.

### Comparison and independent replication

[forge_recipe.gd](tests/forge_recipe.gd) builds the JSON in FreeCager, exports
GLB and reimports to check outward winding, normals, topology count and bounds.
[forge_editor.py](tests/forge_editor.py) runs real editor/stdio with new
render controls and legacy safety checks. Use --recipe examples/vanta.json
and --isolated-x11 for real pointer/keyboard on an isolated 1364 × 992 test
display. The standalone preview is an ordinary CAGE scene.

For the comparison sheet, put tests/forge_compare.gd in an isolated project
with the Forge addon installed. Pass an output directory and the three GLBs
as user arguments following --; name the GLBs Vanta.glb, Mistral.glb and
Nightjar.glb respectively. Use a graphical FreeCager backend, not --headless.
The project script uses one camera, four directions and matched lighting,
uniformly rescales each side length to 5.12 units, and aligns floor/center.
Create the sheet from the four-view reference and image outputs with
tests/forge_compare_sheet.py (Pillow, directory, source PNG, output PNG).
The supplied reference's two side widths and frontal heights are not an
orthographic calibration, so scale them explicitly and disclose it.
Keep reference/Nightjar files outside the source tree.

Silhouette-mask overlap on this particular alignment improved from about
0.55 across all Mistral views to 0.65 front/rear and 0.78 on both sides for
Vanta; Nightjar remains ahead (~0.69 front/rear and ~0.91 sides). This is
a coarse image-based check, not a reconstruction accuracy ground truth or
artist-speed benchmark. Texture character and fit of details still favor
Nightjar. The goal of surpassing it isn't established by this candidate.

Test platform: FreeCager 4.7.2 Linux x86_64, actual OpenGL Compatibility on
llvmpipe. Verified native lights, shadows, raster preview, typed guards,
editor-to-runtime scene output, export and reopen. Forward+ effects and
native hardware RT were not visually verified on this software device.
