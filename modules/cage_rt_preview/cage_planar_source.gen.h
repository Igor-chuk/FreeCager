#pragma once
static constexpr char CAGE_PLANAR_SOURCE[] = R"cage(extends Node
## Opt-in bounded Forward+ effect for one camera, one unshaded XY QuadMesh.
class Effect extends CompositorEffect:
	# Explicitly opt-in, single-view opaque planar mirror on the main RenderingDevice.
	# No viewport color/depth readback, local RD, submit() or sync() in the frame path.
	class S extends RefCounted:

		const COMMON := """
		layout(set=0,binding=3,std140) uniform Scene {
		 mat4 clipToWorld;
		 mat4 worldToClip;
		 mat4 worldToMirror;
		 vec4 mirrorNormal;  // xyz
		 vec4 coverage;      // half width, half height, reflectance, max distance
		 vec4 options;       // queue capacity, RT enabled, plane error, ray budget
		 vec4 rect;          // conservative inclusive min, exclusive max pixel
		} sc;
		// Only the pixel index is needed. Each pixel is admitted at most once and
		// world position and direction are reconstructed from the same immutable depth.
		layout(set=0,binding=4,std430) buffer Queue { uint pixel[]; } q;
		layout(set=0,binding=5,std430) buffer Counters { uint receiver,ssr,miss,traced,hit,overflow,unused0,unused1; } c;
		layout(set=0,binding=6,std430) buffer Result { vec4 shade[]; } result;
		vec3 unproject(vec2 uv, float d){
		 vec4 v=sc.clipToWorld*vec4(uv*2.-1.,d,1.); return v.xyz/v.w;
		}
		vec3 reflected_direction(vec2 uv){
		 vec3 inc=normalize(unproject(uv,.10)-unproject(uv,.99));
		 return reflect(inc,sc.mirrorNormal.xyz);
		}
		"""
		const CLASSIFY := """#version 450
		layout(local_size_x=8,local_size_y=8) in;
		layout(set=0,binding=0) uniform sampler2D hdr;
		layout(set=0,binding=1) uniform sampler2D depth;
		""" + COMMON + """
		bool plane(vec3 w){
		 vec3 v=(sc.worldToMirror*vec4(w,1.)).xyz;
		 return abs(v.z)<sc.options.z && all(lessThanEqual(abs(v.xy),sc.coverage.xy+0.001));
		}
		bool project_uv(vec3 w,out vec2 uv,out float z){
		 vec4 v=sc.worldToClip*vec4(w,1.); if(v.w<=0.)return false;
		 uv=v.xy/v.w*.5+.5;z=v.z/v.w;return z>0. && z<=1.;
		}
		bool screen_hit(vec3 w,vec3 dir,vec2 origin_uv,ivec2 dims,out vec3 color){
		 vec2 guess;float gz;
		 if(!project_uv(w+.10*dir,guess,gz))return false;
		 float dp=length((guess-origin_uv)*vec2(dims))/.10;
		 if(dp<.02)return false;
		 float stride=clamp(.85/dp,.008,.45), prev=-1e6;
		 ivec2 last=ivec2(-999);
		 for(int j=2;j<144;j++){
		   float t=float(j)*stride;if(t>sc.coverage.w)break;
		   vec3 pred=w+t*dir;vec2 uv;float z;
		   if(!project_uv(pred,uv,z))return false;
		   ivec2 px=ivec2(floor(uv*vec2(dims)));
		   if(any(lessThan(px,ivec2(2)))||any(greaterThanEqual(px,dims-2)))return false;
		   if(all(equal(last,px)))continue;last=px;
		   float dz=texelFetch(depth,px,0).x;if(dz<=.000001){prev=-1e6;continue;}
		   vec2 center=(vec2(px)+.5)/vec2(dims);
		   vec3 vis=unproject(center,dz);if(plane(vis)){prev=-1e6;continue;}
		   vec3 near_w=unproject(center,.99), far_w=unproject(center,.1);
		   vec3 camera_ray=normalize(far_w-near_w);
		   float gap=dot(pred-vis,camera_ray);
		   if(prev<=0. && prev> -max(.10,3.*stride) && gap>=0. && gap<max(.045,1.7*stride)){
		      bool safe=true;
		      for(int k=0;k<4;k++){
		        ivec2 p=px+ivec2(k==0?1:(k==1?-1:0),k==2?1:(k==3?-1:0));
		        float n=texelFetch(depth,p,0).x;
		        vec3 nw=unproject((vec2(p)+.5)/vec2(dims),max(n,.000001));
		        if(n<=.000001||abs(dot(nw-vis,camera_ray))>max(.070,2.0*stride)){safe=false;break;}
		      }
		      if(safe){color=texelFetch(hdr,px,0).rgb;return true;}
		   }
		   prev=gap;
		 }
		 return false;
		}
		void main(){
		 ivec2 px=ivec2(gl_GlobalInvocationID.xy)+ivec2(sc.rect.xy), size=textureSize(depth,0);
		 if(any(greaterThanEqual(px,ivec2(sc.rect.zw))))return;
		 uint id=uint(px.y*size.x+px.x);
		 result.shade[id]=vec4(0);
		 float dz=texelFetch(depth,px,0).r;if(dz<=0.)return;
		 vec2 uv=(vec2(px)+.5)/vec2(size);
		 vec3 w=unproject(uv,dz);if(!plane(w))return;
		 atomicAdd(c.receiver,1);
		 vec3 dir=reflected_direction(uv);
		 vec3 val;if(screen_hit(w,dir,uv,size,val)){
		   result.shade[id]=vec4(val,sc.coverage.z);
		   atomicAdd(c.ssr,1);return;
		 }
		 uint k=atomicAdd(c.miss,1); if(sc.options.y<.5)return;
		 if(k>=uint(sc.options.x)){atomicAdd(c.overflow,1);return;}
		 q.pixel[k]=id;
		}
		"""
		const RT_HEADER := "#version 460\n#extension GL_EXT_ray_tracing : require\n"
		const RAYGEN := RT_HEADER + """
		layout(set=0,binding=0) uniform accelerationStructureEXT scene;
		layout(set=0,binding=1,std430) readonly buffer Colors { vec4 material[]; } colors;
		layout(set=0,binding=2) uniform sampler2D depth;
		""" + COMMON + """
		layout(location=0) rayPayloadEXT int prim;
		void main(){
		 uvec2 size=uvec2(textureSize(depth,0));
		 uint count=min(c.miss,uint(sc.options.x));
		 // The queue can contain a whole viewport; the dispatch stays bounded.
		 for(uint k=gl_LaunchIDEXT.x;k<count;k+=gl_LaunchSizeEXT.x){
		   uint id=q.pixel[k];
		   uvec2 px=uvec2(id%size.x,id/size.x);
		   float dz=texelFetch(depth,ivec2(px),0).r;
		   vec2 uv=(vec2(px)+.5)/vec2(size);
		   vec3 w=unproject(uv,dz), dir=reflected_direction(uv);
		   atomicAdd(c.traced,1);
		   prim=-1;
		   traceRayEXT(scene,gl_RayFlagsOpaqueEXT,255,0,0,0,w+.003*dir,.003,dir,sc.coverage.w,0);
		   if(prim>=0){result.shade[id]=vec4(colors.material[prim].rgb,sc.coverage.z);atomicAdd(c.hit,1);}
		 }
		}
		"""
		const MISS := RT_HEADER+"layout(location=0) rayPayloadInEXT int prim; void main(){prim=-1;}"
		const HIT := RT_HEADER+"layout(location=0) rayPayloadInEXT int prim; void main(){prim=gl_PrimitiveID;}"
		const COMPOSE := """#version 450
		layout(local_size_x=8,local_size_y=8) in;
		layout(set=0,binding=0,rgba16f) uniform image2D hdr;
		layout(set=0,binding=1,std430) readonly buffer Result { vec4 shade[]; } result;
		layout(push_constant,std430) uniform Bounds { ivec4 rect; } crop;
		void main(){
		 ivec2 p=ivec2(gl_GlobalInvocationID.xy)+crop.rect.xy,s=imageSize(hdr);
		 if(any(greaterThanEqual(p,crop.rect.zw)))return;
		 vec4 a=result.shade[p.y*s.x+p.x];if(a.a<=0.)return;
		 vec4 orig=imageLoad(hdr,p);imageStore(hdr,p,vec4(mix(orig.rgb,a.rgb,a.a),orig.a));
		}
		"""

	const MAX_WALKERS := 16384
	const MAX_PIXELS := 2100000
	var _lock := Mutex.new()
	var _state := {}
	var _status := {"backend":"off","reason":"not_configured","receiver":0,"ssr":0,"miss":0,"traced":0,"hit":0,"overflow":0}
	var _rd: RenderingDevice
	var _global: Dictionary = {}
	var _scene: Dictionary = {}
	var _result := RID()
	var _queue := RID()
	var _dims := Vector2i.ZERO
	var _generation := -1
	var _counter := 0
	var _dead := false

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
			if _result.is_valid(): _rd.free_rid(_result)
			_result=RID()
			if _queue.is_valid(): _rd.free_rid(_queue)
			_queue=RID()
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
			push_error("Live mirror "+name+": "+err);return RID()
		var shader:=_keep(_global,name,_rd.shader_create_from_spirv(c))
		if not shader.is_valid():return RID()
		return _keep(_global,name+"_pipe",_rd.compute_pipeline_create(shader))

	func _prepare()->bool:
		if _global.has("compose_pipe"):return true
		if not _global.is_empty():return false
		if not _compute(S.CLASSIFY,"classify").is_valid() or not _compute(S.COMPOSE,"compose").is_valid():return false
		_keep(_global,"sampler",_rd.sampler_create(RDSamplerState.new()))
		_keep(_global,"ubo",_rd.uniform_buffer_create(256))
		_keep(_global,"counts",_rd.storage_buffer_create(32))
		return _global.has_all(["sampler","ubo","counts"])

	func _rt_pipeline()->bool:
		if _global.has("rt_pipe"):return true
		if _global.has("rt_shader"):return false
		var sh:=RDShaderSource.new()
		sh.source_raygen=S.RAYGEN;sh.source_miss=S.MISS;sh.source_closest_hit=S.HIT
		var c:=_rd.shader_compile_spirv_from_source(sh)
		for stage in [RenderingDevice.SHADER_STAGE_RAYGEN,RenderingDevice.SHADER_STAGE_MISS,RenderingDevice.SHADER_STAGE_CLOSEST_HIT]:
			if not c.get_stage_compile_error(stage).is_empty():
				push_error("Live mirror RT: "+c.get_stage_compile_error(stage));return false
		var shader:=_keep(_global,"rt_shader",_rd.shader_create_from_spirv(c))
		if not shader.is_valid():return false
		var st:=RDPipelineShader.new();st.shader=shader
		var group:=RDHitGroup.new();group.closest_hit_shader=st
		var pipe:=_keep(_global,"rt_pipe",_rd.raytracing_pipeline_create([st],[st],[group],1))
		return pipe.is_valid()

	func _geometry(data:Dictionary)->bool:
		if _generation==int(data.gen):return _scene.has("tlas") and _scene.has("colors")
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
		return _keep(_scene,"colors",_rd.storage_buffer_create(color.size()*4,color.to_byte_array())).is_valid()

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
		if not _prepare():
			_note({"backend":"raster","reason":"compute_pipeline_unavailable"});return
		var pixels:=size.x*size.y
		var walkers:=mini(MAX_WALKERS,pixels)
		if _dims!=size or not _result.is_valid() or not _queue.is_valid():
			var buf:=_rd.storage_buffer_create(pixels*16)
			var queue:=_rd.storage_buffer_create(pixels*4)
			if not buf.is_valid() or not queue.is_valid():
				if buf.is_valid():_rd.free_rid(buf)
				if queue.is_valid():_rd.free_rid(queue)
				_note({"backend":"raster","reason":"buffer_allocation_failed"});return
			if _result.is_valid():_rd.free_rid(_result)
			if _queue.is_valid():_rd.free_rid(_queue)
			_dims=size;_result=buf;_queue=queue
		var sd:=data.get_render_scene_data()
		var proj:=sd.get_cam_projection()*Projection(sd.get_cam_transform().affine_inverse())
		var mv:Transform3D=state.mirror
		var n:=mv.basis.x.cross(mv.basis.y).normalized()
		var proj_inv:=proj.inverse()
		var crop:=_receiver_rect(proj,proj_inv,mv,state.extent,size)
		if not crop.has_area():
			_note({"backend":"raster","reason":"receiver_outside_view","receiver":0,"ssr":0,"miss":0,"traced":0,"hit":0,"overflow":0});return
		walkers=mini(walkers,crop.get_area())
		var rt:bool=state.mode=="hybrid" and state.rt_allowed and _rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) and _rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS)
		if rt:rt=_rt_pipeline() and _geometry(state)
		var args:=PackedFloat32Array()
		_matrix(args,proj_inv);_matrix(args,proj);_matrix(args,Projection(mv.affine_inverse()))
		args.append_array(PackedFloat32Array([n.x,n.y,n.z,0, state.extent.x,state.extent.y,state.mix,48, pixels,int(rt),.005,0,crop.position.x,crop.position.y,crop.end.x,crop.end.y]))
		var base:Array[RDUniform]=[
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[_queue]),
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
			ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_scene.colors]))
			ru.append(_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,depth]))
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
		if _counter%8==1 or state.debug_every_frame:
			var backend:String=("ssr+software_vulkan_rt" if state.software else "ssr+vulkan_rt") if rt else "ssr"
			var reason:String="bounded_same_device_rt" if rt else ("ssr_only" if state.mode=="ssr" else "rt_unavailable_or_disallowed")
			var result:=_rd.buffer_get_data_async(_global.counts,_on_counts.bind(_counter,backend,reason,size,state.mode,state.gen,walkers if rt else 0,crop))
			if result!=OK:_note({"backend":backend,"reason":"telemetry_unavailable"})

	func _on_counts(bytes:PackedByteArray,frame:int,backend:String,reason:String,size:Vector2i,mode:String,gen:int,walkers:int,crop:Rect2i)->void:
		if bytes.size()!=32:return
		_lock.lock()
		if _state.get("mode","off")==mode and _state.get("gen",-1)==gen and frame>=int(_status.get("frame",0)):
			_status={"backend":backend,"reason":reason,"frame":frame,"receiver":bytes.decode_u32(0),"ssr":bytes.decode_u32(4),"miss":bytes.decode_u32(8),"traced":bytes.decode_u32(12),"hit":bytes.decode_u32(16),"overflow":bytes.decode_u32(20),"size":size,"capacity":size.x*size.y,"pixels_scanned":crop.get_area(),"compute_threads_per_pass":ceili(crop.size.x/8.0)*ceili(crop.size.y/8.0)*64,"raygen_invocations":walkers,"queue_bytes":size.x*size.y*4,"single_view":true,"live_viewport":true}
		_lock.unlock()

