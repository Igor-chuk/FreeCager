extends CompositorEffect
# Actual camera color path composition on main rendering device. No GPU readback or CPU frame tracing.
const S = preload("shaders.gd")
var _lock:=Mutex.new()
var _state:Dictionary={}
var _status:Dictionary={"backend":"raster","reason":"not_configured"}
var _rd:RenderingDevice
var _global:Dictionary={}
var _scene:Dictionary={}
var _dead:=false
var _generation:=-1
var _acc:=RID()
var _dims:=Vector2i.ZERO
var _sequence:=0
var _last_key: Array=[]
func _init()->void:
	effect_callback_type=EFFECT_CALLBACK_TYPE_POST_SKY
	access_resolved_color=true
	access_resolved_depth=true
func commit(state:Dictionary)->void:
	_lock.lock()
	_state=state
	_lock.unlock()

func status()->Dictionary:
	_lock.lock()
	var v:=_status.duplicate()
	_lock.unlock()
	return v

func _note(v:Dictionary)->void:
	_lock.lock()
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
		_free(_scene)
		if _acc.is_valid():_rd.free_rid(_acc)
		_acc=RID()
		_free(_global)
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
	sh.source_raygen=S.RAYGEN;sh.source_miss=S.MISS;sh.source_closest_hit=S.HIT
	var c:=_rd.shader_compile_spirv_from_source(sh)
	for stage in [RenderingDevice.SHADER_STAGE_RAYGEN,RenderingDevice.SHADER_STAGE_MISS,RenderingDevice.SHADER_STAGE_CLOSEST_HIT]:
		if not c.get_stage_compile_error(stage).is_empty():
			push_error("CAGE path view RT: "+c.get_stage_compile_error(stage));return false
	var shader:=_keep(_global,"rt_shader",_rd.shader_create_from_spirv(c))
	if not shader.is_valid():return false
	var st:=RDPipelineShader.new();st.shader=shader
	var group:=RDHitGroup.new();group.closest_hit_shader=st
	var pipe:=_keep(_global,"rt_pipe",_rd.raytracing_pipeline_create([st],[st],[group],1))
	return pipe.is_valid()

func _geometry(data:Dictionary)->bool:
	if _generation==int(data.gen):return _scene.has("tlas") and _scene.has("colors") and _scene.has("normals")
	_generation=data.gen
	_free(_scene)
	var v:PackedFloat32Array=data.vertices
	var color:PackedFloat32Array=data.colors
	if v.is_empty() or v.size()%9!=0 or color.size()!=int(v.size()/9.0)*4:return false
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
	var normals:PackedFloat32Array=data.normals
	if normals.size()!=color.size()*8:return false
	var texels:PackedByteArray=data.texels
	if texels.is_empty():texels=PackedByteArray([255,255,255,255])
	if not _keep(_scene,"texels",_rd.storage_buffer_create(texels.size(),texels)).is_valid():return false
	return _keep(_scene,"colors",_rd.storage_buffer_create(color.size()*4,color.to_byte_array())).is_valid() and _keep(_scene,"normals",_rd.storage_buffer_create(normals.size()*4,normals.to_byte_array())).is_valid()

func _matrix(dst:PackedFloat32Array,p:Projection)->void:
	for col in [p.x,p.y,p.z,p.w]:
		dst.append_array(PackedFloat32Array([col.x,col.y,col.z,col.w]))

