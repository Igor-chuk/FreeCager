extends SceneTree
var out:=OS.get_environment("CAGE_PROOF")
func _initialize():call_deferred("go")
func box(parent,pos,sz,mat_):
	var n:=MeshInstance3D.new();var b:=BoxMesh.new();b.size=sz;n.mesh=b;n.material_override=mat_;parent.add_child(n);n.position=pos;return n
func mat(col,metal:=0.,rough:=.9):
	var m:=StandardMaterial3D.new();m.albedo_color=col;m.metallic=metal;m.roughness=rough;return m
func frames(n):
	for i in n:await process_frame;await RenderingServer.frame_post_draw;RenderingServer.force_sync()
func shot(tag):
	var runtime:Dictionary=CageGraphicsSettings.get_status()
	print("STATE ",tag," ",JSON.stringify(runtime))
	root.get_texture().get_image().save_png(out+"/"+tag+".png")
func go():
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	ProjectSettings.set_setting("rendering/cage/studio/play_status",false);ProjectSettings.set_setting("rendering/cage/optimization/profile",-1)
	var r:=Node3D.new();r.name="Location";r.set_meta("_cage_scene_trace",3);root.add_child(r);current_scene=r
	var env:=WorldEnvironment.new();env.environment=Environment.new();env.environment.background_mode=Environment.BG_COLOR;env.environment.background_color=Color("#24486a");env.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR;env.environment.ambient_light_color=Color.WHITE;env.environment.ambient_light_energy=.25;r.add_child(env)
	var cam:=Camera3D.new();r.add_child(cam);cam.position=Vector3(0,1.7,4.8);cam.look_at(Vector3(0,1.12,-.2));cam.fov=52;cam.current=true
	var sun:=DirectionalLight3D.new();r.add_child(sun);sun.rotation_degrees=Vector3(-42,-33,0);sun.light_energy=1.5;sun.shadow_enabled=true
	var dock=box(r,Vector3(0,-.13,0),Vector3(9,.26,9),mat(Color("#b18a58")))
	var bronze=box(r,Vector3(-.72,1.27,-1),Vector3(2.28,2.1,.12),mat(Color("#f4f4f4"),1,.025));bronze.name="PolishedAlloy" # not named or tagged mirror
	var gem=mat(Color("#ff250c"));gem.emission_enabled=true;gem.emission=Color("#ff250c");gem.emission_energy_multiplier=1.
	var far_post=box(r,Vector3(-2,1.25,7.8),Vector3(1.35,2.4,.15),gem);far_post.name="OutsideCamera"
	var crates=[]
	for pos in [Vector3(.32,.4,.7),Vector3(1.24,.4,-.01),Vector3(1.79,.4,-1.25)]:
		var inst:=load("res://nest_mesh.tscn").instantiate() as MeshInstance3D;r.add_child(inst);inst.position=pos;crates.append(inst)
	var direct=box(r,Vector3(1.32,.9,.95),Vector3(.17,1.8,.22),mat(Color("#693a1c")))
	var transparent=mat(Color(.7,.5,.3,.28));transparent.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	box(r,Vector3(1.9,.45,1.9),Vector3(.47,.9,.29),transparent)
	CageGraphicsSettings.set_quality(3);await frames(8)
	var st:=CageGraphicsSettings.get_status()
	assert(st.scene.nested_instances==3)
	if not(st.runtime.get("scope",0)==3 and st.runtime.get("camera_color_composed",false)):push_error("Scene RT not actually composed "+str(st));quit(6);return
	print("GEOMETRY project_reflector_center ",cam.unproject_position(bronze.global_position)," direct_offscreen=",cam.is_position_behind(far_post.global_position)," tagged=",bronze.is_in_group("cage_path_mirror"))
	shot("01-scene-rt")
	far_post.hide();await frames(5);shot("02-no-offscreen-post")
	far_post.show();direct.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;await frames(5);shot("03-no-direct-shadow")
	direct.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_ON;crates[0].cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF;await frames(5);shot("04-no-nested-shadow")
	r.set_meta("_cage_scene_trace",2);await frames(5);shot("05-root-off")
	quit()
