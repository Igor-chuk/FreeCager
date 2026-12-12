extends Node3D

var camera := Camera3D.new()
var mirror: CageReflectionPlane3D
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
	var status:=mirror.get_status()
	status["size"]=str(status.get("size",Vector2i.ZERO))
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
	mirror=CageReflectionPlane3D.new();mirror.mode=3;mirror.debug_counters=true;mirror.reflectance=1.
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
	await frames(12)
	var dark:=await capture("00-dark")
	check("vulkan_rt" in str(dark.status.get("backend","")) and int(dark.status.get("hit",0))>0,"offscreen target not captured by hybrid rays")
	for label in ["omni","spot","sun"]:
		var l: Light3D={"sun":sun,"spot":spot,"omni":omni}[label]
		l.visible=true
		var lit:=await capture("01-"+label)
		check(brightness(lit.mirror)>brightness(dark.mirror)+.10,label+" did not light reflected object")
		check(brightness(lit.direct)>brightness(dark.direct)+.06,label+" did not light raster witness")
		l.visible=false
	sun.visible=true; sun.sky_mode=DirectionalLight3D.SKY_MODE_SKY_ONLY
	var sky_only:=await capture("01-sky-only")
	check(absf(brightness(sky_only.mirror)-brightness(dark.mirror))<.025,"sky-only light incorrectly lights reflected geometry")
	sun.sky_mode=DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY; sun.visible=false
	omni.visible=true;omni.light_cull_mask=1
	var masked:=await capture("02-masked")
	check(brightness(masked.mirror)<brightness(dark.mirror)+.018,"offscreen object ignores light cull mask")
	check(brightness(masked.direct)>brightness(dark.direct)+.06,"masked path affected separate raster witness")
	omni.light_cull_mask=0xfffff
	var unmasked:=await capture("03-unmasked")
	check(brightness(unmasked.mirror)>brightness(masked.mirror)+.10,"live light mask restore did not reach reflection")
	# The blocker is separate from the reflecting surface and invisible to camera
	# and reflection rays by its shadows-only mode, but can shadow the RT hit.
	omni.shadow_enabled=true
	omni.shadow_caster_mask=4
	var blocker:=box(Vector3(.125,.63,.15),Vector3(.65,.45,.48),Color(.6,.15,.1))
	blocker.layers=4;blocker.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	blocker.add_to_group("cage_reflection_targets")
	mirror.refresh_targets()
	var shadow:=await capture("04-shadow")
	check(brightness(shadow.mirror)<brightness(unmasked.mirror)-.10,"tagged shadows-only occluder did not shadow offscreen hit")
	check(int(shadow.status.get("hit",0))==int(unmasked.status.get("hit",0)),"shadow caster became reflected geometry")
	omni.shadow_caster_mask=8
	var no_shadow:=await capture("05-shadow-mask")
	check(absf(brightness(no_shadow.mirror)-brightness(unmasked.mirror))<.035,"caster mask did not remove the reflected shadow")
	check(omni.shadow_caster_mask==8,"test could not change caster mask")
	if no_shadow.status.has("geometry_generation"):
		var expected:int=dark.status.geometry_generation
		for label in ["01-omni","01-spot","01-sun","02-masked","03-unmasked"]:
			check(int(results[label].status.geometry_generation)==expected,"lamp toggle rebuilt acceleration geometry: "+label)
		check(shadow.status.geometry_generation==no_shadow.status.geometry_generation,"shadow mask rebuilt acceleration geometry")
	blocker.queue_free();mirror.refresh_targets()
	omni.visible=false
	var m:StandardMaterial3D=target.mesh.material
	m.emission_enabled=true;m.emission=Color(.08,.27,1.);m.emission_energy_multiplier=1.6
	var emissive:=await capture("06-emission")
	check(float(emissive.mirror[2])>float(dark.mirror[2])+.18 && float(emissive.mirror[2])>float(emissive.mirror[0])+.3,"offscreen authored emission missing")
	check(absf(brightness(emissive.direct)-brightness(dark.direct))<.025,"emissive visibility test unexpectedly lights primary (no GI fixture)")
	mirror.mode=2
	var screen_only:=await capture("07-ssr")
	check(screen_only.status.get("backend")=="ssr" and int(screen_only.status.get("traced",-1))==0,"SSR fallback traces offscreen")
	check(float(screen_only.mirror[2])<float(emissive.mirror[2])-.15,"SSR-only path sees offscreen emitter")
	var f:=FileAccess.open(out.path_join("result.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":failures.is_empty(),"failures":failures,"phases":results},"\t"));f.close()
	if failures.is_empty():print("REFLECT_LIGHT_PASS all phases")
	get_tree().quit(0 if failures.is_empty() else 1)
