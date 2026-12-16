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
		and not DirAccess.dir_exists_absolute(path + ".import")
		and not DirAccess.open(path.get_base_dir()).is_link(path.get_file() + ".import")
	)


static func check_round_trip(bytes, expected, tris):
	var reader = GLTFDocument.new()
	var state = GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if (
		reader.append_from_buffer(
			bytes, "", state, GLTFDocument.IMPORT_FLAG_FORCE_DISABLE_MESH_COMPRESSION
		)
		!= OK
	):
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
				var source_finish = expected.surface_get_material(i)
				if source_finish is StandardMaterial3D and source_finish.normal_enabled:
					var decoded = mesh.surface_get_material(i)
					if (
						not decoded is StandardMaterial3D
						or not decoded.normal_enabled
						or not decoded.normal_texture
						or not decoded.albedo_texture
						or not decoded.roughness_texture
						or not a[Mesh.ARRAY_TANGENT]
						or a[Mesh.ARRAY_TANGENT].size() != v.size() * 4
					):
						good = false
						break
				# Independent of vertex splitting/deduplication in glTF.
				# Compare the actual per-corner values, not the old flat-normal
				# assumption. Creased fans must still face the right hemisphere.
				var source = expected.surface_get_arrays(i)
				var ref = source[Mesh.ARRAY_INDEX]
				if ref.size() != ix.size():
					good = false
					break
				for j in range(0, ix.size(), 3):
					var face = Plane(v[ix[j]], v[ix[j + 1]], v[ix[j + 2]])
					# Writer and reader can choose different starting corners.
					var start = 0
					while start < 3 and v[ix[j]] != source[Mesh.ARRAY_VERTEX][ref[j + start]]:
						start += 1
					for c in range(j, j + 3):
						var k = ix[c]
						var original = ref[j + (c - j + start) % 3]
						if (
							face.normal.dot(n[k]) <= 0.0
							or n[k].dot(source[Mesh.ARRAY_NORMAL][original]) < 0.9999
							or not v[k].is_equal_approx(source[Mesh.ARRAY_VERTEX][original])
							or not a[Mesh.ARRAY_TEX_UV][k].is_equal_approx(
								source[Mesh.ARRAY_TEX_UV][original]
							)
						):
							good = false
							break
					if not good:
						break
					count += 1
	tree.free()
	if not good or tris != count:
		return K.fail(
			"GLB reimport changed bounds, surfaces, normals, UVs, PBR maps or triangle count."
		)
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
	# New textured exports should not unpack maps into sibling files during
	# automatic scene import. Seed only this new GLB's regular .import file;
	# the editor fills in its canonical UID, import path, etc. on first scan.
	var embedded = not state.get_images().is_empty()
	if embedded:
		var metadata = ConfigFile.new()
		metadata.set_value("remap", "importer", "scene")
		metadata.set_value("remap", "type", "PackedScene")
		metadata.set_value(
			"params",
			"gltf/embedded_image_handling",
			GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
		)
		if metadata.save(path + ".import") != OK:
			return K.fail("Could not register the GLB import settings.")
	var file = FileAccess.open(path, FileAccess.WRITE)
	if not file:
		var error = FileAccess.get_open_error()
		if embedded:
			DirAccess.remove_absolute(path + ".import")
		return K.fail("Could not create GLB: " + error_string(error))
	var ok = file.store_buffer(bytes)
	file.flush()
	ok = ok and file.get_error() == OK and file.get_length() == bytes.size()
	file.close()
	if not ok:
		return K.fail("GLB write failed; check disk space and destination.")
	refresh_file(path)
	report["path"] = path
	report["model"] = model
	report["shader_projection"] = "Alloy, Hide, Knurl and Enamel embed portable PBR textures. Custom brushed shaders export their base PBR finish; shader code is retained only in TSCN."

	return report


# Scanning while another GLB is importing can silently skip a second
# export. Keep the writes synchronous but coalesce follow-up scans.
static func refresh_file(path, attempts = 10):
	var fs = EditorInterface.get_resource_filesystem()
	if not fs.is_scanning():
		fs.scan()
	if attempts and FileAccess.file_exists(path):
		var timer = EditorInterface.get_base_control().get_tree().create_timer(0.5)
		timer.timeout.connect(
			func():
				if FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".import"):
					refresh_file(path, attempts - 1)
		)
