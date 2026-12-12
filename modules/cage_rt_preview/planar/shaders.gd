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
const RAYGEN := RT_HEADER + """
layout(set=0,binding=0) uniform accelerationStructureEXT scene;
layout(set=0,binding=1,std430) readonly buffer Colors { vec4 material[]; } colors;
layout(set=0,binding=2) uniform sampler2D depth;
""" + COMMON + """
layout(location=0) rayPayloadEXT int prim;
void main(){
 uvec2 size=uvec2(textureSize(depth,0));
 uint count=min(c.miss,uint(sc.options.x));
 // Every receiver miss goes into the crop-sized queue; dispatch stays bounded.
 uint width=uint(sc.rect.z-sc.rect.x);
 uvec2 origin=uvec2(sc.rect.xy);
 for(uint k=gl_LaunchIDEXT.x;k<count;k+=gl_LaunchSizeEXT.x){
   uint id=q.pixel[k];
   uvec2 px=origin+uvec2(id%width,id/width);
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
 ivec2 local=ivec2(gl_GlobalInvocationID.xy), extent=crop.rect.zw-crop.rect.xy;
 if(any(greaterThanEqual(local,extent)))return;
 ivec2 p=local+crop.rect.xy;
 vec4 a=result.shade[local.y*extent.x+local.x];if(a.a<=0.)return;
 vec4 orig=imageLoad(hdr,p);imageStore(hdr,p,vec4(mix(orig.rgb,a.rgb,a.a),orig.a));
}
"""
