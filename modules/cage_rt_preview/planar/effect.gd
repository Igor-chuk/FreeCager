extends CompositorEffect
# Explicitly opt-in, single-view opaque planar mirror on the main RenderingDevice.
# No viewport color/depth readback, local RD, submit() or sync() in the frame path.
const S = preload("shaders.gd")
const MAX_WALKERS := 16384
# Bound work as for the path pass; storage is sized to the actual receiver.
const MAX_PIXELS := 8388608
const LIGHT_BYTES := 1216
var _last_light_params:=PackedFloat32Array()
var _lock := Mutex.new()
var _state := {}
var _status := {"backend":"off","reason":"not_configured","receiver":0,"ssr":0,"miss":0,"traced":0,"hit":0,"overflow":0}
var _rd: RenderingDevice
var _global: Dictionary = {}
var _scene: Dictionary = {}
var _result := RID()
var _queue := RID()
var _dims := Vector2i.ZERO
var _result_capacity := 0
var _queue_capacity := 0
var _oversized_frames := 0
var _generation := -1
var _counter := 0
# Bound asynchronous telemetry to the receiver/mode/viewport it came from.
var _telemetry_epoch := 0
var _telemetry_key := []
var _prepare_failed := false
var _dead := false

func _init()->void:
	effect_callback_type=EFFECT_CALLBACK_TYPE_POST_SKY
	access_resolved_color=true
	access_resolved_depth=true

func commit(state:Dictionary)->void:
	_lock.lock()
	if _state.get("mode","off") != state.get("mode","off"):
		_telemetry_epoch+=1
		_status={"backend":"raster","reason":"warming_reflections"}
	_state=state
	_lock.unlock()

func status()->Dictionary:
	_lock.lock()
	var v:=_status.duplicate()
	_lock.unlock()
	return v

func _note(v:Dictionary)->void:
	_lock.lock()
	if _status.get("reason","")!=v.get("reason",""):
		_telemetry_epoch+=1
	_telemetry_key=[]
	_status=v
	_lock.unlock()

func _frame_epoch(size:Vector2i)->int:
	_lock.lock()
	if _telemetry_key!=[size]:
		_telemetry_key=[size]
		_telemetry_epoch+=1
		_status={"backend":"raster","reason":"warming_reflections"}
	var epoch:=_telemetry_epoch
	_lock.unlock()
	return epoch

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
		_free(_scene)
		if _result.is_valid(): _rd.free_rid(_result)
		_result=RID()
		_release_queue()
		_free(_global)

func _release_queue()->void:
	if _queue.is_valid():_rd.free_rid(_queue)
	_queue=RID();_queue_capacity=0

func _sized_buffer(old:RID, old_capacity:int, requested:int, stride:int, resized:bool)->RID:
	if old_capacity>=requested and (not resized or old_capacity<=requested*2):return old
	return _rd.storage_buffer_create(requested*stride)

func _prepare_crop(pixels:int, viewport:Vector2i, want_rt:bool)->int:
	# Grow geometrically, not on each one-pixel change from camera movement.
	# Never allocate more than a full viewport. Release oversized storage after
	# a resize, or once the camera settles on a much smaller receiver.
	var capacity:=mini(viewport.x*viewport.y,nearest_po2(pixels))
	_oversized_frames=_oversized_frames+1 if _result_capacity>capacity*4 else 0
	var reclaim:=_dims!=viewport or _oversized_frames>=30
	var result:=_sized_buffer(_result,_result_capacity,capacity,16,reclaim)
	if not result.is_valid():return 0
	if result!=_result:
		if _result.is_valid():_rd.free_rid(_result)
		_result=result;_result_capacity=capacity
	if want_rt:
		var queue:=_sized_buffer(_queue,_queue_capacity,capacity,4,reclaim)
		if queue.is_valid():
			if queue!=_queue:
				_release_queue();_queue=queue;_queue_capacity=capacity
			return 2
	_release_queue()
	return 1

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
		push_error("Live mirror "+name+": "+err);return RID()
	var shader:=_keep(_global,name,_rd.shader_create_from_spirv(c))
	if not shader.is_valid():return RID()
	return _keep(_global,name+"_pipe",_rd.compute_pipeline_create(shader))

