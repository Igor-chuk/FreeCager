extends SceneTree
# Forward+ path-composition regression. A hidden panel is the only initial
# light. Silhouette coverage, transmission and water use real viewport pixels.
var out_dir := OS.get_environment("CAGE_PROOF")
var stage: Node3D
var cam: Camera3D
var env: Environment
var checks := {}
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func require(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)

func box(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var geom := BoxMesh.new()
	geom.size = size
	geom.material = mat
	var obj := MeshInstance3D.new()
	obj.mesh = geom
	stage.add_child(obj)
	obj.position = pos
	return obj

func build() -> void:
	stage = Node3D.new()
	root.add_child(stage)
	current_scene = stage
	var world := WorldEnvironment.new()
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	world.environment = env
	stage.add_child(world)
	var wall := StandardMaterial3D.new()
	wall.albedo_color = Color(.8, .8, .8)
	wall.roughness = 1.0
	wall.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	box(Vector3.ZERO, Vector3(10, 6, .1), wall)
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color.BLACK
	lamp.emission_enabled = true
	lamp.emission = Color(.97, .64, .34)
	lamp.emission_energy_multiplier = 1.5
	box(Vector3(0, 0, 3.8), Vector3(5, 5, .05), lamp)
	var film := StandardMaterial3D.new()
	film.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	film.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	film.albedo_color = Color(0, 0, 0, .50)
	box(Vector3(1.25, 0, 1.0), Vector3(2.5, 2.4, .05), film)
	# Intentionally raster-only blue edge. It must remain in front of the pane.
	var trim := ShaderMaterial.new()
	trim.shader = Shader.new()
	trim.shader.code = "shader_type spatial; render_mode unshaded; void fragment(){ ALBEDO=vec3(0.,0.,1.); }"
	for side in [-1, 1]:
		var bar := box(Vector3(side * 1.58, 0, 1.42), Vector3(.138, 2.3, .05), trim)
		bar.rotation.z = .34 * side
	cam = Camera3D.new()
	stage.add_child(cam)
	cam.position = Vector3(0, 0, 3)
	cam.current = true

func water_setup() -> StandardMaterial3D:
	var water := CageWaterSurface3D.new()
	water.animate = false
	water.surface_size = Vector2(4.0, 2.15)
	water.wave_amplitude = 0.0
	water.reflection_strength = 1.0
	water.water_color = Color(.01, .01, .03)
	stage.add_child(water)
	water.position = Vector3(0, -.5, 1.45)
	var stripe := StandardMaterial3D.new()
	stripe.albedo_color = Color.BLACK
	stripe.emission_enabled = true
	stripe.emission = Color(.01, 1.0, .85)
	stripe.emission_energy_multiplier = 0.0
	box(Vector3(0, .47, .12), Vector3(2.3, .26, .07), stripe)
	return stripe

func capture(label: String, aa: bool, settle := 6) -> Dictionary:
	for i in settle:
		await RenderingServer.frame_post_draw
	var hdr := root.get_texture().get_image()
	var rt: Dictionary = CageGraphicsSettings.get_status().get("runtime", {})
	var w := hdr.get_width()
	var h := hdr.get_height()
	var rgb := Image.create(w, h, false, Image.FORMAT_RGB8)
	var left := 0.0
	var right := 0.0
	var partial_edge := 0
	var solid_edge := 0
	var cyan := 0
	var count := 0
	for y in h:
		for x in w:
			var c := hdr.get_pixel(x, y)
			rgb.set_pixel(x, y, c.linear_to_srgb())
			if y >= h / 3.0 and y < h * 2.0 / 3.0:
				if x >= w * .31 and x < w * .44:
					left += c.r
					right += hdr.get_pixel(w - 1 - x, y).r
					count += 1
				if x < w * .28:
					if c.b > .16 * env.tonemap_exposure and c.b < .88 * env.tonemap_exposure: partial_edge += 1
					if c.b > .94 * env.tonemap_exposure: solid_edge += 1
			if y > h * .72 and x > .32 * w and x < .47 * w and c.g > .4 and c.g > 2.0 * c.r:
				cyan += 1
	left /= max(1, count)
	right /= max(1, count)
	var trans := right / maxf(.00001, left)
	var record := {"left": left, "right": right, "transmission": trans, "partial_edge": partial_edge, "solid_edge": solid_edge, "cyan": cyan, "size": hdr.get_size(), "runtime": rt, "frame": Engine.get_frames_drawn()}
	checks[label] = record
	require(rgb.save_png(out_dir.path_join(label + ".png")) == OK, label + ": save failed")
	require(hdr.get_format() in [Image.FORMAT_RGBH, Image.FORMAT_RGBAH, Image.FORMAT_RGBF, Image.FORMAT_RGBAF], label + ": expected float readback")
	require(rt.get("camera_color_composed", false) and rt.get("scope", 0) == 1, label + ": path not active")
	require(rt.get("msaa_correction", false) == aa, label + ": unexpected correction")
	require(int(rt.get("msaa_correction_bytes", -1)) == (w * h * 8 if aa else 0), label + ": scratch extent")
	require(int(rt.get("msaa_buffer_samples", -1)) == (4 if aa else 1), label + ": sample count")
	if not label.begins_with("water"):
		require(left > .045 and absf(trans - .5) < .05, label + ": missing indirect or bad transmission")
		require(solid_edge > 100, label + ": missing edge")
		require(partial_edge > 35 if aa else partial_edge < 6, label + ": incorrect edge coverage")
	return record

func run() -> void:
	if out_dir.is_empty() or RenderingServer.get_current_rendering_method() != "forward_plus":
		quit(23)
		return
	ProjectSettings.set_setting("rendering/cage/studio/play_status", false)
	root.use_hdr_2d = true
	root.use_taa = false
	root.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	root.msaa_3d = Viewport.MSAA_DISABLED
	build()
	CageGraphicsSettings.set_quality(1)
	CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.ON)
	CageGraphicsSettings.set_path_policy(CageGraphicsSettings.ON)
	# All captures below go through the normal live viewport.
	var reference := await capture("reference", false, 8)
	if "--expect-2x-to-1x" in OS.get_cmdline_user_args():
		# Use only on a device with no physical 2x support, for instance a
		# Vulkan adapter advertising 0x5 for both color and depth counts.
		root.msaa_3d = Viewport.MSAA_2X
		await capture("effective_1x", false, 6)
		require(root.msaa_3d == Viewport.MSAA_2X, "Viewport request was rewritten")
	root.msaa_3d = Viewport.MSAA_4X
	var fixed := await capture("msaa4", true, 8)
	require(absf(fixed.left - reference.left) < .04, "indirect changed unexpectedly")
	env.tonemap_exposure = .5
	var half := await capture("exposure", true, 4)
	require(absf(half.left / maxf(.0001, fixed.left) - .5) < .06, "exposure is not applied once")
	env.tonemap_exposure = 1.0
	if Engine.get_write_movie_path().is_empty():
		root.size = Vector2i(512, 288)
		var resized := await capture("resized", true, 5)
		require(resized.size == Vector2i(512, 288), "window did not resize")
		root.size = Vector2i(480, 270)
	root.msaa_3d = Viewport.MSAA_DISABLED
	await capture("released", false, 5)
	root.msaa_3d = Viewport.MSAA_4X
	var stripe := water_setup()
	var unlit := await capture("water_unlit", true)
	stripe.emission_energy_multiplier = 2.0
	var light := await capture("water_reflected", true)
	require(light.runtime.get("water_surfaces", 0) == 1 and light.cyan > unlit.cyan + 120, "missing reflected source on water")
	CageGraphicsSettings.set_path_policy(CageGraphicsSettings.OFF)
	CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.OFF)
	for i in 3: await RenderingServer.frame_post_draw
	var idle: Dictionary = CageGraphicsSettings.get_status().get("runtime", {})
	require(not idle.get("camera_color_composed", false) and idle.get("msaa_correction_bytes", 0) == 0, "CAGE remained active")
	var proof := {"passed": failures.is_empty(), "failures": failures, "checks": checks, "off": idle, "adapter": RenderingServer.get_video_adapter_name()}
	var file := FileAccess.open(out_dir.path_join("msaa.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(proof, "  "))
	file.close()
	print("CAGE_MSAA_CONTRACT ", JSON.stringify(failures))
	quit(0 if failures.is_empty() else 31)
