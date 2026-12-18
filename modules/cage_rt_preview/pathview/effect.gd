extends CompositorEffect
# Actual camera color path composition on main rendering device. No GPU readback or CPU frame tracing.
const S = preload("shaders.gd")
const AccelerationV2 = preload("acceleration_v2.gd")
var _acceleration=AccelerationV2.new()
var _using_v2:=false
var _lock:=Mutex.new()
var _state:Dictionary={}
var _status:Dictionary={"backend":"raster","reason":"not_configured"}
var _rd:RenderingDevice
var _global:Dictionary={}
var _scene:Dictionary={}
var _dead:=false
var _generation:=-1
var _geometry_native:=false
var _native_pipeline_failed:=false
var _native_failed_gen:=-1
var _native_failed_reason:=""
var _compute_pipeline_failed:=false
const HISTORY_BYTES_PER_SAMPLE := 48
const EDGE_BYTES_PER_PIXEL := 16
const MASK_BYTES_PER_PIXEL := 8
const EDGE_MAX_PIXELS := 4194304
const EDGE_QUALITY_SAMPLES := [2,4,8,16]
const MAX_TRACE_SAMPLES := 2097152
const WORLD_UBO_BYTES := 1408
const TRACE_SCALE := [.50, 2.0/3.0, 1.0, 1.0]
const TRACE_EDGE_CAP := [1280, 1920, 2560, 4096]
const HISTORY_CAP := [12, 18, 24, 40]
var _edge:=RID()
var _edge_mask:=RID()
var _edge_size:=Vector2i.ZERO
var _diffuse:Array[RID]=[RID(),RID()]
var _images:Array[RID]=[RID(),RID()]
var _ping:=0
var _seed:=0
var _last_projection:=Projection()
var _last_view_projection:=Projection()
var _last_camera:=Transform3D.IDENTITY
var _last_water:=PackedFloat32Array()
var _dims:=Vector2i.ZERO
var _sequence:=0
var _last_key: Array=[]
# Explicit opt-in; production never inserts the extra profiling GPU commands.
var _profiling:bool="--cage-rt-profile" in OS.get_cmdline_user_args()
var _render_us:Dictionary={}
var _profile_tag:String=""
var _last_profile_frame:int=-1

func _profile_mark(stage:String)->void:
	if _profiling:
		_rd.capture_timestamp(_profile_tag+stage)

func _profile_collect()->void:
	if not _profiling:return
	if _profile_tag.is_empty():_profile_tag="CAGE_RT/"+str(get_instance_id())+"/"
	var frame:=_rd.get_captured_timestamps_frame()
	if frame==_last_profile_frame:return
	var time:Dictionary={}
	for i in _rd.get_captured_timestamps_count():
		var marker:=_rd.get_captured_timestamp_name(i)
		if marker.begins_with(_profile_tag):
			time[marker.trim_prefix(_profile_tag)]=_rd.get_captured_timestamp_gpu_time(i)
	var names:=["before_build","after_build","before_trace","after_trace","after_mask","after_edges","after_filter"]
	if time.has("after_msaa_capture") and time.has("after_hybrid"):
		names.append_array(["after_msaa_capture","after_hybrid"])
	names.append("after_compose")
	if not time.has_all(names) or time.after_compose<=time.before_build:return
	var parts:Dictionary={}
	for i in range(1,names.size()):
		var n:int=int(time[names[i]])-int(time[names[i-1]])
		if n<0:return
		parts[names[i]]=float(n)/1000000.
	_last_profile_frame=frame
	print("CAGE_RT_GPU_MS ",JSON.stringify({"frame":frame,"phases":parts,"prepare_and_effect_ms":float(int(time.after_compose)-int(time.before_build))/1000000.,"effect_ms":float(int(time.after_compose)-int(time.before_trace))/1000000.}))

func _init()->void:
	effect_callback_type=EFFECT_CALLBACK_TYPE_POST_SKY
	access_resolved_color=true
	access_resolved_depth=true
	needs_normal_roughness=true
func commit(state:Dictionary)->void:
	_lock.lock()
	_state=state
	_lock.unlock()

func status()->Dictionary:
	_lock.lock()
	var v:=_status.duplicate(true)
	_lock.unlock()
	return v

func _note(v:Dictionary)->void:
	if not v.get("msaa_correction",false) and _msaa_before.is_valid():_drop_msaa()
	_lock.lock()
	if _profiling and v.get("camera_color_composed",false):v["render_us"]=_render_us
	if _using_v2:v["acceleration_v2"]=_acceleration.totals.duplicate()
	_status=v
	_lock.unlock()

