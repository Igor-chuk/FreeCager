extends SceneTree
# Sixteen stronger but remote lights must not evict the only source on a
# reflected receiver behind the eye. The standard eight-light limit is the control.
var out:=OS.get_environment("CAGE_PROOF")
var expected:=OS.get_environment("CAGE_EXPECT_BACKEND")
var enabled:bool="--cage-secondary-lights" in OS.get_cmdline_user_args()
var stable:bool="--cage-stable-history" in OS.get_cmdline_user_args()
var checks:Dictionary={}
var failures:Array=[]
var api:Object

func _initialize():
	run.call_deferred()

func check(ok:bool,msg:String):
	if not ok:
		printerr("FAIL ",msg)
		failures.append(msg)

func capture(label:String,frames:=6)->float:
	for i in frames:await RenderingServer.frame_post_draw
	var status:Dictionary=api.get_status().runtime
	var im:=root.get_texture().get_image()
	var value:=im.get_pixel(im.get_width()>>1,im.get_height()>>1).r
	check(im.save_png(out.path_join(label+".png"))==OK,"save "+label)
	check(status.get("backend")==expected and status.get("camera_color_composed",false),"backend "+label)
	check(status.get("stable_history")==stable,"history mode "+label)
	checks[label]={"red":value,"status":status}
	print(label," ",value," groups=",status.get("secondary_groups")," candidates=",status.get("secondary_candidates")," frames=",status.get("frames_since_reset"))
	return value

func run():
	api=Engine.get_singleton("CageGraphicsSettings")
	if not api or out.is_empty() or expected.is_empty():
		quit(4)
		return
	api.set_reflections_policy(2)
	api.set_path_policy(0)
	var stage:=Node3D.new()
	root.add_child(stage)
	current_scene=stage
	stage.set_meta("_cage_scene_trace",3)
	var cam:=Camera3D.new()
	cam.environment=Environment.new()
	cam.environment.background_mode=Environment.BG_COLOR
	cam.environment.background_color=Color.BLACK
	cam.environment.ambient_light_source=Environment.AMBIENT_SOURCE_DISABLED
	cam.environment.reflected_light_source=Environment.REFLECTION_SOURCE_DISABLED
	stage.add_child(cam)
	var mirror:=MeshInstance3D.new()
	mirror.name="Mirror"
	mirror.mesh=BoxMesh.new()
	mirror.mesh.size=Vector3(4.,2.,.1)
	mirror.material_override=StandardMaterial3D.new()
	mirror.material_override.metallic=1.
	mirror.material_override.roughness=.01
	mirror.position.z=-3.
	stage.add_child(mirror)
	var target:=MultiMeshInstance3D.new()
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.mesh=BoxMesh.new()
	mm.instance_count=2
	var tx:=Transform3D(Basis.IDENTITY,Vector3(0,0,2.))
	mm.set_instance_transform(0,tx)
	mm.set_instance_transform(1,Transform3D(Basis.IDENTITY,Vector3(20,0,2.)))
	target.multimesh=mm
	target.material_override=StandardMaterial3D.new()
	target.material_override.roughness=1.
	stage.add_child(target)
	var others:Array=[]
	for i in 16:
		var l:=OmniLight3D.new()
		l.position=Vector3(20.,0.,.4+.01*i)
		l.omni_range=3.
		l.light_energy=12.
		stage.add_child(l)
		others.append(l)
	var lamp:=OmniLight3D.new()
	lamp.light_energy=1.
	lamp.omni_range=2.5
	lamp.position=Vector3(0,0,.4)
	stage.add_child(lamp)
	var crowded:=await capture("crowded",16)
	check(checks.crowded.status.get("secondary_candidates")==17,"fixture must include 17 lights")
	check(checks.crowded.status.get("secondary_overflow")== (0 if enabled else 9),"overflow")
	mm.set_instance_transform(0,tx)
	await capture("same")
	var kept:bool=checks.same.status.frames_since_reset>checks.crowded.status.frames_since_reset
	check(kept==stable,"idempotent transform and history")
	lamp.light_cull_mask=2
	var masked:=await capture("masked")
	check(masked<.03,"layer filtering")
	check(checks.masked.status.frames_since_reset<checks.same.status.frames_since_reset or not stable,"reset on lighting change")
	lamp.light_cull_mask=1
	lamp.light_energy=.24
	var dim:=await capture("edited")
	lamp.light_energy=1.
	var recovered:=await capture("restored")
	for light in others:light.visible=false
	var single:=await capture("single")
	check(single>.25,"reference light absent")
	check(absf(recovered-crowded)<.025,"light restoration")
	if enabled:
		check(absf(single-crowded)<.025 and dim>masked+.02 and dim<crowded-.02,"spatial selection")
	else:check(crowded<.03,"shielded control")
	mm.set_instance_transform(0,Transform3D(Basis.IDENTITY,Vector3(4.,0,2.)))
	var moved:=await capture("moved")
	check(moved<.03,"stale lit receiver")
	var result:={"passed":failures.is_empty(),"failures":failures,"states":checks}
	FileAccess.open(out.path_join("result.json"),FileAccess.WRITE).store_line(JSON.stringify(result,"\t"))
	quit(0 if failures.is_empty() else 9)
