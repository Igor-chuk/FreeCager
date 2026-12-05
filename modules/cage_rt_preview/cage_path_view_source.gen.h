#pragma once
static constexpr char CAGE_PATH_VIEW_SOURCE[] = R"cage(extends Node
## Opt-in experimental camera pass. Project default is OFF. Rendering never falls back to CPU path tracing.
class Effect extends CompositorEffect:
	# Actual camera color path composition on main rendering device. No GPU readback or CPU frame tracing.
	class S extends RefCounted:

		const HDR := "#version 460\n#extension GL_EXT_ray_tracing : require\n"
		const RAYGEN := HDR+"""
		layout(set=0,binding=0) uniform accelerationStructureEXT scene;
		layout(set=0,binding=1,std430) readonly buffer Faces { vec4 albedo[]; } face;
		layout(set=0,binding=2,std430) readonly buffer Frames { vec4 normal[]; } geom;
		layout(set=0,binding=3,std140) uniform Camera {mat4 inv; mat4 pv; vec4 limits; vec4 sun; vec4 sunColor; vec4 sky;vec4 ground;vec4 ambient;vec4 lamps[24];vec4 waters[24];} cam;
		layout(set=0,binding=4,std430) buffer Acc { vec4 value[]; } hist;
		layout(set=0,binding=5,std430) readonly buffer Atlas { uint rgba[]; } tex;
		layout(location=0) rayPayloadEXT vec4 info;
		vec3 swatch(int layer,ivec2 p,bool repeat_uv){p=repeat_uv?ivec2((p.x%128+128)%128,(p.y%128+128)%128):clamp(p,ivec2(0),ivec2(127));vec3 c=unpackUnorm4x8(tex.rgba[layer*16384+p.y*128+p.x]).rgb;return mix(c/12.92,pow((c+.055)/1.055,vec3(2.4)),greaterThan(c,vec3(.04045)));}
		vec3 pigment(int id,vec2 bary){vec3 rgb=face.albedo[id].rgb;vec4 a=geom.normal[id*8+4],b=geom.normal[id*8+5];int layer=int(b.z);if(layer<0)return rgb;vec2 uv=a.xy*(1.-bary.x-bary.y)+a.zw*bary.x+b.xy*bary.y;vec2 pos=(b.w>.5?fract(uv):clamp(uv,vec2(0),vec2(1)))*128.-.5;ivec2 p=ivec2(floor(pos));vec2 f=fract(pos);bool rep=b.w>.5;return rgb*mix(mix(swatch(layer,p,rep),swatch(layer,p+ivec2(1,0),rep),f.x),mix(swatch(layer,p+ivec2(0,1),rep),swatch(layer,p+ivec2(1),rep),f.x),f.y);}

		uint uhash(uint v){v^=v>>16;v*=0x7feb352du;v^=v>>15;v*=0x846ca68bu;return v^(v>>16);}
		float draw(inout uint state){state=uhash(state+0x9e3779b9u);return float(state>>8)*(1./16777216.);}
		vec3 cosine_dir(vec3 n,inout uint rng){float a=draw(rng);float b=draw(rng)*6.28318530718;
		 vec3 t=normalize(cross(abs(n.z)<.9?vec3(0,0,1):vec3(1,0,0),n));
		 return sqrt(a)*(t*cos(b)+cross(n,t)*sin(b))+n*sqrt(1.-a);}
		vec3 world(vec2 uv,float z){vec4 p=cam.inv*vec4(uv*2.-1.,z,1.);return p.xyz/p.w;}
		// Separate analytic water intersections: ripples do not rebuild TLAS or reset the whole scene's accumulation.
		float wave(vec2 p,vec4 config,float phase,out vec2 grad){
		 float k=6.28318530718/config.w;
		 vec2 a=vec2(.8192319,.5734623),b=vec2(-.3713907,.9284767);
		 float u=k*dot(p,a)+phase,v=k*1.63*dot(p,b)-phase*1.37;
		 grad=config.z*k*(cos(u)*a+.5216*cos(v)*b);return config.z*(sin(u)+.32*sin(v));
		}
		bool surface(vec3 ro,vec3 rd,int idx,float maxt,out float t,out vec3 n){
		 int j=idx*6;vec4 X=cam.waters[j],Y=cam.waters[j+1],Z=cam.waters[j+2],cfg=cam.waters[j+3];
		 mat3 invM=transpose(mat3(X.xyz,Y.xyz,Z.xyz));vec3 o=invM*ro+vec3(X.w,Y.w,Z.w),d=invM*rd;
		 if(abs(d.y)<.00001)return false;
		 float m=cfg.z*1.34+.00001,ta=(-m-o.y)/d.y,tb=(m-o.y)/d.y,lo=max(.001,min(ta,tb)),hi=min(maxt,max(ta,tb));
		 if(hi<lo)return false;
		 t=clamp(-o.y/d.y,lo,hi);vec2 g;
		 for(int k=0;k<6;k++){vec3 p=o+t*d;float h=wave(p.xz,cfg,cam.waters[j+4].w,g);float f=p.y-h;float df=d.y-dot(g,d.xz);if(abs(df)<.00001)break;t=clamp(t-f/df,lo,hi);}
		 vec3 p=o+t*d;float h=wave(p.xz,cfg,cam.waters[j+4].w,g);
		 if(t<=.0005||t>=maxt||any(greaterThan(abs(p.xz),cfg.xy))||abs(p.y-h)>.005+cfg.z*.035)return false;
		 n=normalize(transpose(invM)*vec3(-g.x,1.,-g.y));if(dot(n,rd)>0.)n=-n;return true;
		}
		void main(){
		 uvec2 px=gl_LaunchIDEXT.xy,dims=gl_LaunchSizeEXT.xy;uint i=px.y*dims.x+px.x;
		 uint frame=uint(cam.limits.x), rng=uhash(i+2593u+frame*8581u);
		 vec2 uv=(vec2(px)+.5)/vec2(dims);
		 vec3 o=world(uv,1.0),farP=world(uv,.00001),d=normalize(farP-o);
		 float depth=-1.,eps=.0005, far_t=distance(farP,o);vec2 slope=vec2(0);int primary=-1;bool first_reflect=false;vec3 sum=vec3(0),wt=vec3(1);
		 for(int b=0;b<3;b++){
		  info=vec4(-1.);traceRayEXT(scene,gl_RayFlagsOpaqueEXT,255,0,0,0,o,eps,d,far_t,0);
		  int id=int(info.x);
		  if(b==0 && cam.ground.w>.5){
		   float t=id<0?far_t:info.y;int best=-1;vec3 wn=vec3(0,1,0);
		   for(int wi=0;wi<int(cam.sky.w);wi++){float candidate;vec3 cn;if(surface(o,d,wi,t,candidate,cn)){t=candidate;wn=cn;best=wi;}}
		   if(best>=0){
		    vec3 hit=o+t*d;vec4 clip=cam.pv*vec4(hit,1.);depth=clip.z/clip.w;primary=1000000+best;
		    vec4 plane=transpose(cam.inv)*vec4(wn,-dot(wn,hit));if(abs(plane.z)>1e-8)slope=-2.*plane.xy/(plane.z*vec2(dims));
		    float strength=cam.waters[best*6+5].x;
		    float fresnel=strength*(.60+.40*pow(1.-clamp(dot(-d,wn),0.,1.),5.));
		    sum=cam.waters[best*6+4].rgb*(1.-fresnel);wt=vec3(fresnel);
		    d=reflect(d,wn);o=hit+wn*eps;far_t=cam.limits.y;first_reflect=true;continue;
		   }
		  }
		  if(id<0){
		   if(b>0)sum+=wt*mix(cam.ground.rgb,cam.sky.rgb,clamp(.5+d.y*.5,0.,1.));break;
		  }
		  if(b==0 && ((cam.limits.z>.5 && face.albedo[id].a<.5)||(cam.ground.w<.5 && face.albedo[id].a>.5)))break;
		  vec3 hit=o+d*info.y;
		  vec3 gn=geom.normal[id*8].xyz;
		  if(b==0){
		   vec4 p=cam.pv*vec4(hit,1.);depth=p.z/p.w;primary=id;
		   // Plane depth in NDC is affine in screen XY (also for perspective).
		   // Inverse transpose takes the exact world-space triangle plane into clip space.
		   vec4 plane=transpose(cam.inv)*vec4(gn,-dot(gn,hit));
		   if(abs(plane.z)>1e-8)slope=-2.*plane.xy/(plane.z*vec2(dims));
		  }
		  vec3 n=geom.normal[id*8+1].xyz*(1.-info.z-info.w)+geom.normal[id*8+2].xyz*info.z+geom.normal[id*8+3].xyz*info.w;
		  n=dot(n,n)>1e-10?normalize(n):gn;
		  if(dot(gn,d)>0.)gn=-gn;if(dot(n,gn)<0.)n=-n;
		  o=hit+gn*eps;far_t=cam.limits.y;
		  vec3 base=pigment(id,info.zw);sum+=wt*geom.normal[id*8+6].rgb;
		  vec2 material=geom.normal[id*8+7].rg;
		  if(face.albedo[id].a>.5){if(b==0)first_reflect=true;d=reflect(d,n);}else if(material.y>.001 && draw(rng)<material.y){
		   wt*=base;vec3 spec=reflect(d,n);d=normalize(mix(spec,cosine_dir(n,rng),material.x*material.x));
		  }else{
		   wt*=base;
		   // Explicit ambient color in the scene is a non-shadowing fill in Forward+.
		   // Apply once on each path, including a mirror's first diffuse reflection.
		   if(b==0 || (b==1 && first_reflect))sum+=wt*cam.ambient.rgb;
		   float ndl=max(dot(n,cam.sun.xyz),0.);
		   if(ndl>.00001&&cam.sun.w>0.){
		    info=vec4(-1.);traceRayEXT(scene,gl_RayFlagsOpaqueEXT|gl_RayFlagsTerminateOnFirstHitEXT,255,0,0,0,o,eps,cam.sun.xyz,far_t,0);
		    if(info.x<0.)sum+=wt*ndl*cam.sun.w*cam.sunColor.rgb;
		   }
		   for(int li=0;li<int(cam.limits.w);li++){
		    vec4 lp=cam.lamps[li*3],lc=cam.lamps[li*3+1],axis=cam.lamps[li*3+2];vec3 to=lp.xyz-hit;float r=length(to);if(r>=lp.w||r<.001)continue;vec3 L=to/r;float nl=max(dot(n,L),0.);if(nl<=0.)continue;
		    float cone=axis.w < -1.?1.:smoothstep(axis.w,min(1.,axis.w+.1),dot(-L,axis.xyz));if(cone<=0.)continue;
		    info=vec4(-1.);traceRayEXT(scene,gl_RayFlagsOpaqueEXT|gl_RayFlagsTerminateOnFirstHitEXT,255,0,0,0,o,eps,L,max(eps,r-eps),0);
		    if(info.x<0.){float fade=max(0.,1.-pow(r/lp.w,4.));sum+=wt*lc.rgb*nl*cone*fade*fade/max(.0625,pow(r,clamp(lc.w,0.,4.)));}
		   }
		   d=cosine_dir(n,rng);
		  }
		 }
		 vec3 old=frame==0u?vec3(0):hist.value[i*2u].rgb;
		 hist.value[i*2u]=vec4((primary>=1000000 ? sum : mix(old,sum,1./float(min(frame+1u,1024u)))),depth);
		 hist.value[i*2u+1u]=vec4(slope,float(primary+1),0.);
		}
		"""
		const MISS := HDR+"layout(location=0) rayPayloadInEXT vec4 info;void main(){info=vec4(-1.);}"
		const HIT := HDR+"layout(location=0) rayPayloadInEXT vec4 info;hitAttributeEXT vec2 bary;void main(){info=vec4(float(gl_PrimitiveID),gl_HitTEXT,bary);}"
		const COMPOSE := """#version 450
		layout(local_size_x=8,local_size_y=8) in;
		layout(set=0,binding=0,rgba16f) uniform image2D hdr;
		layout(set=0,binding=1,std430) readonly buffer Acc { vec4 value[]; } hist;
		layout(set=0,binding=2) uniform sampler2D depth;
		layout(set=0,binding=3,std430) readonly buffer Faces { vec4 albedo[]; } face;
		layout(set=0,binding=4,std430) readonly buffer Frames { vec4 normal[]; } geom;
		layout(push_constant,std430) uniform Dims{ivec2 src;ivec2 dst;ivec4 seq;} sz;
		void main(){
		 ivec2 px=ivec2(gl_GlobalInvocationID.xy);if(any(greaterThanEqual(px,sz.dst)))return;
		 vec2 pos=(vec2(px)+.5)*vec2(sz.src)/vec2(sz.dst)-.5;
		 ivec2 middle=clamp(ivec2(floor(pos+.5)),ivec2(0),sz.src-1);
		 float z=texelFetch(depth,px,0).r;if(z<=0.)return;
		 int ref=2*(middle.y*sz.src.x+middle.x);
		 int orig=int(hist.value[ref+1].z)-1;
		 vec3 total=vec3(0);float wsum=0.;
		 for(int y=-1;y<=1;y++){for(int x=-1;x<=1;x++){
		  ivec2 q=middle+ivec2(x,y);if(any(lessThan(q,ivec2(0)))||any(greaterThanEqual(q,sz.src)))continue;
		  int i=2*(q.y*sz.src.x+q.x);vec4 a=hist.value[i],g=hist.value[i+1];int id=int(g.z)-1;if(id<0||a.a<=0.)continue;
		  vec2 delta=pos-vec2(q);float est=a.a+dot(g.xy,delta);
		  if(abs(est-z)>max(.000002,(id>=1000000?.014:.003)*z))continue; // do not paint nearer unregistered raster geometry
		  if(orig>=0 && orig!=id && (orig>=1000000 || id>=1000000))continue;
		  if(orig>=0 && orig!=id && (distance(face.albedo[orig],face.albedo[id])>.035||abs(dot(geom.normal[orig*8].xyz,geom.normal[id*8].xyz))<.96))continue;
		  float noise=clamp(1.-float(sz.seq.x)/24.,0.,1.);float w=exp(-dot(delta,delta)*mix(2.8,1.1,noise));
		  total+=a.rgb*w;wsum+=w;
		 }}
		 if(wsum<.0001)return;vec4 old=imageLoad(hdr,px);
		 // A bounded 4-frame warm start at every reset avoids a black, sparkling first frame.
		 float gain=clamp((float(sz.seq.x)+1.)*.25,0.,1.);
		 imageStore(hdr,px,vec4(mix(old.rgb,total/wsum,gain),old.a));
		}"""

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