func _keep(d:Dictionary,key:String,rid:RID)->RID:
	if rid.is_valid(): d[key]=rid
	return rid

func _free(d:Dictionary)->void:
	var ks:=d.keys()
	ks.reverse()
	for k in ks:
		var rid:RID=d[k]
		if rid.is_valid():_rd.free_rid(rid)
	d.clear()

func dispose()->void:
	enabled=false
	RenderingServer.call_on_render_thread(_dispose_gpu)

func _dispose_gpu()->void:
	_dead=true
	if _rd:
		_drop_msaa()
		_free(_scene)
		_acceleration.clear(self)
		_release_history()
		_release_edge()
		_free(_global)
func _release_diffuse()->void:
	for r in _diffuse:
		if r.is_valid():_rd.free_rid(r)
	_diffuse=[RID(),RID()]

func _prepare_diffuse(size:Vector2i,wanted:bool)->bool:
	if not wanted:
		if _diffuse[0].is_valid():_release_diffuse()
		return false
	if not _global.has("diffuse_pipe") and not _compute(S.DIFFUSE,"diffuse").is_valid():return false
	if not _diffuse[0].is_valid():
		for i in 2:
			_diffuse[i]=_rd.storage_buffer_create(size.x*size.y*8)
			if not _diffuse[i].is_valid():_release_diffuse();return false
	return true

func _filter_diffuse(size:Vector2i,current:RID)->bool:
	for level in 4:
		var uniforms:Array[RDUniform]=[
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,0,[current]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_diffuse[1-(level%2)]]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,2,[_diffuse[level%2]])]
		var set_id:=UniformSetCacheRD.get_cache(_global.diffuse,0,uniforms)
		if not set_id.is_valid():return false
		var cl:=_rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(cl,_global.diffuse_pipe)
		_rd.compute_list_bind_uniform_set(cl,set_id,0)
		_rd.compute_list_set_push_constant(cl,PackedInt32Array([size.x,size.y,1<<level,int(level==0)]).to_byte_array(),16)
		_rd.compute_list_dispatch(cl,ceili(size.x/8.0),ceili(size.y/8.0),1)
		_rd.compute_list_end()
	return true

func _release_history()->void:
	_release_diffuse()
	for r in _images:
		if r.is_valid():_rd.free_rid(r)
	_images=[RID(),RID()]
	_dims=Vector2i.ZERO
	_last_key=[]
	_ping=0

func _release_edge()->void:
	if _edge.is_valid():_rd.free_rid(_edge)
	if _edge_mask.is_valid():_rd.free_rid(_edge_mask)
	_edge=RID()
	_edge_mask=RID()
	_edge_size=Vector2i.ZERO

func _prepare_edge(size:Vector2i,requested:bool)->String:
	if not requested:
		_release_edge()
		return "project_off"
	if size.x*size.y>EDGE_MAX_PIXELS:
		_release_edge()
		return "resolution_over_edge_budget"
	if not _global.has("mask_pipe") and not _compute(S.MASK,"mask").is_valid():return "edge_classification_unavailable"
	if _edge_size==size and _edge.is_valid() and _edge_mask.is_valid():return "current_frame_subpixels"
	_release_edge()
	_edge=_rd.storage_buffer_create(size.x*size.y*EDGE_BYTES_PER_PIXEL)
	_edge_mask=_rd.storage_buffer_create(size.x*size.y*MASK_BYTES_PER_PIXEL)
	if not _edge.is_valid() or not _edge_mask.is_valid():
		_release_edge()
		return "edge_buffer_unavailable"
	_edge_size=size
	return "current_frame_subpixels"

func _trace_size(size:Vector2i,quality:int,custom_limit:int)->Vector2i:
	# Override is an existing project limit, not a second scaler on top of a preset.
	var edge:=maxi(size.x,size.y)
	var scale:=minf(float(custom_limit)/edge,1.0) if custom_limit>0 else minf(TRACE_SCALE[quality],float(TRACE_EDGE_CAP[quality])/edge)
	scale=minf(scale,sqrt(float(MAX_TRACE_SAMPLES)/float(size.x*size.y)))
	var scaled:=Vector2(size)*scale
	var dims:=Vector2i(scaled.round())
	if dims.x*dims.y>MAX_TRACE_SAMPLES:dims=Vector2i(scaled.floor())
	return Vector2i(maxi(1,dims.x),maxi(1,dims.y))

