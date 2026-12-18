extends SceneTree
# Test only: compare actual RenderingDevice compute with an offline independent oracle.
func fail(message: String) -> void:
	printerr(message)
	quit(1)

func _initialize() -> void:
	var dir := OS.get_environment("CAGE_QUERY_DIR")
	var rd := RenderingServer.create_local_rendering_device()
	if rd == null:
		fail("RenderingDevice required (do not use --headless)")
		return
	var src := RDShaderSource.new()
	src.source_compute = FileAccess.get_file_as_string(dir + "/query.glsl")
	var spv := rd.shader_compile_spirv_from_source(src)
	if not spv.compile_error_compute.is_empty():
		fail(spv.compile_error_compute)
		return
	var shader := rd.shader_create_from_spirv(spv)
	var pipeline := rd.compute_pipeline_create(shader)
	var v := FileAccess.get_file_as_bytes(dir + "/verts.bin").to_float32_array()
	var tree: PackedByteArray
	var api = Engine.get_singleton("CageGraphicsSettings")
	var real_builder := api != null and api.has_method("build_compute_bvh")
	if real_builder:
		tree = api.call("build_compute_bvh", v)
	else:
		tree = FileAccess.get_file_as_bytes(dir + "/tree.bin")
	if tree.size() < 16 or tree.decode_u32(8) != v.size()/9:
		fail("bad BVH build")
		return
	if FileAccess.file_exists(dir+"/placements.bin"):
		if not real_builder:fail("V2 requires integrated builder");return
		var placements:=FileAccess.get_file_as_bytes(dir+"/placements.bin").to_float32_array()
		var top:PackedByteArray=api.call("build_compute_bvh",placements)
		var offset:=top.size()
		top.resize(offset+16)
		top.encode_u32(offset,int(top.size()/16.0))
		top.append_array(tree)
		tree=top
	var rays := FileAccess.get_file_as_bytes(dir + "/rays.bin")
	var inputs: Array[PackedByteArray] = [tree, FileAccess.get_file_as_bytes(dir + "/frames.bin"), rays]
	var results := PackedByteArray()
	results.resize(rays.size()/3)
	inputs.append(results)
	if FileAccess.file_exists(dir+"/attributes.bin"):
		inputs.append(FileAccess.get_file_as_bytes(dir+"/attributes.bin"))
		inputs.append(FileAccess.get_file_as_bytes(dir+"/texels.bin"))
	var set_desc: Array[RDUniform] = []
	var rids: Array[RID] = []
	for i in inputs.size():
		var buf := rd.storage_buffer_create(inputs[i].size(), inputs[i])
		rids.append(buf)
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = i
		u.add_id(buf)
		set_desc.append(u)
	var bindings := rd.uniform_set_create(set_desc,shader,0)
	if not shader.is_valid() or not pipeline.is_valid() or not bindings.is_valid():
		fail("bad compute pipeline")
		return
	var cmd := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cmd,pipeline)
	rd.compute_list_bind_uniform_set(cmd,bindings,0)
	rd.compute_list_dispatch(cmd,ceili(float(rays.size()/48)/64),1,1)
	rd.compute_list_end()
	rd.submit()
	rd.sync()
	results = rd.buffer_get_data(rids[3])
	var f := FileAccess.open(dir + "/observed.bin", FileAccess.WRITE)
	f.store_buffer(results)
	f.close()
	print("CAGE_QUERY_DISPATCH=", rd.get_device_name(), "; builder=", "integrated" if real_builder else "reference", "; rays=",rays.size()/48)
	rd.free_rid(bindings)
	for item in rids:
		rd.free_rid(item)
	rd.free_rid(pipeline)
	rd.free_rid(shader)
	rd.free()
	quit(0)