var mode:int=0 # 0 project, 1 disabled, 2 explicit Vulkan (guard still applies).
var max_side:int=480
var surface_reflections:=true
var auto_use_probes:=false
var global_scope:=0 # legacy selected, full scene, mirrors only
var _meshes:Dictionary={}
var _lights:Dictionary={}
var _tracking:=false
var _seen:=0
var _water_count:=0
var _mirrors:=0
var _fallback:Dictionary={}
var _fallback_update:=0.
var _probe_signature:int=0
var _skipped_instances:=0
var _camera:Camera3D
var _pending_camera:Camera3D
var _effect:CompositorEffect
var _prior:Compositor
var _composite:Compositor
var _reason:="waiting_for_camera"
var _sig:Array=[]
var _vertices:=PackedFloat32Array()
var _colors:=PackedFloat32Array()
var _normals:=PackedFloat32Array()
var _texels:=PackedByteArray()
var _image_cache:Dictionary={}
var _observed:Dictionary={}
var _change_epoch:=0
var _tex_ids:Dictionary={}
var _generation:=0
var _skipped:=0
var _overflow:=false

func get_status()->Dictionary:
	if not _effect or not _reason.is_empty():
		return {"backend":"raster_probe_reflections" if not _fallback.is_empty() else "raster","reason":_reason,"camera_color_composed":false,"scene_meshes":_meshes.size(),"probes":_fallback.size(),"mirrors":_mirrors,"skipped_surfaces":_skipped}
	var r:Dictionary=_effect.status()
	r["skipped_surfaces"]=_skipped;r["skipped_instances"]=_skipped_instances;r["scene_meshes"]=_seen;r["mirrors"]=_mirrors;r["scope"]=global_scope;r["local_lights_budget"]=8;r["water_surfaces"]=_water_count;r["surface_reflections"]="traced" if surface_reflections and not auto_use_probes else ("raster_probe" if not _fallback.is_empty() else "raster")
	return r
