extends Node3D
var cam: Camera3D
var probe: ReflectionProbe
var water: CageWaterSurface3D
var env: Environment
var sign: MeshInstance3D
var sun: DirectionalLight3D
var fill: OmniLight3D
var plaque: MeshInstance3D
var pane: MeshInstance3D
var witness := Vector3(-.72, 3.4, -2.35)
var output := ""
var args := OS.get_cmdline_user_args()
var requests_new := "--new-water" in args
var HDR_SAMPLE := Color(.0, .8, 1.0)
var test_count := 0
var failed := 0
var fixture_source := PlaneMesh.new()
var original_material: StandardMaterial3D
var feed: SubViewport

func require_(condition: bool, label: String) -> void:
	test_count += 1
	print("PASS " if condition else "FAIL ", label)
	if not condition:
		failed += 1


func _ready() -> void:
	for a in args:
		if a.begins_with("--out="):
			output = a.trim_prefix("--out=")
	call_deferred("_main")

func place(node: Node3D, p: Vector3) -> void:
	add_child(node)
	node.position = p

func material(rgb: Color, emissive: float = 0.) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = rgb
	m.roughness = .62
	if emissive > 0.:
		m.emission_enabled = true
		m.emission = rgb
		m.emission_energy_multiplier = emissive
	return m

func box(p: Vector3, size: Vector3, m: Material) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var shape := BoxMesh.new()
	shape.size = size
	shape.material = m
	node.mesh = shape
	place(node,p)
	return node

func setup() -> void:
	get_tree().root.use_hdr_2d = true
	env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.061, .082, .132)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(.19, .23, .36)
	env.ambient_light_energy = .8
	env.reflected_light_source = Environment.REFLECTION_SOURCE_BG
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)
	cam = Camera3D.new()
	cam.name = "Locked View"
	place(cam, Vector3(0, 1.6, 5.2))
	cam.look_at(Vector3(0, .12, -1.65))
	cam.fov = 46.
	cam.current = true
	water = CageWaterSurface3D.new()
	water.name = "Optical Surface"
	water.animate = false
	water.surface_size = Vector2(18, 19)
	water.wave_amplitude = 0.0
	water.reflection_strength = .82
	water.water_color = Color(.09,.24,.31)
	water.layers = 2
	place(water, Vector3(0,0,-3.))
	sign = box(witness, Vector3(2.4,.29,.22), material(HDR_SAMPLE, 4.0))
	sign.name = "Off-camera turquoise witness"
	sign.layers = 4
	plaque = box(Vector3(.38,-.3,-1.05),Vector3(.68,.32,.55),material(Color(.61,.038,.06),2.4))
	plaque.name = "Submerged red fixture"
	plaque.layers = 1
	pane = box(Vector3(.8, .98, 3.8), Vector3(.30,.39,.042),material(Color(.84,.15,.25),.8))
	pane.name = "Foreground red glass"
	pane.material_override = material(Color(.76,.11,.21,.42),.72)
	pane.material_override.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pane.layers = 1
	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-30, -135, 0)
	sun.light_energy = .95
	sun.shadow_enabled = true
	place(sun,Vector3.ZERO)
	fill = OmniLight3D.new()
	fill.light_color = Color(.97,.51,.17)
	fill.light_energy = 4.2
	fill.omni_range = 7.0
	place(fill,Vector3(.2,.52,1.2))
	probe = ReflectionProbe.new()
	probe.size = Vector3(23.,10.,23.)
	probe.max_distance = 36.
	probe.cull_mask = 4
	probe.interior = false
	probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
	probe.visible = false
	probe.box_projection = true
	place(probe,Vector3(0,1.15,-3.0))

