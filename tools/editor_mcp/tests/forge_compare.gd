extends SceneTree
const Look = preload("res://addons/cage_forge/look.gd")
var measurements = {}


func _init():
	_main.call_deferred()


func walk_bounds(n):
	var found = false
	var bounds = AABB()
	var nodes = n.find_children("*", "MeshInstance3D", true, false)
	if n is MeshInstance3D:
		nodes.push_front(n)
	for m in nodes:
		var box = m.global_transform * m.mesh.get_aabb()
		bounds = bounds.merge(box) if found else box
		found = true
	return bounds


func snap(vp, path):
	for j in 3:
		await process_frame
	await RenderingServer.frame_post_draw
	var px = vp.get_texture().get_image()
	assert(px.save_png(path) == OK)


func _main():
	var q = OS.get_cmdline_user_args()
	if q.size() < 2:
		quit(1)
		return
	var vp = SubViewport.new()
	vp.size = Vector2i(760, 512)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_4X
	root.add_child(vp)
	var rig = Look.new()
	rig.create(vp)
	rig.configure(
		{"mode": "Render", "ground": false, "shadows": false, "key": 1.15, "exposure": 0.0}
	)
	rig.environment.background_color = Color("e8e9eb")
	var camera = Camera3D.new()
	camera.environment = rig.environment
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 3.6
	camera.current = true
	vp.add_child(camera)
	var row = [Vector3.LEFT, Vector3.RIGHT, Vector3.BACK, Vector3.FORWARD]
	var out = q[0]
	for path in q.slice(1):
		var state = GLTFState.new()
		var d = GLTFDocument.new()
		assert(d.append_from_file(path, state) == OK, path)
		var model = d.generate_scene(state)
		var actor = Node3D.new()
		vp.add_child(actor)
		actor.add_child(model)
		var box = walk_bounds(model)
		var baked = 5.12 / box.size.x
		actor.scale = Vector3.ONE * baked
		actor.position = -Vector3(box.get_center().x, box.position.y, box.get_center().z) * baked
		measurements[path.get_file()] = {
			"size":
			[
				"%.4f" % (box.size.x * baked),
				"%.4f" % (box.size.y * baked),
				"%.4f" % (box.size.z * baked)
			],
			"native_length": box.size.x
		}
		var meshes = model.find_children("*", "MeshInstance3D", true, false)
		if model is MeshInstance3D:
			meshes.push_front(model)
		var original = meshes.map(func(n): return n.material_override)
		var matte = StandardMaterial3D.new()
		matte.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		matte.albedo_color = Color.BLACK
		for i in 4:
			var target = Vector3(0, 1.35, 0)
			camera.look_at_from_position(target + row[i] * 10, target, Vector3.UP)
			var stem = path.get_file().get_basename() + str(i)
			await snap(vp, out.path_join(stem + ".png"))
			for n in meshes:
				n.material_override = matte
			await snap(vp, out.path_join(stem + "_mask.png"))
			for n in meshes.size():
				meshes[n].material_override = original[n]
		actor.free()
	var f = FileAccess.open(out.path_join("dimensions.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(measurements, "\t"))
	f.close()
	quit()
