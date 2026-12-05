extends SceneTree
var failures:=0
func _initialize():call_deferred("go")
func check(v:bool,msg:String):
	print("PASS " if v else "FAIL ",msg)
	if not v:failures+=1
func waitn(n:=4):for i in n:await process_frame
func stat()->Dictionary:return CageGraphicsSettings.get_status().scene
func go():
	var scene:=load("res://root.tscn").instantiate() as Node3D
	root.add_child(scene);current_scene=scene;await waitn()
	check(stat().nested_instances==2 and not stat().eligible_for_auto_rt,"two real PackedScene instances do not qualify")
	var third:=load("res://nest.tscn").instantiate() as Node3D
	scene.add_child(third);await waitn()
	check(stat().nested_instances==3 and stat().eligible_for_auto_rt,"third instance makes this a location")
	check(stat().effective_scene_mode==0,"software Auto does not start ray or path tracing")
	scene.set_meta("_cage_scene_trace",2);await waitn()
	check(stat().effective_scene_mode==0 and not stat().eligible_for_auto_rt,"explicit Off at three")
	scene.remove_meta("_cage_scene_trace");scene.remove_child(third);third.free();scene.add_child(Node3D.new());await waitn()
	check(stat().nested_instances==2 and not stat().eligible_for_auto_rt,"3 to 2 disables; ordinary node never qualifies")
	scene.set_meta("_cage_scene_trace",3);await waitn()
	check(stat().effective_scene_mode==1,"root RT opts in without adding authored node")
	check(get_node_count_in_group("_cage_live_rendering")==1,"one global driver")
	CageGraphicsSettings.set_reflections_policy(0);await waitn()
	check(stat().effective_scene_mode==0,"explicit player off wins root RT")
	CageGraphicsSettings.use_project_defaults();scene.set_meta("_cage_scene_trace",4);await waitn()
	check(stat().effective_scene_mode==2,"PT only by explicit choice")
	var legacy:=CagePathTracer3D.new();legacy.mode=2;scene.add_child(legacy);await waitn()
	check(stat().legacy_owner and not CageGraphicsSettings.is_local_tracing_allowed() and get_node_count_in_group("_cage_live_rendering")==1,"explicit root overrides legacy without a second compositor")
	scene.set_meta("_cage_scene_trace",0);await waitn()
	check(CageGraphicsSettings.is_local_tracing_allowed() and get_node_count_in_group("_cage_live_rendering")==0,"Inherit returns the camera to authored legacy mode")
	scene.set_meta("_cage_scene_trace",2);await waitn()
	check(not CageGraphicsSettings.is_local_tracing_allowed() and stat().effective_scene_mode==0,"scene Off disables both legacy and global")
	var sub:=SubViewport.new();sub.size=Vector2i(16,16);sub.own_world_3d=true;scene.add_child(sub)
	var other:=CagePathTracer3D.new();sub.add_child(other);await waitn()
	check(CageGraphicsSettings.is_local_tracing_allowed(other) and not CageGraphicsSettings.is_local_tracing_allowed(legacy),"root Off affects main viewport only, not a separate SubViewport")
	legacy.queue_free();scene.queue_free();await waitn()
	var flat:=Node2D.new();root.add_child(flat);current_scene=flat;await waitn()
	check(stat().profile_2d_only and root.disable_3d and not root.use_taa,"2D skips main 3D without temporal filter")
	var spatial:=Node3D.new();flat.add_child(spatial);await waitn()
	check(not root.disable_3d,"adding real 3D to mixed scene immediately restores renderer")
	if RenderingServer.get_rendering_device():
		check(stat().profile_smaa and root.screen_space_aa==Viewport.SCREEN_SPACE_AA_SMAA,"3D applies actual native SMAA")
	ProjectSettings.set_setting("rendering/cage/optimization/profile",3);await waitn()
	check(not stat().profile_smaa and not root.disable_3d,"Off restores owned viewport flags")
	root.screen_space_aa=Viewport.SCREEN_SPACE_AA_FXAA
	ProjectSettings.set_setting("rendering/cage/optimization/profile",2);await waitn()
	check(root.screen_space_aa==Viewport.SCREEN_SPACE_AA_FXAA,"manual AA is preserved")
	print("FAILED=",failures," STATUS ",stat());quit(failures)