func _prepare()->bool:
	if _global.has_all(["compose_pipe","classify_pipe","sampler","ubo","counts","queue_dummy"]):return true
	if _prepare_failed:return false
	if _compute(S.CLASSIFY,"classify").is_valid() and _compute(S.COMPOSE,"compose").is_valid():
		_keep(_global,"sampler",_rd.sampler_create(RDSamplerState.new()))
		_keep(_global,"ubo",_rd.uniform_buffer_create(256))
		_keep(_global,"counts",_rd.storage_buffer_create(32))
		_keep(_global,"queue_dummy",_rd.storage_buffer_create(4))
		if _global.has_all(["sampler","ubo","counts","queue_dummy"]):return true
	_free(_global)
	_prepare_failed=true
	return false

func _rt_pipeline()->bool:
	if _global.has("rt_pipe"):return true
	if _global.has("rt_shader"):return false
	var sh:=RDShaderSource.new()
	sh.source_raygen=S.RAYGEN;sh.source_miss=S.MISS;sh.source_closest_hit=S.HIT;sh.source_any_hit=S.ANY_HIT
	var c:=_rd.shader_compile_spirv_from_source(sh)
	for stage in [RenderingDevice.SHADER_STAGE_RAYGEN,RenderingDevice.SHADER_STAGE_MISS,RenderingDevice.SHADER_STAGE_CLOSEST_HIT,RenderingDevice.SHADER_STAGE_ANY_HIT]:
		if not c.get_stage_compile_error(stage).is_empty():
			push_error("Live mirror RT: "+c.get_stage_compile_error(stage));return false
	var shader:=_keep(_global,"rt_shader",_rd.shader_create_from_spirv(c))
	if not shader.is_valid():return false
	var st:=RDPipelineShader.new();st.shader=shader
	var group:=RDHitGroup.new();group.closest_hit_shader=st;group.any_hit_shader=st
	var pipe:=_keep(_global,"rt_pipe",_rd.raytracing_pipeline_create([st],[st],[group],1))
	return pipe.is_valid()

func _geometry(data:Dictionary)->bool:
	if _generation==int(data.gen):return _scene.has("tlas") and _scene.has("materials")
	_generation=data.gen
	_free(_scene)
	var v:PackedFloat32Array=data.vertices
	var material:PackedFloat32Array=data.materials
	if v.is_empty() or v.size()%9!=0 or material.size()!=int(v.size()/9.0)*24:return false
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
	return _keep(_scene,"materials",_rd.storage_buffer_create(material.size()*4,material.to_byte_array())).is_valid()

func _prepare_lights(params:PackedFloat32Array)->bool:
	if params.size()*4!=LIGHT_BYTES:return false
	if not _global.has("lights") and not _keep(_global,"lights",_rd.uniform_buffer_create(LIGHT_BYTES)).is_valid():return false
	if params!=_last_light_params:
		if _rd.buffer_update(_global.lights,0,LIGHT_BYTES,params.to_byte_array())!=OK:return false
		_last_light_params=params
	return true

func _matrix(dst:PackedFloat32Array,p:Projection)->void:
	for col in [p.x,p.y,p.z,p.w]:
		dst.append_array(PackedFloat32Array([col.x,col.y,col.z,col.w]))

# Bound the tolerant XY receiver in the same projection as the shader. Project
# all corners of the entire accepted prism, not merely the nominal flat quad;
# if any corner crosses the camera plane, fall back to the full viewport.
# For a linear transform and w>0, the extrema of x/w and y/w are at corners.
# Expand by two pixels to cover CPU/GPU roundoff and unclipped boundary pixels.
func _matrix_inf_max(p:Projection)->float:
	var m:=0.0
	for col:Vector4 in [p.x,p.y,p.z,p.w]:
		m=maxf(m,maxf(maxf(absf(col.x),absf(col.y)),maxf(absf(col.z),absf(col.w))))
	return m