func _uniform(kind:int,slot:int,items:Array)->RDUniform:
	var u:=RDUniform.new()
	u.uniform_type=kind;u.binding=slot
	for item in items:u.add_id(item)
	return u

func _compute(source:String,name:String)->RID:
	var sh:=RDShaderSource.new();sh.source_compute=source
	var c:=_rd.shader_compile_spirv_from_source(sh)
	var err:=c.get_stage_compile_error(RenderingDevice.SHADER_STAGE_COMPUTE)
	if not err.is_empty():
		push_error("CAGE path view "+name+": "+err);return RID()
	var shader:=_keep(_global,name,_rd.shader_create_from_spirv(c))
	if not shader.is_valid():return RID()
	return _keep(_global,name+"_pipe",_rd.compute_pipeline_create(shader))

func _rt_pipeline()->bool:
	if _global.has("rt_pipe"):return true
	if _global.has("rt_shader"):return false
	var sh:=RDShaderSource.new()
	sh.source_raygen=S.V2_RAYGEN if _using_v2 else S.RAYGEN
	sh.source_miss=S.V2_MISS if _using_v2 else S.MISS
	sh.source_closest_hit=S.V2_HIT if _using_v2 else S.HIT
	sh.source_any_hit=S.V2_ANY_HIT if _using_v2 else S.ANY_HIT
	var c:=_rd.shader_compile_spirv_from_source(sh)
	for stage in [RenderingDevice.SHADER_STAGE_RAYGEN,RenderingDevice.SHADER_STAGE_MISS,RenderingDevice.SHADER_STAGE_CLOSEST_HIT,RenderingDevice.SHADER_STAGE_ANY_HIT]:
		if not c.get_stage_compile_error(stage).is_empty():
			push_error("CAGE path view RT: "+c.get_stage_compile_error(stage));return false
	var shader:=_keep(_global,"rt_shader",_rd.shader_create_from_spirv(c))
	if not shader.is_valid():return false
	var st:=RDPipelineShader.new();st.shader=shader
	var group:=RDHitGroup.new();group.closest_hit_shader=st;group.any_hit_shader=st
	var pipe:=_keep(_global,"rt_pipe",_rd.raytracing_pipeline_create([st],[st],[group],1))
	return pipe.is_valid()

func _native_geometry(v:PackedFloat32Array)->bool:
	var vb:=_keep(_scene,"vb",_rd.vertex_buffer_create(v.size()*4,v.to_byte_array(),RenderingDevice.BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT))
	if not vb.is_valid():return false
	var geom:=RDAccelerationStructureGeometry.new();geom.vertex_count=int(v.size()/3.0);geom.vertex_stride=12
	geom.vertex_format=RenderingDevice.DATA_FORMAT_R32G32B32_SFLOAT;geom.vertex_buffer=vb;geom.flags=RenderingDevice.ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT
	var blas:=_keep(_scene,"blas",_rd.blas_create([geom],0))
	if not blas.is_valid() or _rd.blas_build(blas)!=OK:return false
	var sbt:=_keep(_scene,"sbt",_rd.hit_sbt_create(_global.rt_pipe,1))
	if not sbt.is_valid():return false
	var slot:=_rd.hit_sbt_range_alloc(sbt,1)
	if slot==0 or _rd.hit_sbt_range_update(sbt,slot,0,[0])!=OK:return false
	var tlas:=_keep(_scene,"tlas",_rd.tlas_create(1,0))
	if not tlas.is_valid():return false
	var ins:=RDAccelerationStructureInstance.new();ins.blas=blas;ins.hit_sbt_range=slot
	if _rd.tlas_build(tlas,[ins])!=OK:return false
	return true

func _geometry(data:Dictionary,native:bool)->bool:
	if _generation==int(data.gen) and _geometry_native==native:
		return _scene.has("tlas" if native else "bvh") and _scene.has_all(["colors","normals","texels"])
	_generation=int(data.gen)
	_geometry_native=native
	if _using_v2:
		var ready:bool=_acceleration.prepare(self,data,native)
		if not ready:_generation=-1
		return ready
	_free(_scene)
	var v:PackedFloat32Array=data.vertices
	var color:PackedFloat32Array=data.colors
	if v.is_empty() or v.size()%9!=0 or color.size()!=int(v.size()/9.0)*4:return false
	if native:
		if not _native_geometry(v):return false
	else:
		var bvh_start:=Time.get_ticks_usec() if _profiling else 0
		var bvh:PackedByteArray=CageGraphicsSettings.build_compute_bvh(v)
		if _profiling:_render_us.cpu_bvh=Time.get_ticks_usec()-bvh_start
		if bvh.is_empty() or not _keep(_scene,"bvh",_rd.storage_buffer_create(bvh.size(),bvh)).is_valid():return false
	var normals:PackedFloat32Array=data.normals
	if normals.size()!=color.size()*8:return false
	var texels:PackedByteArray=data.texels
	if texels.is_empty():texels=PackedByteArray([255,255,255,255])
	if not _keep(_scene,"texels",_rd.storage_buffer_create(texels.size(),texels)).is_valid():return false
	return _keep(_scene,"colors",_rd.storage_buffer_create(color.size()*4,color.to_byte_array())).is_valid() and _keep(_scene,"normals",_rd.storage_buffer_create(normals.size()*4,normals.to_byte_array())).is_valid()

