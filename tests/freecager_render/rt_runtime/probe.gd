extends Node3D
## Same runtime fixture script works with the editor binary or an exported game.

const CRATE := preload("res://crate.tscn")
const THRESHOLD := 25.0 / 255.0
const PHYSICAL_TYPES := [
	RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,
	RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU,
]

var settings: Object
var output := ""
var expected := ""
var platform_facts: Dictionary
var status_by_phase := {}
var failures: PackedStringArray = []
var reflections_changed := 0
var shadows_changed := 0
var outside_camera := false
var rt_settle_frames := 0

func _ready() -> void:
	run.call_deferred()

func require(condition: bool, reason: String) -> void:
	if not condition:
		failures.append(reason)
		printerr("RT_QA_FAIL: ", reason)

func runtime() -> Dictionary:
	return settings.call("get_status").get("runtime", {})

func composed() -> bool:
	return bool(runtime().get("camera_color_composed", false))

func box_at(pos: Vector3, size: Vector3, surface: StandardMaterial3D) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = surface
	instance.position = pos
	add_child(instance)
	return instance

func matte(col: Color, metal: float = 0.0, rough: float = 0.9) -> StandardMaterial3D:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = col
	surface.metallic = metal
	surface.roughness = rough
	return surface

func draw_frames(count: int) -> void:
	for i in count:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func snapshot(label: String) -> Image:
	var st := runtime().duplicate(true)
	for key in ["trace_size", "compose_size", "output_size"]:
		var size = st.get(key)
		if size is Vector2i:
			st[key] = [size.x, size.y]
	status_by_phase[label] = st
	print("RT_QA_FRAME ", label, " ", JSON.stringify(st))
	var im := get_viewport().get_texture().get_image()
	if im == null or im.is_empty():
		require(false, "No drawn image for " + label)
		return null
	require(im.save_png(output.path_join(label + ".png")) == OK, "Could not save " + label + ".png")
	return im

func changed(a: Image, b: Image, roi: Rect2i, reflection: bool) -> int:
	if a == null or b == null or a.get_size() != b.get_size():
		return 0
	var count := 0
	var clipped := roi.intersection(Rect2i(Vector2i.ZERO, a.get_size()))
	for y in range(clipped.position.y, clipped.end.y):
		for x in range(clipped.position.x, clipped.end.x):
			var before := a.get_pixel(x, y)
			var after := b.get_pixel(x, y)
			if reflection:
				var red := before.r - maxf(before.g, before.b)
				if red > 0.12 and before.r - after.r > THRESHOLD:
					count += 1
			elif after.get_luminance() - before.get_luminance() > THRESHOLD:
				count += 1
	return count

func classify(raw: Dictionary) -> String:
	var name := String(raw.get("backend", ""))
	match name:
		"vulkan_scene_rt", "gpu_vulkan_path_view":
			return "vulkan"
		"cage_compute_scene_rt", "gpu_cage_compute_path_view":
			return "compute"
		"software_vulkan_scene_rt", "software_vulkan_path_view":
			return "software-vulkan"
		"software_cage_compute_scene_rt", "software_cage_compute_path_view":
			return "software-compute"
		"raster", "raster_probe_reflections":
			return "raster"
		_:
			return "unknown:" + name

func validate_choice(raw: Dictionary, label: String) -> void:
	var actual := classify(raw)
	require(actual == expected, "%s expected %s, got %s" % [label, expected, actual])
	if actual != "raster" and not actual.begins_with("unknown:"):
		require(bool(raw.get("camera_color_composed", false)), label + " did not report final camera composition")
	if actual == "vulkan" or actual == "compute":
		require(bool(platform_facts["physical_adapter"]), label + " mislabeled a nonphysical adapter")
	if actual.begins_with("software-"):
		require("--allow-software-lab" in OS.get_cmdline_user_args(), label + " silently used software RT")

func finish() -> void:
	var summary := {
		"passed": failures.is_empty(),
		"expected": expected,
		"platform": platform_facts,
		"outside_camera": outside_camera,
		"settling_frames": rt_settle_frames,
		"reflection_red_pixels": reflections_changed,
		"shadow_gain_pixels": shadows_changed,
		"phases": status_by_phase,
		"failures": Array(failures),
	}
	if not output.is_empty():
		var file := FileAccess.open(output.path_join("result.json"), FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(summary, "\t") + "\n")
			file.close()
		else:
			require(false, "Cannot write result.json")
	print("RT_QA_RESULT ", JSON.stringify(summary))
	get_tree().quit(0 if failures.is_empty() else 9)

