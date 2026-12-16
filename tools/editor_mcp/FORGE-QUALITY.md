# CAGE Forge • hard-surface authoring / Cinder

Cinder is a new static game-art study. It was laid out by hand from the supplied four views. It uses no Nightjar geometry, external DCC scene, camera-dependent mesh, projection texture or downloaded materials. The small side housings contain decorative red lenses. The model has no rig, physics or simulated systems. The comparison target is the supplied Nightjar **asset**, not feature parity with the Blender application.

## Try it in FreeCager

From `tools/editor_mcp`, install or update `addons/cage_forge` in a closed test project with `python install.py --project /path/to/project --forge` (add `--update` for an existing installation). Enable **CAGE Forge** in Project Settings → Plugins. The MCP plugin is optional. No engine build is required.

1. Copy [cinder.json](examples/cinder.json) into the project. Open a scene with a Node3D root, switch to **Forge → Recipe** and load the file. The result is one editor undo step. Save as a TSCN for the editable source; exporting a GLB transfers the evaluated geometry and materials, not the controls. The optional [source recipe](examples/cinder.py) reproduces the JSON with the Python standard library. Forge accepts data, not Python.
2. In **Part**, filter for `Cowl__Shell`. Open **Path…**. Each station has its own X position and corresponding YZ corners. Change a single corner or add a midpoint, choose an axial finish strip, and apply. Toggle Undo/Redo. The UV and normal settings live under **Surface…**; the strip finish runs along the entire length, not just one triangle. For a new object use **Add shape → Rail loft**.
3. Filter `Controls__Lever`, choose **Path…**, change the radius at one bend and verify the mirrored pair. `Core__Grid` and `Core__Tie` are individual physical runs and arrayed ties in the honeycomb, not a grille image. `Seat__Cushion` combines an elliptical section loft with separate piping, stitches and a Hide PBR finish.
4. Select `Bell__Petal` to change the number of repeated details under **Modifiers…**. `Bell__Bowl` has a real recessed profile and bands of different materials. For a rolled edge on a box, select its planar cap in **Face**, choose **Round…** and set the inset width, height, segment count and rim finish. This adds topology, not a normal-map imitation.
5. The **Render → Softbox** preset adds a local floating-point studio sky and controlled highlights. Native lighting, ground and camera are local to the preview. Save a separate render scene to use F6. Optional GPU Auto is runtime-only; a raster preview or saved node is not evidence that hardware RT ran.

## Typed MCP and limits

Keep using the versioned `forge_inspect` → `forge_edit` (dry run) → `forge_edit` (`dry_run=false, confirm=true`) flow. Use the returned [guard, draft PNG and framing options](FORGE-WORKFLOW.md) to chain edits. Reinspect on any stale guard. No permission changes, custom executable shader input or new transport. Legacy single-array recipes still work. A recipe document can also use `{"batches":[... ]}` with 1–6 arrays of up to 128 operations; GUI recipe import prepares the complete document before committing once. Each **MCP** edit remains a separate bounded transaction of up to 128 operations. The Cinder example uses 5 batches.

- `rails`: 2–64 strictly increasing local X sections; each `{"x": ..., "yz": [[y,z], ...]}` is a strictly convex counterclockwise YZ polygon, 3–32 matching corners. Optional `strips`: one finish per longitudinal edge. `replace=true` accepts a complete section list or just curve settings (steps 1–8 and/or zero-based linear_spans). Unspecified transforms, finishes and controls remain attached. `forge_inspect(..., part=...)` returns `geometry.rails`.
- `tube`: 2–32 `[x,y,z,radius]` controls, positive radius, 4–32 sides, 1–8 samples per span. One sample follows the polyline. Higher settings interpolate a smooth path using transported local frames. Use `replace=true` and the inspected path, sides and steps to rebuild the attached tube. Invalid turns, radii and degenerate polygons fail validation.
- Both operations create ordinary editable polygons. Shading and modifier edits preserve controls. Whole-part finish assignment also preserves them. Direct geometry, component painting and duplication detach controls on the changed part rather than losing local edits in a subsequent rebuild. Undo can restore the source.
- `round`: outward cap extension along its normal; constant planar inset and quarter-ellipse profile, 1–8 segments, independent width and height. Requires a convex cap with room; not an unrestricted all-edge bevel.
- `shade`: crease threshold 0–89°, optionally area-weighted corner normals, optional hard finish boundaries and 0.01–100 UV tiling multiplier. Flat is the legacy default. Split normal fans never bridge disconnected shells.
- `Polar` in a `modifiers` stack: 2–32 total copies around XYZ origin / X, Y or Z axis. Mirror and Array still work. Evaluation is bounded by 256 source parts, 768 shells, 65,536 vertices and 98,304 faces before surface splitting.
- `Alloy`, `Enamel`, `Hide` and `Knurl` are deterministic 128² embedded base-color, roughness and normal maps with per-face box-projected UVs and tangents. They are standard PBR materials in both TSCN and GLB; UVs overlap by design and are **not** a unique unwrapped lightmap. Existing custom Brushed shader still has only a base-PBR GLB projection. The new exporter seeds the new textured GLB's normal Godot `.import` metadata to keep embedded maps inside the asset rather than unpack adjacent files. No existing destination or import settings are overwritten.

