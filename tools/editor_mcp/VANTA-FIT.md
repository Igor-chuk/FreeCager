# Vanta: measured refit

This is a nonfunctional, fictional game prop authored as editable Forge
profiles, lofts, revolved shapes and individually named parts. The four-view
raster informed the refit; no Nightjar/Blender geometry was loaded into the
authoring passes. Nightjar's GLB is loaded **only** by the comparison renderer.

## Open or replay it

Open `VantaFit.tscn` in a FreeCager project with CAGE Forge installed, select
the Vanta mesh and open Forge. This is the editable source: 96 source parts,
179 evaluated shells and 12,988 triangles. Expand part groups to edit e.g.
canards, handlebar, seat, nozzle collar or nose. Edit Mirror and Array on
the actual source part; open Materials for painted graphite, emissive
details and the Brushed shader. Use Forge's Front, Rear and side cameras and
the model's own GLB/PBR or use Render for the native source shader. Rendering
evidence here is real FreeCager Compatibility raster on Linux/llvmpipe;
hardware RT was not exercised. GLB stores evaluated geometry and base PBR,
not Forge editing data, stacks or the engine-specific surface grain shader.

To replay from empty source, generate the same recipe with
`python examples/vanta_fit.py`. Send the four operations arrays from
`examples/vanta_fit_batches.json` in order to `forge_edit` (see
[FORGE.md](FORGE.md)). Begin with an empty model, dry run and confirm each
array with the fresh scene/version for that call, and save the scene.
Alternatively, the Recipe dialog imports each individual array. The arrays
are kept under the 128-operation per-transaction limit by design.
No binaries or reference images need to be checked into the repository.

## Reproduce the comparison

The source raster is the 1448x1086 four-view reference from the brief
(SHA-256 `3bcddf11bccf6eb452d6f0d389f7b754e677af362513e21ee7c250c458ad5df4`).
Use a scratch project with the add-on; copy in `tests/forge_art_dump.gd`,
`tests/forge_compare.gd`, and the recipe(s). With `$PROJECT` and `$OUT` as
absolute paths, and an isolated display for rendering:

```sh
"$EDITOR" --headless --path "$PROJECT" --script res://forge_art_dump.gd -- \
  res://vanta_fit_batches.json "$OUT/evaluated.json" res://VantaFit.tscn "$OUT/Vanta.glb"
"$EDITOR" --audio-driver Dummy --path "$PROJECT" --script res://forge_compare.gd -- \
  "$OUT" "$OUT/Vanta.glb" "$OUT/Mistral.glb" "$OUT/Nightjar.glb"
python tests/forge_compare_sheet.py "$OUT" ORIGINAL.png "$OUT/Comparison.png"
python tests/forge_art_differences.py "$OUT" ORIGINAL.png "$OUT/Differences.png"
```

The first command force-reloads the editable scene and verifies that the
saved mesh and source agree. It independently reimports its encoded GLB and
checks topology, normals, winding, material slots and bounds.
`tests/forge_art_guide.py` projects the closed-shell coordinates onto the
same plane as the raster, intersects the paired 2D silhouettes to extract
cross-section guides, and reports bounded component transform suggestions.
It never emits geometry. Shapes were refined individually, including the
folded cheeks around a negative-space inlet, the rotary-looking recessed
face, round nozzle and staged depth, handlebar rake, upholstery and vent
bezel. The runtime/display topology comes from Forge operations, not a
silhouette shell.

The threshold is not achieved. The native silhouette scores were:

| View | Vanta refit | Blender Nightjar | Vanta error (1 − IoU) |
| --- | ---: | ---: | ---: |
| Front | 88.74% | 71.34% | 11.26% |
| Rear | 87.38% | 68.77% | 12.62% |
| Left | 93.40% | 92.72% | 6.60% |
| Right | 93.48% | 93.34% | 6.52% |

See the exact pixel counts in the difference sheet's JSON. All meshes use one scale (length 5.12 model units), camera,
floor/center alignment and render procedure. The original side views are
length-calibrated; the independent original end views are height-calibrated
to the same side-view height, not separately stretched to agree.
The numbers are **silhouette IoU**, not evidence of superior total art
quality, modeling speed, or agreement of every contour and surface detail.

Under a strict common-scale orthographic interpretation, even the best
translation of the exact front mask against the mirrored rear produces
about 89.46–89.56% IoU depending on threshold. Projection of the same
geometry along opposite axes gives the same mirrored mask. By the Jaccard
triangle inequality this bounds the worse of its two end-view scores by
about 94.79%; that is below 95% even if all geometric authoring were
otherwise ideal. See `tests/forge_reference_limit.py` and keep the original
four-view result separate from any future selection of a master view or a
geometrically consistent reference.
