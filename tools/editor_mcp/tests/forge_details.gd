extends SceneTree
# Independent native reimport. A single rig compares dimensional detail in
# matched orthographic views. No material overrides except the clay pass.
const Look = preload("res://addons/cage_forge/look.gd")


func _init():
	_main.call_deferred()


func bounds(nodes):
	var box = AABB()
	for i in nodes.size():
		var extent = nodes[i].global_transform * nodes[i].mesh.get_aabb()
		box = extent if i == 0 else box.merge(extent)
	return box


func _main():
	var args = OS.get_cmdline_user_args()
	var out = args[0]
	var vp = SubViewport.new()
	vp.own_world_3d = true
	vp.size = Vector2i(1056, 720)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_4X
	root.add_child(vp)
	var rig = Look.new()
	rig.create(vp)
	var camera = Camera3D.new()
	camera.current = true
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.environment = rig.environment
	vp.add_child(camera)
	var clay = StandardMaterial3D.new()
	clay.albedo_color = Color("858283")
	clay.roughness = 0.56
	var views = {
		"studio": [Vector3(-1.06, 0.42, 1.34), Vector3(0, 1.36, 0), 4.15],
		"reverse": [Vector3(1.09, 0.43, 1.14), Vector3(0, 1.36, 0), 4.15],
		"shell": [Vector3(0.82, 0.17, 1.14), Vector3(1.50, 1.27, 0.12), 1.75],
		"controls": [Vector3(-0.15, 0.65, 1.02), Vector3(-0.68, 2.44, 0.52), 1.02],
		"seat": [Vector3(0.19, 0.72, 1.3), Vector3(0.72, 2.06, 0.18), 1.35],
		"grille": [Vector3(-0.24, 0.1, 1.13), Vector3(-0.40, 1.72, 0.37), 1.15],
		"front": [Vector3(-1, 0.10, 0.12), Vector3(-1.53, 1.34, 0), 2.02],
		"rear": [Vector3(1, 0.1, 0.25), Vector3(2.12, 1.25, 0), 1.18],
	}
	for path in args.slice(1):
		var stem = path.get_file().get_basename()
		var model
		if path.ends_with(".glb"):
			var doc = GLTFDocument.new()
			var state = GLTFState.new()
			state.handle_binary_image_mode = (
				GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
			)
			assert(doc.append_from_file(path, state) == OK)
			model = doc.generate_scene(state)
		else:
			model = load(path).instantiate()
			stem += "_native"
		var actor = Node3D.new()
		vp.add_child(actor)
		actor.add_child(model)
		var nodes = model.find_children("*", "MeshInstance3D", true, false)
		if model is MeshInstance3D:
			nodes.push_front(model)
		var box = bounds(nodes)
		var factor = 5.12 / box.size.x
		actor.scale = Vector3.ONE * factor
		actor.position = -Vector3(box.get_center().x, box.position.y, box.get_center().z) * factor
		rig.fit(bounds(nodes))
		for key in views:
			var view = views[key]
			var full = key in ["studio", "reverse"]
			rig.configure(
				{
					"mode": "Render",
					"lighting": "Softbox" if full else "Neutral",
					"ground": full,
					"shadows": true,
					"exposure": 0.0,
					"key": 1.12
				}
			)
			rig.environment.background_color = Color("30353d") if full else Color("b9b8b8")
			rig.lamps[0].directional_shadow_max_distance = 16.5
			camera.size = view[2]
			camera.look_at_from_position(view[1] + view[0].normalized() * 6, view[1], Vector3.UP)
			for pass_ in (
				["", "_clay"] if key in ["studio", "shell", "controls", "seat", "grille"] else [""]
			):
				var original = nodes.map(func(n): return n.material_override)
				if pass_:
					for node in nodes:
						node.material_override = clay
				for i in 3:
					await process_frame
				await RenderingServer.frame_post_draw
				var img = vp.get_texture().get_image()
				assert(img.save_png(out.path_join(stem + "_" + key + pass_ + ".png")) == OK)
				for i in nodes.size():
					nodes[i].material_override = original[i]
		actor.free()
	quit()
