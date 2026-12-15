"""Optional *independent comparator*. Never imported by the editor or MCP.

blender --background --factory-startup --python-exit-code 1 \
    --python tests/forge_blender.py -- /path/to/evidence/panel.json

Build the same panel using Blender BMesh, then compare polygons, materials
and geometric normals with the actual GUI/MCP test. No import of Forge code.
The Blender process never opens the game project or writes a .blend file.
"""

import json
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

mesh = bmesh.new()
bmesh.ops.create_cube(mesh, size=1.0)
mesh.normal_update()
cap = max(mesh.faces, key=lambda f: f.calc_center_median().z)
for thickness, scale in [(0.2, 0.62), (0, 0.95)]:
    result = bmesh.ops.extrude_discrete_faces(mesh, faces=[cap])
    cap = result["faces"][0]
    for v in cap.verts:
        v.co.x *= scale
        v.co.y *= scale
        v.co.z += thickness
    mesh.normal_update()
for f in mesh.faces:
    f.material_index = int(all(v.co.z > 0.699 for v in f.verts))
assert all(e.is_manifold and e.is_contiguous for e in mesh.edges)
assert len(mesh.verts) == 16 and len(mesh.faces) == 14 and len(mesh.calc_loop_triangles()) == 28


def key(points):
    return tuple(sorted(tuple(round(float(value), 5) for value in p) for p in points))


expected = {key(v.co for v in f.verts): (f.normal.copy(), ("slate", "oxide")[f.material_index]) for f in mesh.faces}
actual = json.loads(Path(sys.argv[sys.argv.index("--") + 1]).read_text())
verts = [v["position"] for v in actual["vertices"]]
assert len(verts) == 16
for face in actual["faces"]:
    normal, finish = expected.pop(key(verts[i] for i in face["indices"]))
    assert normal.dot(Vector(face["normal"])) > 0.99999 and finish == face["finish"]
assert not expected
mesh.free()
print(
    "PASS: Blender",
    bpy.app.version_string,
    "16 vertices; all 14 quads, outward normals and finish groups match (28 triangles).",
)
