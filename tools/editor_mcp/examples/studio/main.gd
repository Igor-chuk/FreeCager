extends Node3D
const Meter = preload("res://addons/cage_forge/studio_light.gd")
const Skybox = preload("sky.gd")
const Chapters = [preload("forest.gd"),preload("quay.gd"),preload("bench.gd"),preload("gait.gd"),preload("kiln.gd")]
var camera
var sun
var environment
var chapter
var page = 0
var after = true
var shown = true
var fast = false
var clock = 0.0
var origin = Vector3.ZERO
var ui
var legend
var sampled = []
var prior = 0
var long_sample = false
var freeze = false
var focus_lens
var optical = true
var sunlight = true
var initial_time = 0.0


func _ready():
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--at="):
			initial_time = maxf(arg.trim_prefix("--at=").to_float(),0.)
		match arg:
			"--bare-lens":optical = false
			"--no-sun-shadows":sunlight = false
			"--quay":page = 1
			"--bench":page = 2
			"--gait":page = 3
			"--kiln":page = 4
			"--before":after = false
			"--clean":shown = false
			"--fast":fast = true
			"--still":freeze = true
			"--measure":long_sample = true
	camera = Camera3D.new()
	camera.current = true
	camera.near = 0.035
	camera.far = 560
	add_child(camera)
	focus_lens=preload("res://addons/cage_forge/cinema_lens.gd").new()
	focus_lens.layers=2 # water camera must not look through this camera's lens
	camera.add_child(focus_lens)
	sun = DirectionalLight3D.new()
	add_child(sun)
	ui = CanvasLayer.new()
	add_child(ui)
	ui.visible = shown
	var bg = PanelContainer.new()
	var style = StyleBoxFlat.new()
	style.bg_color = Color("10181edb")
	style.set_corner_radius_all(8)
	style.content_margin_left = 18
	style.content_margin_right = 18
	style.content_margin_top = 9
	style.content_margin_bottom = 9
	bg.add_theme_stylebox_override("panel",style)
	bg.position = Vector2(26,604)
	ui.add_child(bg)
	legend = Label.new()
	legend.add_theme_font_size_override("font_size",16)
	legend.add_theme_color_override("font_color",Color("dcece7"))
	bg.add_child(legend)
	switch(page)


func switch(next):
	if is_instance_valid(chapter):
		chapter.free()
	page = next
	clock = initial_time if next == 1 else fposmod(initial_time,12.)
	origin = Vector3.ZERO
	chapter = Chapters[page].new()
	chapter.name = ["Canopy","Quay","Workshop","Gait","Kiln"][page]
	add_child(chapter)
	camera.fov = [53,37,38,33,38][page]
	lighting()
	chapter.generate(fast)
	chapter.advance(clock,camera,origin,after)
	prior = 0
	sampled.clear()
	print("FIELD ",chapter.name," | ",RenderingServer.get_current_rendering_method()," | ",RenderingServer.get_video_adapter_name()," | fast=",fast," | calibrated=",after)


