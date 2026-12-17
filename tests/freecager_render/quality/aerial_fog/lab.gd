extends Node3D
var cam: Camera3D
var env: Environment
var sky: Sky
var output := ""
var args := OS.get_cmdline_user_args()
var failed := 0

func _ready() -> void:
	for a in args:
		if a.begins_with("--out="):
			output = a.trim_prefix("--out=")
	call_deferred("_main")

func panel(pixel: Vector2, d: float) -> void:
	var shape := QuadMesh.new()
	shape.size = Vector2(.18,.15) * d
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(.22,.22,.22)
	shape.material = mat
	var node := MeshInstance3D.new()
	node.mesh = shape
	add_child(node)
	node.position = cam.project_position(pixel,d)

func setup() -> Array[Vector2i]:
	var world := WorldEnvironment.new()
	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.fog_enabled = true
	env.fog_density = .022
	env.fog_light_color = Color(.37,.37,.37)
	env.fog_sky_affect = 0.
	env.fog_sun_scatter = 0.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED

	env.fog_aerial_perspective = 0.
	sky = Sky.new()
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	var art := ShaderMaterial.new()
	art.shader = Shader.new()
	art.shader.code = """
shader_type sky;
void sky() {
	float t = smoothstep(-.30, .30, EYEDIR.x);
	COLOR = mix(vec3(.82,.09,.062), vec3(.068,.27,.87), t);
}
"""
	sky.sky_material = art
	env.sky = sky
	world.environment = env
	add_child(world)
	cam = Camera3D.new()
	cam.name = "Locked View"
	cam.position = Vector3(0,1.6,0)
	add_child(cam)
	cam.fov = 49.
	cam.far = 120.0
	cam.current = true
	var bounds := get_viewport().get_visible_rect().size
	var p: Array[Vector2i] = [
		Vector2i(bounds * Vector2(.23,.30)), Vector2i(bounds * Vector2(.77,.30)),
		Vector2i(bounds * Vector2(.23,.70)), Vector2i(bounds * Vector2(.77,.70)),
	]
	for i in p.size():
		panel(p[i], 4.0 if i < 2 else 70.0)
	return p

func take(label: String) -> Image:
	for i in 12:
		await RenderingServer.frame_post_draw
	var im := get_viewport().get_texture().get_image()
	if not output.is_empty():
		im.save_png(output.path_join(label+".png"))
	return im

func sample(im: Image, p: Vector2i) -> Color:
	var total := Color(0,0,0,0)
	for y in range(p.y-4, p.y+5):
		for x in range(p.x-4, p.x+5):
			total += im.get_pixel(x,y)
	return total / 81.0

func difference(a: Color, b: Color) -> float:
	return Vector3(a.r,a.g,a.b).distance_to(Vector3(b.r,b.g,b.b))

func _main() -> void:
	var p := setup()
	var off := await take("01-tint-only")
	env.fog_aerial_perspective = 1.0
	var on := await take("02-sky-radiance")
	var left_near := sample(on,p[0])
	var right_near := sample(on,p[1])
	var left_far := sample(on,p[2])
	var right_far := sample(on,p[3])
	var near_delta := difference(left_near,sample(off,p[0])) + difference(right_near,sample(off,p[1]))
	var far_delta := difference(left_far,sample(off,p[2])) + difference(right_far,sample(off,p[3]))
	print("WITNESS near delta=",near_delta," far=",far_delta," left=",left_far," right=",right_far)
	env.sky_rotation = Vector3(0,PI,0)
	var rot := await take("03-rotated-sky")
	var flipped_left := sample(rot,p[2])
	var flipped_right := sample(rot,p[3])
	print("WITNESS rotation left=",flipped_left," right=",flipped_right)
	env.sky_rotation = Vector3(0,0,0)
	env.fog_aerial_perspective = 0.
	var reset := await take("04-tint-restored")
	print("WITNESS reset exact=", off.get_data() == reset.get_data())
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.1,.1,.1)
	var no_sky := await take("05-color-background")
	env.fog_aerial_perspective = 1.
	var no_sky_ap := await take("06-color-background-AP")
	print("WITNESS nonsky exact=",no_sky.get_data() == no_sky_ap.get_data())
	if not "--expect-inactive" in args:
		if far_delta < .30 or far_delta < near_delta * 2.0:
			failed += 1
		if left_far.r < left_far.b+.25 or right_far.b < right_far.r+.25 or flipped_left.b < flipped_left.r+.25 or flipped_right.r < flipped_right.b+.25:
			failed += 1
	else:
		if off.get_data() != on.get_data():
			failed += 1
	if off.get_data()!=reset.get_data() or no_sky.get_data()!=no_sky_ap.get_data():
		failed += 1
	print("RESULT AERIAL ",failed)
	get_tree().quit(int(failed>0))