## Reproduce the checks

These are tests, not required runtime dependencies. Set `FC` to the actual editor binary, `P` to a disposable project with the Forge addon installed, and `QA` to an external output directory. The supplied comparison GLBs and artwork stay outside the source tree. Run editor-input tests on **isolated** desktops only; they operate a real window. The independent Blender tests read geometry; they do not save or replace the asset.

```sh
mkdir -p "$QA/frames" "$QA/details"
cp tests/forge_*.gd examples/cinder.json "$P/"
for script in forge_kernel forge_load forge_quality; do
  "$FC" --headless --path "$P" --script "res://$script.gd"
done
"$FC" --headless --path "$P" --script res://forge_recipe.gd -- res://cinder.json res://Cinder.tscn res://Cinder.glb
python tests/forge_editor.py "$FC" --recipe examples/cinder.json --output "$QA/editor" --isolated-x11
python tests/forge_editor.py "$FC" --output "$QA/small" --compact-x11
blender -b --factory-startup --python-exit-code 1 --python tests/forge_import_quality.py -- "$P/Cinder.glb"
"$FC" --headless --path "$P" --script res://forge_contacts.gd -- res://Cinder.tscn "$QA/contacts.json"
blender -b --factory-startup --python-exit-code 1 --python tests/forge_contacts.py -- "$QA/contacts.json"
"$FC" --path "$P" --rendering-method gl_compatibility --script res://forge_compare.gd -- "$QA/frames" "$P/Cinder.glb" "$QA/Nightjar.glb" "$QA/Vanta.glb"
"$FC" --path "$P" --rendering-method gl_compatibility --script res://forge_details.gd -- "$QA/details" "$P/Cinder.glb" res://Cinder.tscn "$QA/Nightjar.glb" "$QA/Vanta.glb"
python tests/forge_quality_sheet.py "$QA" "$QA/reference.png"
```

[forge_quality_sheet.py](tests/forge_quality_sheet.py) requires Pillow and DejaVu Sans. Its measured frames use the unchanged 760 × 512 orthographic protocol from [the previous comparison](FORGE-REFINEMENT.md), scaled to a shared 5.12 model length, centered and floor aligned. Reference views are scaled to 5.12 width on the sides and 2.73 height on the ends. Mean brightness, surface fidelity and depth are **not** measured by the silhouette. Use the matched-camera PBR pair, the neutral detail panels and the shared clay pass to check those separately. The TSCN vs GLB contact sheet is a separate reimport comparison.

### Observed on the Linux test machine

FreeCager 4.7.2, OpenGL Compatibility, Mesa llvmpipe. No GPU RT, Forward+ performance, Windows build or speed-vs-Blender claim. The actual editor test covers user input and native renderer controls, save, reopen, second export, and read-only rejection. Isolated 1280 × 720 tests include exact-number fields, GUI edits to loft stations, tubes, polar stacks, normals and cap rolls with undo/redo.

Cinder: 205 editable source parts, 481 operations, 735 evaluated shells, 52,560 triangles, 26 materials including eight using 24 embedded maps. Blender 4.3.2 loaded the GLB with custom normals and UVs; no inverted corner normals relative to face normals and no zero-area UV triangles. A separate polygon BVH overlap test found one connected **contact** group across 735 shells. Like assembled hard-surface props, these are deliberately overlapping pieces, not a single Boolean-unioned manifold or a fabrication mesh.

| Source | Front error | Rear error | Left error | Right error |
| --- | ---: | ---: | ---: | ---: |
| Cinder | 8.6177% | 11.7725% | 4.4002% | 4.4055% |
| Nightjar | 28.6596% | 31.2348% | 7.2759% | 6.6639% |
| Vanta Fit | 11.2618% | 12.6189% | 6.5984% | 6.5194% |

Only the side views pass the requested <5% threshold. The front and rear still differ, especially at the controls and ventral silhouette. The [incompatible end-view bound](FORGE-REFINEMENT.md#what-the-5-request-can-measure) explains why one mesh cannot pass all four under the original conditions; it does not explain away all remaining error. The end-view trim and depth of every detail still need a visual judgement, not an IoU claim. The older Vanta Fit GLB (here named Vanta.glb) is a later study than the original example in this branch.

SHA-256 of the specific comparison inputs:

- Four-view PNG: `3bcddf11bccf6eb452d6f0d389f7b754e677af362513e21ee7c250c458ad5df4`
- Nightjar GLB: `7672636d394d323a84fcddbbe6522093261a4e3dd69de5aa4bee302fb1ffa043`
- Vanta Fit GLB: `4aeb9035cac7732e2d1c123d86823c66f97e288bc98953e231fe7fbe21edb25b`
- Cinder GLB: `d2a958a68a9fca4f6992d45642269ef8c1fd4fb893c859948884ee24abdc13d3`