func _receiver_rect(proj:Projection,proj_inv:Projection,mv:Transform3D,extent:Vector2,size:Vector2i)->Rect2i:
	var full:=Rect2i(Vector2i.ZERO,size)
	var axes:=Vector3(mv.basis.x.length(),mv.basis.y.length(),mv.basis.z.length())
	if not mv.is_finite() or mv.origin.length_squared()>1000.0*1000.0 or axes[axes.min_axis_index()]<.05 or axes[axes.max_axis_index()]>20.0:
		return full
	if absf(mv.basis.determinant())<.7*axes.x*axes.y*axes.z:
		return full
	var conditioning:=_matrix_inf_max(proj)*_matrix_inf_max(proj_inv)
	if not is_finite(conditioning) or conditioning>2000.0:
		return full
	var minimum:=Vector2(INF,INF)
	var maximum:=Vector2(-INF,-INF)
	for i in 8:
		var p:=Vector3((extent.x+.001)*(-1 if i&1 else 1),(extent.y+.001)*(-1 if i&2 else 1),.005*(-1 if i&4 else 1))
		var world:=mv*p
		var clip:=proj*Vector4(world.x,world.y,world.z,1.0)
		if not clip.is_finite() or clip.w<.05:return full
		var screen:=(Vector2(clip.x,clip.y)/clip.w*.5+Vector2(.5,.5))*Vector2(size)
		minimum=minimum.min(screen)
		maximum=maximum.max(screen)
	minimum=minimum.clamp(Vector2(-2,-2),Vector2(size)+Vector2(2,2))
	maximum=maximum.clamp(Vector2(-2,-2),Vector2(size)+Vector2(2,2))
	var low:=(Vector2i(minimum.floor())-Vector2i(2,2)).clamp(Vector2i.ZERO,size)
	var high:=(Vector2i(maximum.ceil())+Vector2i(2,2)).clamp(Vector2i.ZERO,size)
	return Rect2i(low,high-low)

