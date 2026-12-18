extends "res://main.gd"
## Staged alongside Studio by run.py. All clocks refer to a simulation frame.
var cfg:Dictionary
var settings:Object
var samples:Array=[]
var stamps:Array=[]
var digest:=HashingContext.new()
var seen:Dictionary={}
var planar_id:=""
var main_id:=""
var frame_index:=-1
var cpu_start:=0
var step_us:=0
var ready_at:=0
var last_end:=0
var out:String
var pending:=Mutex.new()
var checked:=false

func _ready():
	out=OS.get_environment("GAUNTLET")
	cfg=JSON.parse_string(FileAccess.get_file_as_string(out+"/run.json"))
	seed(int(cfg.seed))
	super._ready()
	if Engine.has_singleton("CageGraphicsSettings"):
		settings=Engine.get_singleton("CageGraphicsSettings")
		settings.set_reflections_policy({"off":0,"auto":1,"rt":2,"pt":2}[cfg.mode])
		settings.set_path_policy(2 if cfg.mode=="pt" else (1 if cfg.mode=="auto" else 0))
		if cfg.mode in ["rt","pt"]:set_meta("_cage_scene_trace",3 if cfg.mode=="rt" else 4)
	elif not cfg.fixture_only:
		printerr("GAUNTLET: FreeCager required");get_tree().quit(4);return
	var screen:=get_viewport()
	RenderingServer.viewport_set_measure_render_time(screen.get_viewport_rid(),true)
	main_id=str(screen.get_viewport_rid().get_id())
	if page==1:
		planar_id=str(chapter.mirror.get_viewport_rid().get_id())
		RenderingServer.viewport_set_measure_render_time(chapter.mirror.get_viewport_rid(),true)
	if cfg.scene=="W64":night()
	if cfg.scene.begins_with("M"):workshop()
	if cfg.scene=="F25":
		for x in range(-2,3):
			for z in range(-2,3):
				if x==0 and z==0:continue
				var block:=Node3D.new()
				add_child(block)
				block.position=Vector3(x*64,0,z*64)
				for m in chapter.find_children("*","MultiMeshInstance3D",true,false):
					var copy:=MultiMeshInstance3D.new()
					copy.multimesh=m.multimesh
					copy.material_override=m.material_override
					copy.cast_shadow=m.cast_shadow
					copy.transform=chapter.global_transform.affine_inverse()*m.global_transform
					block.add_child(copy)
	var rd:=RenderingServer.get_rendering_device()
	var physical:bool=rd!=null and RenderingServer.get_video_adapter_type() in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	if not cfg.get("require_device","").is_empty() and (not physical or not RenderingServer.get_video_adapter_name().to_lower().contains(str(cfg.require_device).to_lower())):
		printerr("GAUNTLET: wrong adapter ", RenderingServer.get_video_adapter_name());get_tree().quit(5);return
	if not physical and not cfg.software and not cfg.compat:
		printerr("GAUNTLET: physical adapter required");get_tree().quit(5);return
	digest.start(HashingContext.HASH_SHA256)
	var placements:=PackedStringArray()
	var counts:={"mesh":0,"multi":0,"placements":0}
	for node in find_children("*","GeometryInstance3D",true,false):
		var mesh:Mesh
		if node is MeshInstance3D:
			counts.mesh+=1
			mesh=node.mesh
		elif node is MultiMeshInstance3D and node.multimesh:
			counts.multi+=1
			var mm:MultiMesh=node.multimesh
			counts.placements+=mm.instance_count if mm.visible_instance_count<0 else mm.visible_instance_count
			digest.update(mm.buffer.to_byte_array())
			mesh=mm.mesh
		if not mesh:continue
		digest.update(var_to_bytes([node.global_transform,node.layers,node.cast_shadow]))
		if not seen.has(mesh):
			var ctx:=HashingContext.new()
			ctx.start(HashingContext.HASH_SHA256)
			for i in mesh.get_surface_count():ctx.update(var_to_bytes(mesh.surface_get_arrays(i)))
			seen[mesh]=ctx.finish()
		# Compare the multiset of stamped placements independent of batch order.
		# This runs before warmup, never in the measured loop.
		if node is MultiMeshInstance3D:
			var group:MultiMesh=node.multimesh
			var data:=group.buffer.to_byte_array()
			var stride:=(12+4*int(group.use_colors)+4*int(group.use_custom_data))*4
			var key:=var_to_bytes([seen[mesh],node.global_transform,node.layers,node.cast_shadow,group.use_colors,group.use_custom_data])
			for j in mesh.get_surface_count():
				var material:Material=node.material_override if node.material_override else mesh.surface_get_material(j)
				if material is ShaderMaterial and material.shader:
					key.append_array(material.shader.code.sha256_buffer())
					for uniform in material.shader.get_shader_uniform_list():
						var value=material.get_shader_parameter(uniform.name)
						if value is ImageTexture:key.append_array(value.get_image().get_data())
						elif not value is Object:key.append_array(var_to_bytes([uniform.name,value]))
				elif material is BaseMaterial3D:
					key.append_array(var_to_bytes([material.albedo_color,material.metallic,material.roughness,material.vertex_color_use_as_albedo]))
			var header:=HashingContext.new()
			header.start(HashingContext.HASH_SHA256)
			header.update(key)
			var prefix:=header.finish()
			for i in (group.instance_count if group.visible_instance_count<0 else group.visible_instance_count):
				var stamp:=HashingContext.new()
				stamp.start(HashingContext.HASH_SHA256)
				stamp.update(prefix)
				stamp.update(data.slice(i*stride,(i+1)*stride))
				placements.append(stamp.finish().hex_encode())
		digest.update(seen[mesh])
		for i in mesh.get_surface_count():
			var mat:Material=node.get_active_material(i) if node is MeshInstance3D else (node.material_override if node.material_override else mesh.surface_get_material(i))
			if mat is BaseMaterial3D:
				digest.update(var_to_bytes([mat.albedo_color,mat.roughness,mat.metallic,mat.emission,mat.uv1_scale,mat.uv1_offset]))
				if mat.albedo_texture is ImageTexture:digest.update(mat.albedo_texture.get_image().get_data())
			elif mat is ShaderMaterial and mat.shader:
				for uniform in mat.shader.get_shader_uniform_list():
					var key=uniform.name
					if key in ["planar","reflect_enabled"]:continue
					var param=mat.get_shader_parameter(key)
					if not param is Object:digest.update(var_to_bytes([key,param]))
	placements.sort()
	var facts={"placements_sha256":"".join(placements).sha256_text(),"adapter":RenderingServer.get_video_adapter_name(),"physical":physical,
		"driver":RenderingServer.get_current_rendering_driver_name(),"method":RenderingServer.get_current_rendering_method(),
		"adapter_type":RenderingServer.get_video_adapter_type() if rd else null,"version":Engine.get_version_info(),
		"native_capability":rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS) if rd else false,
		"counts":counts,"scene_sha256":digest.finish().hex_encode(),"exposure":environment.tonemap_exposure,
		"units":"m, s, engine energy multipliers, linear light and sRGB display","sun":[sun.rotation,sun.light_energy,sun.light_color],
		"projection":[camera.near,camera.far,camera.fov],"viewport":screen.size,"scale":screen.scaling_3d_scale,"msaa":screen.msaa_3d}
	FileAccess.open(out+"/manifest.json",FileAccess.WRITE).store_line(JSON.stringify(facts,"\t"))
	RenderingServer.frame_pre_draw.connect(pre)
	RenderingServer.frame_post_draw.connect(post)
	ready_at=Time.get_ticks_usec()
	checked=true

