extends Node3D
## Two differently tinted placements behind the eye, one shared local BVH.
const LAYER:=1<<18
var output:=OS.get_environment("CAGE_PROOF")
var settings:Object
var states:Dictionary={}
var failed:Array=[]
var cam:Camera3D
var objects:MultiMeshInstance3D
var mm:MultiMesh
var unit:=BoxMesh.new()
var v2:=OS.get_cmdline_user_args().has("--cage-snapshot-v2")
var expected:=OS.get_environment("CAGE_EXPECT_BACKEND")

func _ready():
	run.call_deferred()

func check(ok:bool,message:String):
	if not ok:
		failed.append(message)
		printerr("FAIL ",message)

func frame(label:String,wait:int=5)->Dictionary:
	for i in wait:await RenderingServer.frame_post_draw
	var s:Dictionary=settings.get_status().runtime
	var image:=get_viewport().get_texture().get_image()
	check(image!=null and not image.is_empty() and image.save_png(output.path_join(label+".png"))==OK,"save "+label)
	var r:=0
	var g:=0
	var blue:=0
	var sum:=Vector2.ZERO
	for y in image.get_height():
		for x in image.get_width():
			var c:=image.get_pixel(x,y)
			if c.r>maxf(c.g,c.b)+.25:r+=1
			if c.g>maxf(c.r,c.b)+.25:
				g+=1
				sum+=Vector2(x,y)
			if c.b>maxf(c.r,c.g)+.25:blue+=1
	var counts={"red":r,"green":g,"blue":blue,"center":sum/maxi(1,g)}
	states[label]={"pixels":counts,"status":s}
	print(label," ",counts," ",s.get("backend")," ",s.get("snapshot_v2")," ",s.get("acceleration_v2"))
	if label!="off":
		check(s.get("camera_color_composed",false),label+" not composed")
		check(s.get("backend")==expected,label+" wrong backend")
		check(s.get("snapshot_version",1)==(2 if v2 else 1),label+" wrong snapshot")
	else:check(not s.get("camera_color_composed",false),"Off must not trace")
	return counts

func run():
	if output.is_empty() or not DirAccess.dir_exists_absolute(output) or expected.is_empty() or not Engine.has_singleton("CageGraphicsSettings"):
		printerr("Set CAGE_PROOF and CAGE_EXPECT_BACKEND and run with FreeCager")
		get_tree().quit(4);return
	settings=Engine.get_singleton("CageGraphicsSettings")
	settings.set_reflections_policy(2)
	settings.set_path_policy(0)
	set_meta("_cage_scene_trace",3)
	cam=Camera3D.new()
	cam.cull_mask=1|LAYER
	cam.fov=52
	cam.environment=Environment.new()
	cam.environment.background_mode=Environment.BG_COLOR
	cam.environment.background_color=Color("#191919")
	cam.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	cam.environment.ambient_light_color=Color.WHITE
	cam.environment.ambient_light_energy=1.
	add_child(cam)
	cam.current=true
	var mirror:=MeshInstance3D.new()
	mirror.name="Mirror"
	mirror.mesh=BoxMesh.new()
	mirror.mesh.size=Vector3(4.7,2.4,.1)
	var metal:=StandardMaterial3D.new()
	metal.metallic=1.
	metal.roughness=.01
	mirror.material_override=metal
	mirror.position.z=-3.
	add_child(mirror)
	objects=MultiMeshInstance3D.new()
	objects.layers=LAYER
	mm=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_colors=true
	mm.mesh=unit
	mm.instance_count=2
	var mat:=StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo=true
	objects.material_override=mat
	objects.multimesh=mm
	objects.position=Vector3(.1,0,1.8)
	add_child(objects)
	mm.set_instance_transform(0,Transform3D(Basis.IDENTITY,Vector3(-1.7,0,0)))
	mm.set_instance_transform(1,Transform3D(Basis.IDENTITY.scaled(Vector3(-1.,1.4,.55)),Vector3(1.5,0,0)))
	mm.set_instance_color(0,Color.RED)
	mm.set_instance_color(1,Color.GREEN)
	for i in 2:
		var b:AABB=objects.global_transform*mm.get_instance_transform(i)*unit.get_aabb()
		for j in 8:check(cam.is_position_behind(b.get_endpoint(j)),"target overlaps frustum")
	var first:=await frame("pair",14)
	if v2:
		check(first.red>100 and first.green>100,"both offscreen targets required")
		var stats:Dictionary=states.pair.status.get("snapshot_v2",{})
		check(stats.get("prototypes")==2 and stats.get("records")==3,"mirror plus two instances")
		var before:Dictionary=states.pair.status.get("acceleration_v2",{})
		mm.set_instance_transform(1,Transform3D(Basis.IDENTITY.scaled(Vector3(-1.,1.4,.55)),Vector3(1.5,.84,0)))
		var moved:=await frame("moved")
		check(moved.green>100 and moved.center.y<first.center.y-10.,"moving copy did not move in reflection")
		mm.set_instance_color(0,Color.BLUE)
		var changed:=await frame("color")
		check(changed.red==0 and changed.blue>100 and changed.green>100,"binding update")
		var after:Dictionary=states.color.status.get("acceleration_v2",{})
		var motion:Dictionary=states.moved.status.get("acceleration_v2",{})
		check(after.get("uploaded_bytes",0)-motion.get("uploaded_bytes",0)==160,"edit should upload one binding")
		for key in ["blas_builds","local_bvh_builds"]:
			check(after.get(key,-1)==before.get(key,-2),"static rebuild "+key)
		check(after.get("top_builds",0)==before.get("top_builds",0)+1,"only the transform needs a top build")
		mm.set_instance_transform(0,Transform3D(Basis.IDENTITY.scaled(Vector3(0,1,1)),Vector3(-1.7,0,0)))
		var singular:=await frame("singular")
		check(singular.blue==0 and singular.green>100,"singular placement rejection")
		mm.visible_instance_count=0
		var empty:=await frame("empty")
		check(empty.green==0 and empty.blue==0,"empty prefix")
		mm.visible_instance_count=-1
		cam.cull_mask=1
		check((await frame("masked")).green==0,"layer exclusion")
		cam.cull_mask=1|LAYER
		check((await frame("returned")).green>100,"layer inclusion")
		if "--cage-extended-rt" in OS.get_cmdline_user_args():
			var custom:=ShaderMaterial.new()
			custom.shader=Shader.new()
			custom.shader.code="shader_type spatial;"
			objects.material_override=custom
			check((await frame("unsupported")).green==0,"unsupported shader must be skipped")
			mm.set_instance_transform(1,Transform3D(Basis.IDENTITY,Vector3(1.5,0,0)))
			check((await frame("ignored_motion")).green==0,"unsupported motion")
			var replacement:=StandardMaterial3D.new()
			replacement.vertex_color_use_as_albedo=true
			custom.set_meta("cage_rt_material",replacement)
			var restored:=await frame("proxy_added")
			check(restored.green>100 and restored.center.y>moved.center.y+10.,"proxy must see latest transform")
			custom.remove_meta("cage_rt_material")
			check((await frame("proxy_removed")).green==0,"removed proxy must be invalidated")
		objects.queue_free()
		var copies:Array[MeshInstance3D]=[]
		for i in 2:
			var n:=MeshInstance3D.new()
			n.mesh=unit
			n.position=Vector3(3.2*i-1.6,0,1.8)
			var m:=StandardMaterial3D.new()
			m.albedo_color=Color.GREEN if i else Color.RED
			n.material_override=m
			copies.append(n)
			add_child(n)
		var separate:=await frame("bindings")
		check(separate.red>100 and separate.green>100,"separate material overrides")
		copies[0].queue_free()
		var removed:=await frame("removed")
		check(removed.green>100 and removed.red==0,"survivor binding after deletion")
		copies[1].queue_free()
		await cutout_test()
	else:
		check(first.red==0 and first.green==0,"unexpected V1 coverage")
	set_meta("_cage_scene_trace",2)
	await frame("off")
	var report={"passed":failed.is_empty(),"failures":failed,"states":states,"expected":expected,
		"adapter":RenderingServer.get_video_adapter_name(),"driver":RenderingServer.get_current_rendering_driver_name()}
	FileAccess.open(output.path_join("result.json"),FileAccess.WRITE).store_line(JSON.stringify(report,"\t"))
	get_tree().quit(0 if failed.is_empty() else 9)