# 2 = Vulkan RT, 1 = portable CAGE GPU compute, 0 = genuinely unavailable.
# Check the active RenderingDevice and pipeline creation; compile platform is
# irrelevant. Native failures are latched so losing a feature cannot flicker.
func _select_tracer(state:Dictionary)->int:
	var version2:bool=not state.get("packet",{}).is_empty()
	if _using_v2!=version2:
		_free(_scene)
		_acceleration.clear(self)
		for key in ["rt_pipe","rt_shader","bvh_trace_pipe","bvh_trace"]:
			if _global.has(key):
				_rd.free_rid(_global[key])
				_global.erase(key)
		_using_v2=version2
		_generation=-1
		_last_key=[]
		_native_pipeline_failed=false
		_compute_pipeline_failed=false
		_native_failed_gen=-1
		_native_failed_reason=""
	var native:bool=state.get("prefer_vulkan_rt",true) and RenderingServer.get_current_rendering_driver_name()=="vulkan" and _rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and _rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS)
	if native and not _native_pipeline_failed and _native_failed_gen!=int(state.gen):
		if not _rt_pipeline():
			_native_pipeline_failed=true
			_native_failed_reason="native_pipeline_unavailable"
		elif _geometry(state,true):
			_native_failed_reason=""
			return 2
		else:
			_native_failed_gen=int(state.gen)
			_native_failed_reason="native_acceleration_structure_unavailable"
	if _compute_pipeline_failed:return 0
	if not _global.has("bvh_trace_pipe") and not _compute(S.V2_COMPUTE_TRACE if _using_v2 else S.COMPUTE_TRACE,"bvh_trace").is_valid():
		_compute_pipeline_failed=true
		return 0
	return 1 if _geometry(state,false) else 0

func _trace_dispatch(native:bool,set_id:RID,dims:Vector2i)->bool:
	if native:
		var rt_list:=_rd.raytracing_list_begin()
		if rt_list<0:return false
		_rd.raytracing_list_bind_raytracing_pipeline(rt_list,_global.rt_pipe)
		_rd.raytracing_list_bind_uniform_set(rt_list,set_id,0)
		_rd.raytracing_list_trace_rays(rt_list,0,_scene.sbt,dims.x,dims.y,1)
		_rd.raytracing_list_end()
	else:
		var cmd:=_rd.compute_list_begin()
		if cmd<0:return false
		_rd.compute_list_bind_compute_pipeline(cmd,_global.bvh_trace_pipe)
		_rd.compute_list_bind_uniform_set(cmd,set_id,0)
		_rd.compute_list_dispatch(cmd,ceili(dims.x/8.0),ceili(dims.y/8.0),1)
		_rd.compute_list_end()
	return true

func _matrix(dst:PackedFloat32Array,p:Projection)->void:
	for col in [p.x,p.y,p.z,p.w]:
		dst.append_array(PackedFloat32Array([col.x,col.y,col.z,col.w]))

func _same_lens(a:Projection,b:Projection,size:Vector2i)->bool:
	# RenderSceneData includes the raster projection's TAA/FSR jitter. Preserve
	# that exact matrix per frame for ray alignment, but ignore subpixel shifts
	# when deciding whether there was a physical lens change.
	for col in 4:
		for row in 4:
			var tolerance:=4.0/float(size[row]) if col>=2 and row<2 else .00001
			if absf(a[col][row]-b[col][row])>tolerance:return false
	return true

# The Forward+ transparent pass targets the multisample framebuffer, then
# resolves it again over the color image. Carry just the signed CAGE change
# back to those samples, without rewriting raster edge values, depth or alpha.
# Per-camera scratch only for active single-view MSAA; the existing size
# gate caps it at 8,388,608 RGBA16F texels (64 MiB).
var _msaa_before:=RID()
var _msaa_size:=Vector2i.ZERO

