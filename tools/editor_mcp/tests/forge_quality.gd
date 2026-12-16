extends SceneTree
# Native round-trip tests with resolved modifier copies, split normal fans,
# portable PBR maps, and an editable path.
const K = preload("res://addons/cage_forge/kernel.gd")
const D = preload("res://addons/cage_forge/document.gd")
const E = preload("res://addons/cage_forge/exporter.gd")


func _init():
	var start = {"x": 0, "yz": [[1, 0.2], [0.2, 0.6], [-1, 0.3], [-1, -0.5], [1, -0.2]]}
	var end = {"x": 1, "yz": [[1, 0.4], [0.6, 0.6], [-0.8, 0.1], [-1, -0.5], [0.8, -0.6]]}
	var rails = {
		"op": "rails",
		"part": "Crown",
		"sections": [start, end],
		"strips": ["teal", "slate", "steel", "panel", "panel"]
	}
	var built = K.plan(K.empty(), [rails])
	assert(built.has("doc") and K.valid(built.doc))
	assert(built.doc.parts.Crown.m[2] == "teal" and built.doc.parts.Crown.m[3] == "slate")
	var revised = rails.duplicate(true)
	revised["replace"] = true
	revised.erase("strips")
	revised.sections[1].x = 0.913
	var loft = K.plan(built.doc, [revised])
	assert(loft.has("doc") and K.valid(loft.doc))
	assert(loft.doc.parts.Crown.rails.strips == rails.strips)
	assert(is_equal_approx(loft.doc.parts.Crown.v[5].x, 0.913))
	assert(built.doc.parts.Crown.rails.sections[1].x == 1)
	assert(
		(
			K
			. plan(
				built.doc, [{"op": "finish", "part": "Crown", "face": 1, "finish": "ice"}, revised]
			)
			. has("error")
		)
	)
	var damaged = built.doc.duplicate(true)
	damaged.parts.Crown.rails.sections[1].yz.clear()
	assert(not K.valid(damaged))
	rails.sections[1].yz.reverse()
	assert(K.plan(K.empty(), [rails]).has("error"))
	var arc = {"kind": "Polar", "axis": "x", "origin": [0, 0, 0], "count": 10}
	var tube = {
		"op": "tube",
		"part": "Rail",
		"path":
		[[0, 0, 0, 0.05], [0, 0.4, 0.1, 0.07], [0.35, 0.8, 0.15, 0.06], [0.75, 0.8, 0.28, 0.03]],
		"steps": 3,
		"sides": 12,
		"finish": "Grip"
	}
	var ops = [
		{
			"op": "material",
			"part": "Grip",
			"params": {"type": "Knurl", "color": "332c2e", "grain": 0.44}
		},
		{"op": "material", "part": "Coat", "params": {"type": "Alloy", "color": "846f5b"}},
		{"op": "material", "part": "Pillow", "params": {"type": "Hide", "color": "3a332d"}},
		{"op": "box", "part": "Seat", "size": [3, 1, 1], "finish": "Pillow"},
		{"op": "round", "part": "Seat", "face": 4, "width": 0.07, "segments": 4, "finish": "Coat"},
		{"op": "shade", "part": "Seat", "angle": 42, "weighted": true, "uv_scale": 2.44},
		tube,
		{
			"op": "modifiers",
			"part": "Rail",
			"stack": [arc, {"kind": "Mirror", "axis": "z", "pivot": 1.22}]
		}
	]
	var plan = K.plan(K.empty(), ops)
	assert(plan.has("doc"), str(plan))
	var doc = plan.doc
	assert(K.valid(doc))
	assert(doc.parts.Seat.f.size() == 22)
	assert(doc.parts.Rail.tube.path == tube.path)
	var ev = K.evaluate(doc)
	assert(ev.shells.size() == 21)
	for entry in ev.shells:
		var why = K.verify(entry.shell, doc.materials)
		assert(why == "", why)
	var r = tube.duplicate(true)
	r["replace"] = true
	r.path[0][3] = 0.07123
	var replacement = K.plan(doc, [r])
	assert(replacement.has("doc"))
	assert(replacement.doc.parts.Rail.mods == doc.parts.Rail.mods)
	assert(replacement.doc.parts.Rail.tube.path != doc.parts.Rail.tube.path)
	assert(
		K.plan(doc, [{"op": "finish", "part": "Rail", "face": 1, "finish": "steel"}, r]).has(
			"error"
		)
	)
	var test = [
		{"op": "shade", "part": "Seat", "angle": 90},
		{"op": "shade", "part": "Seat", "weighted": 1},
		{"op": "round", "part": "Seat", "face": 1, "width": 5.0},
		{"op": "round", "part": "Seat", "face": 1, "width": 0.1, "segments": 20},
		{"op": "tube", "part": "Other", "path": [[1, 2, 3, 0.1], [1, 2, 3, 0.1]]},
		{"op": "tube", "part": "Other", "path": [[1, 2, 3, 0.1], [2, 2, 3, -0.1]]},
		{"op": "tube", "part": "Other", "path": [[1, 2, 3, 0.1], [2, 2, 3, 0.1], [1, 2, 3, 0.1]]},
		{"op": "modifiers", "part": "Rail", "stack": [arc, arc, arc]},
		{"op": "modifiers", "part": "Rail", "stack": [{"kind": "Polar", "count": 36, "axis": "q"}]},
		{"op": "material", "part": "Grip", "params": {"type": "Hide", "texture": "anything"}}
	]
	for op in test:
		var result = K.plan(doc, [{"op": "finish", "part": "Seat", "finish": "bronze"}, op])
		assert(result.has("error"), str(op))
		assert(doc.parts.Seat.m[0] == "Pillow")
	var node = MeshInstance3D.new()
	node.mesh = K.bake(doc)
	assert(D.consistent(node, doc))
	var mesh = node.mesh
	var smooth = false
	for i in mesh.get_surface_count():
		var mat = mesh.surface_get_material(i)
		assert(
			(
				mat is StandardMaterial3D
				and mat.normal_enabled
				and mat.normal_texture
				and mat.roughness_texture
				and mat.albedo_texture
			)
		)
		var a = mesh.surface_get_arrays(i)
		assert(a[Mesh.ARRAY_TANGENT].size() == 4 * a[Mesh.ARRAY_VERTEX].size())
		var ix = a[Mesh.ARRAY_INDEX]
		for j in range(0, ix.size(), 3):
			var n = a[Mesh.ARRAY_NORMAL]
			if n[ix[j]].dot(n[ix[j + 1]]) < 0.999:
				smooth = true
	assert(smooth)
	var writer = GLTFDocument.new()
	var state = GLTFState.new()
	assert(writer.append_from_scene(node, state) == OK)
	var bytes = writer.generate_buffer(state)
	var report = E.check_round_trip(bytes, mesh, K.summary(doc).triangles)
	assert(report.get("round_trip"), str(report))
	var f = FileAccess.open("res://surface-test.glb", FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()
	var pack = PackedScene.new()
	assert(pack.pack(node) == OK)
	assert(ResourceSaver.save(pack, "res://surface-test.tscn") == OK)
	var obj = (
		ResourceLoader
		. load("res://surface-test.tscn", "", ResourceLoader.CACHE_MODE_IGNORE_DEEP)
		. instantiate()
	)
	assert(
		D.consistent(obj, obj.mesh.get_meta(K.KEY)), "reopened materials/normals must still match"
	)
	obj.mesh.surface_get_material(0).normal_scale = 0.852
	assert(not D.consistent(obj, obj.mesh.get_meta(K.KEY)))
	obj.free()
	node.free()
	print(
		"PASS: tube rebuild, round cap, polar, normals, textures, rollback and TSCN. GLB: ", report
	)
	quit()