func workshop():
	var kiln=preload("res://kiln.gd").new()
	add_child(kiln)
	kiln.generate(false)
	kiln.position=Vector3(2.06,0,-.7)
	kiln.scale=Vector3.ONE*.56
	var part:=CylinderMesh.new()
	part.top_radius=.061
	part.bottom_radius=.073
	part.height=.12
	part.radial_segments=12
	part.rings=0
	var count:=32 if cfg.scene=="M32" else 256
	var maps:Array=[]
	for i in 17:
		var im:=Image.create(8,8,false,Image.FORMAT_RGBA8)
		im.fill(Color.from_hsv(float(i)/17.,.42,.84))
		maps.append(ImageTexture.create_from_image(im))
	for i in count:
		var m:=MeshInstance3D.new()
		m.mesh=part
		m.position=Vector3(-1.6+(i%16)*.2,.13,.52+floorf(i/16.)*.155)
		var mat:=StandardMaterial3D.new()
		mat.metallic=.84
		mat.roughness=[.05,.2,.5,.9][i%4]
		if cfg.scene=="M":mat.albedo_texture=maps[i%17]
		m.material_override=mat
		add_child(m)

func night():
	sun.light_energy=.025
	environment.ambient_light_energy=.08
	for i in 64:
		var l:=OmniLight3D.new()
		l.position=Vector3((i%32-16)*2.1,2.1,-7 if i<32 else 12)
		l.light_color=Color.from_hsv(i/64.,.7,1.)
		l.omni_range=7.
		add_child(l)
	for glass in [false,true]:
		var m:=MeshInstance3D.new()
		m.mesh=BoxMesh.new()
		m.mesh.size=Vector3(1.6 if glass else .14,3,.12)
		m.position=Vector3(2. if glass else -2.,1.5,2.)
		var mat:=StandardMaterial3D.new()
		mat.albedo_color=Color(.4,.8,1.,.32) if glass else Color.ORANGE
		if glass:mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
		m.material_override=mat
		add_child(m)

func _process(_delta):
	if not checked:return
	frame_index+=1
	cpu_start=Time.get_ticks_usec()
	var i:=clampi(frame_index-int(cfg.warmup),0,int(cfg.frames)-1)
	var pose:int=cfg.poses[i] if cfg.capture else i
	var t:=pose/60.
	chapter.advance(t,camera,Vector3.ZERO,true)
	if cfg.scene in ["Fturn","F25"]:camera.rotate_y(PI*.5*sin(TAU*t/12.))
	if cfg.scene=="F25":camera.position.x+=t*16.-96.
	step_us=Time.get_ticks_usec()-cpu_start

