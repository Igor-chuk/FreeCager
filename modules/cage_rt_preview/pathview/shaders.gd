extends RefCounted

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