var reflectance := 0.88
var debug_every_frame := false
var _camera:Camera3D
var _mirror:MeshInstance3D
var _targets:Array=[]
var _mode := "off"
var _effect:CompositorEffect
var _prior:Compositor
var _composite:Compositor
var _version:=0
var _signature := []
var _vertices:=PackedFloat32Array()
var _colors:=PackedFloat32Array()
var _unavailable := ""

func configure(camera: Camera3D, mirror: MeshInstance3D, static_opaque_targets: Array, mode:String="hybrid")->bool:
	detach()
	_unavailable=""
	if not is_instance_valid(camera) or not is_instance_valid(mirror) or not (mirror.mesh is QuadMesh):
		_unavailable="explicit_camera_and_xy_quad_required";return false
	if RenderingServer.get_rendering_device()==null or RenderingServer.get_current_rendering_method()!="forward_plus":
		_unavailable="forward_plus_required";return false
	if absf(mirror.global_transform.basis.determinant())<.000001:
		_unavailable="singular_mirror";return false
	_camera=camera;_mirror=mirror
	for target in static_opaque_targets:
		if target!=mirror and is_instance_valid(target) and target is MeshInstance3D and _targets.size()<256:
			_targets.append(weakref(target))
	_prior=camera.compositor
	_composite=Compositor.new()
	var fx:Array[CompositorEffect]=[]
	if _prior:
		fx.assign(_prior.compositor_effects)
	else:
		for node in get_tree().root.find_children("*","WorldEnvironment",true,false):
			if node is WorldEnvironment and node.get_viewport().find_world_3d()==camera.get_world_3d() and node.compositor:
				fx.assign(node.compositor.compositor_effects);break
	_effect=Effect.new()
	fx.append(_effect)
	_composite.compositor_effects=fx
	_camera.compositor=_composite
	return set_mode(mode)