func pre():
	if frame_index<0:return
	RenderingServer.call_on_render_thread(collect.bind(frame_index))

func collect(index:int):
	var rd:=RenderingServer.get_rendering_device()
	if not rd:return
	var record:={"rd_frame":rd.get_captured_timestamps_frame(),"source":null,"marks":[]}
	for i in rd.get_captured_timestamps_count():
		var marker:=rd.get_captured_timestamp_name(i)
		if marker.begins_with("GAUNTLET/"):record.source=marker.get_slice("/",1).to_int()
		if marker.begins_with("vp_"):marker=marker.replace(main_id,"main").replace(planar_id,"mirror") if planar_id!="" else marker.replace(main_id,"main")
		record.marks.append([marker,rd.get_captured_timestamp_gpu_time(i),rd.get_captured_timestamp_cpu_time(i)])
	if record.source!=null:
		pending.lock()
		stamps.append(record)
		pending.unlock()
	rd.capture_timestamp("GAUNTLET/"+str(index))

func draws(vp:Viewport,kind:int)->Array:
	return [vp.get_render_info(kind,Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),vp.get_render_info(kind,Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME),vp.get_render_info(kind,Viewport.RENDER_INFO_OBJECTS_IN_FRAME)]

func post():
	if frame_index<0:return
	var end:=Time.get_ticks_usec()
	var i:=frame_index-int(cfg.warmup)
	if i<int(cfg.frames):
		var row={"source":frame_index,"sample":i,"warmup":i<0,"pose":cfg.poses[i] if cfg.capture and i>=0 else maxi(0,i),
			"camera":camera.global_transform,"fov":camera.fov,"step_us":step_us,"process_to_post_us":end-cpu_start,
			"interval_us":end-last_end if last_end else null,"ready_to_first_us":end-ready_at if not last_end else null,
			"color":draws(get_viewport(),Viewport.RENDER_INFO_TYPE_VISIBLE),"shadow":draws(get_viewport(),Viewport.RENDER_INFO_TYPE_SHADOW),
			"runtime":settings.get_status().runtime if settings else {},"video_bytes_reported":RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED)}
		if page==1:
			row.mirror_enabled=chapter.mirror.render_target_update_mode!=SubViewport.UPDATE_DISABLED
			row.mirror_draws=draws(chapter.mirror,Viewport.RENDER_INFO_TYPE_VISIBLE) if row.mirror_enabled else null
		samples.append(row)
		if cfg.capture and i>=0:
			var image:=get_viewport().get_texture().get_image()
			if image.save_png(out+"/%04d.png"%int(row.pose))!=OK:get_tree().quit(6)
			if cfg.get("final_samples",0)>0 and row.pose==int(cfg.final_pose):
				film_frame()
		last_end=end
	elif i>=int(cfg.frames)+6:
		checked=false
		pending.lock()
		var events:=stamps.duplicate()
		pending.unlock()
		var file:=FileAccess.open(out+"/events.json",FileAccess.WRITE)
		file.store_string(JSON.stringify({"samples":samples,"timings":events}))
		file.close()
		get_tree().quit()

func film_frame():
	var job=ClassDB.instantiate("CageFinalRenderer")
	if not job:get_tree().quit(7);return
	var size:=str(cfg.final_size).split("x")
	var options:={"width":int(size[0]),"height":int(size[1]),"samples":int(cfg.final_samples),"depth":4,"seed":int(cfg.seed),"noise":0.}
	var start:=Time.get_ticks_msec()
	if job.begin(self,camera,options)!=OK:get_tree().quit(7);return
	var ready:=Time.get_ticks_msec()
	while not job.step(1024):pass
	var stop:=Time.get_ticks_msec()
	var state:Dictionary=job.get_status()
	state["capture_ms"]=ready-start
	state["trace_ms"]=stop-ready
	state["options"]=options
	state["pose"]=cfg.final_pose
	state["camera"]=camera.global_transform
	for label in ["beauty","denoised","error"]:
		if job.save_exr(out+"/"+label+".exr",label)!=OK:get_tree().quit(8);return
		if label=="error":continue
		var hdr:Image=job.get_image(label)
		# Display only. The three float EXRs are scene-referred.
		for y in hdr.get_height():
			for x in hdr.get_width():
				var c:=hdr.get_pixel(x,y)
				hdr.set_pixel(x,y,Color(c.r/(1.+c.r),c.g/(1.+c.g),c.b/(1.+c.b)).linear_to_srgb())
		hdr.convert(Image.FORMAT_RGBA8)
		if hdr.save_png(out+"/"+label+".png")!=OK:get_tree().quit(9);return
	FileAccess.open(out+"/final.json",FileAccess.WRITE).store_string(JSON.stringify(state,"  "))
