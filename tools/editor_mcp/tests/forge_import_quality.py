"""Independent read-only Blender check; no scene, model or textures are authored.

blender --background --factory-startup --python-exit-code 1 \
    --python tests/forge_import_quality.py -- /path/to/Cinder.glb
"""

import json
import struct
import sys
from pathlib import Path

import bpy

path = Path(sys.argv[sys.argv.index("--") + 1])
data = path.read_bytes()
assert data[:4] == b"glTF"
length = struct.unpack_from("<I", data, 12)[0]
gltf = json.loads(data[20 : 20 + length])
assert len(gltf["meshes"]) == 1
assert all("bufferView" in image and "uri" not in image for image in gltf["images"])
textured = set()
for material in gltf["materials"]:
    pbr = material["pbrMetallicRoughness"]
    if "baseColorTexture" in pbr:
        assert "normalTexture" in material and "metallicRoughnessTexture" in pbr
        textured.add(material["name"])
assert {"Graphite", "SeatSkin", "Tread", "Nickel"}.issubset(textured), textured
primitives = gltf["meshes"][0]["primitives"]
for prim in primitives:
    assert {"POSITION", "NORMAL", "TEXCOORD_0", "TANGENT"}.issubset(prim["attributes"])
triangles = sum(gltf["accessors"][p["indices"]]["count"] // 3 for p in primitives)
bpy.ops.wm.read_factory_settings(use_empty=True)
assert "FINISHED" in bpy.ops.import_scene.gltf(filepath=str(path), merge_vertices=False)
objects = [obj for obj in bpy.context.scene.objects if obj.type == "MESH"]
assert len(objects) == 1
obj = objects[0]
mesh = obj.data
mesh.calc_loop_triangles()
assert len(mesh.loop_triangles) == triangles
assert len(mesh.materials) == len(gltf["materials"])
assert mesh.uv_layers.active and mesh.has_custom_normals
assert all(5.1 < x < 5.2 if i == 0 else 2.6 < x < 3.0 for i, x in enumerate(obj.dimensions))
for name in textured:
    material = mesh.materials[name]
    slots = [node for node in material.node_tree.nodes if node.type == "TEX_IMAGE"]
    assert len(slots) >= 3 and all(node.image and node.image.size[0] > 0 for node in slots)
normals = [item.vector.copy() for item in mesh.corner_normals]
uvs = [item.uv.copy() for item in mesh.uv_layers.active.data]
min_dot = 1.0
bad_uv = 0
for face in mesh.loop_triangles:
    assert face.area > 0
    alignment = min(face.normal.dot(normals[i]) for i in face.loops)
    min_dot = min(alignment, min_dot)
    a, b, c = [uvs[i] for i in face.loops]
    bad_uv += int(abs((b - a).cross(c - a)) < 1e-12)
assert min_dot > 0 and not bad_uv, (min_dot, bad_uv)
print(
    "PASS",
    bpy.app.version_string,
    "triangles",
    triangles,
    "materials",
    len(mesh.materials),
    "textured",
    len(textured),
    "images",
    len(gltf["images"]),
    "min geometric alignment",
    min_dot,
    "degenerate UVs",
    bad_uv,
    "dimensions",
    tuple(obj.dimensions),
)