func _drop_msaa()->void:
	if _msaa_before.is_valid():_rd.free_rid(_msaa_before)
	_msaa_before=RID()
	_msaa_size=Vector2i.ZERO

func _prepare_msaa(b:RenderSceneBuffersRD,size:Vector2i,color:RID)->Array[RID]:
	var surface:=b.get_color_layer(0,true)
	if not surface.is_valid():return []
	var surface_format:=_rd.texture_get_format(surface)
	if surface_format.format!=RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT or surface_format.samples==RenderingDevice.TEXTURE_SAMPLES_1:return []
	var pass_desc:=RDFramebufferPass.new()
	pass_desc.color_attachments=PackedInt32Array([0])
	var fb:=FramebufferCacheRD.get_cache_multipass([surface],[pass_desc],1)
	if not fb.is_valid():return []
	var format:=_rd.framebuffer_get_format(fb)
	var pipeline_key:="msaa_pipe_"+str(format)
	if not _global.has("msaa_shader"):
		var src:=RDShaderSource.new()
		src.source_vertex="""#version 450
void main(){
 vec2 uv=vec2((gl_VertexIndex<<1)&2,gl_VertexIndex&2);
 gl_Position=vec4(uv*2.-1.,0.,1.);
}"""
		src.source_fragment="""#version 450
layout(set=0,binding=0) uniform sampler2D before_hdr;
layout(set=0,binding=1) uniform sampler2D after_hdr;
layout(location=0) out vec4 change;
void main(){
 ivec2 px=ivec2(gl_FragCoord.xy);
 change=vec4(texelFetch(after_hdr,px,0).rgb-texelFetch(before_hdr,px,0).rgb,0.);
}"""
		var spv:=_rd.shader_compile_spirv_from_source(src)
		for stage in [RenderingDevice.SHADER_STAGE_VERTEX,RenderingDevice.SHADER_STAGE_FRAGMENT]:
			var err:=spv.get_stage_compile_error(stage)
			if not err.is_empty():push_error("CAGE multisample correction: "+err);return []
		if not _keep(_global,"msaa_shader",_rd.shader_create_from_spirv(spv)).is_valid():return []
	if not _global.has(pipeline_key):
		var blend:=RDPipelineColorBlendStateAttachment.new()
		blend.enable_blend=true
		blend.src_color_blend_factor=RenderingDevice.BLEND_FACTOR_ONE
		blend.dst_color_blend_factor=RenderingDevice.BLEND_FACTOR_ONE
		blend.write_a=false
		var colors:=RDPipelineColorBlendState.new()
		colors.attachments=[blend]
		var samples:=RDPipelineMultisampleState.new()
		samples.sample_count=surface_format.samples
		var pipe:=_rd.render_pipeline_create(_global.msaa_shader,format,RenderingDevice.INVALID_ID,RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,RDPipelineRasterizationState.new(),samples,RDPipelineDepthStencilState.new(),colors)
		if not _keep(_global,pipeline_key,pipe).is_valid():return []
	if _msaa_size!=size:
		_drop_msaa()
		var fmt:=RDTextureFormat.new()
		fmt.format=surface_format.format
		fmt.width=size.x;fmt.height=size.y
		fmt.usage_bits=RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT|RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
		_msaa_before=_rd.texture_create(fmt,RDTextureView.new())
		if not _msaa_before.is_valid():return []
		_msaa_size=size
	var bindings:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,0,[_global.sampler,_msaa_before]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,1,[_global.sampler,color])]
	var group:=UniformSetCacheRD.get_cache(_global.msaa_shader,0,bindings)
	if not group.is_valid():return []
	# A POST_SKY flag alone doesn't guarantee a fresh resolve in Forward+.
	if _rd.texture_resolve_multisample(surface,color)!=OK:return []
	if _rd.texture_copy(color,_msaa_before,Vector3.ZERO,Vector3.ZERO,Vector3(size.x,size.y,1),0,0,0,0)!=OK:return []
	return [fb,_global[pipeline_key],group]

func _apply_msaa(resources:Array[RID])->bool:
	var dl:=_rd.draw_list_begin(resources[0])
	if dl==RenderingDevice.INVALID_ID:return false
	_rd.draw_list_bind_render_pipeline(dl,resources[1])
	_rd.draw_list_bind_uniform_set(dl,resources[2],0)
	_rd.draw_list_draw(dl,false,1,3)
	_rd.draw_list_end()
	return true

