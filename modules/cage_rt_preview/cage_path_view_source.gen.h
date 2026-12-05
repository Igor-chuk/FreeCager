#pragma once
static constexpr char CAGE_PATH_VIEW_SOURCE[] = R"cage(extends Node
## Opt-in experimental camera pass. Project default is OFF. Rendering never falls back to CPU path tracing.
class Effect extends CompositorEffect:
	# Actual camera color path composition on main rendering device. No GPU readback or CPU frame tracing.
	class S extends RefCounted:

		const HDR := "#version 460\n#extension GL_EXT_ray_tracing : require\n"
		const SURFACE_HISTORY := """
		// One sample, 48 bytes: primary depth/plane/identity/normal, current direct + raw
		// accumulated indirect with confidence, and reflected target identity/distance.
		struct PixelSample { uvec4 position; uvec4 lighting; uvec4 target; };
		const uint WATER_SURFACE = 1000000u;
		vec2 sign_nonzero(vec2 v) { return mix(vec2(-1.),vec2(1.),greaterThanEqual(v,vec2(0.))); }
		uint encode_normal(vec3 n) {
		 vec2 uv=n.xy/max(abs(n.x)+abs(n.y)+abs(n.z),1e-8);
		 if(n.z<0.)uv=(1.-abs(uv.yx))*sign_nonzero(uv);
		 return packSnorm2x16(uv);
		}
		vec3 decode_normal(uint p) {
		 vec2 u=unpackSnorm2x16(p);vec3 n=vec3(u,1.-abs(u.x)-abs(u.y));
		 n.xy-=sign_nonzero(n.xy)*max(-n.z,0.);
		 return normalize(n);
		}
		vec3 direct_color(PixelSample p) { return vec3(unpackHalf2x16(p.lighting.x),unpackHalf2x16(p.lighting.y).x); }
		vec3 indirect_color(PixelSample p) { return vec3(unpackHalf2x16(p.lighting.z),unpackHalf2x16(p.lighting.w).x); }
		float age(PixelSample p) { return unpackHalf2x16(p.lighting.y).y; }
		float luma(vec3 x) { return max(0.,dot(x,vec3(.2126,.7152,.0722))); }
		float plane_depth(PixelSample p,vec2 to) { return uintBitsToFloat(p.position.x)+dot(unpackHalf2x16(p.position.y),to); }
		bool same_target(uvec4 a,uvec4 b,float ratio) {
		 if(a.x!=b.x || a.z!=b.z)return false;
		 if(a.z==0u || a.x==0u)return true;
		 float ta=uintBitsToFloat(a.y),tb=uintBitsToFloat(b.y);
		 return abs(ta-tb)<.08+ratio*max(ta,tb);
		}
		"""
		const CAMERA_BLOCK := """
		mat4 inv; mat4 pv; mat4 previous; mat4 view;
		vec4 limits; vec4 sun; vec4 sunColor; vec4 sky; vec4 ground; vec4 ambient; vec4 temporal;
		vec4 sun_policy;vec4 lamps[40]; vec4 waters[24];
		"""

		const EDGE_GUIDE := """
		PixelSample sample_at(ivec2 q){ return current.samples[q.y*sz.src.x+q.x]; }
		bool in_range(ivec2 q){ return all(greaterThanEqual(q,ivec2(0))) && all(lessThan(q,sz.src)); }
		bool in_view(ivec2 q){ return all(greaterThanEqual(q,ivec2(0))) && all(lessThan(q,sz.dst)); }
		vec3 raster_n_at(ivec2 px){ return normalize(texelFetch(raster_normal,px,0).xyz*2.-1.+vec3(1e-6)); }
		float matching_error(PixelSample p,vec2 delta,float z,vec3 raster_n) {
		 if(p.position.z==0u || z<=0.)return -1.;
		 bool water=p.position.z>=WATER_SURFACE;
		 float compare=plane_depth(p,delta);
		 float err=abs(compare-z)/max(.000002,(water?.013:.003)*z);
		 if(err>1.)return -1.;
		 if(sz.flags.x!=0 && !water) {
		  float align=abs(dot(mat3(cam.view)*decode_normal(p.position.w),raster_n));
		  if(align<.82)return -1.;
		  err+=(1.-align)*2.;
		 }
		 return err;
		}
		const ivec2 OFFSETS[13]=ivec2[](ivec2(0),ivec2(-1,0),ivec2(1,0),ivec2(0,-1),ivec2(0,1),
		 ivec2(-1,-1),ivec2(1,-1),ivec2(-1,1),ivec2(1,1),ivec2(-2,0),ivec2(2,0),ivec2(0,-2),ivec2(0,2));
		vec2 source_pos(ivec2 px){ return (vec2(px)+.5)*vec2(sz.src)/vec2(sz.dst)-.5; }
		bool best_anchor(vec2 pos,float z,vec3 n,out ivec2 ref_xy,out PixelSample ref){
		 ivec2 center=clamp(ivec2(floor(pos+.5)),ivec2(0),sz.src-1);
		 ref_xy=center;ref=sample_at(center);
		 if(matching_error(ref,pos-vec2(center),z,n)>=0.)return true;
		 float best=1e10;
		 for(int k=1;k<9;k++){
		  ivec2 q=center+OFFSETS[k];if(!in_range(q))continue;
		  PixelSample p=sample_at(q);vec2 delta=pos-vec2(q);float e=matching_error(p,delta,z,n);
		  float d=dot(delta,delta)+.48*e;
		  if(e>=0.&&d<best){best=d;ref=p;ref_xy=q;}
		 }
		 return best<1e9;
		}
		"""

		const RAYGEN := HDR+SURFACE_HISTORY+"""
		layout(set=0,binding=0) uniform accelerationStructureEXT scene;
		layout(set=0,binding=1,std430) readonly buffer Faces { vec4 albedo[]; } face;
		layout(set=0,binding=2,std430) readonly buffer Frames { vec4 normal[]; } geom;
		layout(set=0,binding=3,std140) uniform Camera {"""+CAMERA_BLOCK+"""} cam;
		layout(set=0,binding=4,std430) buffer Current { PixelSample samples[]; } current;
		layout(set=0,binding=5,std430) readonly buffer Atlas { uint rgba[]; } tex;
		layout(set=0,binding=6,std430) readonly buffer Previous { PixelSample samples[]; } previous;
		layout(set=0,binding=7,std140) uniform Dispatch{ivec2 src;ivec2 dst;ivec4 flags;} sz;
		layout(set=0,binding=8,std430) readonly buffer CoverageMask {uvec2 data[];} coverage_mask;
		layout(set=0,binding=9,std430) writeonly buffer EdgeCoverage {uvec4 data[];} edge;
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
		vec2 depth_gradient(vec3 n,vec3 point,vec2 dims) {
		 vec4 plane=transpose(cam.inv)*vec4(n,-dot(n,point));
		 return abs(plane.z)>1e-8 ? clamp(-2.*plane.xy/(plane.z*dims),vec2(-1.),vec2(1.)):vec2(0);
		}
		uint surface_key(int primitive) { return uint(geom.normal[primitive*8+7].z); }
		void accumulate_flux(vec3 flux,bool deterministic,inout vec3 direct,inout vec3 indirect) {
		 if(deterministic)direct+=flux;else indirect+=flux;
		}
		// Seed evolves independently of accepted/dropped history. Reprojection tracks the
		// current world hit, not the current screen pixel; a depth or surface mismatch
		// never imports old radiance into new geometry. Accumulate *indirect only*.
		void reuse_indirect(vec3 point,vec3 n,uint primary,uvec4 target,vec3 direct,inout vec3 indirect,inout float count) {
		 if(cam.temporal.x<.5 || (primary>=WATER_SURFACE && cam.temporal.w<.5))return;
		 vec4 old_clip=cam.previous*vec4(point,1.);
		 if(old_clip.w<=0.)return;
		 vec3 old_ndc=old_clip.xyz/old_clip.w;
		 if(any(greaterThan(abs(old_ndc.xy),vec2(1.))) || old_ndc.z<=0. || old_ndc.z>1.)return;
		 ivec2 dims=ivec2(gl_LaunchSizeEXT.xy);
		 vec2 p=(old_ndc.xy*.5+.5)*vec2(dims)-.5;
		 ivec2 base=ivec2(floor(p));
		 vec2 f=fract(p);
		 vec3 carry=vec3(0);float wsum=0.,previous_count=0.;
		 for(int y=0;y<2;y++)for(int x=0;x<2;x++){
		  ivec2 q=base+ivec2(x,y);
		  if(any(lessThan(q,ivec2(0)))||any(greaterThanEqual(q,dims)))continue;
		  PixelSample old=previous.samples[q.y*dims.x+q.x];
		  if(old.position.z!=primary || abs(dot(n,decode_normal(old.position.w)))<.965 || !same_target(target,old.target,.032))continue;
		  float z=plane_depth(old,p-vec2(q));
		  if(abs(z-old_ndc.z)>max(.000002,.003*old_ndc.z))continue;
		  // Guard against disocclusion close to shadows, rough reflections and fast light edges.
		  float a=luma(direct),b=luma(direct_color(old));
		  if(abs(a-b)>.025+.32*max(a,b))continue;
		  float w=(x==0?1.-f.x:f.x)*(y==0?1.-f.y:f.y);
		  carry+=w*indirect_color(old);previous_count+=w*age(old);wsum+=w;
		 }
		 if(wsum<.15)return;
		 // Confidence drops around disocclusions. Limit old data lifespan even at rest.
		 float history=min(previous_count/wsum,cam.temporal.z-1.)*smoothstep(.15,.80,wsum);
		 indirect=(indirect+history*(carry/wsum))/(1.+history);
		 count=1.+history;
		}
		float fifth(float x){float y=x*x;return y*y*x;}
		vec3 direct_brdf(vec3 base,vec2 mat,float specular,int styles,vec3 n,vec3 v,vec3 l,float light_spec) {
		 float nl=max(dot(n,l),0.),nv=max(dot(n,v),.001),rough=mat.x,metal=mat.y;
		 if(nl<=0.)return vec3(0);
		 vec3 h=normalize(v+l+n*1e-7);
		 float lh=clamp(dot(l,h),0.,1.),nh=clamp(dot(n,h),0.,1.);
		 float diffuse=nl;
		 int diffuse_model=styles&3;
		 if(diffuse_model==0){float fd=2.*lh*lh*rough-.5;diffuse*= (1.+fd*fifth(1.-nv))*(1.+fd*fifth(1.-nl));}
		 else if(diffuse_model==2)diffuse=(nl+rough)/((1.+rough)*(1.+rough));
		 else if(diffuse_model==3)diffuse=smoothstep(-rough,max(rough,.01),nl);
		 vec3 flux=base*(1.-metal)*diffuse;
		 int specular_model=(styles>>2)&3;
		 if(rough>.0001 && light_spec>0.) {
		  if(specular_model==0){
		   // Energy is already normalized by pi on upload. D is pi * the GGX NDF.
		   float a=max(rough*rough,.002),a2=a*a;
		   float t=(nh*a2-nh)*nh+1.;
		   float D=a2/(t*t);
		   float Vis=.5/max(.0001,mix(2.*nl*nv,nl+nv,a));
		   vec3 f0=mix(vec3(.16*specular*specular),base,metal);
		   float f90=clamp(dot(f0,vec3(16.5)),metal,1.);
		   vec3 F=f0+(vec3(f90)-f0)*fifth(1.-lh);
		   flux+=light_spec*nl*D*min(Vis,8192.)*F;
		  }else if(specular_model==1){
		   float mid=1.-rough;mid*=mid;
		   flux+=vec3(light_spec*mid*smoothstep(-rough,rough,dot(-reflect(l,n),v)-mid*.5));
		  }
		 }
		 return flux;
		}
		float shadow_visibility(vec3 origin,vec3 dir,float ray_length,float opacity,uint caster_mask) {
		 if(opacity<=.001 || caster_mask==0u)return 1.;
		 bool filtered=(int(cam.ambient.w)&1)!=0 || caster_mask!=1048575u;
		 uint flags=gl_RayFlagsTerminateOnFirstHitEXT|(filtered?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT);
		 info=vec4(-2.,-1.,float(caster_mask),-1.);
		 traceRayEXT(scene,flags,255,0,0,0,origin,.0005,dir,ray_length,0);
		 return info.x<0.?1.:1.-opacity;
		}

		struct Traced {
		 float depth;
		 vec2 slope;
		 uint primary;
		 vec3 first_point;
		 vec3 first_normal;
		 uvec4 target;
		 vec3 direct;
		 vec3 indirect;
		};
		Traced trace_sample(vec2 uv,vec2 dims,uint rng,bool direct_only){
		 vec3 o=world(uv,1.0),farP=world(uv,.00001),d=normalize(farP-o);
		 float depth=-1.,eps=.0005,far_t=distance(farP,o);
		 vec2 slope=vec2(0);
		 uint primary=0u;
		 vec3 first_point=vec3(0),first_normal=vec3(0,0,1);
		 uvec4 target=uvec4(0);
		 bool first_reflect=false,deterministic=true;
		 vec3 direct=vec3(0),indirect=vec3(0),wt=vec3(1);
		 for(int b=0;b<3;b++){
		  info=vec4(-1.);
		  uint visibility_flags=(int(cam.ambient.w)&2)!=0?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT;
		  traceRayEXT(scene,visibility_flags,255,0,0,0,o,eps,d,far_t,0);
		  int id=int(info.x);
		  if(b==0 && cam.ground.w>.5){
		   float t=id<0?far_t:info.y;int best=-1;vec3 wn=vec3(0,1,0);
		   for(int wi=0;wi<int(cam.sky.w);wi++){float candidate;vec3 cn;if(surface(o,d,wi,t,candidate,cn)){t=candidate;wn=cn;best=wi;}}
		   if(best>=0){
		    vec3 hit=o+t*d;vec4 clip=cam.pv*vec4(hit,1.);
		    depth=clip.z/clip.w;primary=WATER_SURFACE+uint(best);
		    slope=depth_gradient(wn,hit,vec2(dims));first_point=hit;first_normal=wn;
		    float strength=cam.waters[best*6+5].x;
		    float fresnel=strength*(.60+.40*pow(1.-clamp(dot(-d,wn),0.,1.),5.));
		    direct=cam.waters[best*6+4].rgb*(1.-fresnel);wt=vec3(fresnel);
		    d=reflect(d,wn);o=hit+wn*eps;far_t=cam.limits.y;first_reflect=true;continue;
		   }
		  }
		  if(b==1 && first_reflect)target=uvec4(id<0?0u:surface_key(id),floatBitsToUint(max(info.y,0.)),1u,0u);
		  if(id<0){
		   if(b>0)accumulate_flux(wt*mix(cam.ground.rgb,cam.sky.rgb,clamp(.5+d.y*.5,0.,1.)),deterministic,direct,indirect);
		   break;
		  }
		  bool mirror=face.albedo[id].a>.5;
		  if(b==0 && ((cam.limits.z==1. && !mirror)||(cam.ground.w<.5 && mirror)))break;
		  vec3 hit=o+d*info.y;
		  vec3 gn=geom.normal[id*8].xyz;
		  vec3 n=geom.normal[id*8+1].xyz*(1.-info.z-info.w)+geom.normal[id*8+2].xyz*info.z+geom.normal[id*8+3].xyz*info.w;
		  n=dot(n,n)>1e-10?normalize(n):gn;
		  if(dot(gn,d)>0.)gn=-gn;if(dot(n,gn)<0.)n=-n;
		  if(b==0){
		   vec4 p=cam.pv*vec4(hit,1.);depth=p.z/p.w;primary=surface_key(id);
		   slope=depth_gradient(gn,hit,vec2(dims));first_point=hit;first_normal=n;
		  }
		  o=hit+gn*eps;far_t=cam.limits.y;
		  accumulate_flux(wt*geom.normal[id*8+6].rgb*cam.sunColor.w,deterministic,direct,indirect);
		  if(mirror){if(b==0)first_reflect=true;if(cam.limits.z==2. && b>0){direct+=wt*cam.sky.rgb;break;}d=reflect(d,n);continue;}
		  vec3 base=pigment(id,info.zw);
		  vec2 material=clamp(geom.normal[id*8+7].rg,vec2(0),vec2(1));
		  float diffuse=1.-material.y;
		  // Direct light is deterministic. Use the authored light's shape, spectrum,
		  // shadow opacity and layer masks; do not make an unshadowed fill cast shadows.
		  vec3 lit=vec3(0);
		  uint receiver=uint(geom.normal[id*8].w);
		  float specular=geom.normal[id*8+2].w;
		  int styles=int(geom.normal[id*8+3].w);
		  if(b==0 || (b==1 && first_reflect))lit+=base*diffuse*cam.ambient.rgb;
		  if(dot(n,cam.sun.xyz)>.00001 && cam.sun.w!=0. && (receiver&uint(cam.sun_policy.y))!=0u){
		   float shadow=shadow_visibility(o,cam.sun.xyz,far_t,cam.sun_policy.x,uint(cam.sun_policy.z));
		   lit+=shadow*cam.sun.w*cam.sunColor.rgb*direct_brdf(base,material,specular,styles,n,-d,cam.sun.xyz,cam.sun_policy.w);
		  }
		  for(int li=0;li<int(cam.limits.w);li++){
		   vec4 lp=cam.lamps[li*5],lc=cam.lamps[li*5+1],axis=cam.lamps[li*5+2],rules=cam.lamps[li*5+3],lod=cam.lamps[li*5+4];
		   if((receiver&uint(rules.z))==0u)continue;
		   vec3 to=lp.xyz-hit;float r=length(to);if(r>=lp.w||r<.0001)continue;
		   vec3 L=to/r;if(dot(n,L)<=0.)continue;
		   float cone=1.;
		   if(axis.w>-1.){
		    float cos_ray=dot(-L,axis.xyz);if(cos_ray<=axis.w)continue;
		    float rim=max(.0001,(1.-cos_ray)/max(.000001,1.-axis.w));
		    cone=max(0.,1.-pow(rim,rules.x));
		   }
		   float fade=max(0.,1.-pow(r/lp.w,4.)), shadow_opacity=rules.y;
		   float falloff=cone*fade*fade*pow(max(r,.0001),-lc.w);
		   if(lod.w>0.){
		    float range_to_eye=abs((cam.view*vec4(lp.xyz,1.)).z);
		    falloff*=smoothstep(0.,1.,1.-(range_to_eye-lod.y)/lod.w);
		    shadow_opacity*=smoothstep(0.,1.,1.-(range_to_eye-lod.z)/lod.w);
		   }
		   if(falloff<.00001)continue;
		   float shadow=shadow_visibility(o,L,max(eps,r-eps),shadow_opacity,uint(rules.w));
		   lit+=lc.rgb*falloff*shadow*direct_brdf(base,material,specular,styles,n,-d,L,lod.x);
		  }
		  accumulate_flux(wt*lit,deterministic,direct,indirect);
		  // Scene RT = deterministic direct light with visibility rays + a single Fresnel-weighted
		  // reflection from authored PBR surfaces. Do not silently run the diffuse path tracer.
		  if(cam.limits.z==2.) {
		   if(b>0 || cam.ground.w<.5)break;
		   vec3 f0=mix(vec3(.16*specular*specular),base,material.y);
		   vec3 F=f0+(vec3(1.)-f0)*fifth(1.-clamp(dot(n,-d),0.,1.));
		   float weight=1.-material.x*material.x;
		   wt*=F*weight*weight;
		   if(max(wt.x,max(wt.y,wt.z))<.003)break;
		   first_reflect=true;d=reflect(d,n);
		   if(material.x>.04){d=normalize(mix(d,cosine_dir(n,rng),material.x*material.x));deterministic=false;}
		   continue;
		  }
		  if(b>=2 || direct_only)break;
		  wt*=base;
		  if(material.y>=.9999 || (material.y>.001 && draw(rng)<material.y)){
		   vec3 spec=reflect(d,n);
		   if(material.x<=.002){d=spec;deterministic=deterministic&&(material.y>=.9999);}
		   else{d=normalize(mix(spec,cosine_dir(n,rng),material.x*material.x));deterministic=false;}
		  }else{d=cosine_dir(n,rng);deterministic=false;}
		 }
		 return Traced(depth,slope,primary,first_point,first_normal,target,direct,indirect);
		}
		// Fixed, symmetric rotated-grid strata. All samples belong to the current
		// output pixel and frame, including when a reflection target is moving.
		const vec2 EDGE_TAPS[16]=vec2[](vec2(-.1875,-.375),vec2(.1875,.375),
		 vec2(-.375,.1875),vec2(.375,-.1875),vec2(-.4375,-.0625),vec2(.4375,.0625),
		 vec2(-.0625,.4375),vec2(.0625,-.4375),
		 vec2(-.46875,.28125),vec2(.46875,-.28125),vec2(-.28125,-.46875),vec2(.28125,.46875),
		 vec2(-.09375,-.15625),vec2(.09375,.15625),vec2(-.15625,.09375),vec2(.15625,-.09375));

		PixelSample sample_at(ivec2 q){return current.samples[q.y*sz.src.x+q.x];}
		bool in_range(ivec2 q){return all(greaterThanEqual(q,ivec2(0)))&&all(lessThan(q,sz.src));}
		bool in_view(ivec2 q){return all(greaterThanEqual(q,ivec2(0)))&&all(lessThan(q,sz.dst));}
		const ivec2 OFFSETS[9]=ivec2[](ivec2(0),ivec2(-1,0),ivec2(1,0),ivec2(0,-1),ivec2(0,1),
		 ivec2(-1,-1),ivec2(1,-1),ivec2(-1,1),ivec2(1,1));
		vec2 source_pos(ivec2 px){return (vec2(px)+.5)*vec2(sz.src)/vec2(sz.dst)-.5;}
		uint anchor_index(uvec2 tag){return (tag.x&0x7fffffffu)-1u;}
		bool depth_matches(Traced t,vec2 to,float z){
		 float d=t.depth+dot(t.slope,to);
		 return z>0. && abs(d-z)<=max(.000002,(t.primary>=WATER_SURFACE?.013:.003)*z);
		}
		bool subpixel_visibly_supported(Traced t,ivec2 px,vec2 offset,PixelSample ref,uvec2 mask){
		 if(t.primary==0u)return false;
		 if(t.primary==ref.position.z && depth_matches(t,-offset,uintBitsToFloat(mask.y)))return true;
		 if(t.primary==ref.position.z)return false;
		 // For a new primary surface, explicit neighboring raster witnesses only.
		 // Verify both the base surface identity chosen by the raster guide and the
		 // subpixel's estimated depth there; don't paint over unmatched foreground.
		 for(int k=1;k<9;k++){
		  ivec2 q=px+OFFSETS[k];if(!in_view(q))continue;
		  uvec2 near=coverage_mask.data[q.y*sz.dst.x+q.x];
		  if((near.x&0x7fffffffu)==0u || current.samples[anchor_index(near)].position.z!=t.primary)continue;
		  if(depth_matches(t,vec2(OFFSETS[k])-offset,uintBitsToFloat(near.y)))return true;
		 }
		 return false;
		}

		vec3 secondary_bounce(Traced t,ivec2 ref_xy,vec2 pos,vec3 center_gi){
		 float best=1e10;
		 vec3 gi=vec3(0.);
		 for(int k=1;k<9;k++){
		  ivec2 q=ref_xy+OFFSETS[k];if(!in_range(q))continue;
		  PixelSample p=sample_at(q);
		  if(t.primary!=p.position.z || !same_target(t.target,p.target,.075))continue;
		  if(abs(dot(decode_normal(p.position.w),t.first_normal))<.90)continue;
		  vec2 delta=vec2(q)-pos;
		  float d=dot(delta,delta);
		  if(d<best){best=d;gi=indirect_color(p);}
		 }
		 // A truly new subpixel hit has no indirect history. Do not copy the other
		 // side's radiance over it; nor let a lone noisy sample create a bright fringe.
		 float threshold=.045+2.6*luma(center_gi);
		 if(luma(gi)>threshold)gi*=threshold/max(luma(gi),1e-6);
		 return gi;
		}

		void refine_pixel(ivec2 px) {
		 int i=px.y*sz.dst.x+px.x;
		 edge.data[i]=uvec4(0);
		 uvec2 mask=coverage_mask.data[i];
		 if((mask.x&0x80000000u)==0u)return;
		 uint index=anchor_index(mask);
		 ivec2 ref_xy=ivec2(int(index)%sz.src.x,int(index)/sz.src.x);
		 PixelSample ref=current.samples[index];
		 vec2 pos=source_pos(px);
		 int count=sz.flags.z;
		 vec3 direct=vec3(0),other_indirect=vec3(0),ref_indirect=indirect_color(ref);
		 int kept=0,center_indirect=0;
		 for(int j=0;j<count;j++){
		  vec2 offset=EDGE_TAPS[j],uv=(vec2(px)+.5+offset)/vec2(sz.dst);
		  Traced t=trace_sample(uv,vec2(sz.dst),0u,true);
		  if(!subpixel_visibly_supported(t,px,offset,ref,mask))continue;
		  kept++;
		  direct+=t.direct;
		  if(t.primary==ref.position.z && same_target(t.target,ref.target,.075))center_indirect++;
		  else other_indirect+=secondary_bounce(t,ref_xy,pos+offset*vec2(sz.src)/vec2(sz.dst),ref_indirect);
		 }
		 // When only a minority of extra samples can be identified, keep the old
		 // guarded reconstruction (not an uncertified blend over raster geometry).
		 if(kept*2<count)return;
		 float inv=1./float(count);
		 direct=clamp(direct*inv,vec3(-60000),vec3(60000));
		 other_indirect=clamp(other_indirect*inv,vec3(-60000),vec3(60000));
		 edge.data[i]=uvec4(packHalf2x16(direct.rg),packHalf2x16(vec2(direct.b,float(center_indirect)*inv)),
		  packHalf2x16(other_indirect.rg),packHalf2x16(vec2(other_indirect.b,float(kept)*inv)));
		}
		void main() {
		 if(sz.flags.y!=0){refine_pixel(ivec2(gl_LaunchIDEXT.xy));return;}
		 uvec2 px=gl_LaunchIDEXT.xy,dims=gl_LaunchSizeEXT.xy;uint i=px.y*dims.x+px.x;
		 uint rng=uhash(i+2593u+uint(cam.temporal.y)*8581u);
		 Traced t=trace_sample((vec2(px)+.5)/vec2(dims),vec2(dims),rng,false);
		 float count=1.;
		 if(t.primary>0u)reuse_indirect(t.first_point,t.first_normal,t.primary,t.target,t.direct,t.indirect,count);
		 t.direct=clamp(t.direct,vec3(-60000),vec3(60000));
		 t.indirect=clamp(t.indirect,vec3(-60000),vec3(60000));
		 current.samples[i]=PixelSample(uvec4(floatBitsToUint(t.depth),packHalf2x16(t.slope),t.primary,encode_normal(t.first_normal)),
		  uvec4(packHalf2x16(t.direct.rg),packHalf2x16(vec2(t.direct.b,count)),packHalf2x16(t.indirect.rg),packHalf2x16(vec2(t.indirect.b,0.))),t.target);
		}
		"""
		const MISS := HDR+"layout(location=0) rayPayloadInEXT vec4 info;void main(){info=vec4(-1.);}"
		const HIT := HDR+"layout(location=0) rayPayloadInEXT vec4 info;hitAttributeEXT vec2 bary;void main(){info=vec4(float(gl_PrimitiveID),gl_HitTEXT,bary);}"
		const ANY_HIT := HDR+"""
		layout(set=0,binding=2,std430) readonly buffer Frames { vec4 normal[]; } geom;
		layout(location=0) rayPayloadInEXT vec4 info;
		void main(){
		 int i=int(gl_PrimitiveID)*8;
		 int mode=int(geom.normal[i+1].w);
		 if(info.x==-2.){
		  if(mode==0 || (uint(info.z)&uint(geom.normal[i].w))==0u)ignoreIntersectionEXT;
		 }else if(mode==3)ignoreIntersectionEXT;
		}
		"""
		const MASK := "#version 450\n"+SURFACE_HISTORY+"""
		layout(local_size_x=8,local_size_y=8) in;
		layout(set=0,binding=0,std430) readonly buffer Current { PixelSample samples[]; } current;
		layout(set=0,binding=1) uniform sampler2D depth;
		layout(set=0,binding=2) uniform sampler2D raster_normal;
		layout(set=0,binding=3,std140) uniform Camera {"""+CAMERA_BLOCK+"""} cam;
		layout(set=0,binding=4,std430) writeonly buffer CoverageMask { uvec2 data[]; } coverage_mask;
		layout(push_constant,std430) uniform Dims{ivec2 src;ivec2 dst;ivec4 flags;} sz;
		"""+EDGE_GUIDE+"""
		bool edge_candidate(ivec2 ref_xy,PixelSample ref) {
		 vec3 c=direct_color(ref),n=decode_normal(ref.position.w);
		 float lum=luma(c);
		 for(int k=1;k<9;k++){
		  ivec2 q=ref_xy+OFFSETS[k];if(!in_range(q))continue;
		  PixelSample p=sample_at(q);
		  if(p.position.z==0u)return true;
		  if(!same_target(ref.target,p.target,.075))return true;
		  vec3 b=direct_color(p);float y=luma(b);
		  // A true illumination/albedo edge can also be present inside one triangle.
		  // Samples never use this color test as a blend weight.
		  if(abs(y-lum)>.025+.18*max(y,lum) || max(abs(b.r-c.r),max(abs(b.g-c.g),abs(b.b-c.b)))>.045+.25*max(y,lum))return true;
		  if(p.position.z!=ref.position.z){
		   if(abs(dot(n,decode_normal(p.position.w)))<.97)return true;
		   float z=uintBitsToFloat(p.position.x);
		   if(abs(plane_depth(ref,vec2(OFFSETS[k]))-z)>max(.000002,.003*z))return true;
		  }
		 }
		 return false;
		}

		void main(){
		 ivec2 px=ivec2(gl_GlobalInvocationID.xy);if(!in_view(px))return;
		 int i=px.y*sz.dst.x+px.x;
		 float z=texelFetch(depth,px,0).r;
		 vec3 n=z>0.&&sz.flags.x!=0?raster_n_at(px):vec3(0,0,1);
		 ivec2 ref_xy;PixelSample ref;
		 if(z<=0.||!best_anchor(source_pos(px),z,n,ref_xy,ref)){coverage_mask.data[i]=uvec2(0);return;}
		 uint anchor=uint(ref_xy.y*sz.src.x+ref_xy.x+1);
		 if(edge_candidate(ref_xy,ref))anchor|=0x80000000u;
		 coverage_mask.data[i]=uvec2(anchor,floatBitsToUint(z));
		}
		"""
		const COMPOSE := "#version 450\n"+SURFACE_HISTORY+"""
		layout(local_size_x=8,local_size_y=8) in;
		layout(set=0,binding=0,rgba16f) uniform image2D hdr;
		layout(set=0,binding=1,std430) readonly buffer Current { PixelSample samples[]; } current;
		layout(set=0,binding=2) uniform sampler2D depth;
		layout(set=0,binding=3) uniform sampler2D raster_normal;
		layout(set=0,binding=4,std140) uniform Camera {"""+CAMERA_BLOCK+"""} cam;
		layout(set=0,binding=5,std430) readonly buffer EdgeCoverage {uvec4 data[];} edge;
		layout(push_constant,std430) uniform Dims{ivec2 src;ivec2 dst;ivec4 flags;} sz;
		"""+EDGE_GUIDE+"""
		void main() {
		 ivec2 px=ivec2(gl_GlobalInvocationID.xy);if(any(greaterThanEqual(px,sz.dst)))return;
		 float z=texelFetch(depth,px,0).r;if(z<=0.)return; // preserve raster sky
		 vec3 n=sz.flags.x!=0?raster_n_at(px):vec3(0,0,1);
		 vec2 pos=source_pos(px);
		 bool native_size=all(equal(sz.src,sz.dst));
		 ivec2 ref_xy;PixelSample ref;
		 if(!best_anchor(pos,z,n,ref_xy,ref))return;
		 vec3 guide=direct_color(ref),ref_n=decode_normal(ref.position.w);
		 float lum=luma(guide),confidence=age(ref);
		 vec3 direct=vec3(0),indirect=vec3(0);
		 float dw=0.,iw=0.;
		 float peak_luma=0.,peak_weight=0.;
		 vec3 peak=vec3(0.);
		 int valid_indirect=0;
		 // Resolve the direct term with narrow subpixel support. Never denoise it;
		 // a native-resolution ray passes its exact direct contribution through.
		 // Cold history gets 4 more axial taps for the noisy bounce term only.
		 int taps=confidence<4.?13:9;
		 for(int k=0;k<taps;k++) {
		  ivec2 q=ref_xy+OFFSETS[k];if(!in_range(q))continue;
		  PixelSample p=sample_at(q);
		  if(ref.position.z!=p.position.z || ref.target.z!=p.target.z)continue;
		  if(abs(dot(ref_n,decode_normal(p.position.w)))<.91)continue;
		  vec2 delta=pos-vec2(q);float err2=matching_error(p,delta,z,n);if(err2<0.)continue;
		  float d2=dot(delta,delta);
		  vec3 lit=direct_color(p);
		  bool target_match=same_target(ref.target,p.target,.075);
		  if(!native_size && k<9) {
		   // On the SAME validated mirror/water surface, integrate coverage across a
		   // subpixel reflected silhouette instead of quantizing to the nearest ray.
		   // No mixing across the edge of the mirror or onto an actual occluder.
		   vec2 footprint=max(vec2(1.)-abs(delta),vec2(0.));
		   float w=footprint.x*footprint.y;
		   if(ref.target.z==0u)w*=exp(-abs(luma(lit)-lum)/(.07+.35*max(luma(lit),lum)));
		   direct+=w*lit;dw+=w;
		  }
		  if(!target_match)continue; // never reuse indirect light across reflected objects
		  float pen=abs(luma(lit)-lum)/(.025+.24*max(luma(lit),lum));
		  float w=exp(-d2*mix(.31,.77,clamp(confidence/14.,0.,1.))-pen);
		  vec3 gi=indirect_color(p);
		  indirect+=w*gi;iw+=w;
		  float lum_i=luma(gi);
		  if(w>.075){
		   valid_indirect++;
		   if(lum_i>peak_luma){peak=gi;peak_luma=lum_i;peak_weight=w;}
		  }
		 }
		 // Stabilize isolated secondary highlights/fireflies from a single path.
		 // Keep coherent highlights in adjacent samples and all exact direct light.
		 // Leave the temporal buffer unmodified so valid detail can converge.
		 float rest=iw-peak_weight;
		 if(valid_indirect>=4 && rest>.33 && peak_weight<rest*.70){
		  float norm=luma((indirect-peak*peak_weight)/rest);
		  float limit=.018+norm*2.9;
		  if(peak_luma>limit)indirect-=peak*peak_weight*(1.-max(.18,limit/peak_luma));
		 }
		 vec3 base=native_size||dw<1e-5?guide:direct/dw;
		 vec3 bounce=iw<1e-5?indirect_color(ref):indirect/iw;
		 vec4 old=imageLoad(hdr,px);
		 vec3 result=base+bounce;
		 if(sz.flags.y!=0){
		  uvec4 aa=edge.data[px.y*sz.dst.x+px.x];
		  vec2 w=unpackHalf2x16(aa.w);
		  if(w.y>0.){
		   vec2 d=unpackHalf2x16(aa.y);
		   result=vec3(unpackHalf2x16(aa.x),d.x)+vec3(unpackHalf2x16(aa.z),w.x)+d.y*bounce+(1.-w.y)*old.rgb;
		  }
		 }
		 imageStore(hdr,px,vec4(clamp(result,vec3(0),vec3(65000)),old.a));
		}
		"""

	var _lock:=Mutex.new()
	var _state:Dictionary={}
	var _status:Dictionary={"backend":"raster","reason":"not_configured"}
	var _rd:RenderingDevice
	var _global:Dictionary={}
	var _scene:Dictionary={}
	var _dead:=false
	var _generation:=-1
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
			_release_history()
			_release_edge()
			_free(_global)
	func _release_history()->void:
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
		sh.source_raygen=S.RAYGEN;sh.source_miss=S.MISS;sh.source_closest_hit=S.HIT;sh.source_any_hit=S.ANY_HIT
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

	func _same_lens(a:Projection,b:Projection,size:Vector2i)->bool:
		# RenderSceneData includes the raster projection's TAA/FSR jitter. Preserve
		# that exact matrix per frame for ray alignment, but ignore subpixel shifts
		# when deciding whether there was a physical lens change.
		for col in 4:
			for row in 4:
				var tolerance:=4.0/float(size[row]) if col>=2 and row<2 else .00001
				if absf(a[col][row]-b[col][row])>tolerance:return false
		return true

	func _render_callback(_kind:int,data:RenderData)->void:
		if _dead:return
		_lock.lock()
		var state:=_state
		_lock.unlock()
		if state.is_empty() or not state.get("on",false):
			_last_key=[]
			return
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
			_keep(_global,"ubo",_rd.uniform_buffer_create(WORLD_UBO_BYTES))
			_keep(_global,"sampler",_rd.sampler_create(RDSamplerState.new()))
			_keep(_global,"edge_dummy",_rd.storage_buffer_create(EDGE_BYTES_PER_PIXEL))
			_keep(_global,"mask_dummy",_rd.storage_buffer_create(MASK_BYTES_PER_PIXEL))
			_keep(_global,"base_dispatch",_rd.uniform_buffer_create(32))
			_keep(_global,"edge_dispatch",_rd.uniform_buffer_create(32))
		if not _global.has_all(["ubo","sampler","edge_dummy","mask_dummy","base_dispatch","edge_dispatch"]) or not _rt_pipeline() or not _geometry(state):
			_note({"backend":"raster","reason":"path_geometry_or_pipeline_unavailable"});return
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
		var key:Array=[size,small,state.gen,state.sun,state.sun_color,state.sun_energy,state.sun_params,state.emission_exposure,state.far_z,state.mirrors_only,state.scene_rt,state.mirror_on,state.local_lights,state.sky,state.ground,state.ambient,quality]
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
		args.append_array(PackedFloat32Array([0,state.far_z,1 if state.mirrors_only else (2 if state.scene_rt else 0),float(state.local_lights.size()/20),sun.x,sun.y,sun.z,state.sun_energy,sc.r,sc.g,sc.b,state.emission_exposure]))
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
			_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE,0,[_scene.tlas]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[_scene.colors]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,2,[_scene.normals]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,3,[_global.ubo]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,4,[current]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[_scene.texels]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,6,[before]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,7,[_global.base_dispatch]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,8,[mask_store]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,9,[edge_store])]
		var cu:Array[RDUniform]=[
			_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE,0,[color]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,1,[current]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,2,[_global.sampler,depth]),
			_uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE,3,[_global.sampler,n_tex]),
			_uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER,4,[_global.ubo]),
			_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER,5,[edge_store])]
		var r:=UniformSetCacheRD.get_cache(_global.rt_shader,0,ru)
		var c:=UniformSetCacheRD.get_cache(_global.compose,0,cu)
		if not r.is_valid() or not c.is_valid():_note({"backend":"raster","reason":"invalid_bindings"});return
		_rd.buffer_update(_global.ubo,0,WORLD_UBO_BYTES,args.to_byte_array())
		var push:=PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),0,0,0]).to_byte_array()
		_rd.buffer_update(_global.base_dispatch,0,32,push)
		if edge_on:
			_rd.buffer_update(_global.edge_dispatch,0,32,PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),1,EDGE_QUALITY_SAMPLES[quality],0]).to_byte_array())
		var l:=_rd.raytracing_list_begin()
		if l<0:_note({"backend":"raster","reason":"vulkan_dispatch_unavailable"});return
		_rd.raytracing_list_bind_raytracing_pipeline(l,_global.rt_pipe);_rd.raytracing_list_bind_uniform_set(l,r,0)
		# Dispatch uniforms are uploaded outside their ray lists. They remain
		# immutable for each phase, independent of backend push constant support.
		_rd.raytracing_list_trace_rays(l,0,_scene.sbt,small.x,small.y,1);_rd.raytracing_list_end()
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
			var er:=UniformSetCacheRD.get_cache(_global.rt_shader,0,eu)
			if q.is_valid() and er.is_valid():
				var cl_mask:=_rd.compute_list_begin()
				_rd.compute_list_bind_compute_pipeline(cl_mask,_global.mask_pipe);_rd.compute_list_bind_uniform_set(cl_mask,q,0)
				_rd.compute_list_set_push_constant(cl_mask,push,32)
				_rd.compute_list_dispatch(cl_mask,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()
				var e:=_rd.raytracing_list_begin()
				if e>=0:
					_rd.raytracing_list_bind_raytracing_pipeline(e,_global.rt_pipe);_rd.raytracing_list_bind_uniform_set(e,er,0)
					_rd.raytracing_list_trace_rays(e,0,_scene.sbt,size.x,size.y,1);_rd.raytracing_list_end()
				else:edge_on=false;edge_samples=0;edge_reason="edge_dispatch_unavailable"
			else:edge_on=false;edge_samples=0;edge_reason="edge_bindings_unavailable"
		var cl:=_rd.compute_list_begin();_rd.compute_list_bind_compute_pipeline(cl,_global.compose_pipe);_rd.compute_list_bind_uniform_set(cl,c,0)
		push=PackedInt32Array([small.x,small.y,size.x,size.y,int(has_normal),int(edge_on),edge_samples,0]).to_byte_array()
		_rd.compute_list_set_push_constant(cl,push,32)
		_rd.compute_list_dispatch(cl,ceili(size.x/8.0),ceili(size.y/8.0),1);_rd.compute_list_end()
		_ping=1-_ping
		_seed=(_seed+1)%65536
		_sequence+=1
		_last_projection=base
		_last_view_projection=proj
		_last_camera=camera
		_last_water=state.water
		_last_key=key
		_note({"backend":"software_vulkan_path_view" if state.software else "gpu_vulkan_path_view",
			"reason":"progressive_camera_composition","reconstruction":"depth_normal_guided_indirect",
			"frames_since_reset":_sequence,"history_reset":why,"history_reprojected":valid,
			"water_history_allowed":water_same and valid,"samples_per_dispatch":1,
			"samples_weight":mini(_sequence,cap),"history_cap":cap,"history_bytes":small.x*small.y*HISTORY_BYTES_PER_SAMPLE*2,
			"edge_aa":edge_reason,"edge_subsamples":edge_samples,"edge_buffer_bytes":_edge_size.x*_edge_size.y*(EDGE_BYTES_PER_PIXEL+MASK_BYTES_PER_PIXEL),
			"max_bounces":3,"trace_size":small,"compose_size":size,"output_size":b.get_target_size(),
			"triangles":int(state.vertices.size()/9.0),"camera_color_composed":true,"raster_normal_guide":has_normal})

var mode:int=0 # 0 project, 1 disabled, 2 explicit Vulkan (guard still applies).
var max_side:int=0
var quality:int=1
var surface_reflections:=true
var auto_use_probes:=false
var global_scope:=0 # 0 legacy, 1 full PT, 2 mirror-only, 3 scene RT (shadows + a specular ray, no diffuse bounces)
var _meshes:Dictionary={}
var _lights:Dictionary={}
var _tracking:=false
var _seen:=0
var _water_count:=0
var _special_geometry:=0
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
	if global_scope==3:
		r["backend"]="software_vulkan_scene_rt" if str(r.get("backend","")).begins_with("software") else "vulkan_scene_rt"
		r["max_bounces"]=1;r["diffuse_bounces"]=0;r["reason"]="scene_shadow_and_specular_rays"
	r["skipped_surfaces"]=_skipped;r["skipped_instances"]=_skipped_instances;r["scene_meshes"]=_seen;r["mirrors"]=_mirrors;r["scope"]=global_scope;r["scene_rt_shadows"]=global_scope==3;r["scene_rt_reflections"]=global_scope==3;r["local_lights_budget"]=8;r["water_surfaces"]=_water_count;r["surface_reflections"]="traced" if surface_reflections and not auto_use_probes else ("raster_probe" if not _fallback.is_empty() else "raster")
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
		b=("Зеркала" if ru else "Mirrors") if global_scope==2 else (("RT-тени и отражения" if ru else "Scene RT shadows and reflections") if global_scope==3 else ("Трассировка путей" if ru else "Scene path tracing"))
		b+="  ·  Vulkan RT";b+=(" (программный)" if ru else " (software)") if backend.begins_with("software") else ""
		var dim:Vector2i=s.get("trace_size",Vector2i.ZERO)
		b+="  ·  %d×%d"%[dim.x,dim.y]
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
	if not requested or (not global_scope and not CageGraphicsSettings.is_local_tracing_allowed(self)):
		_clear_fallback()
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
	var sig:Array=[_change_epoch,global_scope]
	_seen=0;_mirrors=0;_skipped_instances=0;_water_count=0
	var water:=PackedFloat32Array()
	var scene_meshes:Array=_objects(_meshes) if global_scope else get_tree().get_nodes_in_group("cage_path_geometry")
	for n in scene_meshes:
		if not n is MeshInstance3D or not n.is_visible_in_tree() or n.get_world_3d()!=camera.get_world_3d() or not (n.layers&camera.cull_mask) or not n.mesh:continue
		if global_scope==3 and get_tree().current_scene and n!=get_tree().current_scene and not get_tree().current_scene.is_ancestor_of(n):continue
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
		sig.append_array([n.get_instance_id(),n.global_transform,n.mesh.get_rid(),n.skin!=null,n.material_overlay!=null,n.transparency,n.layers,n.cast_shadow,_is_mirror(n)])
		for j in n.mesh.get_surface_count():
			var m:Material=n.get_active_material(j)
			_observe(m)
			if m is BaseMaterial3D:_observe(m.albedo_texture)
			sig.append(m.get_instance_id() if m else 0)
			if m is BaseMaterial3D:sig.append_array([m.albedo_color,m.transparency,m.albedo_texture,m.next_pass,m.metallic,m.roughness,m.metallic_specular,m.diffuse_mode,m.specular_mode,m.uv1_scale,m.uv1_offset,m.texture_repeat,m.emission_enabled,m.emission,m.emission_energy_multiplier,m.emission_intensity,m.emission_texture,m.normal_enabled])
	_reason=""
	if sig!=_sig:
		_sig=sig;_snapshot(selected);_generation+=1
	if _vertices.is_empty() and _water_count>0:
		# A water-only scene still needs a nonempty native Vulkan TLAS for reflected rays.
		_vertices=PackedFloat32Array([1e7,1e7,1e7,1e7+2,1e7,1e7,1e7,1e7+2,1e7]);_colors=PackedFloat32Array([0,0,0,0]);_normals.resize(32);_normals[30]=1.;_normals[3]=1.;_generation+=1
	if _vertices.is_empty():
		_reason="geometry_limit" if _overflow else ("no_geometry_selected" if selected.is_empty() else "no_supported_triangles")
		_effect.commit({"on":false});return
	var sky:=Color(.42,.62,.92);var ground:=Color(.13,.13,.15);var ambient:=Color(0,0,0)
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
	var exposure:float=get_parent()._trace_exposure(camera)
	var env:Environment=camera.environment if camera.environment else camera.get_world_3d().environment
	if env:
		if env.background_mode==Environment.BG_COLOR:
			var bg:=env.background_color.srgb_to_linear()*env.background_energy_multiplier*(env.background_intensity if physical else 1.0)*exposure
			sky=bg;ground=bg
		# Match Forward+ authoring: flat ambient colors are already scene-referred;
		# camera exposure normalizes physical sources and emission, not this fill.
		if env.ambient_light_source==Environment.AMBIENT_SOURCE_COLOR:
			ambient=env.ambient_light_color.srgb_to_linear()*env.ambient_light_energy
		elif env.ambient_light_source==Environment.AMBIENT_SOURCE_BG and env.background_mode==Environment.BG_COLOR:
			ambient=env.background_color.srgb_to_linear()*env.background_energy_multiplier
	var sun:=Vector3.UP;var sc:=Color.WHITE;var power:=0.;var locals:=PackedFloat32Array()
	var sun_params:=PackedFloat32Array([0.,0.,0.,0.])
	var picked_sun:=false
	var scene_lights:Array=_objects(_lights) if global_scope else get_tree().get_nodes_in_group("cage_path_sun")
	for l in scene_lights:
		if not l is Light3D or l.get_world_3d()!=camera.get_world_3d() or not l.is_visible_in_tree() or absf(l.light_energy)<.00001:continue
		if global_scope==3 and get_tree().current_scene and l!=get_tree().current_scene and not get_tree().current_scene.is_ancestor_of(l):continue
		var srgb:Color=l.light_color
		var linear:=srgb.srgb_to_linear() * (l.get_correlated_color() as Color if physical else Color.WHITE)
		var strength:float=l.light_energy * (-1.0 if l.light_negative else 1.0) * exposure
		var shadow:float=l.shadow_opacity if l.shadow_enabled else 0.
		var receivers:=int(l.light_cull_mask)&0xfffff
		var casters:=int(l.shadow_caster_mask)&0xfffff
		if l is DirectionalLight3D and not picked_sun:
			picked_sun=true;sun=l.global_transform.basis.z.normalized();sc=linear
			power=strength*(l.light_intensity_lux/PI if physical else 1.0)
			sun_params=PackedFloat32Array([shadow,receivers,casters,l.light_specular])
		elif (l is OmniLight3D or l is SpotLight3D) and locals.size()<8*20:
			var lp:Vector3=l.global_position
			var intensity:float=(l.light_intensity_lumens/(PI*PI*(4.0 if l is OmniLight3D else 1.0))) if physical else 1.0
			var lc:=linear*(strength*intensity)
			var radius:float=l.omni_range if l is OmniLight3D else l.spot_range
			var att:float=l.omni_attenuation if l is OmniLight3D else l.spot_attenuation
			var dir:Vector3=-l.global_transform.basis.z.normalized()
			var cone:float=cos(deg_to_rad(l.spot_angle)) if l is SpotLight3D else -2.
			var cone_exp:float=1./maxf(.0001,l.spot_angle_attenuation) if l is SpotLight3D else 1.
			locals.append_array(PackedFloat32Array([lp.x,lp.y,lp.z,radius,lc.r,lc.g,lc.b,att,dir.x,dir.y,dir.z,cone,
				cone_exp,shadow,receivers,casters,l.light_specular*2.0,l.distance_fade_begin,l.distance_fade_shadow,l.distance_fade_length if l.distance_fade_enabled else 0.]))
	_effect.commit({"on":true,"mirrors_only":global_scope==2,"scene_rt":global_scope==3,"mirror_on":surface_reflections and not auto_use_probes,"gen":_generation,"vertices":_vertices,"colors":_colors,"normals":_normals,"texels":_texels,"local_lights":locals,"water":water,"sun":sun,"sun_color":sc,"sun_energy":power,"sun_params":sun_params,"emission_exposure":exposure,"sky":sky,"ground":ground,"ambient":ambient,"max_side":max_side,"quality":quality,"far_z":camera.far,"software":soft,"special_geometry":_special_geometry,
		"edge_aa":ProjectSettings.get_setting("rendering/cage/studio/trace_edge_aa",true)})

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
	_vertices=PackedFloat32Array();_colors=PackedFloat32Array();_normals=PackedFloat32Array();_skipped=0;_overflow=false;_texels=PackedByteArray();_tex_ids.clear();_special_geometry=0
	var surface_tag:=0
	var physical:bool=ProjectSettings.get_setting("rendering/lights_and_shadows/use_physical_light_units",false)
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
			var emit:Color=Color.BLACK
			if mat and mat.emission_enabled:
				emit=mat.emission.srgb_to_linear()*mat.emission_energy_multiplier*(mat.emission_intensity if physical else 1.0)
			var alb:Color=mat.albedo_color.srgb_to_linear() if mat else Color(.36,.36,.36)
			var mir:bool=_is_mirror(n) or (not global_scope and mat is BaseMaterial3D and mat.metallic>=.90 and mat.roughness<=.15)
			var vn:PackedVector3Array=a[Mesh.ARRAY_NORMAL] if a[Mesh.ARRAY_NORMAL]!=null else PackedVector3Array()
			if absf(n.global_transform.basis.determinant())<.00000001:continue
			surface_tag+=1
			var shadow_mode:=int(n.cast_shadow)
			var layers:=int(n.layers)&0xfffff
			if shadow_mode==0 or layers!=1:_special_geometry|=1
			if shadow_mode==3:_special_geometry|=2
			var style:float=(int(mat.diffuse_mode)&3)|((int(mat.specular_mode)&3)<<2) if mat else 0.
			var spec:float=mat.metallic_specular if mat else .5
			var normal_xform:=n.global_transform.basis.inverse().transposed()
			for face in range(0,count,3):
				var i0:=face if ii.is_empty() else ii[face];var i1:=face+1 if ii.is_empty() else ii[face+1];var i2:=face+2 if ii.is_empty() else ii[face+2]
				if mini(i0,mini(i1,i2))<0 or maxi(i0,maxi(i1,i2))>=vv.size():continue
				var x:=n.global_transform*vv[i0];var y:=n.global_transform*vv[i1];var z:=n.global_transform*vv[i2]
				var normal:Vector3=(y-x).cross(z-x).normalized()
				if not x.is_finite() or not y.is_finite() or not z.is_finite() or normal.is_zero_approx():continue
				_vertices.append_array(PackedFloat32Array([x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z]))
				_colors.append_array(PackedFloat32Array([alb.r,alb.g,alb.b,1.0 if mir else 0.0]))
				_normals.append_array(PackedFloat32Array([normal.x,normal.y,normal.z,layers]))
				var corner:=0
				for vi in [i0,i1,i2]:
					var per:Vector3=(normal_xform*vn[vi]).normalized() if vn.size()==vv.size() else normal
					if not per.is_finite() or per.is_zero_approx():per=normal
					_normals.append_array(PackedFloat32Array([per.x,per.y,per.z,float(shadow_mode) if corner==0 else (spec if corner==1 else style)]))
					corner+=1

				var u0:Vector2=uv[i0]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u1:Vector2=uv[i1]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				var u2:Vector2=uv[i2]*uv_scale+uv_off if idx>=0 else Vector2.ZERO
				_normals.append_array(PackedFloat32Array([u0.x,u0.y,u1.x,u1.y,u2.x,u2.y,idx,1 if not mat or mat.texture_repeat else 0,emit.r,emit.g,emit.b,0,mat.roughness if mat else 1.,mat.metallic if mat else 0.,surface_tag,0]))
)cage";