func lighting():
	environment = Environment.new()
	var dusk = page==1
	environment.background_mode = Environment.BG_SKY
	environment.sky = Skybox.make(dusk)
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	if after:
		Meter.outdoor(environment,sun,"Quay" if dusk else "Canopy",55 if page==0 else 96,0.0,true)
	else:
		sun.shadow_enabled = true
		sun.shadow_bias = .1
		sun.shadow_normal_bias = 2
		sun.shadow_blur = 1.0
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = 96
		sun.directional_shadow_blend_splits = false
		sun.light_angular_distance = 0
		sun.light_energy = 0.68 if dusk else 2.4
		sun.light_color = Color.WHITE
		sun.rotation_degrees = Vector3(-12,-34,0) if dusk else Vector3(-23.,-162.,0)
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_energy = .45
		environment.ambient_light_color = Color("bac4c8")
	if page==0 and after:
		environment.fog_density = 0.013
		environment.ambient_light_energy = .86
		environment.ambient_light_color=Color("d8e6e9")
		environment.fog_light_color=Color("9eafa5")
		environment.fog_sun_scatter = .016
		environment.tonemap_exposure=.896
		environment.fog_light_energy = .556
		sun.light_energy = 1.51
		sun.rotation_degrees = Vector3(-23.,-162.,0)
	if page==1 and after:
		environment.fog_density = .00217
		sun.light_energy=.336
		environment.fog_light_energy = .487
		environment.fog_light_color = Color("aa8cbb")
		environment.ambient_light_energy = .415
		environment.tonemap_exposure = 1.018
	if page>=2:
		sun.rotation_degrees = Vector3(-39,-38,0)
		sun.light_energy = 1.16
		environment.tonemap_exposure=.78
		environment.ambient_light_energy=.42
		environment.fog_enabled = false
		environment.background_mode = Environment.BG_COLOR
		environment.background_color = Color("27333d")
	# Quality changes the cost of the scene, never the billboard/HUD scale.
	get_viewport().scaling_3d_scale = 0.67 if fast else 1.0
	get_viewport().msaa_3d = Viewport.MSAA_DISABLED if fast else Viewport.MSAA_2X
	if fast:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = 23 if page==0 else 34
		sun.shadow_normal_bias = .8
	camera.environment = environment
	sun.shadow_enabled=sunlight
	sun.shadow_opacity=.84 if page==0 and after else 1.
	focus_lens.visible = optical and page<2 and not fast and after
	if page==0:
		focus_lens.expose(camera,4.12,18.,1.61,.086,.34)
	else:
		focus_lens.expose(camera,13.,22.,1.37,.175,.42)


func _unhandled_input(event):
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1,KEY_2,KEY_3,KEY_4,KEY_5:switch(event.keycode-KEY_1)
			KEY_L:
				optical = not optical
				lighting()
			KEY_J:
				sunlight = not sunlight
				sun.shadow_enabled=sunlight
			KEY_H:ui.visible = not ui.visible
			KEY_C:
				if page < 2 and chapter.has_method("toggle_close"):
					chapter.toggle_close()
			KEY_SPACE:freeze = not freeze
			KEY_R:switch(page)
			KEY_B:
				after = not after
				lighting()
			KEY_Q:
				fast = not fast
				switch(page)
		print("INPUT ",event.keycode," page=",page," t=",clock)
	if page in [2,4] and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		chapter.press(camera,event.position)


func _process(delta):
	if not freeze:
		clock = clock+delta if page==1 else fposmod(clock+delta,12.0)
	var direction = Vector3(float(Input.is_key_pressed(KEY_D))-float(Input.is_key_pressed(KEY_A)),0,
		float(Input.is_key_pressed(KEY_S))-float(Input.is_key_pressed(KEY_W)))
	origin = (origin+direction*delta*1.65).clamp(Vector3(-3,0,-2),Vector3(3,0,2))
	chapter.advance(clock,camera,origin,after)
	legend.text = "FIELD NOTES    /    %s    ·    %s    ·    %s\n1  Canopy     2  Quay     3  Workshop     4  Gait     5  Kiln     B  compare     Q  quality     C  camera     Space  hold     H  clean\n%s" % [
		chapter.name,"Fast" if fast else "Detail","Calibrated" if after else "Baseline",
		"Click intact material to add a contact    ·    R  reset    ·    WASD  move" if page in [2,4] else "WASD  move     R  reset     L  lens: %s     J  sun shadows: %s" % ["on" if focus_lens.visible else "off","on" if sunlight else "off"]]
	var now = Time.get_ticks_usec()
	var limit = 100 if long_sample else 36
	if sampled.size()>=limit:
		return
	if prior>0:
		sampled.append((now-prior)/1000.0)
	prior=now
	if sampled.size()==limit:
		var times = sampled.slice(10 if long_sample else 6)
		times.sort()
		print("MEASURE ",chapter.name," frame_ms p50=",times[times.size()>>1]," p95=",times[ceili(.95*times.size())-1]," max=",times[-1],
			" draw_calls=",Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			" primitives=",Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