func _render_callback(_kind:int,data:RenderData)->void:
	if _dead:return
	_lock.lock()
	var state:=_state
	_lock.unlock()
	if state.is_empty() or not state.get("on",false):
		if _msaa_before.is_valid():_drop_msaa()
		_last_key=[]
		return
	_rd=RenderingServer.get_rendering_device()
	var b:=data.get_render_scene_buffers() as RenderSceneBuffersRD
	if not _rd or not b or b.get_view_count()!=1:
		_note({"backend":"raster","reason":"single_view_forward_plus_required"});return
	var size:=b.get_internal_size()
	if size.x<2 or size.y<2 or size.x*size.y>8388608:
		_note({"backend":"raster","reason":"size_out_of_bounds"});return
	var color:=b.get_color_layer(0);var depth:=b.get_depth_layer(0)
	if not color.is_valid() or not depth.is_valid():
		_note({"backend":"raster","reason":"camera_buffers_unavailable"});return
	var fmt:=_rd.texture_get_format(color)
	if fmt.format!=RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT or not (fmt.usage_bits&RenderingDevice.TEXTURE_USAGE_STORAGE_BIT):
		_note({"backend":"raster","reason":"unsupported_color_format_or_storage"});return
	if not _global.has("compose_pipe"):
		if not _compute(S.COMPOSE,"compose").is_valid():_note({"backend":"raster","reason":"composition_unavailable"});return
		_keep(_global,"ubo",_rd.uniform_buffer_create(WORLD_UBO_BYTES))
		_keep(_global,"sampler",_rd.sampler_create(RDSamplerState.new()))
		_keep(_global,"edge_dummy",_rd.storage_buffer_create(EDGE_BYTES_PER_PIXEL))
		_keep(_global,"mask_dummy",_rd.storage_buffer_create(MASK_BYTES_PER_PIXEL))
		_keep(_global,"base_dispatch",_rd.uniform_buffer_create(32))
		_keep(_global,"edge_dispatch",_rd.uniform_buffer_create(32))
	if not _global.has_all(["ubo","sampler","edge_dummy","mask_dummy","base_dispatch","edge_dispatch"]):
		_note({"backend":"raster","reason":"common_path_resources_unavailable"});return
	_profile_collect()
	var render_start:=Time.get_ticks_usec() if _profiling else 0
	if _profiling:_render_us={"cpu_bvh":0,"generation":state.gen}
	_profile_mark("before_build")
	var tracer:=_select_tracer(state)
	_profile_mark("after_build")
	if _profiling:_render_us.geometry_and_pipeline=Time.get_ticks_usec()-render_start
	if tracer==0:
		_note({"backend":"raster","reason":"cage_compute_geometry_or_pipeline_unavailable","native_failure":_native_failed_reason});return
	var native:=tracer==2
	var trace_shader:RID=_global.rt_shader if native else _global.bvh_trace
	var quality:=clampi(int(state.get("quality",1)),0,3)
	var cap:int=HISTORY_CAP[quality]
	var small:=_trace_size(size,quality,int(state.max_side))
	if small!=_dims:
		_release_history()
		_dims=small
		for i in 2:
			_images[i]=_rd.storage_buffer_create(small.x*small.y*HISTORY_BYTES_PER_SAMPLE)
		if not _images[0].is_valid() or not _images[1].is_valid():
			_release_history()
			_note({"backend":"raster","reason":"sample_buffer_unavailable"})
			return
	var current:=_images[_ping]
	var before:=_images[1-_ping]
	var sd:=data.get_render_scene_data()
	var base:=sd.get_cam_projection()
	var camera:=sd.get_cam_transform()
	var view:=Projection(camera.affine_inverse())
	var proj:=base*view
	var history_key:Variant=state.gen if state.history_versions.is_empty() else state.history_versions
	var key:Array=[tracer,size,small,history_key,state.sun,state.sun_color,state.sun_energy,state.sun_params,state.raster_shadow_end,state.emission_exposure,state.far_z,state.mirrors_only,state.scene_rt,state.mirror_on,state.local_lights,state.sky,state.ground,state.ambient,quality]
	var why:="none"
	if key!=_last_key:
		why="resolution_scene_or_lighting_changed"
	elif not _same_lens(base,_last_projection,size):
		why="camera_projection_changed"
	elif camera.origin.distance_squared_to(_last_camera.origin)>.16 or camera.basis.get_rotation_quaternion().angle_to(_last_camera.basis.get_rotation_quaternion())>.20:
		why="camera_cut"
	var valid:=why=="none"
	if not valid:_sequence=0
	var water_same:bool=state.water==_last_water
	var args:=PackedFloat32Array()
	_matrix(args,proj.inverse())
	_matrix(args,proj)
	_matrix(args,_last_view_projection if valid else proj)
	_matrix(args,view)
	var sun:Vector3=state.sun;var sc:Color=state.sun_color
	var lamp_count:=float(state.local_lights.size()/20)
	if _using_v2 and not state.light_table.is_empty():lamp_count=-10.*float(state.packet.stats.records)
	args.append_array(PackedFloat32Array([state.raster_shadow_end if state.raster_primary else -1.,state.far_z,1 if state.mirrors_only else (2 if state.scene_rt else 0),lamp_count,sun.x,sun.y,sun.z,state.sun_energy,sc.r,sc.g,sc.b,state.emission_exposure]))
	var sky:Color=state.sky;var ground:Color=state.ground;var ambient:Color=state.ambient
	args.append_array(PackedFloat32Array([sky.r,sky.g,sky.b,float(state.water.size()/24),ground.r,ground.g,ground.b,1 if state.mirror_on else 0,ambient.r,ambient.g,ambient.b,float(state.special_geometry),1.0 if valid else 0.0,float(_seed),float(cap),1.0 if water_same else 0.0]))
	args.append_array(state.sun_params)
	var ls:PackedFloat32Array=state.local_lights.duplicate();ls.resize(160);args.append_array(ls)
	var water:PackedFloat32Array=state.water.duplicate();water.resize(96);args.append_array(water)
	var normal_texture:=RID()
	if b.has_texture("forward_clustered","normal_roughness"):
		normal_texture=b.get_texture_slice("forward_clustered","normal_roughness",0,0,1,1)
	var has_normal:=normal_texture.is_valid()
	var edge_reason:=_prepare_edge(size,bool(state.get("edge_aa",true)))
	var edge_on:=edge_reason=="current_frame_subpixels"
	var edge_store:RID=_edge if edge_on else _global.edge_dummy
	var mask_store:RID=_edge_mask if edge_on else _global.mask_dummy
	var n_tex:=normal_texture if has_normal else depth
	var ru:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE,0,[_scene.tlas]) if native else _uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,0,[_scene.bvh]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_scene.colors]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,2,[_scene.normals]),
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[current]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[_scene.texels]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,6,[before]),
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,7,[_global.base_dispatch]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,8,[mask_store]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,9,[edge_store])]
	var global_pt:bool=state.raster_primary and not state.scene_rt
	var filter_on:=_prepare_diffuse(small,global_pt)
	var cu:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE,0,[color]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[current]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,depth]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,3,[_global.sampler,n_tex]),
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,4,[_global.ubo]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[edge_store]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,6,[_diffuse[1] if filter_on else _global.mask_dummy])]
	var r:=UniformSetCacheRD.get_cache(trace_shader,0,ru)
	var c:=UniformSetCacheRD.get_cache(_global.compose,0,cu)
	if not r.is_valid() or not c.is_valid():
		if native and not r.is_valid():
			_native_failed_gen=int(state.gen)
			_native_failed_reason="native_trace_bindings_unavailable"
		_last_key=[]
		_note({"backend":"raster","reason":"invalid_bindings"});return
	_rd.buffer_update(_global.ubo,0,WORLD_UBO_BYTES,args.to_byte_array())
	var path_samples:int=[2,4,8,12][quality]
	var push:=PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),0,0,path_samples]).to_byte_array()
	_rd.buffer_update(_global.base_dispatch,0,32,push)
	if edge_on:
		_rd.buffer_update(_global.edge_dispatch,0,32,PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),1,EDGE_QUALITY_SAMPLES[quality],0]).to_byte_array())
	if _profiling:_render_us.prepare=Time.get_ticks_usec()-render_start
	_profile_mark("before_trace")
	if not _trace_dispatch(native,r,small):
		if native:
			_native_failed_gen=int(state.gen)
			_native_failed_reason="native_trace_dispatch_unavailable"
		_last_key=[]
		_note({"backend":"raster","reason":"trace_dispatch_unavailable"});return
	_profile_mark("after_trace")
	var edge_samples:int=EDGE_QUALITY_SAMPLES[quality] if edge_on else 0
	if edge_on:
		var mu:Array[RDUniform]=[
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,0,[current]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,1,[_global.sampler,depth]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,n_tex]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[mask_store])]
		var q:=UniformSetCacheRD.get_cache(_global.mask,0,mu)
		var eu:Array[RDUniform]=ru.duplicate()
		eu[7]=_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,7,[_global.edge_dispatch])
		var er:=UniformSetCacheRD.get_cache(trace_shader,0,eu)
		if q.is_valid() and er.is_valid():
			var cl_mask:=_rd.compute_list_begin()
			_rd.compute_list_bind_compute_pipeline(cl_mask,_global.mask_pipe);_rd.compute_list_bind_uniform_set(cl_mask,q,0)
			_rd.compute_list_set_push_constant(cl_mask,push,32)
			_rd.compute_list_dispatch(cl_mask,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()
			_profile_mark("after_mask")
			if not _trace_dispatch(native,er,size):
				edge_on=false;edge_samples=0;edge_reason="edge_dispatch_unavailable"
		else:
			edge_on=false;edge_samples=0;edge_reason="edge_bindings_unavailable"
			_profile_mark("after_mask")
	else:_profile_mark("after_mask")
	_profile_mark("after_edges")
	if filter_on:filter_on=_filter_diffuse(small,current)
	_profile_mark("after_filter")
	var msaa:Array[RID]=[]
	if b.get_msaa_3d()!=RenderingServer.VIEWPORT_MSAA_DISABLED:
		msaa=_prepare_msaa(b,size,color)
		if msaa.is_empty():
			_last_key=[]
			_note({"backend":"raster","reason":"msaa_correction_unavailable"});return
		_profile_mark("after_msaa_capture")
	var cl:=_rd.compute_list_begin();_rd.compute_list_bind_compute_pipeline(cl,_global.compose_pipe);_rd.compute_list_bind_uniform_set(cl,c,0)
	push=PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),int(edge_on),edge_samples,int(filter_on)]).to_byte_array()
	_rd.compute_list_set_push_constant(cl,push,32)
	_rd.compute_list_dispatch(cl,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()
	if not msaa.is_empty():
		_profile_mark("after_hybrid")
		if not _apply_msaa(msaa):
			_last_key=[]
			_note({"backend":"raster","reason":"msaa_correction_draw_failed"});return
	_profile_mark("after_compose")
	_ping=1-_ping
	_seed=(_seed+1)%65536
	_sequence+=1
	_last_projection=base
	_last_view_projection=proj
	_last_camera=camera
	_last_water=state.water
	_last_key=key
	var backend:="software_vulkan_path_view" if state.software else "gpu_vulkan_path_view"
	if not native:backend="software_cage_compute_path_view" if state.software else "gpu_cage_compute_path_view"
	if _profiling:_render_us.record_dispatches=Time.get_ticks_usec()-render_start-_render_us.prepare
	_note({"backend":backend,"native_failure":_native_failed_reason,
		"reason":"progressive_camera_composition","reconstruction":"geometry_guided_demodulated_atrous_irradiance" if filter_on else "depth_normal_guided_indirect",
		"diffuse_filter_requested":global_pt,"diffuse_filter_active":filter_on,"diffuse_filter_bytes":small.x*small.y*16 if filter_on else 0,
		"frames_since_reset":_sequence,"history_reset":why,"history_reprojected":valid,
		"water_history_allowed":water_same and valid,"samples_per_dispatch":1,"max_secondary_strata_per_texel":path_samples,"primary_direct":"authored_forward_plus" if state.raster_primary else "trace","sample_policy":"shared_primary_stratified_secondary","primary_shadows":"native_cascades_and_local_with_traced_directional_extension" if state.raster_primary else "trace","lighting_model":("raster_primary_plus_traced_specular" if state.scene_rt else "raster_primary_plus_path_traced_indirect") if state.raster_primary else "traced_reference_or_mirror",
		"samples_weight":mini(_sequence,cap),"history_cap":cap,"history_bytes":small.x*small.y*HISTORY_BYTES_PER_SAMPLE*2,
		"edge_aa":edge_reason,"edge_subsamples":edge_samples,"edge_buffer_bytes":_edge_size.x*_edge_size.y*(EDGE_BYTES_PER_PIXEL+MASK_BYTES_PER_PIXEL),
		"max_bounces":3,"trace_size":small,"compose_size":size,"output_size":b.get_target_size(),
		"msaa_correction":not msaa.is_empty(),"msaa_correction_bytes":size.x*size.y*8 if not msaa.is_empty() else 0,
		"msaa_buffer_samples":1<<int(b.get_msaa_3d()),
		"triangles":state.packet.stats.expanded_triangles if _using_v2 else int(state.vertices.size()/9.0),"camera_color_composed":true,"raster_normal_guide":has_normal})
