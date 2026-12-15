extends SceneTree
# Compile the complete plug-in on the target engine and test binary GLB,
# including geometry and winding after decoding it as a new scene.
const P = preload("res://addons/cage_forge/plugin.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
const D = preload("res://addons/cage_forge/document.gd")
const E = preload("res://addons/cage_forge/exporter.gd")


func _init():
	var doc = (
		K
		. plan(
			K.empty(),
			[
				{"op": "box", "part": "Shell", "size": [2, 1, 1], "chamfer": 0.25},
				{
					"op": "extrude",
					"part": "Shell",
					"face": 1,
					"distance": 0.21,
					"inset": 0.33,
					"finish": "steel"
				}
			]
		)
		. doc
	)
	var node = MeshInstance3D.new()
	node.mesh = K.bake(doc)
	var ok = D.consistent(node, doc)
	node.mesh.surface_get_material(0).roughness = 0.1
	ok = ok and not D.consistent(node, doc)
	node.mesh = K.bake(doc, false)
	var writer = GLTFDocument.new()
	var state = GLTFState.new()
	ok = ok and writer.append_from_scene(node, state) == OK
	var result = E.check_round_trip(
		writer.generate_buffer(state), node.mesh, K.summary(doc).triangles
	)
	node.free()
	print(result)
	quit(0 if ok and result.get("round_trip") else 1)