# Off-camera front card and a slightly larger red backing. A rejected
# intersection must continue traversal and reveal the farther red target.
func cutout_test():
	var card:=MeshInstance3D.new()
	var backing:=MeshInstance3D.new()
	var quad:=QuadMesh.new()
	quad.size=Vector2(2.4,1.8)
	for n in [card,backing]:
		n.mesh=quad
		n.position.z=1.6 if n==card else 2.2
		n.material_override=StandardMaterial3D.new()
		n.material_override.cull_mode=BaseMaterial3D.CULL_DISABLED
		n.material_override.albedo_color=Color.GREEN if n==card else Color.RED
		add_child(n)
	backing.scale=Vector3(1.09,1.09,1.)
	var m:=card.material_override as StandardMaterial3D
	var im:=Image.create(8,4,false,Image.FORMAT_RGBA8)
	im.fill(Color.WHITE)
	im.fill_rect(Rect2i(0,0,4,4),Color(1,1,1,0))
	m.albedo_texture=ImageTexture.create_from_image(im)
	m.texture_repeat=false
	var solid:=await frame("opaque")
	m.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold=.5
	var both:=await frame("cutout")
	check(both.red>solid.green*.35 and absf(both.green-solid.green*.5)<solid.green*.08,"mask half coverage")
	check(states.cutout.status.snapshot_v2.mask_bytes==8+4*8*4,"original linear page dimensions")
	im.fill(Color(1,1,1,0))
	m.albedo_texture.update(im)
	var clear:=await frame("clear")
	check(clear.green==0 and clear.red>solid.green*.85,"mask in-place texture update")
	im.fill(Color(1,1,1,.6))
	m.albedo_texture.update(im)
	var full:=await frame("covered")
	check(full.green==solid.green and full.red==solid.red,"covered alpha mask")
	m.alpha_scissor_threshold=.7
	var threshold:=await frame("threshold")
	check(threshold.green==0 and threshold.red==clear.red,"threshold update")
	for k in ["blas_builds","local_bvh_builds","top_builds"]:
		check(states.opaque.status.acceleration_v2[k]==states.threshold.status.acceleration_v2[k],"mask rebuild "+k)