func _compute_run(pipe:RID,bind:RID,size:Vector2i,push:=PackedByteArray())->void:
	var l:=_rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(l,pipe);_rd.compute_list_bind_uniform_set(l,bind,0)
	if not push.is_empty():_rd.compute_list_set_push_constant(l,push,push.size())
	_rd.compute_list_dispatch(l,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()

func _render_callback(_kind:int,data:RenderData)->void:
	if _dead:return
	_lock.lock()
	var state:=_state
	_lock.unlock()
	if state.is_empty() or state.mode=="off":return
	_rd=RenderingServer.get_rendering_device()
	var b:=data.get_render_scene_buffers() as RenderSceneBuffersRD
	if not _rd or not b or b.get_view_count()!=1:
		_note({"backend":"raster","reason":"single_view_forward_plus_required"});return
	var size:=b.get_internal_size()
	if size.x<2 or size.y<2 or size.x*size.y>MAX_PIXELS:
		_note({"backend":"raster","reason":"size_out_of_bounds"});return
	var color:=b.get_color_layer(0);var depth:=b.get_depth_layer(0)
	if not color.is_valid() or not depth.is_valid():return
	var fmt:=_rd.texture_get_format(color)
	if fmt.format!=RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT or not (fmt.usage_bits&RenderingDevice.TEXTURE_USAGE_STORAGE_BIT):
		_note({"backend":"raster","reason":"unsupported_color_format_or_storage"});return
	var sd:=data.get_render_scene_data()
	var proj:=sd.get_cam_projection()*Projection(sd.get_cam_transform().affine_inverse())
	var mv:Transform3D=state.mirror
	var n:=mv.basis.x.cross(mv.basis.y).normalized()
	var proj_inv:=proj.inverse()
	var crop:=_receiver_rect(proj,proj_inv,mv,state.extent,size)
	if not crop.has_area():
		_note({"backend":"raster","reason":"receiver_outside_view","receiver":0,"ssr":0,"miss":0,"traced":0,"hit":0,"overflow":0});return
	if not _prepare():
		_note({"backend":"raster","reason":"compute_pipeline_unavailable"});return
	var pixels:=crop.get_area()
	var walkers:=mini(MAX_WALKERS,pixels)
	var rt:bool=state.mode=="hybrid" and state.rt_allowed and _rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and _rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS)
	if rt:rt=_rt_pipeline() and _geometry(state) and _prepare_lights(state.lights)
	var storage:=_prepare_crop(pixels,size,rt)
	if storage==0:
		_note({"backend":"raster","reason":"buffer_allocation_failed"});return
	_dims=size
	rt=storage==2
	var args:=PackedFloat32Array()
	_matrix(args,proj_inv);_matrix(args,proj);_matrix(args,Projection(mv.affine_inverse()))
	args.append_array(PackedFloat32Array([n.x,n.y,n.z,0, state.extent.x,state.extent.y,state.mix,48, pixels,int(rt),.005,0,crop.position.x,crop.position.y,crop.end.x,crop.end.y]))
	var base:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[_queue if rt else _global.queue_dummy]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[_global.counts]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,6,[_result])]
	var u:Array[RDUniform]=base.duplicate()
	u.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,0,[_global.sampler,color]))
	u.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,1,[_global.sampler,depth]))
	var a:=UniformSetCacheRD.get_cache(_global.classify,0,u)
	var out:Array[RDUniform]=[_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE,0,[color]),_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_result])]
	var c:=UniformSetCacheRD.get_cache(_global.compose,0,out)
	if not a.is_valid() or not c.is_valid():return
	var r:=RID()
	if rt:
		var ru:Array[RDUniform]=base.duplicate()
		ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE,0,[_scene.tlas]))
		ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_scene.materials]))
		ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,depth]))
		ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,7,[_global.lights]))
		r=UniformSetCacheRD.get_cache(_global.rt_shader,0,ru)
		if not r.is_valid():
			rt=false;args[57]=0.0
	_rd.buffer_update(_global.ubo,0,256,args.to_byte_array())
	_rd.buffer_clear(_global.counts,0,32)
	_compute_run(_global.classify_pipe,a,crop.size)
	if rt:
		var l:=_rd.raytracing_list_begin()
		if l>=0:
			_rd.raytracing_list_bind_raytracing_pipeline(l,_global.rt_pipe)
			_rd.raytracing_list_bind_uniform_set(l,r,0)
			_rd.raytracing_list_trace_rays(l,0,_scene.sbt,walkers,1,1)
			_rd.raytracing_list_end()
		else:rt=false
	_compute_run(_global.compose_pipe,c,crop.size,PackedInt32Array([crop.position.x,crop.position.y,crop.end.x,crop.end.y]).to_byte_array())
	_counter+=1
	var epoch:=_frame_epoch(size)
	if _counter%8==1 or state.debug_every_frame:
		var backend:String=("ssr+software_vulkan_rt" if state.software else "ssr+vulkan_rt") if rt else "ssr"
		var reason:String="bounded_same_device_rt" if rt else ("ssr_only" if state.mode=="ssr" else "rt_unavailable_or_disallowed")
		var stats:={"backend":backend,"reason":reason,"frame":_counter,"size":size,"capacity":pixels,"pixels_scanned":pixels,
			"compute_threads_per_pass":ceili(crop.size.x/8.0)*ceili(crop.size.y/8.0)*64,"raygen_invocations":walkers if rt else 0,
			"queue_bytes":_queue_capacity*4+4,"result_bytes":_result_capacity*16,"single_view":true,"live_viewport":true,
			"directional_lights":int(state.lights[4]) if rt else 0,"local_lights":int(state.lights[5]) if rt else 0,"geometry_generation":int(state.gen)}
		var result:=_rd.buffer_get_data_async(_global.counts,_on_counts.bind(epoch,state.mode,state.gen,stats))
		if result!=OK:_note({"backend":backend,"reason":"telemetry_unavailable"})

func _on_counts(bytes:PackedByteArray,epoch:int,mode:String,gen:int,stats:Dictionary)->void:
	if bytes.size()!=32:return
	_lock.lock()
	if epoch==_telemetry_epoch and _state.get("mode","off")==mode and _state.get("gen",-1)==gen and int(stats.frame)>=int(_status.get("frame",0)):
		stats["receiver"]=bytes.decode_u32(0);stats["ssr"]=bytes.decode_u32(4);stats["miss"]=bytes.decode_u32(8)
		stats["traced"]=bytes.decode_u32(12);stats["hit"]=bytes.decode_u32(16);stats["overflow"]=bytes.decode_u32(20)
		_status=stats
	_lock.unlock()