func _render_callback(_kind:int,data:RenderData)->void:
	if _dead:return
	_lock.lock()
	var state:=_state
	_lock.unlock()
	if state.is_empty() or not state.get("on",false):return
	_rd=RenderingServer.get_rendering_device()
	var b:=data.get_render_scene_buffers() as RenderSceneBuffersRD
	if not _rd or not b or b.get_view_count()!=1:
		_note({"backend":"raster","reason":"single_view_forward_plus_required"});return
	if not _rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) or not _rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS):
		_note({"backend":"raster","reason":"no_vulkan_rt_pipeline"});return
	var size:=b.get_internal_size()
	if size.x<2 or size.y<2 or size.x*size.y>8388608:
		_note({"backend":"raster","reason":"size_out_of_bounds"});return
	var color:=b.get_color_layer(0);var depth:=b.get_depth_layer(0)
	if not color.is_valid() or not depth.is_valid():return
	var fmt:=_rd.texture_get_format(color)
	if fmt.format!=RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT or not (fmt.usage_bits&RenderingDevice.TEXTURE_USAGE_STORAGE_BIT):
		_note({"backend":"raster","reason":"unsupported_color_format_or_storage"});return
	if not _global.has("compose_pipe"):
		if not _compute(S.COMPOSE,"compose").is_valid():_note({"backend":"raster","reason":"composition_unavailable"});return
		_keep(_global,"ubo",_rd.uniform_buffer_create(992))
		_keep(_global,"sampler",_rd.sampler_create(RDSamplerState.new()))
	if not _global.has_all(["ubo","sampler"]) or not _rt_pipeline() or not _geometry(state):
		_note({"backend":"raster","reason":"path_geometry_or_pipeline_unavailable"});return
	var scale:=minf(1.0,float(state.max_side)/maxi(size.x,size.y))
	var dims:=(Vector2(size)*scale).round()
	var small:=Vector2i(maxi(1,int(dims.x)),maxi(1,int(dims.y)))
	if small!=_dims:
		if _acc.is_valid():_rd.free_rid(_acc)
		_acc=_rd.storage_buffer_create(small.x*small.y*32);_dims=small;_last_key=[]
	if not _acc.is_valid():_note({"backend":"raster","reason":"sample_buffer_unavailable"});return
	var sd:=data.get_render_scene_data()
	var proj:=sd.get_cam_projection()*Projection(sd.get_cam_transform().affine_inverse())
	var key: Array=[proj,size,small,state.gen,state.sun,state.sun_color,state.sun_energy,state.far_z,state.mirrors_only,state.mirror_on,state.local_lights,state.sky,state.ground,state.ambient]
	if key!=_last_key:_last_key=key;_sequence=0
	var args:=PackedFloat32Array();_matrix(args,proj.inverse());_matrix(args,proj)
	var sun:Vector3=state.sun;var sc:Color=state.sun_color
	args.append_array(PackedFloat32Array([_sequence,state.far_z,1 if state.mirrors_only else 0,float(state.local_lights.size()/12),sun.x,sun.y,sun.z,state.sun_energy,sc.r,sc.g,sc.b,0]))
	var sky:Color=state.sky;var ground:Color=state.ground;var ambient:Color=state.ambient
	args.append_array(PackedFloat32Array([sky.r,sky.g,sky.b,float(state.water.size()/24),ground.r,ground.g,ground.b,1 if state.mirror_on else 0,ambient.r,ambient.g,ambient.b,0]))
	var ls:PackedFloat32Array=state.local_lights.duplicate();ls.resize(96);args.append_array(ls)
	var water:PackedFloat32Array=state.water.duplicate();water.resize(96);args.append_array(water)
	var ru:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE,0,[_scene.tlas]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_scene.colors]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,2,[_scene.normals]),
		_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[_acc]),_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[_scene.texels])]
	var cu:Array[RDUniform]=[
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE,0,[color]),_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_acc]),
		_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,depth]),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,3,[_scene.colors]),_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[_scene.normals])]
	var r:=UniformSetCacheRD.get_cache(_global.rt_shader,0,ru)
	var c:=UniformSetCacheRD.get_cache(_global.compose,0,cu)
	if not r.is_valid() or not c.is_valid():_note({"backend":"raster","reason":"invalid_bindings"});return
	_rd.buffer_update(_global.ubo,0,992,args.to_byte_array())
	var l:=_rd.raytracing_list_begin()
	if l<0:_note({"backend":"raster","reason":"vulkan_dispatch_unavailable"});return
	_rd.raytracing_list_bind_raytracing_pipeline(l,_global.rt_pipe);_rd.raytracing_list_bind_uniform_set(l,r,0)
	_rd.raytracing_list_trace_rays(l,0,_scene.sbt,small.x,small.y,1);_rd.raytracing_list_end()
	var cl:=_rd.compute_list_begin();_rd.compute_list_bind_compute_pipeline(cl,_global.compose_pipe);_rd.compute_list_bind_uniform_set(cl,c,0)
	var push:=PackedInt32Array([small.x,small.y,size.x,size.y,_sequence,0,0,0]).to_byte_array();_rd.compute_list_set_push_constant(cl,push,32)
	_rd.compute_list_dispatch(cl,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()
	_sequence+=1
	_note({"backend":"software_vulkan_path_view" if state.software else "gpu_vulkan_path_view","reason":"progressive_camera_composition","frames_since_reset":_sequence,"samples_weight":mini(_sequence,1024),"max_bounces":3,"trace_size":small,"triangles":int(state.vertices.size()/9.0),"camera_color_composed":true})
