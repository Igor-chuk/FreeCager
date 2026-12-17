extends Node3D
var cam: Camera3D
var water: CageWaterSurface3D
var panel: AreaLight3D
var surface: PlaneMesh
var ambient: Environment
var output := ""
var args := OS.get_cmdline_user_args()
var failed := 0

func _ready() -> void:
	for a in args:
		if a.begins_with("--out="):
			output = a.trim_prefix("--out=")
	call_deferred("_main")

func setup() -> void:
	get_tree().root.use_hdr_2d = true
	ambient = Environment.new()
	ambient.background_mode = Environment.BG_COLOR
	ambient.background_color = Color(.004, .006, .012)
	ambient.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	ambient.ambient_light_color = Color(.08,.14,.23)
	ambient.ambient_light_energy = .12
	ambient.reflected_light_source = Environment.REFLECTION_SOURCE_BG
	var world := WorldEnvironment.new()
	world.environment = ambient
	add_child(world)
	cam = Camera3D.new()
	cam.name = "Locked View"
	cam.position = Vector3(0,1.35,5.6)
	add_child(cam)
	cam.look_at(Vector3(0,.15,-3.15))
	cam.fov = 43
	cam.current = true
	surface = PlaneMesh.new()
	surface.size = Vector2(30,34)
	surface.subdivide_width = 92
	surface.subdivide_depth = 103
	water = CageWaterSurface3D.new()
	water.name = "Native PBR water"
	water.animate = false
	water.position = Vector3(0,0,-8)
	water.wave_amplitude = .034
	water.wave_length = 2.67
	water.set_wave_time(1.0)
	water.water_color = Color(.061,.098,.138)
	water.set("optics",1)
	water.set("surface_mesh",surface)
	water.set("surface_roughness", .115)
	add_child(water)
	panel = AreaLight3D.new()
	panel.name = "Native area fixture"
	panel.position = Vector3(-.72,2.4,-5.7)
	panel.area_size = Vector2(3.2,.51)
	panel.area_normalize_energy = true
	panel.area_attenuation = 2.
	panel.area_range = 38.
	panel.light_color = Color(.095,.88,.42)
	panel.light_energy = 24.
	panel.light_specular = 0.
	panel.light_indirect_energy = 0.
	panel.light_volumetric_fog_energy = 0.
	add_child(panel)
	panel.look_at(panel.global_position+Vector3(0,-.8,1))

func take(label: String) -> Image:
	for i in 4:
		await RenderingServer.frame_post_draw
	var hdr := get_viewport().get_texture().get_image()
	var vis := Image.create(hdr.get_width(), hdr.get_height(), false, Image.FORMAT_RGBA8)
	for y in hdr.get_height():
		for x in hdr.get_width():
			var c := hdr.get_pixel(x,y)
			if not is_finite(c.r) or not is_finite(c.g) or not is_finite(c.b):
				failed += 1
			vis.set_pixel(x,y,c.linear_to_srgb() if hdr.get_format() == Image.FORMAT_RGBAH else c)
	if not output.is_empty():
		vis.save_png(output.path_join(label+".png"))
	return hdr

func area_energy(base: Image, shot: Image, channel: int) -> Vector4:
	var energy := 0.0
	var weighted := Vector2.ZERO
	var pixels := 0
	for y in range(shot.get_height()/2, shot.get_height()):
		for x in shot.get_width():
			var s := maxf(0., shot.get_pixel(x,y)[channel]-base.get_pixel(x,y)[channel])
			energy += s
			weighted += Vector2(x,y)*s
			if s >= .01:
				pixels += 1
	return Vector4(energy,weighted.x/maxf(energy,.000001),weighted.y/maxf(energy,.000001),pixels)

func _main() -> void:
	setup()
	if "--wind" in args:
		if not water.has_method("set_wave_spectrum"):
			push_error("Not the native spectral build")
			get_tree().quit(4)
			return
		var shared_rid := surface.get_rid()
		water.set("wave_spectrum",1)
		water.set("wind_direction_degrees",90.0)
		if water.mesh.get_rid() != shared_rid:
			failed += 1
		var packed := PackedScene.new()
		if packed.pack(water) != OK:
			failed += 1
		var revived := packed.instantiate() as CageWaterSurface3D
		if revived == null or revived.get("wave_spectrum")!=1 or not is_equal_approx(revived.get("wind_direction_degrees"),90.0):
			failed += 1
		if is_instance_valid(revived):
			revived.free()
	var diffuse := await take("01-diffuse")
	panel.light_specular = 1.
	var lit := await take("02-specular")
	var green := area_energy(diffuse,lit,1)
	var red := area_energy(diffuse,lit,0)
	print("AREA SPECULAR green=",green," red=",red)
	if green.x <= 4. or green.x <= 3. * red.x or green.w < 15:
		failed += 1
	panel.light_specular = 0.
	panel.area_size = Vector2(.51,3.2)
	var rotated_diffuse := await take("03-vertical-diffuse")
	panel.light_specular = 1.
	var rotated := await take("04-vertical-specular")
	var vertical := area_energy(rotated_diffuse,rotated,1)
	print("AREA SAME OUTPUT ROTATED green=",vertical)
	if vertical.x <= 4. or absf(vertical.w-green.w)<5:
		failed += 1
	if "--wind" in args:
		var frame := await take("05-sampled-wind")
		water.set("wind_direction_degrees", 19.0)
		var changed := await take("06-different-wind")
		water.set("wind_direction_degrees", 90.0)
		water.set_wave_time(1.283333333)
		var later := await take("07-next-time")
		water.set_wave_time(1.0)
		var repeat := await take("08-rewound")
		var different_wind := area_energy(frame,changed,1)
		var different_time := area_energy(frame,later,1)
		var exact_rewind := frame.get_data()==repeat.get_data()
		print("SPECTRAL WIND ",different_wind," TIME ",different_time," REWIND exact=",exact_rewind)
		if different_wind.x < 5. or different_time.x < 5. or not exact_rewind:
			failed += 1
		var old_amp := water.wave_amplitude
		water.wave_amplitude = 0.
		var flat := await take("09-wind-flat")
		water.set("wave_spectrum",0)
		var reference := await take("10-baseline-flat")
		var same_flat := flat.get_data() == reference.get_data()
		print("SPECTRAL FLAT exact=",same_flat)
		if not same_flat:
			failed += 1
		water.wave_amplitude = old_amp
	print("RESULT AREA ",failed)
	get_tree().quit(0 if failed == 0 else 1)
