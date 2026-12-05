extends SceneTree
var out:=OS.get_environment("CAGE_PROOF")
func _initialize():call_deferred("go")
func frame():await process_frame;await RenderingServer.frame_post_draw;RenderingServer.force_sync()
func go():
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if OS.get_environment("CAGE_BAD_HASH")=="1":ProjectSettings.set_setting("rendering/cage/providers/sha256_linux","0".repeat(64))
	if OS.get_environment("CAGE_BUILTIN")=="1":ProjectSettings.set_setting("rendering/cage/providers/enabled",false)
	root.scaling_3d_mode=Viewport.SCALING_3D_MODE_FSR2
	root.scaling_3d_scale=.64
	var r:=Node3D.new();root.add_child(r);current_scene=r
	var cam:=Camera3D.new();r.add_child(cam);cam.position.z=4.5;cam.current=true
	var n:=MeshInstance3D.new();n.mesh=BoxMesh.new();r.add_child(n);n.rotation.z=.34
	var m:=StandardMaterial3D.new();m.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED;m.albedo_color=Color("#efad42");n.material_override=m
	for i in 12:
		cam.position.x=.001*i if i<6 else 2.5+.001*i
		await frame()
		if i in [3,6,9]:root.get_texture().get_image().save_png(out+"/f%d.png"%i)
		print("RENDER ",i," ",JSON.stringify(CageGraphicsSettings.get_status().providers))
	var ok:Dictionary=CageGraphicsSettings.get_status().providers
	var external:=OS.get_environment("CAGE_EXPECT_NATIVE")=="1"
	var pass_:bool=ok.external_frames>=8 and ok.external_resets>=2 if external else ok.builtin_fsr2_frames>=8 and ok.builtin_fsr2_resets>=2 and ok.external_frames==0
	print("RESULT ",pass_);quit(0 if pass_ else 6)
