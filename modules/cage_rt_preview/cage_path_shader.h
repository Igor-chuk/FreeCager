#pragma once
namespace CagePathShaders {
// Four jittered primary rays per pixel, at most three ray-surface interactions.
// Iterative dispatch allows a recursion depth of one; secondary directions are
// cosine-weighted in the diffuse hemisphere, or deterministic for ideal mirrors.
inline constexpr char GEN[] = R"glsl(
layout(set=0,binding=0) uniform accelerationStructureEXT scene;
layout(set=0,binding=1,std430) buffer Results { vec4 values[]; } result;
layout(set=0,binding=2,std430) readonly buffer SurfaceMetadata { vec4 normals[]; } data;
layout(set=0,binding=3,std140) uniform Camera { vec4 right; vec4 up; vec4 front; vec4 clip; } frame;
layout(set=0,binding=4,std430) readonly buffer Materials { vec4 linear_albedo[]; } mat;
layout(location=0) rayPayloadEXT vec2 info;
uint uhash(uint v){v^=v>>16;v*=0x7feb352du;v^=v>>15;v*=0x846ca68bu;return v^(v>>16);}
float draw(inout uint state){state=uhash(state+0x9e3779b9u);return float(state>>8)*(1.0/16777216.0);}
vec3 cosine_dir(vec3 n,float a,float b){
 vec3 t=normalize(cross(abs(n.z)<0.9?vec3(0,0,1):vec3(1,0,0),n));
 float theta=b*6.28318530718;
 return sqrt(a)*(t*cos(theta)+cross(n,t)*sin(theta))+n*sqrt(1.0-a);
}
void main(){
 uvec2 p=gl_LaunchIDEXT.xy; uint index=p.y*gl_LaunchSizeEXT.x+p.x;
 uint rng=uhash(2593u+index); vec3 sum=vec3(0); float secondary=0.;
 for(int s=0;s<4;s++){
  float rx=draw(rng);float ry=draw(rng);
  vec2 uv=2.0*(vec2(p)+vec2(rx,ry))/vec2(gl_LaunchSizeEXT.xy)-1.0;
  vec3 scr=uv.x*frame.right.w*frame.right.xyz-uv.y*frame.up.w*frame.up.xyz;
  vec3 o=frame.clip.y==1.0?vec3(0):scr;
  vec3 d=frame.clip.y==1.0?normalize(scr+frame.clip.x*frame.front.xyz):frame.front.xyz;
  float c=dot(d,frame.front.xyz),near_t=frame.clip.x/c,far_t=frame.front.w/c;
  vec3 weight=vec3(1);
  for(int b=0;b<3;b++){
   info=vec2(-9);traceRayEXT(scene,gl_RayFlagsOpaqueEXT,255,0,0,0,o,near_t,d,far_t,0);
   int id=int(info.x);
   if(id<0){sum+=weight*mix(vec3(.13,.13,.15),vec3(.42,.62,.92),clamp(.5+.5*d.y,0.,1.));break;}
   if(b>0)secondary+=1.0;
   vec4 m=data.normals[id];vec3 n=dot(m.xyz,d)>0.?-m.xyz:m.xyz;
   o=o+d*info.y+n*frame.clip.z;near_t=frame.clip.z;far_t=frame.front.w;
   if(m.w>.5){d=reflect(d,n);}else{
    weight*=mat.linear_albedo[id].rgb;
    float a=draw(rng);float f=draw(rng);d=cosine_dir(n,a,f);
   }
  }
 }
 result.values[index]=vec4(sum*.25,1.0+secondary);
}
)glsl";
}
