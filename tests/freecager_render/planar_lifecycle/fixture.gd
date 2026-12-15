extends Node3D

var camera := Camera3D.new()
var results := {}
var out := ""
var failures: PackedStringArray = []

func _ready() -> void:
	run.call_deferred()

func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func require(test: bool, reason: String) -> void:
	if not test:
		failures.append(reason)
		printerr("REFLECTION_FIXTURE_FAIL ", reason)

func box(name_: String, at: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color=color
	mat.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material=mat
	mesh.size=size
	node.name=name_
	node.position=at
	node.mesh=mesh
	add_child(node)
	return node

func image(label: String) -> void:
	var img := get_viewport().get_texture().get_image()
	require(img != null and not img.is_empty(), label+": missing image")
	if img != null and not img.is_empty():
		require(img.save_png(out.path_join(label+".png"))==OK,label+": could not save image")
		print("REFLECTION_FIXTURE_FRAME ",label," ",str(img.get_size()))

func store(label: String, data: Dictionary) -> void:
	var clean := data.duplicate(true)
	for key in ["size","trace_size","compose_size","output_size"]:
		if clean.get(key) is Vector2i:
			var dims: Vector2i=clean[key]
			clean[key]=[dims.x,dims.y]
	results[label]=clean
	print("REFLECTION_FIXTURE_STATUS ",label," ",JSON.stringify(clean))

func wait_stage(mirror: CageReflectionPlane3D, wanted: String, maximum: int=20) -> Dictionary:
	for i in maximum:
		await frames(1)
		var s:=mirror.get_status()
		if String(s.get("backend", ""))==wanted and int(s.get("receiver",0))>0:
			return s
	return mirror.get_status()

func owner() -> int:
	return camera.compositor.get_instance_id() if camera.compositor else 0

func run() -> void:
	out=OS.get_environment("CAGE_PROOF")
	require(not out.is_empty() and DirAccess.dir_exists_absolute(out), "CAGE_PROOF not set")
	if not failures.is_empty():
		get_tree().quit(2)
		return
	var env_node := WorldEnvironment.new()
	env_node.environment=Environment.new()
	env_node.environment.background_mode=Environment.BG_COLOR
	env_node.environment.background_color=Color(0.14,0.22,0.32)
	env_node.environment.tonemap_mode=Environment.TONE_MAPPER_LINEAR
	add_child(env_node)
	add_child(camera)
	camera.current=true
	camera.fov=65
	camera.position=Vector3.ZERO
	await frames(2)
	var s := Engine.get_singleton("CageGraphicsSettings")
	assert(s != null)
	s.call("set_quality",0)
	s.call("set_path_policy",0)
	s.call("set_reflections_policy",0)
	if OS.get_environment("CAGE_CASE")=="water":
		await water_test(s)
		return
	var rd := RenderingServer.get_rendering_device()
	var cap := rd != null and rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS)
	var adapter:=RenderingServer.get_video_adapter_type()
	var physical:=adapter in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	var software:=adapter==RenderingDevice.DEVICE_TYPE_CPU and "--allow-software-lab" in OS.get_cmdline_user_args()
	print("REFLECTION_FIXTURE_DRIVER ",RenderingServer.get_video_adapter_name()," RT=",cap)
	var expected_hybrid := "ssr+vulkan_rt" if cap and physical else ("ssr+software_vulkan_rt" if cap and software else "ssr")
	var mirror := CageReflectionPlane3D.new()
	mirror.mode=1
	mirror.position=Vector3(0,0,-5)
	mirror.debug_counters=true
	var quad := QuadMesh.new()
	quad.size=Vector2(1.7,1.0)
	var surface:=StandardMaterial3D.new()
	surface.albedo_color=Color(0.10,0.12,0.13)
	surface.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material=surface
	mirror.mesh=quad
	add_child(mirror)
	var red:=box("OffscreenRed",Vector3(0,0,1.1),Vector3(2.4,1.5,.4),Color(.96,.04,.03))
	red.add_to_group("cage_reflection_targets")
	var green:=box("VisibleBackup",Vector3(-1.3,-.25,-3.0),Vector3(.34,.7,.5),Color(.10,.82,.22))
	green.add_to_group("cage_reflection_targets")
	var before_dimensions:=Vector2i(get_viewport().get_texture().get_size())
	print("REFLECTION_FIXTURE_VIEWPORT ",str(before_dimensions))
	if OS.get_environment("CAGE_DIM")=="1440":
		require(Vector2i(before_dimensions)==Vector2i(2560,1440), "1440p did not reach actual viewport")
	await frames(4)
	image("00-raster")
	mirror.mode=2
	var ssr:=await wait_stage(mirror,"ssr")
	store("01-ssr",ssr)
	require(ssr.get("backend")=="ssr" and int(ssr.get("receiver",0))>0,"SSR did not compose a visible plane")
	require(int(ssr.get("traced",-1))==0,"SSR requested native rays")
	require(int(ssr.get("ssr",0))>0,"visible reflection target was missed by screen-space search")
	var original_owner:=owner()
	image("01-ssr")
	if OS.get_environment("CAGE_CASE")=="ssr":
		finish()
		return
	mirror.mode=3
	var hybrid:=await wait_stage(mirror,expected_hybrid)
	store("02-hybrid",hybrid)
	require(hybrid.get("backend")==expected_hybrid,"hybrid did not choose expected adapter path")
	if expected_hybrid!="ssr":
		require(int(hybrid.get("traced",0))==int(hybrid.get("miss",0)) and int(hybrid.get("hit",0))>0,"hybrid did not trace all misses and hit offscreen geometry")
		require(int(hybrid.get("overflow",-1))==0,"hybrid dropped rays")
	image("02-hybrid")
	if OS.get_environment("CAGE_CASE")=="bench":
		mirror.debug_counters=false
		await frames(6)
		var durations:=PackedFloat64Array()
		for i in 30:
			var start:=Time.get_ticks_usec()
			await frames(1)
			durations.append(float(Time.get_ticks_usec()-start)/1000.)
		durations.sort()
		store("wall-frame-time", {"samples": durations.size(), "p50_ms": (durations[14]+durations[15])*.5, "p95_ms": durations[28], "kind": "windowed frame wait on the CPU software adapter, not GPU-only"})
		finish()
		return
	require(owner()==original_owner and owner()!=0,"SSR/Hybrid toggle recreated compositor")
	if OS.get_environment("CAGE_CASE")=="match":
		finish()
		return
	red.remove_from_group("cage_reflection_targets")
	mirror.refresh_targets()
	await frames(12)
	var removed:=mirror.get_status()
	store("03-target-removed",removed)
	require(owner()==original_owner,"changing mirror targets recreated compositor")
	if expected_hybrid!="ssr":
		require(int(removed.get("hit",0)) < int(hybrid.get("hit",0))/2,"offscreen target still reflected after group removal")
	image("03-target-removed")
	red.add_to_group("cage_reflection_targets")
	mirror.refresh_targets()
	await frames(12)
	var added:=mirror.get_status()
	store("04-target-returned",added)
	if expected_hybrid!="ssr":
		require(int(added.get("hit",0))==int(hybrid.get("hit",0)),"target return changed fixed-camera hit count")
	camera.position.x=9
	await frames(8)
	var hidden:=mirror.get_status()
	store("05-offscreen",hidden)
	require(hidden.get("reason")=="receiver_outside_view","offscreen receiver did not stop")
	camera.position.x=0
	await frames(8)
	get_window().size=Vector2i(1280,720)
	await frames(10)
	var resized:=mirror.get_status()
	store("06-720-resize",resized)
	require(resized.get("size")==Vector2i(1280,720),"stale dimensions after viewport resize")
	get_window().size=Vector2i(before_dimensions)
	await frames(10)
	var restored:=mirror.get_status()
	store("07-restored",restored)
	require(restored.get("size")==before_dimensions,"no 1080/1440 recovery after resize")
	mirror.mode=1
	await frames(10)
	require(owner()==0,"disabled receiver did not release compositor")
	require(mirror.get_status().get("reason")=="disabled","wrong off status")
	finish()

