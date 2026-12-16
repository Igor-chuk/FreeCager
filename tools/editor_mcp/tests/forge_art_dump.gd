extends SceneTree
# Diagnostic only. Load Forge's public JSON operation batches; dump evaluated
# shells without any imported GLB, then optionally save the still editable TSCN.
const K = preload("res://addons/cage_forge/kernel.gd")
const Exporter = preload("res://addons/cage_forge/exporter.gd")


func _init():
	var q = OS.get_cmdline_user_args()
	var plans = JSON.parse_string(FileAccess.get_file_as_string(q[0]))
	var doc = K.empty()
	for operations in plans.batches:
		var plan = K.plan(doc, operations)
		if plan.has("error"):
			printerr(plan)
			if plan.has("failed_index"):
				printerr(operations[plan.failed_index])
			quit(1)
			return
		doc = plan.doc
	assert(K.valid(doc))
	var report = K.summary(doc)
	var out = []
	for r in K.evaluate(doc).shells:
		out.append({"name": r.part, "v": r.shell.v.map(K.xyz), "f": r.shell.f})
	var f = FileAccess.open(q[1], FileAccess.WRITE)
	f.store_string(JSON.stringify({"shells": out, "summary": report}))
	f.close()
	if q.size() >= 4:
		var world = Node3D.new()
		world.name = "VantaShowcase"
		var n = MeshInstance3D.new()
		n.name = "Vanta"
		n.mesh = K.bake(doc)
		world.add_child(n)
		n.owner = world
		var scene = PackedScene.new()
		assert(scene.pack(world) == OK)
		assert(ResourceSaver.save(scene, q[2]) == OK)
		# Force a reload of the editable source and verify the whole bake.
		var reload = (
			ResourceLoader.load(q[2], "PackedScene", ResourceLoader.CACHE_MODE_IGNORE).instantiate()
		)
		var D = load("res://addons/cage_forge/document.gd")
		var read = D.read(reload, "Vanta")
		assert(not read.has("error") and D.consistent(read.node, read.doc))
		reload.free()
		var gltf_mesh = K.bake(doc, false, false)
		n.mesh = gltf_mesh
		var writer = GLTFDocument.new()
		var state = GLTFState.new()
		assert(writer.append_from_scene(n, state) == OK)
		var bytes = writer.generate_buffer(state)
		var rt = Exporter.check_round_trip(bytes, gltf_mesh, report.triangles)
		assert(rt.has("round_trip"), str(rt))
		f = FileAccess.open(q[3], FileAccess.WRITE)
		assert(f.store_buffer(bytes))
		f.close()
		world.free()
		print(rt)
	print(
		"FORGE ART parts/shells/triangles ",
		report.parts.size(),
		" ",
		report.evaluated_shells,
		" ",
		report.triangles
	)
	quit()