func snapshot(label: String, wait := 5) -> Image:
	for i in wait:
		await RenderingServer.frame_post_draw
	var hdr := get_viewport().get_texture().get_image()
	var vis := Image.create(hdr.get_width(), hdr.get_height(), false, Image.FORMAT_RGB8)
	var peaks := [0.0, 0.0, 0.0]
	var turquoise := 0
	var warm := 0
	var total := 0
	for y in range(hdr.get_height() / 2, hdr.get_height()):
		for x in hdr.get_width():
			var c := hdr.get_pixel(x,y)
			peaks[0] = maxf(peaks[0],c.r)
			peaks[1] = maxf(peaks[1],c.g)
			peaks[2] = maxf(peaks[2],c.b)
			turquoise += int(c.g>.22 and c.b>.32 and c.r<c.g*.45)
			warm += int(c.r>.20 and c.r>c.g*1.35 and c.r>c.b*1.35)
			total += 1
	for y in hdr.get_height():
		for x in hdr.get_width():
			vis.set_pixel(x,y,hdr.get_pixel(x,y).linear_to_srgb())
	if not output.is_empty():
		vis.save_png(output.path_join(label+".png"))
	print("WATER ",label," size ", hdr.get_size()," cyan ",turquoise," warm ",warm," peaks ",peaks)
	return hdr

func difference(a: Image, b: Image, channel: int, roi: Rect2i) -> float:
	var sum := 0.0
	for y in range(roi.position.y, roi.end.y):
		for x in range(roi.position.x, roi.end.x):
			sum += maxf(a.get_pixel(x,y)[channel] - b.get_pixel(x,y)[channel],0.)
	return sum


func render_feed() -> void:
	feed = SubViewport.new()
	feed.size = Vector2i(320,180)
	feed.world_3d = get_world_3d()
	feed.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(feed)
	if feed.has_method("set_render_target_color_mipmap_filter"):
		feed.set_render_target_color_mipmaps(true)
		feed.set("render_target_color_mipmap_filter",2)
	var pivot := Camera3D.new()
	pivot.fov = cam.fov
	pivot.cull_mask = 4
	feed.add_child(pivot)
	pivot.position = cam.position * Vector3(1,-1,1)
	pivot.look_at(pivot.position - cam.basis.z * Vector3(1,-1,1))
	pivot.current = true
	var bounds := sign.mesh.get_aabb()
	var max_direct_y := -INF
	var behind := false
	for i in 8:
		var corner := sign.to_global(bounds.get_endpoint(i))
		behind = behind or cam.is_position_behind(corner)
		max_direct_y = maxf(max_direct_y, cam.unproject_position(corner).y)
	var reflected := pivot.is_position_in_frustum(sign.global_position)
	print("FRUSTUM maximum direct y=", max_direct_y, " reflected center visible=", reflected, " at ", pivot.unproject_position(sign.global_position))
	require_(not behind and max_direct_y < 0 and reflected, "whole convex emitter is above the primary frame but inside the native reflected viewport")


