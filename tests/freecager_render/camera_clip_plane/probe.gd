extends SceneTree

const PROPERTY := &"render_clip_plane"
const DIMENSIONS := Vector2i(640, 384)
const OBSERVER := Vector3(0.0, -1.6, 6.0)
const TARGET := Vector3(0.0, 0.0, -1.9)
const BACK := Color(0.12, 0.12, 0.12)
const LEFT := Color(0.9, 0.2, 0.3)
const RIGHT := Color(0.12, 0.7, 0.25)
const CROSS := Color(0.82, 0.76, 0.19)
const DEPTH_WITNESS := Color(0.15, 0.88, 0.43)
const GLASS := Color(0.55, 0.28, 1.0, 0.75)

var source: SubViewport
var control: SubViewport
var camera: Camera3D
var control_camera: Camera3D
var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("_probe")


func require(ok: bool, message: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failures += 1


func viewport() -> SubViewport:
	var result := SubViewport.new()
	result.size = DIMENSIONS
	result.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(result)
	return result


func mount_camera(view: SubViewport) -> Camera3D:
	var result := Camera3D.new()
	view.add_child(result)
	result.current = true
	result.position = OBSERVER
	result.look_at(TARGET)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = BACK
	result.environment = environment
	return result


func box(parent: Node3D, at: Vector3, dims: Vector3, color: Color) -> void:
	var node := MeshInstance3D.new()
	var shape := BoxMesh.new()
	shape.size = dims
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	if color.a < 1.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shape.material = material
	node.mesh = shape
	parent.add_child(node)
	node.position = at


func screenshot() -> Image:
	for i in 2:
		await RenderingServer.frame_post_draw
	return source.get_texture().get_image()


func at(image: Image, cam: Camera3D, sample: Vector3) -> Color:
	var xy := Vector2i(cam.unproject_position(sample))
	return image.get_pixel(xy.x, xy.y)


func matches(a: Color, b: Color) -> bool:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length() < 0.045


func _probe() -> void:
	var probe := Camera3D.new()
	var native := probe.has_method("set_render_clip_plane")
	probe.free()
	if not native or RenderingServer.get_current_rendering_method() != "gl_compatibility":
		push_error("Run the new native clip plane build in a real Compatibility window.")
		quit(2)
		return

	source = viewport()
	source.own_world_3d = true
	control = viewport()
	control.world_3d = source.find_world_3d()
	var gallery := Node3D.new()
	source.add_child(gallery)
	camera = mount_camera(source)
	control_camera = mount_camera(control)

	# One wholly below, one wholly above, and one *single* mesh straddling Y = 0.
	box(gallery, Vector3(-2.2, -1.1, -0.3), Vector3(1.0, 1.3, 1.0), LEFT)
	box(gallery, Vector3(2.2, 1.1, -0.3), Vector3(1.0, 1.3, 1.0), RIGHT)
	box(gallery, Vector3(0.0, 0.0, -0.3), Vector3(1.2, 2.4, 1.0), CROSS)
	box(gallery, Vector3(3.0, -0.95, -0.3), Vector3(0.95, 0.95, 1.0), GLASS)
	# Behind the lower part of the central box along the same ray from the low camera.
	# Its front face survives Y >= 0; a stale opaque depth value would occlude it.
	box(gallery, Vector3(0.0, 0.7, -6.1), Vector3(0.95, 0.60, 0.45), DEPTH_WITNESS)

	var left := Vector3(-2.2, -1.1, 0.21)
	var right := Vector3(2.2, 1.1, 0.21)
	var sub := Vector3(0.0, -0.5, 0.21)
	var above := Vector3(0.0, 0.60, 0.21)
	var glass := Vector3(3.0, -0.95, 0.21)
	var baseline := await screenshot()
	var control_rgb := control.get_texture().get_image().get_data()
	require(control_rgb == baseline.get_data(), "both views initially render the same world and pose")
	var base_proj := camera.get_camera_projection()
	var base_ray := camera.project_ray_normal(Vector2(180, 90))
	require(camera.get(PROPERTY) == Plane(), "clip plane is disabled by default")
	require(matches(at(baseline, camera, left), LEFT), "baseline sees the lower object")
	require(matches(at(baseline, camera, right), RIGHT), "baseline sees the upper object")
	require(matches(at(baseline, camera, sub), CROSS) and matches(at(baseline, camera, above), CROSS), "baseline sees both halves of a single crossing mesh")
	require(at(baseline, camera, glass).b > .35, "baseline sees the transparent object")

	camera.set(PROPERTY, Plane(Vector3.UP, 0.0))
	var enabled := await screenshot()
	require(matches(at(enabled, camera, left), BACK), "wholly negative opaque geometry is removed")
	require(matches(at(enabled, camera, right), RIGHT), "wholly positive opaque geometry stays unchanged")
	require(matches(at(enabled, camera, above), CROSS), "positive part of the crossing mesh is retained")
	require(matches(at(enabled, camera, sub), DEPTH_WITNESS), "negative part writes neither color nor depth; surviving background is revealed")
	require(matches(at(enabled, camera, glass), BACK), "transparent geometry also obeys the world plane")
	require(control_rgb == control.get_texture().get_image().get_data(), "parallel camera sharing the same world is byte-identical")
	require(base_proj == camera.get_camera_projection() and base_ray == camera.project_ray_normal(Vector2(180, 90)), "projection and picking rays are untouched")

	for factor: float in [1.0e-30, 1.0e-6, 1.0e20, 1.0e30]:
		var authored := Plane(Vector3.UP * factor, 0.0)
		camera.set(PROPERTY, authored)
		var equivalent := await screenshot()
		require(camera.get(PROPERTY) == authored and equivalent.get_data() == enabled.get_data(),
				"authored scale %s applies the same world plane byte for byte" % String.num_scientific(factor))
	var good := Plane(Vector3.UP * 1.0e20, 0.0)
	for bad: Plane in [Plane(Vector3(0, NAN, 0), 0.0), Plane(Vector3.UP, INF),
			Plane(Vector3.UP * 1.0e-4, 1.0e38), Plane(Vector3.UP * 1.0e20, 1.0e-30)]:
		camera.set(PROPERTY, good)
		camera.set(PROPERTY, bad)
		var rejected := await screenshot()
		require(camera.get(PROPERTY) == good and rejected.get_data() == enabled.get_data(),
				"unrepresentable input preserves getter and rendered state: %s" % bad)

	# The RID API also checks the plane (it can bypass Camera3D entirely).
	var rid := camera.get_camera_rid()
	RenderingServer.camera_set_render_clip_plane(rid, Plane(Vector3.DOWN * 1.0e-20, 0.0))
	var rid_flipped := await screenshot()
	require(matches(at(rid_flipped, camera, left), LEFT) and matches(at(rid_flipped, camera, right), BACK),
			"RID API keeps the half-space of tiny non-zero normals")
	RenderingServer.camera_set_render_clip_plane(rid, Plane(Vector3.UP * 1.0e-4, 1.0e38))
	var rid_rejected := await screenshot()
	require(rid_rejected.get_data() == rid_flipped.get_data(),
			"RID API rejection does not replace the previously rendered plane")

	camera.set(PROPERTY, Plane(Vector3.DOWN, 0.0))
	var flipped := await screenshot()
	require(matches(at(flipped, camera, left), LEFT) and matches(at(flipped, camera, right), BACK), "negating the normal swaps the kept half-space")
	camera.set(PROPERTY, Plane())
	var restored := await screenshot()
	require(restored.get_data() == baseline.get_data(), "disable restores the original rendered image byte for byte")

	camera.set(PROPERTY, Plane(Vector3.UP * 2.0, 0.20))
	camera.position += Vector3(0.0, 0.22, 0.16)
	camera.look_at(TARGET)
	var moved := await screenshot()
	require(matches(at(moved, camera, left), BACK) and matches(at(moved, camera, right), RIGHT), "camera motion preserves the fixed world-space clip")
	require(matches(at(moved, camera, Vector3(0.0, 0.03, 0.21)), BACK) and matches(at(moved, camera, above), CROSS), "non-unit plane normal preserves its geometric offset")
	var small_with_offset := Plane(Vector3.UP * 1.0e-20, 1.0e-21)
	camera.set(PROPERTY, small_with_offset)
	var scaled_offset := await screenshot()
	require(camera.get(PROPERTY) == small_with_offset and scaled_offset.get_data() == moved.get_data(),
			"normal and nonzero offset can both be rescaled")
	camera.set(PROPERTY, Plane(Vector3.UP * 1.0e-4, 1.0e38))
	var scene := PackedScene.new()
	require(scene.pack(camera) == OK and ResourceSaver.save(scene, "user://clip-plane-camera.tscn") == OK, "native Camera3D with clipping writes a scene")
	var loaded: PackedScene = ResourceLoader.load("user://clip-plane-camera.tscn", "", ResourceLoader.CACHE_MODE_IGNORE)
	if loaded:
		var reopened := loaded.instantiate() as Camera3D
		require(reopened.get(PROPERTY) == small_with_offset, "save and reopen keep the last valid authored scale and offset")
		source.add_child(reopened)
		reopened.make_current()
		var reopened_image := await screenshot()
		require(reopened_image.get_data() == moved.get_data(), "reopened camera has the same clipped render")
		reopened.free()
		camera.make_current()
	else:
		require(false, "saved camera reopens")

	var proof_dir := OS.get_environment("CAGE_PROOF")
	if not proof_dir.is_empty():
		for entry in [[baseline, "neutral-off"], [enabled, "neutral-on"], [flipped, "neutral-flipped"], [moved, "neutral-moved"]]:
			require(entry[0].save_png(proof_dir.path_join(entry[1] + ".png")) == OK, "saved " + entry[1])
	print("RESULT ", checks - failures, "/", checks)
	quit(1 if failures else 0)
