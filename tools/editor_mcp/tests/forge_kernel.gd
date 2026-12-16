extends SceneTree
const K = preload("res://addons/cage_forge/kernel.gd")
var checks = 0
var failures = 0


func check(yes, label):
	checks += 1
	if not yes:
		failures += 1
		printerr("FAIL: ", label)


func _init():
	var start = K.plan(K.empty(), [{"op": "box", "part": "Hull", "size": [2, 1, 1]}])
	if not start.has("doc"):
		printerr(start)
		quit(1)
		return
	var doc = start.doc
	check(K.valid(doc), "valid document")
	var tray = (
		K
		. plan(
			K.empty(),
			[
				{
					"op": "profile",
					"part": "Plate",
					"outline": [[-1, 0], [1, 0], [0, 1]],
					"depth": 0.15,
					"sweep": [0.2, 0.1]
				},
				{
					"op": "lathe",
					"part": "Cowl",
					"radial": [[0, 0.8], [1, 0.7], [1, 0.61], [0.65, 0.56], [0.3, 0.45]],
					"sides": 48,
					"bands": ["carbon", "satin", "gunmetal", "void"]
				},
			]
		)
	)
	check(tray.has("doc") and K.valid(tray.doc), str(tray.get("hint", "new profiles valid")))
	if tray.has("doc"):
		check(K.summary(tray.doc).triangles == 484, "two closed authored solids")
		var radial = tray.doc.parts.Cowl
		check(K.normal(radial, radial.f[2]).dot(Vector3.UP) > 0.9, "outer lathe faces outward")
		check(K.normal(radial, radial.f[2 + 3 * 48]).dot(Vector3.UP) < -0.9, "recess faces inward")
	var bad = K.plan(
		K.empty(),
		[{"op": "lathe", "part": "Cowl", "radial": [[0, 0.8], [1, 0.21], [1, 0.63], [0.65, 0.12]]}]
	)
	check(bad.has("error"), "reject crossed radial profile")
	for op in [
		{"op": "extrude", "face": 1, "distance": 0.2, "inset": 0.2},
		{"op": "inset", "face": 5, "inset": 0.1},
		{"op": "bevel", "edge": [6, 7], "width": 0.08},
		{"op": "transform", "edge": [0, 1], "delta": [0, 0.2, 0]},
		{"op": "transform", "vertex": 2, "delta": [0.05, 0.1, 0]},
		{"op": "transform", "face": 2, "rotate": [8, 0, 0]},
		{"op": "duplicate", "as": "Fin", "mirror": "z", "delta": [0, 0, 1]},
		{"op": "finish", "face": 2, "finish": "steel"},
		{"op": "box", "part": "A", "chamfer": 0.25, "rotate": [4, 50, 5]},
		{"op": "cylinder", "part": "B", "length": 2.5, "radius": 0.35},
		{
			"op": "loft",
			"part": "C",
			"rings": [[-1, 0, 0, 0.2, 0.1], [0, 0.3, 0, 0.5, 0.3], [1, 0.25, 0, 0.35, 0.2]],
			"chamfer": 0.45
		}
	]:
		op["part"] = op.get("part", "Hull")
		var result = K.plan(doc, [op])
		check(result.has("doc") and K.valid(result.doc), str(op) + str(result.get("hint", "")))
		if not result.has("doc"):
			continue
		var mesh = K.bake(result.doc)
		check(mesh.has_meta(K.KEY), "mesh holds editable document")
		var tris = 0
		for i in mesh.get_surface_count():
			var a = mesh.surface_get_arrays(i)
			var indices = a[Mesh.ARRAY_INDEX]
			var v = a[Mesh.ARRAY_VERTEX]
			var n = a[Mesh.ARRAY_NORMAL]
			for j in range(0, indices.size(), 3):
				var face = Plane(v[indices[j]], v[indices[j + 1]], v[indices[j + 2]])
				check(face.normal.dot(n[indices[j]]) > 0.999, "Godot winding " + str(op))
				tris += 1
		check(tris == K.summary(result.doc).triangles, "face triangulation")
	for op in [
		{},
		{"op": "unknown"},
		{"op": "bevel", "edge": [0, 6], "width": 1},
		{"op": "bevel", "edge": [0, 1], "width": 90},
		{"op": "extrude", "face": 1, "distance": 0},
		{"op": "extrude", "face": 2.25, "distance": 1},
		{"op": "inset", "face": 1, "inset": 1},
		{"op": "transform", "scale": [-1, 2, 1]},
		{"op": "transform", "vertex": 8, "delta": [0, 1, 2]},
		{"op": "transform", "vertex": 0, "edge": [0, 1], "delta": [0, 1, 2]},
		{"op": "transform", "face": 1, "delta": [-2, 0, 0]},
		{"op": "transform", "delta": [0, NAN, 0]},
		{"op": "box", "part": "X", "size": [1, 1, 0]},
		{"op": "delete"},
		{"op": "finish", "finish": "missing"},
		{"op": "loft", "part": "X", "rings": [[1, 0, 0, 1, 1], [0, 0, 0, 1, 1]]}
	]:
		op["part"] = op.get("part", "Hull")
		var result = K.plan(doc, [{"op": "transform", "delta": [10, 0, 0], "part": "Hull"}, op])
		check(result.get("failed_index") == 1, str(op))
		check(doc.parts.Hull.v[0] == Vector3(-1, -0.5, -0.5), "atomic rollback")
	print("FORGE_KERNEL ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