func run() -> void:
	output = OS.get_environment("CAGE_PROOF")
	expected = OS.get_environment("CAGE_EXPECT_BACKEND")
	if output.is_empty() or not output.is_absolute_path() or not DirAccess.dir_exists_absolute(output):
		require(false, "CAGE_PROOF must name an existing absolute output directory")
		output = ""
	require(expected in ["raster", "vulkan", "compute", "software-vulkan", "software-compute"], "Set CAGE_EXPECT_BACKEND explicitly")
	require(Engine.has_singleton("CageGraphicsSettings"), "This binary does not have FreeCager settings; no qualification")
	require(DisplayServer.get_name() != "headless", "Headless renderer is not an acceptance test")
	if not failures.is_empty():
		finish()
		return
	settings = Engine.get_singleton("CageGraphicsSettings")
	var rd := RenderingServer.get_rendering_device()
	var adapter_type := RenderingServer.get_video_adapter_type() if rd else -1
	var driver := RenderingServer.get_current_rendering_driver_name()
	var adapter := RenderingServer.get_video_adapter_name()
	platform_facts = {
		"os": OS.get_name(),
		"arch": Engine.get_architecture_name(),
		"build": Engine.get_version_info(),
		"driver": driver,
		"adapter": adapter,
		"vendor": RenderingServer.get_video_adapter_vendor(),
		"adapter_type": adapter_type,
		"physical_adapter": adapter_type in PHYSICAL_TYPES,
		"rendering_method": RenderingServer.get_current_rendering_method(),
		"native_rt_feature": rd != null and rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE),
		"buffer_address": rd != null and rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS),
		"test_overrides": OS.get_cmdline_user_args(),
		"editor_binary": OS.has_feature("editor"),
	}
	var driver_wanted := OS.get_environment("CAGE_EXPECT_DRIVER")
	if not driver_wanted.is_empty():
		require(driver == driver_wanted, "Wrong driver: expected " + driver_wanted + ", got " + driver)
	var adapter_wanted := OS.get_environment("CAGE_EXPECT_ADAPTER_SUBSTRING")
	if not adapter_wanted.is_empty():
		require(adapter_wanted.to_lower() in adapter.to_lower(), "Wrong graphics adapter: " + adapter)
	if OS.get_environment("CAGE_EXPECT_EXPORTED") == "1":
		require(not OS.has_feature("editor"), "Must run in an exported template, not an editor binary")
	var forced := "--cage-force-compute-rt" in OS.get_cmdline_user_args()
	if OS.get_environment("CAGE_EXPECT_NO_NATIVE") == "1":
		var native_eligible: bool = driver == "vulkan" and platform_facts["native_rt_feature"] and platform_facts["buffer_address"]
		require(not native_eligible and not forced, "This row must exercise naturally unavailable Vulkan RT, not a forced override")
	if OS.get_environment("CAGE_EXPECT_FORCED") == "1":
		require(forced, "This row must explicitly force the compute fallback")
	if "vulkan" in expected:
		require(driver == "vulkan" and platform_facts["native_rt_feature"] and platform_facts["buffer_address"],
			"Vulkan RT cannot be certified without both runtime feature flags")

	# Plain polished alloy; nothing tagged "mirror". Emissive post entirely
	# behind camera. No reflection probe, ray shaders must discover the target.
	set_meta("_cage_scene_trace", 2)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("#24486a")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.25
	add_child(environment)
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0.0, 1.7, 4.8)
	cam.look_at(Vector3(0.0, 1.12, -0.2))
	cam.fov = 52.0
	cam.current = true
	var sun := DirectionalLight3D.new()
	add_child(sun)
	sun.rotation_degrees = Vector3(-42, -33, 0)
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	# Renderer's raster cascades do not reach the 4-9 m floor ROI. The
	# traced light still knows about shadow casters across the full scene.
	sun.directional_shadow_max_distance = 0.35
	box_at(Vector3(0, -0.13, 0), Vector3(9, 0.26, 9), matte(Color("#b18a58")))
	var bronze := box_at(Vector3(-0.72, 1.27, -1), Vector3(2.28, 2.1, 0.12), matte(Color("#f4f4f4"), 1.0, 0.025))
	bronze.name = "PolishedAlloy"
	var gem := matte(Color("#ff250c"))
	gem.emission_enabled = true
	gem.emission = Color("#ff250c")
	gem.emission_energy_multiplier = 1.0
	var far_post := box_at(Vector3(-2, 1.25, 7.8), Vector3(1.35, 2.4, 0.15), gem)
	far_post.name = "OutsideCamera"
	var crates: Array[MeshInstance3D] = []
	for pos in [Vector3(0.32, 0.4, 0.7), Vector3(1.24, 0.4, -0.01), Vector3(1.79, 0.4, -1.25)]:
		var inst := CRATE.instantiate() as MeshInstance3D
		add_child(inst)
		inst.position = pos
		crates.append(inst)
	var direct := box_at(Vector3(1.32, 0.9, 0.95), Vector3(0.17, 1.8, 0.22), matte(Color("#693a1c")))
	settings.call("set_quality", 2)
	await draw_frames(6)
	snapshot("00-root-off")
	require(not composed() and classify(runtime()) == "raster", "Scene-level Off did not bypass tracing")
	outside_camera = true
	for x in [-0.675, 0.675]:
		for y in [-1.2, 1.2]:
			for z in [-0.075, 0.075]:
				outside_camera = outside_camera and cam.is_position_behind(far_post.global_position + Vector3(x, y, z))
	require(outside_camera, "Reflective target is not wholly behind the camera")
	var location_auto := OS.get_environment("CAGE_QA_LOCATION_AUTO") == "1"
	set_meta("_cage_scene_trace", 1 if location_auto else 3)
	if expected == "raster":
		await draw_frames(20)
	else:
		while not composed() and rt_settle_frames < 48:
			await draw_frames(1)
			rt_settle_frames += 1
		await draw_frames(5)
	var on_full := snapshot("01-rt")
	validate_choice(runtime(), "Requested scene tracing")
	var scene_status: Dictionary = settings.call("get_status").get("scene", {})
	require(scene_status.get("nested_instances", 0) == 3, "Fixture must have 3 real nested PackedScenes")

	far_post.visible = false
	await draw_frames(7)
	var no_post := snapshot("02-no-offscreen-post")
	validate_choice(runtime(), "After offscreen object visibility update")
	far_post.visible = true
	direct.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for inst in crates:
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	await draw_frames(7)
	var no_casters := snapshot("03-no-casters")
	validate_choice(runtime(), "After cast-shadow update")

	if on_full != null:
		var size := on_full.get_size()
		var panel0 := Vector2i(cam.unproject_position(bronze.global_position + Vector3(-1.06, 0.94, 0.07)))
		var panel1 := Vector2i(cam.unproject_position(bronze.global_position + Vector3(1.06, -0.94, 0.07)))
		reflections_changed = changed(on_full, no_post, Rect2i(panel0, panel1 - panel0).abs(), true)
		var floor := Rect2i(int(size.x * 0.48), int(size.y * 0.62), int(size.x * 0.51), int(size.y * 0.36))
		shadows_changed = changed(on_full, no_casters, floor, false)
		var area := size.x * size.y
		if expected != "raster":
			require(reflections_changed > area * 0.0004, "No significant offscreen red reflection in panel")
			require(shadows_changed > area * 0.0002, "No significant shadow gain when cast shadows are disabled")
		else:
			require(reflections_changed < maxi(5, int(area * 0.0001)), "Raster-only unexpectedly gained offscreen reflection")
			require(shadows_changed < maxi(5, int(area * 0.0001)), "Raster shadow leaked into the trace-only shadow ROI")

	# Player Off must win even over an explicit RT root.
	set_meta("_cage_scene_trace", 3)
	settings.call("set_reflections_policy", 0)
	await draw_frames(7)
	snapshot("04-player-off")
	require(not composed() and classify(runtime()) == "raster", "Player Off did not bypass tracing")
	require(get_tree().get_node_count_in_group("_cage_live_rendering") == 0, "Player Off left a live global tracing node")
	finish()