func _detach()->void:
	if is_instance_valid(_pending_camera) and _pending_camera.get_meta("_cage_requested_path",0)==get_instance_id():
		_pending_camera.remove_meta("_cage_requested_path")
	_pending_camera=null
	if is_instance_valid(_camera):
		if _camera.compositor==_composite:_camera.compositor=_prior
		if _camera.get_meta("_cage_path_controller",0)==get_instance_id():_camera.remove_meta("_cage_path_controller")
	if _effect:_effect.dispose()
	_effect=null;_camera=null;_prior=null;_composite=null;_sig=[]

func _exit_tree()->void:
	_clear_fallback()
	_detach()

func _is_mirror(n:Node)->bool:
	if n.is_class("CageWaterSurface3D"):return true
	if n.has_meta("cage_mirror"):return bool(n.get_meta("cage_mirror"))
	var named:=String(n.name).to_lower()
	return named=="mirror" or named.begins_with("mirror_") or named.begins_with("mirror.") or (named.begins_with("mirror") and named.trim_prefix("mirror").is_valid_int()) or n.is_in_group("cage_path_mirror")

func _invalidated(id:int)->void:
	_image_cache.erase(id);_change_epoch+=1
func _observe(res:Resource)->void:
	if not res:return
	var id:=res.get_instance_id()
	if _observed.has(id):return
	if _observed.size()>=2048:
		for key in _observed.keys():
			if not is_instance_id_valid(key):_observed.erase(key)
	if _observed.size()>=2048:return
	_observed[id]=true;res.changed.connect(_invalidated.bind(id))
