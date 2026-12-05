extends SceneTree
# Pixel-exact geometry, alpha-hashed detail and a subpixel rail moving against an independent camera.
var out:=OS.get_environment("CAGE_PROOF")
func _initialize():call_deferred("go")
func panel(w:Node3D,pos:Vector3,size:Vector2,angle:float,pattern:bool)->MeshInstance3D:
	var mesh:=QuadMesh.new();mesh.size=size
	var s:=Shader.new()
	s.code="shader_type spatial;render_mode unshaded,cull_disabled;void fragment(){ALBEDO=vec3(.76,.64,.41);"+("ALPHA=step(.49,fract(UV.x*10.+UV.y*4.4));ALPHA_SCISSOR_THRESHOLD=.5;" if pattern else "")+"}"
	var m:=ShaderMaterial.new();m.shader=s
	var n:=MeshInstance3D.new();n.mesh=mesh;n.material_override=m;w.add_child(n);n.position=pos;n.rotation.z=angle;return n
func go():
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.msaa_3d=int(OS.get_environment("CAGE_MSAA"))
	root.screen_space_aa=int(OS.get_environment("CAGE_SMAA"))
	if OS.has_environment("CAGE_APPLY_AUTO"):ProjectSettings.set_setting("rendering/cage/optimization/profile",0)
	var w:=Node3D.new();root.add_child(w);current_scene=w
	var env:=WorldEnvironment.new();env.environment=Environment.new();env.environment.background_mode=Environment.BG_COLOR;env.environment.background_color=Color("#182a40");w.add_child(env)
	var c:=Camera3D.new();w.add_child(c);c.projection=Camera3D.PROJECTION_ORTHOGONAL;c.size=6.;c.position=Vector3(0,0,6);c.current=true
	var large:=panel(w,Vector3(-1.5,.87,0),Vector2(7.5,1.42),.119,false)
	panel(w,Vector3(-2,-.92,0),Vector2(3.6,.010),-.1,false)
	panel(w,Vector3(2,-.86,0),Vector2(3.2,1.3),.12,true)
	var fd:=FileAccess.open(out+"/frames.jsonl",FileAccess.WRITE)
	for i in 20:
		c.position.x=i*.002;large.position.y=.87+i*.0016
		if i==18:large.hide()
		if i==19:c.position.x+=1.3
		var t:=Time.get_ticks_usec()
		await process_frame
		await RenderingServer.frame_post_draw
		RenderingServer.force_sync()
		fd.store_line(JSON.stringify({"i":i,"ms":(Time.get_ticks_usec()-t)*.001,"mem":Performance.get_monitor(Performance.MEMORY_STATIC),"video":RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED),"size":str(root.size),"msaa":root.msaa_3d,"smaa":root.screen_space_aa}));fd.flush()
		root.get_texture().get_image().save_png(out+"/f%02d.png"%i)
	fd.close();quit()
