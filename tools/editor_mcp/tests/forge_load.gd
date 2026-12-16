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
	var kit = {
		"v": [{"op": "box", "part": "Rail", "at": [0, 0, 0.9]}],
		"array": {"kind": "Array", "offset": [1.25, 0.0, 0.0], "count": 3},
		"mirror": {"kind": "Mirror", "axis": "z"},
	}
	var plan = (
		K
		. plan(
			K.empty(),
			(
				kit.v
				+ [
					{
						"op": "material",
						"part": "Coat",
						"params": {"type": "Brushed", "color": "80858d", "grain": 0.8}
					},
					{"op": "finish", "part": "Rail", "finish": "Coat"},
					{"op": "modifiers", "part": "Rail", "stack": [kit.mirror, kit.array]},
				]
			)
		)
	)
	assert(plan.has("doc"), str(plan))
	assert(K.valid(plan.doc))
	assert(K.summary(plan.doc).evaluated_shells == 6)
	assert(K.summary(plan.doc).triangles == 72)
	assert(plan.doc.parts.Rail.f.size() == 6)
	var edited = MeshInstance3D.new()
	edited.mesh = K.bake(plan.doc)
	assert(edited.mesh.surface_get_material(0) is ShaderMaterial)
	assert(D.consistent(edited, plan.doc))
	var bands = plan.doc.parts.Rail.mods.duplicate(true)
	bands[0].enabled = false
	var disabled = K.plan(plan.doc, [{"op": "modifiers", "part": "Rail", "stack": bands}])
	assert(K.summary(disabled.doc).evaluated_shells == 3)
	assert(edited.mesh.get_meta(K.KEY).parts.Rail.mods[0].get("enabled", true))
	var swapped_a = K.plan(
		plan.doc,
		[{"op": "modifiers", "part": "Rail", "stack": [{"kind": "Mirror", "axis": "x"}, kit.array]}]
	)
	var swapped_b = K.plan(
		plan.doc,
		[{"op": "modifiers", "part": "Rail", "stack": [kit.array, {"kind": "Mirror", "axis": "x"}]}]
	)
	assert(K.summary(swapped_a.doc).min != K.summary(swapped_b.doc).min)
	assert(K.bake(plan.doc, false, false).surface_get_material(0) is StandardMaterial3D)
	edited.mesh.surface_get_material(0).set_shader_parameter("grain", 0.03)
	assert(not D.consistent(edited, plan.doc))
	for illegal in [
		{"op": "material", "part": "Another", "params": {"type": "Brushed", "source": "exec"}},
		{
			"op": "modifiers",
			"part": "Rail",
			"stack": [{"kind": "Array", "count": 0, "offset": [1, 0, 0]}]
		},
		{
			"op": "modifiers",
			"part": "Rail",
			"stack":
			[
				{"kind": "Array", "count": 12, "offset": [1, 0, 0]},
				{"kind": "Array", "count": 12, "offset": [1, 0, 0]},
				{"kind": "Array", "count": 12, "offset": [1, 0, 0]}
			]
		}
	]:
		assert(K.plan(plan.doc, [illegal]).has("error"))
	edited.free()
	print("Forge material/modifier assertions passed.")
	print(result)
	quit(0 if ok and result.get("round_trip") else 1)
