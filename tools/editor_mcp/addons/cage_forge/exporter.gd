@tool
extends RefCounted
const K = preload("kernel.gd")
const D = preload("document.gd")


static func path_valid(path, extension = "glb"):
	if (
		not path is String
		or not path.begins_with("res://")
		or path.length() > 512
		or path.get_extension().to_lower() != extension
		or "\\" in path
		or "::" in path
	):
		return false
	var base = "res://"
	for s in path.substr(6).split("/"):
		if not s.is_valid_filename() or s.begins_with(".") or s.to_lower() == "addons":
			return false
		var folder = DirAccess.open(base)
		if not folder or folder.is_link(s):
			return false
		base = base.path_join(s)
	return (
		not FileAccess.file_exists(path)
		and not DirAccess.dir_exists_absolute(path)
		and not FileAccess.file_exists(path + ".import")
	)


static func check_round_trip(bytes, expected, tris):
	var reader = GLTFDocument.new()
	var state = GLTFState.new()
	if reader.append_from_buffer(bytes, "", state) != OK:
		return K.fail("GLB could not be decoded.")
	var tree = reader.generate_scene(state)
	if tree == null:
		return K.fail("GLB could not be instantiated.")
	var nodes = tree.find_children("*", "MeshInstance3D", true, false)
	if tree is MeshInstance3D:
		nodes.append(tree)
	var good = nodes.size() == 1
	var count = 0
	if good:
		var mesh = nodes[0].mesh
		good = (
			mesh
			and mesh.get_surface_count() == expected.get_surface_count()
			and mesh.get_aabb().is_equal_approx(expected.get_aabb())
		)
		if good:
			for i in mesh.get_surface_count():
				var a = mesh.surface_get_arrays(i)
				var ix = a[Mesh.ARRAY_INDEX]
				var v = a[Mesh.ARRAY_VERTEX]
				var n = a[Mesh.ARRAY_NORMAL]
				if (
					not mesh.surface_get_material(i)
					or ix == null
					or n == null
					or n.size() != v.size()
					or a[Mesh.ARRAY_TEX_UV] == null
				):
					good = false
					break
				for j in range(0, ix.size(), 3):
					var face = Plane(v[ix[j]], v[ix[j + 1]], v[ix[j + 2]])
					if face.normal.dot(n[ix[j]]) < 0.995:
						good = false
						break
					count += 1
	tree.free()
	if not good or tris != count:
		return K.fail("GLB reimport changed bounds, surfaces, normals, UVs or triangle count.")
	return {"triangles": count, "round_trip": true, "bytes": bytes.size()}


static func save(root, model, path):
	if not path_valid(path):
		return K.fail(
			"Choose a new project-local .glb in an existing non-addon directory. No overwrite."
		)
	var source = D.read(root, model)
	if source.has("error"):
		return source
	if not D.consistent(source.node, source.doc):
		return K.fail("Source no longer matches the Forge document.")
	# Never traverse unrelated scene data; export just this local-space model.
	var temp = MeshInstance3D.new()
	temp.name = model
	var mesh = K.bake(source.doc, false, false)
	temp.mesh = mesh
	var writer = GLTFDocument.new()
	var state = GLTFState.new()
	var status = writer.append_from_scene(temp, state)
	var bytes = writer.generate_buffer(state) if status == OK else PackedByteArray()
	temp.free()
	if bytes.is_empty():
		return K.fail("GLB generation failed.")
	var report = check_round_trip(bytes, mesh, K.summary(source.doc).triangles)
	if report.has("error"):
		return report
	if not path_valid(path):
		return K.fail("Destination changed during export.")
	var file = FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return K.fail("Could not create GLB: " + error_string(FileAccess.get_open_error()))
	var ok = file.store_buffer(bytes)
	file.flush()
	ok = ok and file.get_error() == OK and file.get_length() == bytes.size()
	file.close()
	if not ok:
		return K.fail("GLB write failed; check disk space and destination.")
	EditorInterface.get_resource_filesystem().scan()
	report["path"] = path
	report["model"] = model
	report["shader_projection"] = "Custom brushed shaders export their base PBR finish; shader code is retained only in TSCN."

	return report
