extends SceneTree
var out:=OS.get_environment("CAGE_PROOF")
var fd:FileAccess
func _initialize():call_deferred("go")
func draws(n):
	for i in n:await process_frame;await RenderingServer.frame_post_draw;RenderingServer.force_sync()
func rss()->int:
	var f:=FileAccess.open("/proc/self/status",FileAccess.READ)
	if not f:return 0
	for i in 80:
		var s:=f.get_line()
		if s.begins_with("VmRSS:"):return s.trim_prefix("VmRSS:").strip_edges().to_int()
	return 0
func world():
	var r:=Node3D.new();root.add_child(r);current_scene=r
	var cam:=Camera3D.new();r.add_child(cam);cam.position.z=3;cam.current=true
	var n:=MeshInstance3D.new();n.mesh=BoxMesh.new();r.add_child(n);return r
func go():
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	fd=FileAccess.open(out+"/cycles.jsonl",FileAccess.WRITE)
	var errors:=0
	var max_contexts:=0
	for i in (OS.get_environment("CAGE_CYCLES").to_int() if OS.has_environment("CAGE_CYCLES") else 36):
		ProjectSettings.set_setting("rendering/cage/providers/enabled",not OS.has_environment("CAGE_SKIP_NATIVE"))
		root.scaling_3d_mode=Viewport.SCALING_3D_MODE_FSR2
		root.scaling_3d_scale=.64 if i%2 else .75
		DisplayServer.window_set_size(Vector2i(336,196) if i%2 else Vector2i(320,180))
		var r=world();r.set_meta("_cage_scene_trace",2 if OS.has_environment("CAGE_SKIP_TRACE") else 3);await draws(3)
		var a:Dictionary=CageGraphicsSettings.get_status().providers
		if a.live_external_contexts!=(0 if OS.has_environment("CAGE_SKIP_NATIVE") else 1):errors+=1
		max_contexts=maxi(max_contexts,a.live_external_contexts)
		ProjectSettings.set_setting("rendering/cage/providers/enabled",false);r.set_meta("_cage_scene_trace",2);await draws(2)
		DisplayServer.window_set_size(Vector2i(320,180));root.scaling_3d_mode=Viewport.SCALING_3D_MODE_BILINEAR
		root.scaling_3d_scale=1.;r.queue_free();await draws(3)
		var st:Dictionary=CageGraphicsSettings.get_status().providers
		if st.live_external_contexts!=0:errors+=1
		var rec:Dictionary={"cycle":i,"rss_kib":rss(),"objects":Performance.get_monitor(Performance.OBJECT_COUNT),"resources":Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),"static_b":Performance.get_monitor(Performance.MEMORY_STATIC),"video_b":RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED),"nodes":get_node_count(),"live_native":st.live_external_contexts,"external_frames":st.external_frames,"builtin_frames":st.builtin_fsr2_frames}
		fd.store_line(JSON.stringify(rec));fd.flush()
		if i%6==0:print("CYCLE ",rec)
	fd.close();print("RESULT ",errors==0," max_live ",max_contexts," errors ",errors);quit(0 if not errors else 7)