func _track(n:Node)->void:
	if n is MeshInstance3D:_meshes[n.get_instance_id()]=true
	elif n is Light3D:_lights[n.get_instance_id()]=true
func _untrack(n:Node)->void:
	var i:=n.get_instance_id()
	_meshes.erase(i);_lights.erase(i)
	if _fallback.has(i):_release_fallback(i)
func _start_tracking()->void:
	if _tracking:return
	_tracking=true
	get_tree().node_added.connect(_track);get_tree().node_removed.connect(_untrack)
	for n in get_tree().root.find_children("*","MeshInstance3D",true,false):_track(n)
	for n in get_tree().root.find_children("*","Light3D",true,false):_track(n)
func _objects(index:Dictionary)->Array:
	var list:Array=[]
	for i in index:
		var obj:=instance_from_id(i)
		if is_instance_valid(obj):list.append(obj)
	return list
func _release_fallback(i:int)->void:
	var rec:Dictionary=_fallback[i];_fallback.erase(i)
	var obj:=instance_from_id(i) as MeshInstance3D
	if obj and obj.material_override==rec.mat:obj.material_override=rec.old
	var probe:=instance_from_id(rec.id) as ReflectionProbe
	if probe and not probe.is_queued_for_deletion():probe.queue_free()
func _clear_fallback()->void:
	for i in _fallback.keys():_release_fallback(i)
