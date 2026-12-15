extends Node3D

var camera := Camera3D.new()
var mirror: MeshInstance3D
var _settings: Object
var target: MeshInstance3D
var witness: MeshInstance3D
var failures: PackedStringArray=[]
var results: Dictionary={}
var out: String

func _ready() -> void:
	run.call_deferred()

func frames(n:int)->void:
	for i in n:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

func check(ok:bool, reason:String)->void:
	if not ok:
		failures.append(reason)
		printerr("REFLECT_LIGHT_FAIL ",reason)

func box(at:Vector3,s:Vector3,c:Color)->MeshInstance3D:
	var n:=MeshInstance3D.new()
	var mesh:=BoxMesh.new()
	var m:=StandardMaterial3D.new()
	m.albedo_color=c;m.roughness=1.;m.metallic_specular=0.
	mesh.material=m;mesh.size=s;n.position=at;n.mesh=mesh;add_child(n)
	return n

func average(im:Image, pixel: Vector2i, radius:int)->Vector3:
	var sum:=Vector3.ZERO
	for dy in range(-radius,radius+1):
		for dx in range(-radius,radius+1):
			var rgb:=im.get_pixelv(pixel+Vector2i(dx,dy))
			sum+=Vector3(rgb.r,rgb.g,rgb.b)
	return sum / float((2*radius+1)*(2*radius+1))

func capture(label:String)->Dictionary:
	await frames(6)
	var image:=get_viewport().get_texture().get_image()
	var status:Dictionary=_settings.call("get_status").get("runtime",{})
	for key in ["trace_size","compose_size","output_size"]:status[key]=str(status.get(key,Vector2i.ZERO))
	check(image.save_png(out.path_join(label+".png"))==OK,"could not save "+label)
	var m:=average(image,Vector2i(image.get_size()/2),18)
	var primary:=average(image,Vector2i(camera.unproject_position(witness.global_position+Vector3(0,.15,.4))),13)
	var data:={"mirror":[m.x,m.y,m.z], "direct":[primary.x,primary.y,primary.z],"status":status,"dimensions":[image.get_width(),image.get_height()]}
	results[label]=data
	print("REFLECT_LIGHT ",label," ",JSON.stringify(data))
	return data

func brightness(rgb: Array)->float:
	return .2126*float(rgb[0])+.7152*float(rgb[1])+.0722*float(rgb[2])

func run()->void:
	out=OS.get_environment("CAGE_PROOF")
	assert(DirAccess.dir_exists_absolute(out))
	var e:=WorldEnvironment.new();e.environment=Environment.new()
	e.environment.background_mode=Environment.BG_COLOR
	e.environment.background_color=Color(.06,.08,.105)
	e.environment.ambient_light_source=Environment.AMBIENT_SOURCE_DISABLED
	add_child(e);add_child(camera);camera.current=true;camera.fov=65.
	var rd:=RenderingServer.get_rendering_device()
	check(rd!=null and rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE),"needs native Vulkan RT or explicit software lab")
	mirror=MeshInstance3D.new();mirror.set_meta("cage_mirror",true)
	var q:=QuadMesh.new();q.size=Vector2(1.7,1.);var sm:=StandardMaterial3D.new()
	sm.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED;sm.albedo_color=Color(.06,.06,.06);q.material=sm
	mirror.mesh=q;mirror.position=Vector3(0.,0.,-5.);add_child(mirror)
	target=box(Vector3(0.,0.,1.1),Vector3(2.4,1.5,.4),Color(.65,.65,.65))
	target.add_to_group("cage_reflection_targets")
	target.layers=2
	for v in [Vector3(-1.2,-.75,.9),Vector3(1.2,.75,1.3)]:
		check(camera.is_position_behind(v),"reflection target is not wholly offscreen")
	witness=box(Vector3(1.85,-.55,-3.6),Vector3(.68,.68,.68),Color(.65,.65,.65))
	witness.rotation.x = deg_to_rad(-55.)
	var sun:=DirectionalLight3D.new();sun.light_energy=1.2;sun.light_color=Color(.86,1.,.79);sun.visible=false
	add_child(sun);sun.look_at(Vector3(0.,-.75,1.),Vector3.UP)
	var omni:=OmniLight3D.new();omni.omni_range=8.;omni.light_energy=4.;omni.position=Vector3(.25,1.25,-.6);omni.light_color=Color(1.,.48,.20);omni.visible=false
	add_child(omni)
	var spot:=SpotLight3D.new();spot.spot_range=9.;spot.spot_angle=65.;spot.light_energy=8.;spot.position=Vector3(.1,2.4,-.5);spot.light_color=Color(.35,.68,1.);spot.visible=false
	add_child(spot);spot.look_at(Vector3(.1,0.,-.25),Vector3.FORWARD)
	# More lights than the path pass can consider, but these physically cannot
	# influence any captured geometry. Creation order must not starve the lamp.
	move_child(omni,get_child_count()-1)
	var dummies:Array[OmniLight3D]=[]
	for i in 12:
		var lamp:=OmniLight3D.new();lamp.omni_range=1.;lamp.light_energy=2.
		lamp.position=Vector3(65.+i*2.,1.5,-5.);lamp.visible=false;add_child(lamp);dummies.append(lamp)
	var one:=OmniLight3D.new();one.omni_range=8.;one.light_energy=4.;one.position=omni.position;one.light_color=omni.light_color;one.visible=false
	add_child(one)
	_settings=Engine.get_singleton("CageGraphicsSettings")
	_settings.call("set_quality",0);_settings.call("set_reflections_policy",2)
	var route:=OS.get_environment("CAGE_MODE")
	if route=="scene_rt":set_meta("_cage_scene_trace",3)
	_settings.call("set_path_policy",2 if route=="path" else 0)
	await frames(20)
	var dark:=await capture("00-dark")
	check(dark.status.get("camera_color_composed",false),"global trace did not compose")
	omni.visible=true
	var one_light:=await capture("01-only-lamp")
	check(brightness(one_light.mirror)>brightness(dark.mirror)+.10,"a single omni did not light reflected object")
	check(brightness(one_light.direct)>brightness(dark.direct)+.06,"a single omni did not light raster witness")
	omni.visible=false
	for lamp in dummies:lamp.visible=true
	one.visible=true
	var crowded:=await capture("02-with-12-unrelated-lamps")
	check(absf(brightness(crowded.direct)-brightness(one_light.direct))<.035,"unrelated lamps changed direct view")
	check(absf(brightness(crowded.mirror)-brightness(one_light.mirror))<.035,"unrelated lights starved the same reflected lamp")
	one.visible=false
	for lamp in dummies:lamp.visible=false
	for l in [sun,spot]:
		l.visible=true
		var label: String="03-global-sun" if l==sun else "04-global-spot"
		var lit:=await capture(label)
		check(brightness(lit.mirror)>brightness(dark.mirror)+.10,label+" did not reach reflected geometry")
		check(brightness(lit.direct)>brightness(dark.direct)+.06,label+" did not reach raster witness")
		l.visible=false
	var f:=FileAccess.open(out.path_join("result.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":failures.is_empty(),"failures":failures,"phases":results},"\t"));f.close()
	if failures.is_empty():print("REFLECT_LIGHT_PASS all phases")
	get_tree().quit(0 if failures.is_empty() else 1)