func set_mode(mode:String)->bool:
	if mode not in ["off","ssr","hybrid"]:return false
	_mode=mode
	if _effect:
		_effect.enabled=mode!="off"
		_publish()
	return true

func get_status()->Dictionary:
	if not _unavailable.is_empty():return {"backend":"raster","reason":_unavailable,"traced":0}
	if _mode=="off" or not _effect:return {"backend":"off","reason":"disabled","traced":0}
	return _effect.status()

func detach()->void:
	if is_instance_valid(_camera) and _camera.compositor==_composite:_camera.compositor=_prior
	if _effect:_effect.dispose()
	_effect=null;_composite=null;_prior=null;_camera=null;_mirror=null;_targets.clear();_signature.clear()
	_mode="off"

func _exit_tree()->void:
	detach()

func _process(_delta:float)->void:
	if not _effect or _mode=="off":return
	if not is_instance_valid(_camera) or not is_instance_valid(_mirror) or not _mirror.is_inside_tree() or not (_mirror.mesh is QuadMesh):
		detach();_unavailable="receiver_removed";return
	_publish()

func _publish()->void:
	if not _effect:return
	if _mode=="off":
		_effect.commit({"mode":"off"});return
	var valid:Array[MeshInstance3D]=[]
	var sig: Array=[]
	for weak in _targets:
		var t:MeshInstance3D=weak.get_ref()
		if not t or not t.is_inside_tree() or not t.is_visible_in_tree() or (t.layers&_camera.cull_mask)==0 or not t.mesh or t.skin:continue
		if not (t.mesh is ArrayMesh or t.mesh is BoxMesh):continue
		if t.mesh is ArrayMesh and (t.mesh as ArrayMesh).get_blend_shape_count()>0:continue
		sig.append(t.get_instance_id());sig.append(t.global_transform);sig.append(t.mesh.get_rid())
		for j in range(t.mesh.get_surface_count()):
			var mat:=t.get_active_material(j) as StandardMaterial3D
			sig.append(mat.get_instance_id() if mat else 0)
			if mat:sig.append(mat.albedo_color);sig.append(mat.transparency);sig.append(mat.albedo_texture);sig.append(mat.shading_mode)
		valid.append(t)
	if sig!=_signature:
		_signature=sig
		_snapshot(valid)
		_version+=1
	var type:=RenderingServer.get_video_adapter_type()
	var software:=type==RenderingDevice.DEVICE_TYPE_CPU
	var gpu:=type in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	var allowed:bool=RenderingServer.get_current_rendering_driver_name()=="vulkan" and (gpu or (software and "--allow-software-lab" in OS.get_cmdline_user_args()))
	var mode:=_mode if _mirror.is_visible_in_tree() and (_mirror.layers&_camera.cull_mask)!=0 and absf(_mirror.global_transform.basis.determinant())>.000001 else "off"
	_effect.commit({"mode":mode,"gen":_version,"vertices":_vertices,"colors":_colors,"rt_allowed":allowed,"software":software,"mirror":_mirror.global_transform,"extent":(_mirror.mesh as QuadMesh).size*.5,"mix":clampf(reflectance,0.0,1.0),"debug_every_frame":debug_every_frame})

