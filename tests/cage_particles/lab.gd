extends Node3D
## Runtime check through public emitter APIs, with no source-code pattern matching.
const COUNT := 640
const NAME := &"EMISSION_SHAPE_UNIFORM_SPHERE"
var failures := 0
var mesh := BoxMesh.new()
var sample_camera := Camera3D.new()

func check(ok: bool, result: String) -> void:
	print(("PASS " if ok else "FAIL ") + result)
	if not ok: failures += 1

func _ready() -> void:
	sample_camera.position = Vector3(0, 0, 5)
	sample_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	sample_camera.size = 2.45
	add_child(sample_camera)
	mesh.size = Vector3.ONE * 0.014
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(.75, .91, 1.)
	mesh.material = mat
	var baseline := OS.get_cmdline_user_args().has("--baseline")
	var mode := 1 if baseline else ClassDB.class_get_integer_constant("CPUParticles3D", NAME)
	if not baseline:
		check(mode == 7 and ClassDB.class_get_integer_constant("ParticleProcessMaterial", NAME) == mode and ClassDB.class_get_integer_constant("CPUParticles2D", NAME) == mode, "same opt-in enum value in all public emitters")
	await cpu_distribution(mode, false, baseline)
	await cpu_distribution(mode, true, baseline)
	await presentation(mode, false)
	await presentation(mode, true)
	if not baseline:
		await points_replay()
		await particles_2d(mode)
	print("PARTICLE LAB failures=", failures)
	get_tree().quit(1 if failures else 0)

func cpu(shape: int, n: int, seed_value: int, flat: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.amount = n
	p.lifetime = 15.
	p.explosiveness = 1.
	p.use_fixed_seed = true
	p.seed = seed_value
	p.local_coords = true
	p.emission_shape = shape
	p.emission_sphere_radius = 1.
	p.particle_flag_disable_z = flat
	p.gravity = Vector3.ZERO
	p.mesh = mesh
	return p

func draw_frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw

func cpu_distribution(shape: int, flat: bool, baseline: bool) -> void:
	var probes: Array[CPUParticles3D] = []
	for i in COUNT:
		var p := cpu(shape, 1, 98321 + i * 173, flat)
		probes.append(p)
		add_child(p)
		p.restart(true)
	await draw_frames(4)
	var inner := 0
	var radius_sum := 0.
	var greatest := 0.
	for p in probes:
		var at := p.capture_aabb().get_center()
		var r := at.length()
		inner += int(r <= .5)
		radius_sum += r
		greatest = maxf(greatest, r)
		p.free()
	var fraction := float(inner) / COUNT
	var mean := radius_sum / COUNT
	print("CPU radial sample flat=", flat, " inner=", inner, "/", COUNT, " mean=", mean, " max=", greatest)
	if not baseline:
		check(absf(fraction - (.25 if flat else .125)) < .055, "central-half probability matches geometry")
		check(absf(mean - (2./3. if flat else .75)) < .05 and greatest <= 1.001, "mean radius and outer bound")

func presentation(shape: int, gpu: bool) -> void:
	var p: GeometryInstance3D
	if gpu:
		var g := GPUParticles3D.new()
		g.emitting = false
		g.amount = 3500
		g.lifetime = 15.
		g.use_fixed_seed = true
		g.seed = 19871
		g.local_coords = true
		g.explosiveness = 1.
		g.visibility_aabb = AABB(Vector3(-2,-2,-2), Vector3(4,4,4))
		var m := ParticleProcessMaterial.new()
		m.gravity = Vector3.ZERO
		m.emission_shape = shape
		m.emission_sphere_radius = 1.
		g.process_material = m
		g.draw_pass_1 = mesh
		p = g
	else:
		p = cpu(shape, 3500, 19871, false)
	add_child(p)
	p.call("restart", true)
	await draw_frames(8)
	var img := get_viewport().get_texture().get_image()
	var dir := OS.get_environment("PARTICLE_PROOF_DIR")
	if not dir.is_empty():
		check(img.save_png(dir.path_join(("gpu" if gpu else "cpu") + ".png")) == OK, "saved native frame")
	# The projected radial histogram tests GPU shader output, not merely its bindings.
	var center := Vector2(img.get_width(), img.get_height()) * .5
	var radius := img.get_height() / sample_camera.size
	var pixels := 0
	var inner := 0
	for y in range(0,img.get_height(),2):
		for x in range(0,img.get_width(),2):
			if img.get_pixel(x,y).r < .45: continue
			pixels += 1
			inner += int(Vector2(x,y).distance_to(center)<radius*.5)
	var frac := float(inner) / maxi(1,pixels)
	print("Projected ", "GPU" if gpu else "CPU", " lit pixels=", pixels, " central fraction=", frac)
	check(pixels > 250, "emission reached real viewport")
	if shape == 7: check(frac > .26 and frac < .43, "volume without central hot spot")
	p.free()
	await draw_frames(2)

func points_replay() -> void:
	var p := cpu(CPUParticles3D.EMISSION_SHAPE_POINTS, 1, 3311, false)
	p.emission_points = PackedVector3Array([Vector3(-.25,0,0),Vector3(.1,.3,0),Vector3(.31,-.27,0),Vector3(.45,.1,0)])
	add_child(p)
	var first := Vector3.ZERO
	for i in 12:
		seed(848+i)
		for _j in i*13: randi()
		p.restart(true)
		await draw_frames(3)
		var at := p.capture_aabb().get_center()
		if i == 0: first = at
		check(at.is_equal_approx(first) and p.emission_points.has(first), "fixed point seed survives unrelated RNG, restart %d" % i)
	p.free()

func particles_2d(mode: int) -> void:
	var p := CPUParticles2D.new()
	p.emitting = false
	p.use_fixed_seed = true
	p.seed = 23018
	p.local_coords = true
	p.emission_shape = mode
	p.amount = 1200
	p.lifetime = 15.
	p.explosiveness = 1.
	p.gravity = Vector2.ZERO
	p.scale_amount_min = 2.
	p.scale_amount_max = 2.
	var center := get_viewport().get_visible_rect().size * .5
	var radius := center.y * .72
	p.emission_sphere_radius = radius
	p.position = center
	add_child(p)
	p.restart(true)
	await draw_frames(4)
	var img := get_viewport().get_texture().get_image()
	var inner := 0
	var count := 0
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			if img.get_pixel(x,y).r < .45: continue
			count += 1
			inner += int(Vector2(x,y).distance_to(center)<radius*.5)
	var ratio := float(inner) / maxi(count,1)
	check(count > 700 and absf(ratio-.25)<.055, "CPUParticles2D disk pixel density %.4f" % ratio)
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RING
	p.emission_ring_radius = radius
	p.emission_ring_inner_radius = radius*.5
	p.amount = 70
	p.restart(true)
	await draw_frames(3)
	var before := get_viewport().get_texture().get_image().get_data()
	seed(92123)
	for i in 42: randi()
	p.restart(true)
	await draw_frames(3)
	check(before == get_viewport().get_texture().get_image().get_data(), "fixed 2D ring is pixel-identical on restart after unrelated RNG")
	p.free()
