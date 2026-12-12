extends RefCounted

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
 // The march uses a roughly one-pixel stride. Keep the 1080p ray reach
 // as density rises, without stepping over thin geometry or exceeding 4K work.
 int steps=clamp((144*dims.y+1079)/1080,144,288);
 for(int j=2;j<steps;j++){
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
 ivec2 extent=ivec2(sc.rect.zw-sc.rect.xy);
 uint id=gl_GlobalInvocationID.y*uint(extent.x)+gl_GlobalInvocationID.x;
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
# Opaque reflected material data is sampled at the secondary hit, not copied
# from the mirror's primary color. The six vec4 records match _snapshot().
const MATERIALS := """
struct MirrorMaterial {
 vec4 base_style;
 vec4 emission_spec;
 vec4 normal_layers;
 vec4 n0_shadows;
 vec4 n1_rough;
 vec4 n2_metal;
};
layout(set=0,binding=1,std430) readonly buffer Materials {MirrorMaterial triangles[];} materials;
"""
# Same Forward+ Burley/Lambert and GGX inputs as the scene path integrator.
const LIGHT_BRDF := """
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
"""
const RAYGEN := RT_HEADER + """
layout(set=0,binding=0) uniform accelerationStructureEXT scene;
layout(set=0,binding=2) uniform sampler2D depth;
layout(set=0,binding=7,std140) uniform Lights {
 vec4 ambient;
 vec4 counts;       // directional count, local count, shadow-only triangles, filtered casters
 vec4 eye;
 vec4 eyeBack;
 vec4 dirs[12];     // 4 directional lights, three vec4 each
 vec4 lamps[60];    // 12 point/spot lights, five vec4 each
} lights;
""" + COMMON + MATERIALS + LIGHT_BRDF + """
layout(location=0) rayPayloadEXT vec4 payload;
const float RAY_EPS=.001;
float visibility_to_light(vec3 at,vec3 normal,vec3 direction,float reach,float opacity,uint mask){
 if(opacity<=.001 || mask==0u || reach<=2.*RAY_EPS)return 1.;
 bool filtered=lights.counts.w>.5 || mask!=1048575u;
 uint flags=gl_RayFlagsTerminateOnFirstHitEXT|(filtered?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT);
 payload=vec4(-2.,-1.,float(mask),-1.);
 traceRayEXT(scene,flags,255,0,0,0,at+normal*RAY_EPS,RAY_EPS,direction,reach-RAY_EPS,0);
 return payload.x<0.?1.:1.-opacity;
}
vec3 reflected_radiance(MirrorMaterial m,vec3 at,vec3 incoming,vec2 bary){
 int flags=int(m.base_style.a),styles=flags&15;
 vec3 base=m.base_style.rgb, emission=m.emission_spec.rgb*lights.ambient.a;
 if((flags&16)!=0)return base+emission;
 vec3 gn=m.normal_layers.xyz;
 vec3 n=m.n0_shadows.xyz*(1.-bary.x-bary.y)+m.n1_rough.xyz*bary.x+m.n2_metal.xyz*bary.y;
 n=dot(n,n)>1e-10?normalize(n):gn;
 if(dot(gn,incoming)>0.)gn=-gn;
 if(dot(n,gn)<0.)n=-n;
 uint receiver=uint(m.normal_layers.w);
 vec2 material=vec2(m.n1_rough.w,m.n2_metal.w);
 float spec=m.emission_spec.w;
 vec3 lit=emission+base*(1.-material.y)*lights.ambient.rgb;
 for(int i=0;i<int(lights.counts.x);i++){
  vec4 dir=lights.dirs[i*3], rgb=lights.dirs[i*3+1], rules=lights.dirs[i*3+2];
  if((receiver&uint(rules.x))==0u || dot(n,dir.xyz)<=0.)continue;
  float v=visibility_to_light(at,gn,dir.xyz,sc.coverage.w,dir.w,uint(rules.y));
  lit+=rgb.rgb*v*direct_brdf(base,material,spec,styles,n,-incoming,dir.xyz,rgb.w);
 }
 for(int i=0;i<int(lights.counts.y);i++){
  vec4 pos=lights.lamps[i*5], rgb=lights.lamps[i*5+1], axis=lights.lamps[i*5+2], rules=lights.lamps[i*5+3], lod=lights.lamps[i*5+4];
  if((receiver&uint(rules.z))==0u)continue;
  vec3 displacement=pos.xyz-at;float r=length(displacement);
  if(r>=pos.w || r<RAY_EPS)continue;
  vec3 l=displacement/r;
  if(dot(n,l)<=0.)continue;
  float cone=1.;
  if(axis.w>-1.){
   float c=dot(-l,axis.xyz);
   if(c<=axis.w)continue;
   cone=max(0.,1.-pow(max(.0001,(1.-c)/max(1e-6,1.-axis.w)),rules.x));
  }
  float cutoff=max(0.,1.-pow(r/pos.w,4.)), shadow_opacity=rules.y;
  float amount=cone*cutoff*cutoff*pow(r,-rgb.w);
  if(lod.w>0.){
   float eye_distance=abs(dot(pos.xyz-lights.eye.xyz,lights.eyeBack.xyz));
   amount*=smoothstep(0.,1.,1.-(eye_distance-lod.y)/lod.w);
   shadow_opacity*=smoothstep(0.,1.,1.-(eye_distance-lod.z)/lod.w);
  }
  if(amount<.00001)continue;
  float v=visibility_to_light(at,gn,l,r,shadow_opacity,uint(rules.w));
  lit+=rgb.rgb*amount*v*direct_brdf(base,material,spec,styles,n,-incoming,l,lod.x);
 }
 return max(lit,vec3(0));
}
void main(){
 uvec2 size=uvec2(textureSize(depth,0));
 uint count=min(c.miss,uint(sc.options.x));
 uint width=uint(sc.rect.z-sc.rect.x);
 uvec2 origin=uvec2(sc.rect.xy);
 for(uint k=gl_LaunchIDEXT.x;k<count;k+=gl_LaunchSizeEXT.x){
   uint id=q.pixel[k];
   uvec2 px=origin+uvec2(id%width,id/width);
   float dz=texelFetch(depth,ivec2(px),0).r;
   vec2 uv=(vec2(px)+.5)/vec2(size);
   vec3 w=unproject(uv,dz), dir=reflected_direction(uv), start=w+.003*dir;
   atomicAdd(c.traced,1);
   payload=vec4(-1.);
   traceRayEXT(scene,lights.counts.z>.5?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT,255,0,0,0,start,.003,dir,sc.coverage.w,0);
   vec4 hit=payload;
   if(hit.x>=0.){
    result.shade[id]=vec4(reflected_radiance(materials.triangles[int(hit.x)],start+hit.y*dir,dir,hit.zw),sc.coverage.z);
    atomicAdd(c.hit,1);
   }
 }
}
"""
const MISS := RT_HEADER+"layout(location=0) rayPayloadInEXT vec4 payload;void main(){payload=vec4(-1.);}"
const HIT := RT_HEADER+"layout(location=0) rayPayloadInEXT vec4 payload;hitAttributeEXT vec2 bary;void main(){payload=vec4(float(gl_PrimitiveID),gl_HitTEXT,bary);}"
const ANY_HIT := RT_HEADER+MATERIALS+"""
layout(location=0) rayPayloadInEXT vec4 payload;
void main(){
 int mode=int(materials.triangles[gl_PrimitiveID].n0_shadows.w);
 uint layers=uint(materials.triangles[gl_PrimitiveID].normal_layers.w);
 if(payload.x==-2.){
  if(mode==0 || (uint(payload.z)&layers)==0u)ignoreIntersectionEXT;
 }else if(mode==3)ignoreIntersectionEXT;
}
"""
const COMPOSE := """#version 450
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0,rgba16f) uniform image2D hdr;
layout(set=0,binding=1,std430) readonly buffer Result { vec4 shade[]; } result;
layout(push_constant,std430) uniform Bounds { ivec4 rect; } crop;
void main(){
 ivec2 local=ivec2(gl_GlobalInvocationID.xy), extent=crop.rect.zw-crop.rect.xy;
 if(any(greaterThanEqual(local,extent)))return;
 ivec2 p=local+crop.rect.xy;
 vec4 a=result.shade[local.y*extent.x+local.x];if(a.a<=0.)return;
 vec4 orig=imageLoad(hdr,p);imageStore(hdr,p,vec4(mix(orig.rgb,a.rgb,a.a),orig.a));
}
"""
