extends SceneTree
# Diagnostic for primary lighting which the 8-entry secondary-hit list cannot
# represent, and an independent path-only indirect illumination witness.
var mode:=OS.get_environment("CAGE_TEST_MODE")
var out_dir:=OS.get_environment("CAGE_PROOF")
var stage:Node3D
var samples:={}
func _initialize()->void:
	run.call_deferred()
func box(pos:Vector3,size:Vector3,mat:StandardMaterial3D)->MeshInstance3D:
	var geom:=BoxMesh.new();geom.size=size;geom.material=mat
	var m:=MeshInstance3D.new();m.mesh=geom;stage.add_child(m);m.position=pos;return m
func capture(label:String)->float:
	for i in 4:await RenderingServer.frame_post_draw
	var im:=root.get_texture().get_image()
	if im==null or im.get_size()!=Vector2i(640,360) or im.save_png(out_dir.path_join(label+".png"))!=OK:
		quit(23);return -1
	var sum:=0.
	for y in range(152,206):
		for x in range(281,357):sum+=im.get_pixel(x,y).get_luminance()
	return 255.*sum/(54.*76.)
func run()->void:
	root.size=Vector2i(640,360)
	stage=Node3D.new();stage.name="Witnesses";root.add_child(stage);current_scene=stage
	var world:=WorldEnvironment.new();var env:=Environment.new();env.background_mode=Environment.BG_COLOR;env.background_color=Color.BLACK
	env.ambient_light_source=Environment.AMBIENT_SOURCE_DISABLED;env.reflected_light_source=Environment.REFLECTION_SOURCE_DISABLED
	world.environment=env;stage.add_child(world)
	var receiver:=StandardMaterial3D.new();receiver.albedo_color=Color(.8,.8,.8);receiver.roughness=1.;receiver.metallic_specular=0.;receiver.specular_mode=BaseMaterial3D.SPECULAR_DISABLED
	box(Vector3(0,0,0),Vector3(10,6,.1),receiver)
	var emitter:=StandardMaterial3D.new();emitter.albedo_color=Color.BLACK;emitter.emission_enabled=true;emitter.emission=Color(1,.1,.04);emitter.emission_energy_multiplier=3.
	var panel:=box(Vector3(0,0,3.8),Vector3(5,5,.05),emitter)
	var cam:=Camera3D.new();stage.add_child(cam);cam.position=Vector3(0,0,3);cam.current=true
	for i in 8:
		var ignored:=OmniLight3D.new();ignored.omni_range=.2;stage.add_child(ignored);ignored.position=Vector3(50+i,50,50)
	var lamp:=OmniLight3D.new();lamp.omni_range=6.;lamp.light_energy=2.;stage.add_child(lamp);lamp.position=Vector3(.4,.1,1.3)
	stage.set_meta("_cage_scene_trace",3 if mode=="rt" else 0)
	CageGraphicsSettings.set_quality(1)
	CageGraphicsSettings.set_reflections_policy(CageGraphicsSettings.OFF if mode=="raster" else CageGraphicsSettings.ON)
	CageGraphicsSettings.set_path_policy(CageGraphicsSettings.ON if mode=="path" else CageGraphicsSettings.OFF)
	panel.visible=false
	samples["ninth_on"]=await capture("ninth_on")
	lamp.visible=false
	samples["dark"]=await capture("dark")
	panel.visible=true
	samples["offscreen_bounce"]=await capture("offscreen_bounce")
	var runtime:Dictionary=CageGraphicsSettings.get_status().get("runtime",{})
	var lit:float=samples.ninth_on-samples.dark
	var gi:float=samples.offscreen_bounce-samples.dark
	var mode_ok:bool=(not runtime.get("camera_color_composed",false)) if mode=="raster" else (runtime.get("camera_color_composed",false) and int(runtime.get("scope",-1))==(1 if mode=="path" else 3))
	var ok:=mode_ok and lit>20. and ((gi>8.) if mode=="path" else (absf(gi)<1.))
	var proof:={"passed":ok,"mode":mode,"ninth_light_delta_luma_8bit":lit,"offscreen_diffuse_delta_luma_8bit":gi,"mean_lumas":samples,"adapter":RenderingServer.get_video_adapter_name(),"runtime":runtime}
	var f:=FileAccess.open(out_dir.path_join("witness.json"),FileAccess.WRITE);f.store_string(JSON.stringify(proof,"  "))
	print("RT_QUALITY_LIGHT_CONTRACT ",JSON.stringify(proof))
	quit(0 if ok else 29)
