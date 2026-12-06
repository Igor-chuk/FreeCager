extends SceneTree

var out := OS.get_environment("CAGE_PROOF")
var mode := OS.get_environment("CAGE_TEST_MODE")
var meta := {}
var timings := []
func _initialize() -> void:
	go.call_deferred()
func capture(_s: Node, name: String) -> void:
	var info: Dictionary = CageGraphicsSettings.get_status()
	print("QA1440 ",name," ",JSON.stringify(info))
	var runtime: Dictionary = info.get("runtime", {})
	var cam := root.get_camera_3d()
	var witnesses := []
	if cam:
		for point in world_witness:
			var q: Vector2 = cam.unproject_position(point)
			witnesses.append([q.x,q.y])
	meta[name] = {"driver": RenderingServer.get_current_rendering_driver_name(), "renderer":RenderingServer.get_current_rendering_method(),"adapter":RenderingServer.get_video_adapter_name(),"camera_witness":witnesses, "status":info}
	if mode != "raster" and (not runtime.get("camera_color_composed",false) or int(runtime.get("scope",-1)) != (3 if mode=="rt" else 1)):
		printerr("Incorrect or missing live tracing mode: ",runtime)
		quit(27)
		return
	var image := root.get_texture().get_image()
	if image == null or image.get_size() != Vector2i(2560,1440) or image.save_png(out.path_join(name+".png")) != OK:
		printerr("Capture did not produce native output")
		quit(23)
var world_witness: Array[Vector3] = []
func go() -> void:
	if mode not in ["rt","raster","path"] or out.is_empty() or not DirAccess.dir_exists_absolute(out):
		printerr("Set CAGE_TEST_MODE and an existing absolute CAGE_PROOF directory");quit(21);return
	root.size = Vector2i(2560,1440)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	change_scene_to_file("res://chart_room.tscn")
	await scene_changed
	var s := current_scene
	s.get_node("Controls").hide()
	var l := s.get_node("Lamp") as Light3D
	CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.OFF if mode=="raster" else CageGraphicsSettings.ON)
	CageGraphicsSettings.set_path_policy(CageGraphicsSettings.ON if mode=="path" else CageGraphicsSettings.OFF)
	s.set_meta("_cage_scene_trace",3 if mode=="rt" else 0)
	if OS.has_environment("CAGE_TEST_QUALITY"): CageGraphicsSettings.set_quality(int(OS.get_environment("CAGE_TEST_QUALITY")))
	if mode!="raster":
		var composed:=false
		for i in 12:
			await RenderingServer.frame_post_draw
			var r: Dictionary = CageGraphicsSettings.get_status().get("runtime",{})
			if bool(r.get("camera_color_composed",false)):
				composed=true
				break
		if not composed:
			printerr("Tracing did not compose: ",CageGraphicsSettings.get_status())
			quit(24)
			return
	else:
		await RenderingServer.frame_post_draw
	var cam := root.get_camera_3d()
	var fixed := cam.transform
	for p in [Vector2(200,150),Vector2(2320,150),Vector2(2320,1240),Vector2(200,1240)]:
		world_witness.append(cam.project_position(p,4.0))
	capture(s,"cold")
	for i in 3:
		await RenderingServer.frame_post_draw
		capture(s,"lamp-on-%d"%i)
	l.visible=false
	for i in 3:
		await RenderingServer.frame_post_draw
		capture(s,"lamp-off-%d"%i)
	l.visible = true
	await RenderingServer.frame_post_draw
	capture(s,"motion-0")
	for i in range(1,4):
		cam.transform=Transform3D(fixed.basis * Basis(Vector3.UP,deg_to_rad(.55*float(i))),fixed.origin)
		await process_frame
		await RenderingServer.frame_post_draw
		capture(s,"motion-%d"%i)
	# Timings include a sync readback in all arms, exclude PNG compression, and
	# describe the adapter reported above, not gameplay GPU frametimes on an Arc.
	for i in 4:
		var start := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		if frame == null:quit(25);return
		timings.append((Time.get_ticks_usec()-start)/1000.)
	var f := FileAccess.open(out.path_join("frames.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify({"frames":meta,"synchronized_frame_readback_ms":timings}, "  "))
	quit()
