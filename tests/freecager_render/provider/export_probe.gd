extends Node3D
func _ready():
	run.call_deferred()
func run():
	var vp:=get_viewport()
	vp.scaling_3d_mode=Viewport.SCALING_3D_MODE_FSR2
	vp.scaling_3d_scale=.64
	var cam:=Camera3D.new();add_child(cam);cam.position.z=4.5;cam.current=true
	var n:=MeshInstance3D.new();n.mesh=BoxMesh.new();add_child(n)
	for i in 12:
		cam.position.x=.001*i if i<6 else 2.5+.001*i
		await get_tree().process_frame;await RenderingServer.frame_post_draw;RenderingServer.force_sync()
	var p:Dictionary=CageGraphicsSettings.get_status().providers
	var external:=OS.get_environment("CAGE_EXPECT_NATIVE")=="1"
	var ok:bool=(p.external_frames>=8 and p.external_resets>=2) if external else (p.builtin_fsr2_frames>=8 and p.external_frames==0)
	print("EXPORT_RENDER ",JSON.stringify(p)," PASS=",ok)
	var file:=FileAccess.open(OS.get_environment("CAGE_PROOF")+"/result.json",FileAccess.WRITE)
	if file:file.store_string(JSON.stringify({"passed":ok,"provider":p}));file.close()
	get_tree().quit(0 if ok else 9)