func _probe_fallback(camera:Camera3D,dt:float)->void:
	if not surface_reflections:
		_clear_fallback();return
	if not global_scope or not RenderingServer.get_rendering_device():return
	_fallback_update-=dt
	if _fallback_update>0.:return
	_fallback_update=.4
	var stamp:Array=[_change_epoch]
	for n in _objects(_meshes):
		var me:=n as MeshInstance3D
		if me and me.mesh and me.get_world_3d()==camera.get_world_3d():
			_observe(me.mesh)
			for si in me.mesh.get_surface_count():
				var material:=me.get_active_material(si);_observe(material)
				if material is BaseMaterial3D:_observe(material.albedo_texture)
				stamp.append(material.get_instance_id() if material else 0)
			stamp.append_array([me.get_instance_id(),me.global_transform,me.is_visible_in_tree(),me.mesh.get_rid()])
	for n in _objects(_lights):
		var l:=n as Light3D
		if l and l.get_world_3d()==camera.get_world_3d():stamp.append_array([l.get_instance_id(),l.global_transform,l.light_energy,l.light_color,l.is_visible_in_tree()])
	var h:=hash(stamp);var dirty:bool=h!=_probe_signature;_probe_signature=h
	var keep:Dictionary={};_mirrors=0
	for n in _objects(_meshes):
		var m:=n as MeshInstance3D
		if not m or not m.mesh or not _is_mirror(m) or not m.is_visible_in_tree() or m.get_world_3d()!=camera.get_world_3d():continue
		_mirrors+=1
		if keep.size()>=4:continue
		var id:=m.get_instance_id();keep[id]=true
		if _fallback.has(id):continue
		var probe:=ReflectionProbe.new();probe.name="CAGEReflectionProbe";probe.size=(m.global_transform*m.get_aabb()).size.abs()+Vector3.ONE*1.5;probe.max_distance=40.;probe.box_projection=false;probe.blend_distance=.12
		var prior:=m.material_override
		var mat:Material=prior
		if not m.is_class("CageWaterSurface3D"):
			var polished:=StandardMaterial3D.new();polished.albedo_color=Color(.95,.96,.98);polished.metallic=1.;polished.roughness=.045;mat=polished;m.material_override=mat
		m.add_child(probe,false,Node.INTERNAL_MODE_BACK)
		probe.top_level=true;probe.global_position=m.to_global(m.get_aabb().get_center())+(m.global_transform.basis.y if m.is_class("CageWaterSurface3D") else m.global_transform.basis.z).normalized()*.15
		_fallback[id]={"id":probe.get_instance_id(),"mat":mat,"old":prior}
	for id in _fallback.keys():
		if not keep.has(id):_release_fallback(id)
		else:
			var obj:=instance_from_id(id) as MeshInstance3D;var probe:=instance_from_id(_fallback[id].id) as ReflectionProbe
			if obj and probe:
				var pos:=obj.to_global(obj.get_aabb().get_center())+(obj.global_transform.basis.y if obj.is_class("CageWaterSurface3D") else obj.global_transform.basis.z).normalized()*.15
				if pos.distance_squared_to(probe.global_position)>.0025:probe.global_position=pos
				if dirty:probe.update_mode=ReflectionProbe.UPDATE_ONCE


var _status_layer:CanvasLayer
var _status_label:Label
var _status_back:PanelContainer
var _status_timer:=0.
func _update_badge(dt:float)->void:
	if not global_scope:return
	_status_timer-=dt
	if _status_timer>0.:return
	_status_timer=.25
	var show:bool=OS.has_feature("editor") and ProjectSettings.get_setting("rendering/cage/studio/play_status",true)
	if not show:
		if _status_layer:_status_layer.visible=false
		return
	if not _status_layer:
		_status_layer=CanvasLayer.new();_status_layer.layer=110;add_child(_status_layer,false,Node.INTERNAL_MODE_BACK)
		_status_back=PanelContainer.new();_status_layer.add_child(_status_back);_status_back.mouse_filter=Control.MOUSE_FILTER_IGNORE
		var sty:=StyleBoxFlat.new();sty.bg_color=Color(.038,.055,.073,.93);sty.set_corner_radius_all(7)
		sty.content_margin_left=12.;sty.content_margin_right=12.;sty.content_margin_top=5.;sty.content_margin_bottom=5.
		sty.border_width_left=3;sty.border_color=Color(.25,.78,.70);_status_back.add_theme_stylebox_override("panel",sty)
		_status_back.position=Vector2(12,12);_status_label=Label.new();_status_label.add_theme_font_size_override("font_size",14)
		_status_back.add_child(_status_label)
	_status_layer.visible=true
	var ru:=TranslationServer.get_locale().begins_with("ru")
	var s:=get_status();var backend:String=s.get("backend","raster");var why:String=s.get("reason","")
	var b:=""
	if s.get("camera_color_composed",false):
		b=("Зеркала" if ru else "Mirrors") if global_scope==2 else ("Трассировка сцены" if ru else "Scene path tracing")
		b+="  ·  Vulkan RT";b+=(" (программный)" if ru else " (software)") if backend.begins_with("software") else ""
		b+="  ·  %d spp"%int(s.get("samples_weight",0))
	else:
		b=("Растр + отражения проб" if ru else "Raster + probe reflections") if backend=="raster_probe_reflections" else ("Растр" if ru else "Raster")
		match why:
			"physical_gpu_not_reported":b+=("  ·  программный/неопознанный адаптер" if ru else "  ·  software or unrecognized adapter")
			"no_vulkan_rt_pipeline":b+=("  ·  драйвер не предоставляет Vulkan RT" if ru else "  ·  driver has no Vulkan RT")
			"forward_plus_vulkan_required":b+=("  ·  нужен Forward+ / Vulkan" if ru else "  ·  requires Forward+ / Vulkan")
			"no_geometry_selected","no_supported_triangles":b+=("  ·  нет подходящих поверхностей" if ru else "  ·  no supported surfaces")
			"waiting_for_camera":b+=("  ·  добавь Camera3D" if ru else "  ·  add a Camera3D")
			"disabled":b+=("  ·  трассировка выключена" if ru else "  ·  tracing switched off")
			"one_path_view_per_camera":b+=("  ·  камера занята локальной трассировкой" if ru else "  ·  a local path pass owns the camera")
			_:b+=("  ·  "+why) if not why.is_empty() else ""
	var kept:int=s.get("skipped_surfaces",0)+s.get("skipped_instances",0)
	if kept>0:b+=("  ·  растр: %d" if ru else "  ·  raster fallback: %d")%kept
	_status_label.text=b

