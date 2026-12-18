extends SceneTree
# Alternating scenes exercise camera teardown, resource lifetime and stale hits.
const CYCLES:=12
var report:Array=[]
var failures:Array=[]
var expected:=OS.get_environment("CAGE_EXPECT_BACKEND")
var out:=OS.get_environment("CAGE_PROOF")

func _initialize():
	run.call_deferred()

func make_scene(tint:Color)->PackedScene:
	var stage:=Node3D.new()
	stage.set_meta("_cage_scene_trace",3)
	var cam:=Camera3D.new()
	cam.environment=Environment.new()
	cam.environment.background_mode=Environment.BG_COLOR
	cam.environment.background_color=Color("#101010")
	cam.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	cam.environment.ambient_light_color=Color.WHITE
	var mirror:=MeshInstance3D.new()
	mirror.name="Mirror"
	mirror.mesh=BoxMesh.new()
	mirror.mesh.size=Vector3(4.,2.,.1)
	mirror.material_override=StandardMaterial3D.new()
	mirror.material_override.metallic=1.
	mirror.material_override.roughness=.01
	mirror.position.z=-3.
	var n:=MultiMeshInstance3D.new()
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.mesh=BoxMesh.new()
	mm.instance_count=1
	mm.set_instance_transform(0,Transform3D(Basis.IDENTITY,Vector3(0,0,1.8)))
	n.multimesh=mm
	n.material_override=StandardMaterial3D.new()
	n.material_override.albedo_color=tint
	for child in [cam,mirror,n]:
		stage.add_child(child)
		child.owner=stage
	var packed:=PackedScene.new()
	var err:=packed.pack(stage)
	stage.free()
	if err!=OK:failures.append("pack failed")
	return packed

func run():
	var api:=Engine.get_singleton("CageGraphicsSettings")
	if not api or out.is_empty() or expected.is_empty():
		quit(4)
		return
	api.set_reflections_policy(2)
	api.set_path_policy(0)
	var last_camera:WeakRef
	var samples:Array[int]=[]
	for i in CYCLES:
		var scene:=make_scene(Color.RED if i%2==0 else Color.GREEN)
		if change_scene_to_packed(scene)!=OK:
			quit(3)
			return
		await scene_changed
		for j in 10:await RenderingServer.frame_post_draw
		if last_camera and last_camera.get_ref():failures.append("camera retained at "+str(i))
		last_camera=weakref(root.get_camera_3d())
		var s:Dictionary=api.get_status().runtime
		var im:=root.get_texture().get_image()
		var tint:=im.get_pixel(im.get_width()>>1,im.get_height()>>1)
		var delta:float=(tint.r-tint.g)*(1 if i%2==0 else -1)
		if delta<.35 or s.get("backend")!=expected or s.get("snapshot_v2",{}).get("records")!=2:
			failures.append("stale or absent hit at "+str(i))
		var bytes:=RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED)
		samples.append(bytes)
		report.append({"cycle":i,"tint":tint,"buffer_bytes":bytes,"backend":s.get("backend"),"cpu_static":OS.get_static_memory_usage()})
	var tail:=samples.slice(4)
	if tail.max()-tail.min()>1048576:failures.append("buffer allocation did not settle within 1 MiB")
	var result:={"passed":failures.is_empty(),"failures":failures,"samples":report}
	FileAccess.open(out.path_join("result.json"),FileAccess.WRITE).store_line(JSON.stringify(result,"\t"))
	print("RELOAD ",result)
	quit(0 if failures.is_empty() else 9)
