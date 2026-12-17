extends Node

const IMAGE_SIZE := Vector2i(320,180)
const COLORS := [Vector3(.003,.017,.041), Vector3(.18,.28,.52), Vector3(1.1,2.4,4.7), Vector3(3.2,.7,1.6)]
var moving: Node3D
var phase: float=0.0
var snapshots := ""
var hdr := true
var late_frame_file := ""
var drop_hdr_after := -1

func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--capture-control="):
			snapshots = a.trim_prefix("--capture-control=")
		if a.begins_with("--inject-existing="):
			late_frame_file = a.trim_prefix("--inject-existing=")
		if a.begins_with("--drop-hdr-after="):
			drop_hdr_after = int(a.trim_prefix("--drop-hdr-after="))
		if a == "--discard-hdr":
			get_tree().root.use_hdr_2d = false
			hdr = false

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.16,.20,.27)
	# Known multiples of scene brightness survive the viewport.
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var w := WorldEnvironment.new()
	w.environment = env
	add_child(w)
	var cam := Camera3D.new()
	cam.position = Vector3(0,0,6)
	add_child(cam)
	cam.current = true

	var s := SphereMesh.new()
	s.radius = .55
	s.height = 1.10
	var m := MeshInstance3D.new()
	m.mesh = s
	var mat3 := StandardMaterial3D.new()
	mat3.albedo_color = Color(.78,.28,.09)
	mat3.roughness = .33
	mat3.metallic = .1
	m.material_override = mat3
	add_child(m)
	moving = m
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-33.,-37.,0.)
	light.light_energy = 2.1
	add_child(light)
	var fill := OmniLight3D.new()
	fill.position = Vector3(1.7,-.2,2.)
	fill.light_color = Color(.35,.68,.9)
	fill.light_energy = 3.0
	add_child(fill)

	var chips := Shader.new()
	chips.code = "shader_type canvas_item; render_mode unshaded; uniform vec3 rgb; void fragment(){ COLOR = vec4(rgb,1.); }"
	for i in COLORS.size():
		var rect := ColorRect.new()
		rect.position = Vector2(16+78*i,16)
		rect.size = Vector2(55,24)
		var mat := ShaderMaterial.new()
		mat.shader = chips
		mat.set_shader_parameter("rgb",COLORS[i])
		rect.material = mat
		add_child(rect)

	var wave := AudioStreamWAV.new()
	wave.format = AudioStreamWAV.FORMAT_16_BITS
	wave.mix_rate = 48000
	wave.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wave.loop_end = 4800
	var samples := PackedByteArray()
	samples.resize(2*4800)
	for i in 4800:
		samples.encode_s16(i*2,roundi(4096.0*sin(TAU*440.*float(i)/48000.)))
	wave.data = samples
	var speaker := AudioStreamPlayer.new()
	speaker.stream = wave
	add_child(speaker)
	speaker.play()

	if not snapshots.is_empty():
		RenderingServer.frame_post_draw.connect(_capture)

func _process(delta: float) -> void:
	if not late_frame_file.is_empty():
		# _process runs after Movie Maker reserves the directory, before frame 2.
		var file := FileAccess.open(late_frame_file, FileAccess.WRITE)
		if not file:
			push_error("Could not place late-frame regression sentinel")
			get_tree().quit(4)
		else:
			file.store_string("External writer: keep this file")
			file.close()
		late_frame_file = ""
	if drop_hdr_after >= 0 and Engine.get_frames_drawn() >= drop_hdr_after:
		get_tree().root.use_hdr_2d = false
		hdr = false
		drop_hdr_after = -1
	phase += delta
	moving.position.x = sin(6.0*phase)*1.8
	moving.position.y = cos(4.0*phase)*.24-.19

func _capture() -> void:
	var im := get_tree().root.get_texture().get_image()
	if im and im.get_size() == IMAGE_SIZE:
		var frame := Engine.get_frames_drawn()
		if frame < 14:
			var file := FileAccess.open(snapshots.path_join("readback-%03d.json"%frame),FileAccess.WRITE)
			if not file:
				push_error("Missing readback evidence folder")
				get_tree().quit(4)
				return
			var witnesses := []
			for i in COLORS.size():
				var c := im.get_pixel(39+78*i,27)
				witnesses.append([c.r,c.g,c.b,c.a])
			file.store_string(JSON.stringify({"format":im.get_format(),"hdr":hdr,"phase":phase,"pixels":witnesses}))