func _snapshot(surfaces:Array[MeshInstance3D])->void:
	_vertices=PackedFloat32Array();_colors=PackedFloat32Array()
	for node in surfaces:
		for s in range(node.mesh.get_surface_count()):
			var mat:=node.get_active_material(s) as StandardMaterial3D
			if not mat or mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED or mat.albedo_texture:continue
			if node.mesh is ArrayMesh and (node.mesh as ArrayMesh).surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:continue
			var a:=node.mesh.surface_get_arrays(s)
			if a.size()!=Mesh.ARRAY_MAX:continue
			var vv:PackedVector3Array=a[Mesh.ARRAY_VERTEX];var ii:PackedInt32Array=a[Mesh.ARRAY_INDEX]
			var count:=ii.size() if not ii.is_empty() else vv.size()
			if count%3!=0 or count+_vertices.size()/3.0>3*32768:
				_vertices.clear();_colors.clear();return
			var value:=mat.albedo_color.srgb_to_linear()
			for i in range(count):
				var index:=i if ii.is_empty() else ii[i]
				if index<0 or index>=vv.size():
					_vertices.clear();_colors.clear();return
				var v:=node.global_transform*vv[index]
				_vertices.append_array(PackedFloat32Array([v.x,v.y,v.z]))
				if i%3==0:_colors.append_array(PackedFloat32Array([value.r,value.g,value.b,1]))
)cage";
