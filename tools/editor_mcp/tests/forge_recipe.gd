extends SceneTree
const K = preload("res://addons/cage_forge/kernel.gd")
const E = preload("res://addons/cage_forge/exporter.gd")


func _init():
	var paths = OS.get_cmdline_user_args()
	var ops = JSON.parse_string(FileAccess.get_file_as_string(paths[0]))
	var result = K.plan(K.empty(), ops)
	if result.has("error"):
		printerr(result)
		if result.has("failed_index"):
			printerr(ops[result.failed_index])
		quit(1)
		return
	assert(K.valid(result.doc))
	var mesh = K.bake(result.doc)
	var edited = Node3D.new()
	edited.name = "VantaShowcase"
	var n = MeshInstance3D.new()
	n.name = "Vanta"
	n.mesh = mesh
	edited.add_child(n)
	n.owner = edited
	var pack = PackedScene.new()
	var err = pack.pack(edited)
	assert(err == OK)
	assert(ResourceSaver.save(pack, paths[1]) == OK)
	var writer = GLTFDocument.new()
	var state = GLTFState.new()
	var preview_mesh = n.mesh
	n.mesh = K.bake(result.doc, false, false)
	assert(writer.append_from_scene(n, state) == OK)
	n.mesh = preview_mesh
	var output = writer.generate_buffer(state)
	var report = E.check_round_trip(output, mesh, K.summary(result.doc).triangles)
	assert(not report.has("error"), str(report))
	var f = FileAccess.open(paths[2], FileAccess.WRITE)
	assert(f.store_buffer(output))
	f.close()
	print(report)
	edited.free()
	quit()