func water_test(s: Object) -> void:
	s.call("set_reflections_policy",2)
	camera.position=Vector3(0,2.1,3.8)
	camera.look_at(Vector3.ZERO)
	var water:=CageWaterSurface3D.new()
	water.animate=false
	water.surface_size=Vector2(8,8)
	add_child(water)
	await frames(12)
	var live: Dictionary=s.call("get_status").get("runtime",{})
	store("water-live",live)
	require(live.get("camera_color_composed",false),"water-only pass unavailable")
	camera.position.x+=0.035
	await frames(3)
	var drift: Dictionary=s.call("get_status").get("runtime",{})
	store("water-camera-drift",drift)
	require(drift.get("history_reprojected",false),"small camera move did not retain history")
	camera.position.x+=0.75
	var saw_cut:=false
	for i in 4:
		await frames(1)
		var cut: Dictionary=s.call("get_status").get("runtime",{})
		if cut.get("history_reset")=="camera_cut":
			store("water-camera-cut",cut)
			saw_cut=true
			break
	require(saw_cut,"large camera jump did not reset history")
	water.hide()
	await frames(10)
	var hidden: Dictionary=s.call("get_status").get("runtime",{})
	store("water-hidden",hidden)
	require(not hidden.get("camera_color_composed",false),"water-only scene still traces when all water is hidden")
	water.show()
	await frames(10)
	var again: Dictionary=s.call("get_status").get("runtime",{})
	store("water-restored",again)
	require(again.get("camera_color_composed",false),"water did not recover")
	require(int(again.get("triangles",0))==1,"water-only placeholder duplicated")
	water.queue_free()
	await frames(10)
	var freed: Dictionary=s.call("get_status").get("runtime",{})
	store("water-removed",freed)
	require(not freed.get("camera_color_composed",false),"water-only scene still traces after removal")
	finish()

func finish() -> void:
	var f:=FileAccess.open(out.path_join("result.json"),FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"passed":failures.is_empty(),"failures":failures,"phases":results},"\t"))
		f.close()
	get_tree().quit(0 if failures.is_empty() else 1)