func dielectric() -> void:
	if not water.has_method("set_optics"):
		get_tree().quit(4)
		return
	fixture_source.size = water.surface_size
	fixture_source.subdivide_width = 37
	fixture_source.subdivide_depth = 29
	original_material = material(Color(.12,.22,.35))
	fixture_source.material = original_material
	var geometry_rid := fixture_source.get_rid()
	var geometry := fixture_source.get_mesh_arrays()[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var pose := water.global_transform
	water.set("surface_mesh",fixture_source)
	water.set("optics",1)
	water.set("surface_roughness", .14)
	water.set("surface_opacity", 1.0)
	require_(water.mesh.get_rid() == geometry_rid and fixture_source.get_mesh_arrays()[Mesh.ARRAY_VERTEX] == geometry and fixture_source.material == original_material and water.global_transform == pose, "same existing mesh vertices, material resource and transform; water changes only its own shading")
	require_(not water.call("supports_analytic_trace"), "new composition explicitly stays on material rendering instead of an unrelated ray-overlay")
	probe.visible = false
	sign.visible = true
	fill.visible = true
	var view := get_viewport().get_visible_rect().size
	var area := Rect2i(0, int(view.y * .48), int(view.x), int(view.y * .52)-1)
	var unlinked := await snapshot("new-lit-probe-disabled")
	fill.visible = false
	var unlit := await snapshot("new-without-local-light")
	var light_energy_delta := difference(unlinked,unlit,0,area)
	print("DIRECT LIGHT sum ", light_energy_delta)
	require_(light_energy_delta > 3.0, "dielectric reacts to a real local light without any reflection viewport")
	fill.visible = true

	render_feed()
	water.set("reflection_texture",feed.get_texture())
	var linked := await snapshot("new-low-roughness-planar")
	sign.visible = false
	var hidden := await snapshot("new-planar-witness-hidden")
	sign.visible = true
	var main_energy := difference(linked,hidden,1,area)
	var source_energy := feed.get_texture().get_image().get_used_rect().size.length()
	print("PLANAR linked delta ",main_energy," source extent ",source_energy)
	require_(main_energy > 3.0, "native reflected-emitter contributes to the real water pixels")
	require_(difference(linked,unlinked,1,area) > 3.0, "native planar source adds a genuinely different visible reflection")
	require_(water.mesh.get_rid() == geometry_rid and fixture_source.get_mesh_arrays()[Mesh.ARRAY_VERTEX] == geometry, "reflection toggle did not change receiver geometry")

	water.set("surface_roughness", .84)
	var diffuse_reflection := await snapshot("new-high-roughness-planar")
	var rough_delta := difference(linked,diffuse_reflection,1,area) + difference(diffuse_reflection,linked,1,area)
	print("ROUGH planar difference ",rough_delta)
	require_(rough_delta>2., "independent roughness changes the real reflection without changing wave phase")
	water.set("surface_roughness", .14)
	water.set("index_of_refraction", 1.0)
	var no_edge_f0 := await snapshot("new-lower-ior-planar")
	var ior_delta := difference(linked,no_edge_f0,1,area) + difference(no_edge_f0,linked,1,area)
	print("IOR planar difference ",ior_delta)
	require_(ior_delta>2., "independent IOR changes reflected intensity")
	water.set("index_of_refraction", 1.333)
	var screen_plaque := Vector2i(cam.unproject_position(plaque.global_position))
	var plaque_box := Rect2i(screen_plaque-Vector2i(10,8),Vector2i(20,16)).intersection(area)
	water.set("surface_opacity", .17)
	var transmitted := await snapshot("new-transparent-planar")
	var alpha_delta := difference(transmitted,linked,0,plaque_box)
	print("BACKGROUND-THROUGH-MATERIAL ", alpha_delta," at ",screen_plaque)
	require_(alpha_delta > .6, "explicit transparent mode shows a submerged object without spoofing a reflection")
	pane.visible = false
	var no_glass := await snapshot("new-transparent-no-foreground-glass")
	var glass_px := Vector2i(cam.unproject_position(pane.global_position))
	var glass_box := Rect2i(glass_px-Vector2i(8,8),Vector2i(16,16)).intersection(Rect2i(Vector2i.ZERO,Vector2i(view)))
	require_(difference(transmitted,no_glass,0,glass_box)>1.0, "foreground native transparent layer remains visible over optical water")
	water.set("reflection_texture",null)
	var packed := PackedScene.new()
	var path := "user://dielectric-water.tscn"
	require_(packed.pack(water)==OK and ResourceSaver.save(packed,path)==OK,"native optical and authored plane scene saved")
	var saved: PackedScene = ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_IGNORE)
	if saved:
		var reopened := saved.instantiate()
		require_(reopened.get("optics")==1 and absf(reopened.get("surface_opacity")-.17)<.005 and reopened.get("surface_mesh").subdivide_width==37,"native typed properties reopen with original grid layout")
		reopened.free()
	else:
		require_(false,"native typed scene can reopen")
	print("RESULT ",test_count-failed,"/",test_count)


func _main() -> void:
	setup()
	print("OFFSCREEN witness? ", not cam.is_position_in_frustum(witness)," real projected ",cam.unproject_position(witness)," virtual ",cam.unproject_position(witness*Vector3(1,-1,1)))
	print("LEGACY properties roughness? ", water.has_method("set_surface_roughness"), " source mesh API? ",water.has_method("set_surface_mesh"))
	CageGraphicsSettings.set_reflections_policy(0)
	CageGraphicsSettings.set_path_policy(0)
	if requests_new:
		await dielectric()
		get_tree().quit(1 if failed>0 else 0)
		return
	await snapshot("legacy-key",4)
	fill.visible = false
	await snapshot("legacy-no-key")
	probe.visible = true
	await snapshot("legacy-probe-on",10)
	sign.visible = false
	await snapshot("legacy-probe-offscreen-hidden",10)
	get_tree().quit()