func _process(_delta:float)->void:
	_update_badge(_delta)
	var requested:bool=mode==2 or (mode==0 and ProjectSettings.get_setting("rendering/cage/path_view/enabled",false))
	if not requested:
		if _effect or is_instance_valid(_pending_camera):_detach()
		_reason="disabled";return
	var camera:=get_viewport().get_camera_3d()
	if not camera:
		if _effect or is_instance_valid(_pending_camera):_detach()
		_reason="waiting_for_camera";return
	if (_effect and _camera!=camera) or (is_instance_valid(_pending_camera) and _pending_camera!=camera):_detach()
	if global_scope:_start_tracking()
	var rd:=RenderingServer.get_rendering_device()
	if not rd or RenderingServer.get_current_rendering_method()!="forward_plus" or RenderingServer.get_current_rendering_driver_name()!="vulkan":
		_probe_fallback(camera,_delta);_reason="forward_plus_vulkan_required";return
	var adapter:=RenderingServer.get_video_adapter_type()
	var soft:=adapter==RenderingDevice.DEVICE_TYPE_CPU
	var gpu:=adapter in [RenderingDevice.DEVICE_TYPE_DISCRETE_GPU,RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU]
	if not gpu and not (soft and "--allow-software-lab" in OS.get_cmdline_user_args()):
		_probe_fallback(camera,_delta);_reason="physical_gpu_not_reported";return
	if not rd.has_feature(RenderingDevice.SUPPORTS_RAYTRACING_PIPELINE) or not rd.has_feature(RenderingDevice.SUPPORTS_BUFFER_DEVICE_ADDRESS):
		_probe_fallback(camera,_delta);_reason="no_vulkan_rt_pipeline";return
	if auto_use_probes and global_scope==2:
		if _effect:_detach()
		_probe_fallback(camera,_delta);_reason="auto_frame_budget";return
	if auto_use_probes:_probe_fallback(camera,_delta)
	elif not _fallback.is_empty():_clear_fallback()
	if not _effect:
		var owner_id:int=camera.get_meta("_cage_path_controller",0)
		if owner_id!=0 and owner_id!=get_instance_id() and is_instance_id_valid(owner_id):
			_reason="one_path_view_per_camera";return
		var pending:int=camera.get_meta("_cage_requested_path",0)
		if pending!=0 and pending!=get_instance_id() and is_instance_id_valid(pending):
			_reason="one_path_view_per_camera";return
		_pending_camera=camera
		camera.set_meta("_cage_requested_path",get_instance_id())
		if camera.has_meta("_cage_native_planar_receiver"):
			_reason="switching_from_hybrid_plane";return
		_camera=camera
		_prior=_camera.compositor
		_composite=Compositor.new()
		var fx:Array[CompositorEffect]=[]
		if _prior:
			fx.assign(_prior.compositor_effects)
		else:
			for n in get_tree().get_nodes_in_group("cage_path_environment"):
				if n is WorldEnvironment and n.get_viewport().find_world_3d()==camera.get_world_3d() and n.compositor:
					fx.assign(n.compositor.compositor_effects);break
			if fx.is_empty():
				for n in get_tree().root.find_children("*","WorldEnvironment",true,false):
					if n is WorldEnvironment and n.get_viewport().find_world_3d()==camera.get_world_3d() and n.compositor:
						fx.assign(n.compositor.compositor_effects);break
		_effect=Effect.new();fx.append(_effect);_composite.compositor_effects=fx;_camera.compositor=_composite
		_camera.set_meta("_cage_path_controller",get_instance_id())
	var selected:Array[MeshInstance3D]=[]
	var sig:Array=[_change_epoch]
	_seen=0;_mirrors=0;_skipped_instances=0;_water_count=0
	var water:=PackedFloat32Array()
	var scene_meshes:Array=_objects(_meshes) if global_scope else get_tree().get_nodes_in_group("cage_path_geometry")
	for n in scene_meshes:
		if not n is MeshInstance3D or not n.is_visible_in_tree() or n.get_world_3d()!=camera.get_world_3d() or not (n.layers&camera.cull_mask) or not n.mesh:continue
		_seen+=1
		if _is_mirror(n):_mirrors+=1
		if n.is_class("CageWaterSurface3D"):
			if _water_count>=4 or absf(n.global_transform.basis.determinant())<.0000001:_skipped_instances+=1;continue
			var wtx:Transform3D=n.global_transform.affine_inverse()
			var bs:Basis=wtx.basis
			for r in 3:
				water.append_array(PackedFloat32Array([bs.x[r],bs.y[r],bs.z[r],wtx.origin[r]]))
			var sz:Vector2=n.get_surface_size();var tint:Color=n.get_water_color().srgb_to_linear()
			water.append_array(PackedFloat32Array([sz.x*.5,sz.y*.5,n.get_wave_amplitude(),n.get_wave_length(),tint.r,tint.g,tint.b,n.get_wave_time(),n.get_reflection_strength(),0,0,0]))
			_water_count+=1;continue
		if selected.size()>=256:
			if global_scope:_skipped_instances+=1;continue
			_effect.commit({"on":false});_reason="geometry_limit";return
		selected.append(n)
		_observe(n.mesh)
		sig.append_array([n.get_instance_id(),n.global_transform,n.mesh.get_rid(),n.skin!=null,n.material_overlay!=null,n.transparency,_is_mirror(n)])
		for j in n.mesh.get_surface_count():
			var m:Material=n.get_active_material(j)
			_observe(m)
			if m is BaseMaterial3D:_observe(m.albedo_texture)
			sig.append(m.get_instance_id() if m else 0)
			if m is BaseMaterial3D:sig.append_array([m.albedo_color,m.transparency,m.albedo_texture,m.next_pass,m.metallic,m.roughness,m.uv1_scale,m.uv1_offset,m.texture_repeat,m.emission_enabled,m.emission,m.emission_energy_multiplier,m.emission_texture,m.normal_enabled])
	_reason=""
	if sig!=_sig:
		_sig=sig;_snapshot(selected);_generation+=1
	if _vertices.is_empty() and _water_count>0:
		# A water-only scene still needs a nonempty native Vulkan TLAS for reflected rays.
		_vertices=PackedFloat32Array([1e7,1e7,1e7,1e7+2,1e7,1e7,1e7,1e7+2,1e7]);_colors=PackedFloat32Array([0,0,0,0]);_normals.resize(32);_generation+=1
	if _vertices.is_empty():
		_reason="geometry_limit" if _overflow else ("no_geometry_selected" if selected.is_empty() else "no_supported_triangles")
		_effect.commit({"on":false});return
	var sky:=Color(.42,.62,.92);var ground:=Color(.13,.13,.15);var ambient:=Color(0,0,0)
	var env:Environment=camera.environment if camera.environment else camera.get_world_3d().environment
	if env:
		if env.background_mode==Environment.BG_COLOR:
			var bg:=env.background_color.srgb_to_linear()*env.background_energy_multiplier
			sky=bg;ground=bg
		if env.ambient_light_source==Environment.AMBIENT_SOURCE_COLOR:
			ambient=env.ambient_light_color.srgb_to_linear()*env.ambient_light_energy
	var sun:=Vector3.UP;var sc:=Color.WHITE;var power:=0.;var locals:=PackedFloat32Array()
	var scene_lights:Array=_objects(_lights) if global_scope else get_tree().get_nodes_in_group("cage_path_sun")
	for light in scene_lights:
		if light is DirectionalLight3D and light.get_world_3d()==camera.get_world_3d() and light.is_visible_in_tree():
			if power==0.:sun=light.global_transform.basis.z.normalized();sc=light.light_color.srgb_to_linear();power=maxf(0,light.light_energy)
		elif (light is OmniLight3D or light is SpotLight3D) and light.get_world_3d()==camera.get_world_3d() and light.is_visible_in_tree() and locals.size()<8*12:
			var lp:Vector3=light.global_position;var lc:Color=light.light_color.srgb_to_linear()*maxf(0,light.light_energy)
			var radius:float=light.omni_range if light is OmniLight3D else light.spot_range
			var att:float=light.omni_attenuation if light is OmniLight3D else light.spot_attenuation
			var dir:Vector3=-light.global_transform.basis.z.normalized()
			var cone:float=cos(deg_to_rad(light.spot_angle)) if light is SpotLight3D else -2.
			locals.append_array(PackedFloat32Array([lp.x,lp.y,lp.z,radius,lc.r,lc.g,lc.b,att,dir.x,dir.y,dir.z,cone]))
	_effect.commit({"on":true,"mirrors_only":global_scope==2,"mirror_on":surface_reflections and not auto_use_probes,"gen":_generation,"vertices":_vertices,"colors":_colors,"normals":_normals,"texels":_texels,"local_lights":locals,"water":water,"sun":sun,"sun_color":sc,"sun_energy":power,"sky":sky,"ground":ground,"ambient":ambient,"max_side":clampi(max_side,64,2048),"far_z":camera.far,"software":soft})

# Bounded atlas: never read a runtime ViewportTexture or GPU-only procedural texture;
# standard imported albedo images and ImageTexture are cached, up to 16 x 128x128 per capture.
func _atlas_index(t:Texture2D)->int:
	if not t:return -1
	var id:=t.get_instance_id()
	if _tex_ids.has(id):return _tex_ids[id]
	if _tex_ids.size()>=16 or (not t is CompressedTexture2D and not t is ImageTexture):return -2
	if not _image_cache.has(id):
		var im:=t.get_image()
		if not im or im.is_empty():return -2
		if im.is_compressed() and im.decompress()!=OK:return -2
		im.convert(Image.FORMAT_RGBA8);im.resize(128,128,Image.INTERPOLATE_BILINEAR)
		if _image_cache.size()>=32:_image_cache.clear()
		_image_cache[id]=im.get_data()
	var index:=_tex_ids.size();_tex_ids[id]=index;_texels.append_array(_image_cache[id]);return index

func _snapshot(selected:Array[MeshInstance3D])->void:
	_vertices=PackedFloat32Array();_colors=PackedFloat32Array();_normals=PackedFloat32Array();_skipped=0;_overflow=false;_texels=PackedByteArray();_tex_ids.clear()
	for n in selected:
		var mesh:=n.mesh
		if n.skin or n.material_overlay or n.transparency!=0 or (mesh is ArrayMesh and mesh.get_blend_shape_count()>0):
			_skipped+=mesh.get_surface_count();continue
		for s in mesh.get_surface_count():
			var mat:Material=n.get_active_material(s)
			if mat and (not mat is BaseMaterial3D or mat.normal_enabled or mat.emission_texture or mat.transparency!=BaseMaterial3D.TRANSPARENCY_DISABLED or mat.next_pass):
				_skipped+=1;continue
			if mesh is ArrayMesh and mesh.surface_get_primitive_type(s)!=Mesh.PRIMITIVE_TRIANGLES:
				_skipped+=1;continue
			if not (mesh is ArrayMesh or mesh is PrimitiveMesh):
				_skipped+=1;continue
			var a:=mesh.surface_get_arrays(s)
			if a.size()!=Mesh.ARRAY_MAX:continue
			var vv:PackedVector3Array=a[Mesh.ARRAY_VERTEX];var ii:PackedInt32Array=a[Mesh.ARRAY_INDEX]
			var count:=vv.size() if ii.is_empty() else ii.size()
			if global_scope and int(_vertices.size()/3.0)+count>393216:
				_skipped+=1;continue
			if count%3!=0 or (not global_scope and int(_vertices.size()/3.0)+count>98304):
				_vertices.clear();_colors.clear();_normals.clear();_skipped+=1;_overflow=true;return
			var idx:=_atlas_index(mat.albedo_texture) if mat else -1
			if idx < -1:_skipped+=1;continue
			var uv:PackedVector2Array=a[Mesh.ARRAY_TEX_UV] if a[Mesh.ARRAY_TEX_UV]!=null else PackedVector2Array()
			if idx>=0 and uv.size()!=vv.size():_skipped+=1;continue
			var uv_scale:=Vector2(mat.uv1_scale.x,mat.uv1_scale.y) if mat else Vector2.ONE
			var uv_off:=Vector2(mat.uv1_offset.x,mat.uv1_offset.y) if mat else Vector2.ZERO
			var emit:Color=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier if mat and mat.emission_enabled else Color.BLACK
			var alb:Color=mat.albedo_color.srgb_to_linear() if mat else Color(.36,.36,.36)
			var mir:bool=_is_mirror(n) or (not global_scope and mat is BaseMaterial3D and mat.metallic>=.90 and mat.roughness<=.15)
			var vn:PackedVector3Array=a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
			if absf(n.global_transform.basis.determinant())<.00000001:continue
			var normal_xform:=n.global_transform.basis.inverse().transposed()
			for face in range(0,count,3):
				var i0:=face if ii.is_empty() else ii[face];var i1:=face+1 if ii.is_empty() else ii[face+1];var i2:=face+2 if ii.is_empty() else ii[face+2]
				if mini(i0,mini(i1,i2))<0 or maxi(i0,maxi(i1,i2))>=vv.size():continue
				var x:=n.global_transform*vv[i0];var y:=n.global_transform*vv[i1];var z:=n.global_transform*vv[i2]
				var normal:Vector3=(y-x).cross(z-x).normalized()
				if not x.is_finite() or not y.is_finite() or not z.is_finite() or normal.is_zero_approx():continue
				_vertices.append_array(PackedFloat32Array([x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z]))
				_colors.append_array(PackedFloat32Array([alb.r,alb.g,alb.b,1.0 if mir else 0.0]))
				_normals.append_array(PackedFloat32Array([normal.x,normal.y,normal.z,0]))
				for vi in [i0,i1,i2]:
					var per:Vector3=(normal_xform*vn[vi]).normalized() if vn.size()==vv.size() else normal
					if not per.is_finite() or per.is_zero_approx():per=normal
					_normals.append_array(PackedFloat32Array([per.x,per.y,per.z,0]))

				var u0:Vector2=uv[i0]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u1:Vector2=uv[i1]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u2:Vector2=uv[i2]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				_normals.append_array(PackedFloat32Array([u0.x,u0.y,u1.x,u1.y,u2.x,u2.y,idx,1 if not mat or mat.texture_repeat else 0,emit.r,emit.g,emit.b,0,mat.roughness if mat else 1.,mat.metallic if mat else 0.,0,0]))
)cage";
