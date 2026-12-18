extends RefCounted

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
// For ordinary diffuse path receivers target.w additionally stores gamma-encoded
// albedo RGB. This lets the spatial passes average irradiance, not wood grain.
vec3 bounce_albedo(PixelSample p){
 if((p.target.w>>24)==0u)return vec3(1);
 vec3 a=unpackUnorm4x8(p.target.w).rgb;
 return max(a*a,vec3(.001));
}
vec3 unpack_bounce(uvec2 a){return vec3(unpackHalf2x16(a.x),unpackHalf2x16(a.y).x);}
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

# Native and portable GPU tracing share the complete integrator. Only intersection
# and launch coordinates differ; material, direct lighting, mirror rays, water,
# indirect sampling, temporal reconstruction and subpixel AA use identical source.
const V2_PAYLOAD := """
struct Payload { uvec2 ids; vec3 hit; uint mask; uint shadow; };
"""
const V2_MASK := """
vec2 binding_uv(uint rec,uint tri,vec2 bary) {
 vec4 a=geom.normal[tri*6u+4u],b=geom.normal[tri*6u+5u],xf=face.albedo[rec+4u];
 return (a.xy*(1.-bary.x-bary.y)+a.zw*bary.x+b.xy*bary.y)*xf.xy+xf.zw;
}
vec2 linear_ga(uint page,ivec2 dims,ivec2 xy,bool rep){
 ivec2 p=rep?((xy%dims+dims)%dims):clamp(xy,ivec2(0),dims-1);
 return unpackUnorm4x8(tex.rgba[page+2u+uint(p.y*dims.x+p.x)]).ga;
}
vec2 sample_mask(uint rec,vec2 uv){
 uint page=uint(face.albedo[rec+9u].z)-1u;
 ivec2 dims=ivec2(tex.rgba[page],tex.rgba[page+1u]);
 bool rep=face.albedo[rec+8u].w>.5;
 vec2 pos=(rep?fract(uv):clamp(uv,vec2(0),vec2(1)))*vec2(dims);
 if((int(face.albedo[rec+2u].y)&256)!=0)return linear_ga(page,dims,ivec2(pos),rep);
 pos-=.5;
 ivec2 p=ivec2(floor(pos));
 vec2 f=fract(pos);
 return mix(mix(linear_ga(page,dims,p,rep),linear_ga(page,dims,p+ivec2(1,0),rep),f.x),
            mix(linear_ga(page,dims,p+ivec2(0,1),rep),linear_ga(page,dims,p+ivec2(1),rep),f.x),f.y);
}
bool mask_accepts(uint rec,uint tri,vec2 bary){
 vec2 mask=face.albedo[rec+9u].zw;
 if(mask.x<=0.)return true;
 return sample_mask(rec,binding_uv(rec,tri,bary)).y>=mask.y;
}
"""
const TRACE_BODY := SURFACE_HISTORY+"""
#ifdef CAGE_NATIVE
layout(set=0,binding=0) uniform accelerationStructureEXT scene;
#define CAGE_PIXEL gl_LaunchIDEXT.xy
#define CAGE_DIMS gl_LaunchSizeEXT.xy
#else
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0,std430) readonly buffer BVH { uvec4 data[]; } tree;
#define CAGE_PIXEL gl_GlobalInvocationID.xy
#define CAGE_DIMS uvec2(sz.flags.y!=0 ? sz.dst : sz.src)
#endif
layout(set=0,binding=1,std430) readonly buffer Faces { vec4 albedo[]; } face;
layout(set=0,binding=2,std430) readonly buffer Frames { vec4 normal[]; } geom;
layout(set=0,binding=3,std140) uniform Camera {"""+CAMERA_BLOCK+"""} cam;
layout(set=0,binding=4,std430) buffer Current { PixelSample samples[]; } current;
layout(set=0,binding=5,std430) readonly buffer Atlas { uint rgba[]; } tex;
layout(set=0,binding=6,std430) readonly buffer Previous { PixelSample samples[]; } previous;
layout(set=0,binding=7,std140) uniform Dispatch{ivec2 src;ivec2 dst;ivec4 flags;} sz;
layout(set=0,binding=8,std430) readonly buffer CoverageMask {uvec2 data[];} coverage_mask;
layout(set=0,binding=9,std430) writeonly buffer EdgeCoverage {uvec4 data[];} edge;
#ifdef CAGE_V2
uint record_base, cached_record;
"""+V2_MASK+"""
#endif
#ifdef CAGE_NATIVE
#ifdef CAGE_V2
"""+V2_PAYLOAD+"""
layout(location=0) rayPayloadEXT Payload payload;
vec4 info;
void scene_query(vec3 o,vec3 d,float tmin,float tmax,bool is_shadow,bool filtered,uint mask) {
 uint flags=(is_shadow?gl_RayFlagsTerminateOnFirstHitEXT:0u)|(filtered?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT);
 payload.mask=mask;payload.shadow=uint(is_shadow);payload.ids=uvec2(0xffffffffu);
 traceRayEXT(scene,flags,255,0,0,0,o,tmin,d,tmax,0);
 info=vec4(-1.);
 if(payload.ids.x!=0xffffffffu) {
  record_base=payload.ids.x*10u;
  // Only the bounded prototype stream index (at most 131071) enters a float.
  info=vec4(face.albedo[record_base+1u].z+float(payload.ids.y),payload.hit);
 }
}
#else
layout(location=0) rayPayloadEXT vec4 info;
void scene_query(vec3 o,vec3 d,float tmin,float tmax,bool is_shadow,bool filtered,uint mask) {
 uint flags=(is_shadow?gl_RayFlagsTerminateOnFirstHitEXT:0u)|(filtered?gl_RayFlagsNoOpaqueEXT:gl_RayFlagsOpaqueEXT);
 info=is_shadow?vec4(-2.,-1.,float(mask),-1.):vec4(-1.);
 traceRayEXT(scene,flags,255,0,0,0,o,tmin,d,tmax,0);
}
#endif
#else
vec4 info;
// Stackless, preorder BVH as in the standalone Arc compute prototype.
// The CPU packs only when scene generation changes. No CPU ray test/readback.
bool cage_box(vec3 lo,vec3 hi,vec3 o,vec3 d,float tmin,float tmax) {
 for(int k=0;k<3;++k) {
  if(d[k]==0.) { if(o[k]<lo[k]||o[k]>hi[k])return false; }
  else {
   float ta=(lo[k]-o[k])/d[k],tb=(hi[k]-o[k])/d[k];
   float a=min(ta,tb),b=max(ta,tb);
   // Expand only broad-phase rounding. Avoid inf-inf for subnormal directions.
   tmin=max(tmin,a-abs(clamp(a,-1e30,1e30))*4e-7);
   tmax=min(tmax,b+abs(clamp(b,-1e30,1e30))*4e-7);
  }
  if(tmin>tmax)return false;
 }
 return true;
}
// Compute finite reciprocal direction once per ray, not once per bound.
// Keep the original scalar path for parallel/subnormal directions. The pad
// remains conservative (including reciprocal rounding) before triangle tests.
bool cage_box_finite(vec3 lo,vec3 hi,vec3 o,vec3 inv_d,float tmin,float tmax) {
 vec3 ta=(lo-o)*inv_d,tb=(hi-o)*inv_d;
 if(any(isnan(ta))||any(isnan(tb)))return true;
 vec3 a=min(ta,tb),b=max(ta,tb);
 a-=abs(clamp(a,vec3(-1e30),vec3(1e30)))*5e-7;
 b+=abs(clamp(b,vec3(-1e30),vec3(1e30)))*5e-7;
 return max(tmin,max(a.x,max(a.y,a.z)))<=min(tmax,min(b.x,min(b.y,b.z)));
}
bool cage_triangle(vec3 a,vec3 b,vec3 c,vec3 d,float tmin,float tmax,out vec3 hit) {
 int z=0;if(abs(d.y)>abs(d.x))z=1;if(abs(d.z)>abs(d[z]))z=2;
 int x=(z+1)%3,y=(x+1)%3;if(d[z]<0.){int tmp=x;x=y;y=tmp;}
 vec2 sh=vec2(d[x],d[y])/d[z];
 vec2 aa=vec2(a[x],a[y])-sh*a[z],bb=vec2(b[x],b[y])-sh*b[z],cc=vec2(c[x],c[y])-sh*c[z];
 vec3 uvw=vec3(bb.x*cc.y-bb.y*cc.x,cc.x*aa.y-cc.y*aa.x,aa.x*bb.y-aa.y*bb.x);
 if(any(lessThan(uvw,vec3(0))) && any(greaterThan(uvw,vec3(0))))return false;
 float det=uvw.x+uvw.y+uvw.z;if(det==0.)return false;
 vec3 bary=uvw/det;float t=dot(bary,vec3(a[z],b[z],c[z]))/d[z];
 if(!(t>=tmin && t<=tmax))return false;
 hit=vec3(t,bary.y,bary.z);return true;
}
#ifdef CAGE_V2
// A V1 tree of world bounds indexes placement records. Immediately after its
// leaves, a uvec4 per prototype locates a separate stackless local V1 tree.
void scene_query(vec3 o,vec3 d,float tmin,float tmax,bool is_shadow,bool filtered,uint mask) {
 info=vec4(-1.);
 uvec4 top=tree.data[0];uint i=0u;
 uint best_slot=0xffffffffu,best_id=0xffffffffu;
 while(i<top.x) {
  uvec4 lo=tree.data[1u+2u*i],hi=tree.data[2u+2u*i];
  if(!cage_box(uintBitsToFloat(lo.xyz),uintBitsToFloat(hi.xyz),o,d,tmin,tmax)){i=lo.w;continue;}
  uint count=hi.w>>29u,first=hi.w&0x1fffffffu;
  for(uint j=0u;j<count;j++){
   uint slot=tree.data[top.y+3u*(first+j)].w, rec=10u*slot;
   vec4 meta=face.albedo[rec+1u];
   if(filtered && (is_shadow ? (meta.y==0. || (uint(meta.x)&mask)==0u) : meta.y==3.))continue;
   vec4 x=face.albedo[rec+5u],y=face.albedo[rec+6u],z=face.albedo[rec+7u];
   vec3 delta=o-vec3(x.w,y.w,z.w);
   vec3 origin=vec3(dot(x.xyz,delta),dot(y.xyz,delta),dot(z.xyz,delta));
   // Keep the length. Normalization would change the distance interval for scaled copies.
   vec3 dir=vec3(dot(x.xyz,d),dot(y.xyz,d),dot(z.xyz,d));
   uint proto=uint(face.albedo[rec+9u].x);
   uint root=tree.data[top.y+3u*top.z+proto].x;
   uvec4 h=tree.data[root];
   uint k=0u;
   while(k<h.x){
    uvec4 a=tree.data[root+1u+2u*k],b=tree.data[root+2u+2u*k];
    if(!cage_box(uintBitsToFloat(a.xyz),uintBitsToFloat(b.xyz),origin,dir,tmin,tmax)){k=a.w;continue;}
    uint n=b.w>>29u,start=b.w&0x1fffffffu;
    for(uint l=0u;l<n;l++){
     uint q=root+h.y+3u*(start+l);
     uvec4 v=tree.data[q];vec3 hit;
     if(!cage_triangle(uintBitsToFloat(v.xyz)-origin,uintBitsToFloat(tree.data[q+1u].xyz)-origin,
         uintBitsToFloat(tree.data[q+2u].xyz)-origin,dir,tmin,tmax,hit))continue;
     if(hit.x==tmax && (slot>best_slot || (slot==best_slot && v.w>=best_id)))continue;
     if(!mask_accepts(rec,uint(meta.z)+v.w,hit.yz))continue;
     record_base=rec;info=vec4(meta.z+float(v.w),hit);
     if(is_shadow)return;
     tmax=hit.x;best_slot=slot;best_id=v.w;
    }
    k++;
   }
  }
  i++;
 }
}
#else
void scene_query(vec3 o,vec3 d,float tmin,float tmax,bool is_shadow,bool filtered,uint mask) {
 info=vec4(-1.);
 uvec4 header=tree.data[0];uint i=0u,best_id=0xffffffffu;
 vec3 inv_d=1./d;
 bool finite_inv=!any(isinf(inv_d))&&!any(isnan(inv_d));
 while(i<header.x){
  uvec4 lo=tree.data[1u+2u*i],hi=tree.data[2u+2u*i];
  vec3 bmin=uintBitsToFloat(lo.xyz),bmax=uintBitsToFloat(hi.xyz);
  if(!(finite_inv ? cage_box_finite(bmin,bmax,o,inv_d,tmin,tmax) : cage_box(bmin,bmax,o,d,tmin,tmax))){i=lo.w;continue;}
  uint count=hi.w>>29u,first=hi.w&0x1fffffffu;
  for(uint j=0u;j<count;j++){
   uint k=header.y+3u*(first+j);uvec4 a=tree.data[k];uint id=a.w;
   if(filtered){
    int mode=int(geom.normal[id*8u+1u].w);
    if(is_shadow ? (mode==0||(uint(geom.normal[id*8u].w)&mask)==0u) : mode==3)continue;
   }
   vec3 hit;
   if(cage_triangle(uintBitsToFloat(a.xyz)-o,uintBitsToFloat(tree.data[k+1u].xyz)-o,uintBitsToFloat(tree.data[k+2u].xyz)-o,d,tmin,tmax,hit)
     && (hit.x<tmax || id<best_id)) {
    info=vec4(float(id),hit);if(is_shadow)return;
    tmax=hit.x;best_id=id;
   }
  }
  i++;
 }
}
#endif
#endif
vec3 swatch(int layer,ivec2 p,bool repeat_uv){p=repeat_uv?ivec2((p.x%128+128)%128,(p.y%128+128)%128):clamp(p,ivec2(0),ivec2(127));vec3 c=unpackUnorm4x8(tex.rgba[layer*16384+p.y*128+p.x]).rgb;return mix(c/12.92,pow((c+.055)/1.055,vec3(2.4)),greaterThan(c,vec3(.04045)));}
// Mesh colors are stored in the same RGB8 space as the original vertex
// stream. Decode sRGB per vertex before interpolation, as BaseMaterial3D does.
// V2 tests cutout coverage before selecting a closest hit or accepting a shadow.
vec3 corner_rgb(float code,bool srgb) {
 vec3 c=unpackUnorm4x8(uint(code)).bgr;
 return srgb?mix(c/12.92,pow((c+.055)/1.055,vec3(2.4)),greaterThan(c,vec3(.04045))):c;
}
vec3 pigment(int id,vec2 bary) {
#ifdef CAGE_V2
 vec3 rgb=face.albedo[record_base].rgb;
 vec4 a=geom.normal[id*6+4],b=geom.normal[id*6+5];
 int flags=int(face.albedo[record_base+2u].y);
 bool srgb=(flags&32)!=0;
 vec3 tint=face.albedo[record_base+8u].rgb;
 vec3 c0=corner_rgb(geom.normal[id*6+1].w,false)*tint;
 vec3 c1=corner_rgb(geom.normal[id*6+2].w,false)*tint;
 vec3 c2=corner_rgb(geom.normal[id*6+3].w,false)*tint;
 if((flags&16)==0)c0=c1=c2=tint;
 if(srgb){
  c0=mix(c0/12.92,pow((c0+.055)/1.055,vec3(2.4)),greaterThan(c0,vec3(.04045)));
  c1=mix(c1/12.92,pow((c1+.055)/1.055,vec3(2.4)),greaterThan(c1,vec3(.04045)));
  c2=mix(c2/12.92,pow((c2+.055)/1.055,vec3(2.4)),greaterThan(c2,vec3(.04045)));
 }
 rgb*=c0*(1.-bary.x-bary.y)+c1*bary.x+c2*bary.y;
 if((flags&64)!=0){
  vec2 leaf_uv=binding_uv(record_base,uint(id),bary);
  rgb*=(.72+.75*sample_mask(record_base,leaf_uv).x)*mix(.75,1.,leaf_uv.y);
 }
 b.z=face.albedo[record_base+3u].w;
 b.w=face.albedo[record_base+8u].w;
#else
 vec3 rgb=face.albedo[id].rgb;
 vec4 a=geom.normal[id*8+4],b=geom.normal[id*8+5];
 int flags=int(geom.normal[id*8+3].w);
 if((flags&16)!=0){
  bool srgb=(flags&32)!=0;
  rgb*=corner_rgb(abs(b.w)-1.,srgb)*(1.-bary.x-bary.y)
      +corner_rgb(geom.normal[id*8+6].w,srgb)*bary.x
      +corner_rgb(geom.normal[id*8+7].w,srgb)*bary.y;
 }
#endif
 int layer=int(b.z);
 if(layer<0)return rgb;
 vec2 uv=a.xy*(1.-bary.x-bary.y)+a.zw*bary.x+b.xy*bary.y;
#ifdef CAGE_V2
 vec4 uv_transform=face.albedo[record_base+4u];
 uv=uv*uv_transform.xy+uv_transform.zw;
#endif
 bool rep=b.w>.5;
 vec2 pos=(rep?fract(uv):clamp(uv,vec2(0),vec2(1)))*128.-.5;
 ivec2 p=ivec2(floor(pos));
 vec2 f=fract(pos);
 return rgb*mix(mix(swatch(layer,p,rep),swatch(layer,p+ivec2(1,0),rep),f.x),
                mix(swatch(layer,p+ivec2(0,1),rep),swatch(layer,p+ivec2(1),rep),f.x),f.y);
}

uint uhash(uint v){v^=v>>16;v*=0x7feb352du;v^=v>>15;v*=0x846ca68bu;return v^(v>>16);}
float draw(inout uint state){state=uhash(state+0x9e3779b9u);return float(state>>8)*(1./16777216.);}
// A stratified cosine lobe, not one unrelated RNG direction per pixel. The
// glossy Scene RT quadrature is surface-coherent, so a resting image does not
// sparkle. Diffuse PT changes its scrambled strata across frames for convergence.
vec3 cosine_lobe(vec3 n,vec2 xi){float a=xi.x;float b=xi.y*6.28318530718;
 vec3 t=normalize(cross(abs(n.z)<.9?vec3(0,0,1):vec3(1,0,0),n));
 return sqrt(a)*(t*cos(b)+cross(n,t)*sin(b))+n*sqrt(1.-a);}
vec2 path_stratum(uint j,uint count,uint scramble,int bounce){
 uint st=uhash(scramble+uint(bounce)*0x9e3779b9u);vec2 shift=vec2(draw(st),draw(st));
 return fract(vec2((float(j)+.5)/float(count),float(bitfieldReverse(j))*2.3283064365386963e-10)+shift);
}
// Stratify across both one pixel and neighboring pixels. A fixed sequence in
// screen space avoids static-camera sparkle; front-surface-aware composition
// gathers adjacent complementary strata only on the same rough receiver.
vec2 glossy_stratum(ivec2 px,uint j,uint count){
 uint k=uint((px.x&1)+2*(px.y&1));uint index=j+count*k;
 return vec2((float(j)+(.5+float(k))*.25)/float(count),
             fract(float(bitfieldReverse(index))*2.3283064365386963e-10+.25*float(k)+.1027));
}
// Isotropic GGX visible-normal sampling. The old linear blend with a cosine
// direction made even broad dielectrics reproduce crisp copies of the scene.
// Return the bounded Smith G2/G1 throughput for a sampled visible normal.
vec3 glossy_direction(vec3 n,vec3 v,float rough,vec2 xi,out float vh,out float visibility) {
 vec3 t=normalize(cross(abs(n.z)<.9?vec3(0,0,1):vec3(1,0,0),n));
 vec3 b=cross(n,t);mat3 basis=mat3(t,b,n);vec3 ve=transpose(basis)*v;
 float alpha=max(.001,rough*rough);
 vec3 h=normalize(vec3(ve.xy*alpha,max(ve.z,.0001)));
 vec3 t1=h.z<.99999?normalize(vec3(-h.y,h.x,0)):vec3(1,0,0),t2=cross(h,t1);
 vec2 p=sqrt(xi.x)*vec2(cos(6.28318530718*xi.y),sin(6.28318530718*xi.y));
 p.y=mix(sqrt(max(0.,1.-p.x*p.x)),p.y,.5+.5*h.z);
 h=p.x*t1+p.y*t2+sqrt(max(0.,1.-dot(p,p)))*h;
 vec3 m=basis*normalize(vec3(alpha*h.xy,max(h.z,0.)));
 vec3 l=reflect(-v,m);vh=clamp(dot(v,m),0.,1.);
 float nv=max(dot(n,v),.0001),nl=max(dot(n,l),0.),a2=alpha*alpha;
 float v1=sqrt(a2+(1.-a2)*nv*nv)/nv;
 visibility=nl<=0.?0.:(1.+v1)/(v1+sqrt(a2+(1.-a2)*nl*nl)/max(nl,.00001));
 return l;
}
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
 for(int k=0;k<6;k++){vec3 p=o+t*d;float h=wave(p.xz,cfg,cam.waters[j+4].w,g);float f=p.y-h;float df=d.y-dot(g,d.xz);if(abs(df)<.00001)break;
  float candidate=clamp(t-f/df,lo,hi);
#ifdef CAGE_V2
  // Only an exact fixed point may leave early. No residual tolerance.
  if(candidate==t)break;
#endif
  t=candidate;
 }
 vec3 p=o+t*d;float h=wave(p.xz,cfg,cam.waters[j+4].w,g);
 if(t<=.0005||t>=maxt||any(greaterThan(abs(p.xz),cfg.xy))||abs(p.y-h)>.005+cfg.z*.035)return false;
 n=normalize(transpose(invM)*vec3(-g.x,1.,-g.y));if(dot(n,rd)>0.)n=-n;return true;
}
vec2 depth_gradient(vec3 n,vec3 point,vec2 dims) {
 vec4 plane=transpose(cam.inv)*vec4(n,-dot(n,point));
 return abs(plane.z)>1e-8 ? clamp(-2.*plane.xy/(plane.z*dims),vec2(-1.),vec2(1.)):vec2(0);
}
#ifdef CAGE_V2
uint surface_key(int primitive) { return uint(face.albedo[record_base+1u].w); }
#else
uint surface_key(int primitive) { return uint(geom.normal[primitive*8+7].z); }
#endif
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
 ivec2 dims=ivec2(CAGE_DIMS);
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
 scene_query(origin,dir,.0005,ray_length,true,filtered,caster_mask);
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
 bool sampled;
};
vec4 cached_primary_hit; // per invocation, shared by every secondary stratum
Traced trace_sample(vec2 uv,vec2 dims,uint seed,uint j,uint spp,bool direct_only){
 uint rng=uhash(seed+j);bool sampled=false;uint demodulator=0u;
 vec3 o=world(uv,1.0),farP=world(uv,.00001),d=normalize(farP-o);
 float depth=-1.,eps=.0005,far_t=distance(farP,o);
 vec2 slope=vec2(0);
 uint primary=0u;
 vec3 first_point=vec3(0),first_normal=vec3(0,0,1);
 uvec4 target=uvec4(0);
 bool first_reflect=false,deterministic=true,delta_primary=false,rough_target=false;
 vec3 direct=vec3(0),indirect=vec3(0),wt=vec3(1);
 for(int b=0;b<3;b++){
  if(b==0 && j>0u){
   info=cached_primary_hit;
#ifdef CAGE_V2
   record_base=cached_record;
#endif
  }
  else {
   scene_query(o,d,eps,far_t,false,(int(cam.ambient.w)&2)!=0,0u);
   if(b==0)cached_primary_hit=info;
#ifdef CAGE_V2
   if(b==0)cached_record=record_base;
#endif
  }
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
  if(b==1 && first_reflect){
   // A changing sampled rough-reflection target is not a disocclusion of the
   // receiver. Temporal/spatial reuse belongs to its integrated lobe.
   target=rough_target?uvec4(0u,0u,2u,uint(delta_primary)):uvec4(id<0?0u:surface_key(id),floatBitsToUint(max(info.y,0.)),1u,uint(delta_primary));
  }
  if(id<0){
   if(b>0 && !delta_primary)accumulate_flux(wt*mix(cam.ground.rgb,cam.sky.rgb,clamp(.5+d.y*.5,0.,1.)),deterministic,direct,indirect);
   // Ordinary primary pixels already contain raster environment/IBL. A miss
   // must preserve that existing lighting, not add the sky a second time.
   break;
  }
#ifdef CAGE_V2
  bool mirror=face.albedo[record_base].a>.5;
#else
  bool mirror=face.albedo[id].a>.5;
#endif
  if(b==0 && ((cam.limits.z==1. && !mirror)||(cam.ground.w<.5 && mirror)))break;
  vec3 hit=o+d*info.y;
#ifdef CAGE_V2
  mat3 normal_matrix=mat3(face.albedo[record_base+5u].xyz,face.albedo[record_base+6u].xyz,face.albedo[record_base+7u].xyz);
  vec3 gn=normalize(normal_matrix*geom.normal[id*6].xyz)*face.albedo[record_base+9u].y;
  vec3 n=normalize(normal_matrix*geom.normal[id*6+1].xyz)*(1.-info.z-info.w)
         +normalize(normal_matrix*geom.normal[id*6+2].xyz)*info.z+normalize(normal_matrix*geom.normal[id*6+3].xyz)*info.w;
#else
  vec3 gn=geom.normal[id*8].xyz;
  vec3 n=geom.normal[id*8+1].xyz*(1.-info.z-info.w)+geom.normal[id*8+2].xyz*info.z+geom.normal[id*8+3].xyz*info.w;
#endif
  n=dot(n,n)>1e-10?normalize(n):gn;
  if(dot(gn,d)>0.)gn=-gn;if(dot(n,gn)<0.)n=-n;
  if(b==0){
   vec4 p=cam.pv*vec4(hit,1.);depth=p.z/p.w;primary=surface_key(id);
   slope=depth_gradient(gn,hit,vec2(dims));first_point=hit;first_normal=n;
   delta_primary=cam.limits.x>=0. && !mirror;
   target.w=uint(delta_primary);
  }
  o=hit+gn*eps;far_t=cam.limits.y;
#ifdef CAGE_V2
  vec3 emission=face.albedo[record_base+3u].rgb;
  vec2 material=clamp(face.albedo[record_base+2u].zw,vec2(0),vec2(1));
  uint receiver=uint(face.albedo[record_base+1u].x);
  float specular=face.albedo[record_base+2u].x;
  int styles=int(face.albedo[record_base+2u].y);
#else
  vec3 emission=geom.normal[id*8+6].rgb;
  vec2 material=clamp(geom.normal[id*8+7].rg,vec2(0),vec2(1));
  uint receiver=uint(geom.normal[id*8].w);
  float specular=geom.normal[id*8+2].w;
  int styles=int(geom.normal[id*8+3].w);
#endif
  if((styles&1024)!=0)emission*=pigment(id,info.zw);
  if(b!=0 || !delta_primary)accumulate_flux(wt*emission*cam.sunColor.w,deterministic,direct,indirect);
  if(mirror){if(b==0)first_reflect=true;if(cam.limits.z==2. && b>0){direct+=wt*cam.sky.rgb;break;}d=reflect(d,n);continue;}
  vec3 base=pigment(id,info.zw);
#ifdef CAGE_V2
  if((styles&128)!=0 && (b!=0 || !delta_primary))
   accumulate_flux(wt*base*.125*cam.sunColor.w,deterministic,direct,indirect);
  if((styles&512)!=0){
   // Brushed v1. Approximate the raster derivative by the footprint of
   // the transformed ray at the hit. No screen derivatives in a ray stage.
   vec2 brush=face.albedo[record_base+9u].zw;
   vec3 origin=vec3(face.albedo[record_base+5u].w,face.albedo[record_base+6u].w,face.albedo[record_base+7u].w);
   vec3 local=transpose(normal_matrix)*(hit-origin);
   vec3 axis=normalize(vec3(.13,.91,.4));
   float width=max(.015,length(normal_matrix*axis)*info.y*(-brush.x)/max(dims.y,1.));
   float detail=sin(dot(local,axis)*(-brush.x)+sin(dot(local,vec3(26.,3.,47.)))*.22);
   float grain=brush.y*detail*(1.-smoothstep(.3,1.8,width));
   base*=1.+grain*.24;
   material.x=clamp(material.x+grain*.18,.035,1.);
  }
#endif
  float diffuse=1.-material.y;
  if(b==0 && delta_primary && cam.limits.z<.5 && (material.y<.001 || material.x>=.18)){
   // Both secondary lobes of this integrator are tinted by the primary base.
   // Rough conductors keep a narrower footprint than diffuse receivers so thin
   // glossy reflected features are not blurred into a diffuse patch. Sharp
   // conductors retain the conservative native resolver.
   float tag=material.y<.001?1.:(material.x<.42?253./255.:254./255.);
   demodulator=packUnorm4x8(vec4(sqrt(clamp(base,vec3(0),vec3(1))),tag));
  }
  // Direct light is deterministic. Use the authored light's shape, spectrum,
  // shadow opacity and layer masks; do not make an unshadowed fill cast shadows.
  vec3 lit=vec3(0);
  bool primary_raster=b==0 && delta_primary;
  if((b==0 && !primary_raster) || (b==1 && first_reflect))lit+=base*diffuse*cam.ambient.rgb;
  if(dot(n,cam.sun.xyz)>.00001 && cam.sun.w!=0. && (receiver&uint(cam.sun_policy.y))!=0u){
   // Do not apply a second shadow on top of a raster shadow. Inside its
   // cascades keep the authored Forward+ directional light, including contact
   // filtering and penumbra; outside apply only the missing visibility delta.
   float eye_z=-(cam.view*vec4(hit,1.)).z;
   if(!primary_raster || (cam.limits.x>0. && eye_z>cam.limits.x)){
    float shadow=shadow_visibility(o,cam.sun.xyz,far_t,cam.sun_policy.x,uint(cam.sun_policy.z));
    float extension=smoothstep(cam.limits.x,cam.limits.x+max(.5,cam.limits.x*.05),eye_z);
    float change=primary_raster?(shadow-1.)*extension:shadow;
    lit+=change*cam.sun.w*cam.sunColor.rgb*direct_brdf(base,material,specular,styles,n,-d,cam.sun.xyz,cam.sun_policy.w);
   }
  }
  // The native material, lightmap, probes, local lights, and local shadow
  // maps are already in the primary camera color (not in this truncated
  // secondary-hit light list). Never rebuild primary light from this table.
#ifdef CAGE_V2
  // Negative count locates the spatial table following the binding rows.
  // Cache the cursor locally. Shadow queries overwrite the hit payload.
  int table_base=int(max(0.,-cam.limits.w));
  int group_index=0,light_cursor=0,light_end=0;
  int group_count=table_base==0?0:int(face.albedo[table_base].x);
  for(int li=0;!primary_raster;li++){
   vec4 lp,lc,axis,rules,lod;
   if(table_base>0){
    while(light_cursor==light_end && group_index<group_count){
     int header=table_base+1+2*group_index++;
     vec4 lo=face.albedo[header],hi=face.albedo[header+1];
     if(any(lessThan(hit,lo.xyz)) || any(greaterThan(hit,hi.xyz)))continue;
     light_cursor=table_base+int(lo.w);light_end=light_cursor+5*int(hi.w);
    }
    if(light_cursor==light_end)break;
    lp=face.albedo[light_cursor];lc=face.albedo[light_cursor+1];axis=face.albedo[light_cursor+2];
    rules=face.albedo[light_cursor+3];lod=face.albedo[light_cursor+4];light_cursor+=5;
   }else{
    if(li>=int(cam.limits.w))break;
    lp=cam.lamps[li*5];lc=cam.lamps[li*5+1];axis=cam.lamps[li*5+2];rules=cam.lamps[li*5+3];lod=cam.lamps[li*5+4];
   }
#else
  for(int li=0;!primary_raster && li<int(cam.limits.w);li++){
   vec4 lp=cam.lamps[li*5],lc=cam.lamps[li*5+1],axis=cam.lamps[li*5+2],rules=cam.lamps[li*5+3],lod=cam.lamps[li*5+4];
#endif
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
   if(((styles>>2)&3)==2)break; // BaseMaterial3D.SPECULAR_DISABLED
   vec3 f0=mix(vec3(.16*specular*specular),base,material.y);
   vec3 view_dir=-d;
   float vh=clamp(dot(view_dir,n),0.,1.),visibility=1.;
   first_reflect=true;
   if(material.x>.04){
    rough_target=true;target=uvec4(0u,0u,2u,uint(delta_primary));
    if(direct_only)break;
    sampled=true;deterministic=false;
    d=glossy_direction(n,view_dir,material.x,glossy_stratum(ivec2(uv*dims),j,spp),vh,visibility);
   } else d=reflect(d,n);
   float f90=clamp(dot(f0,vec3(16.5)),material.y,1.);
   wt*=visibility*(f0+(vec3(f90)-f0)*fifth(1.-vh));
   if(max(wt.x,max(wt.y,wt.z))<.0005)break;
   continue;
  }
  if(b>=2 || direct_only)break;
  wt*=base;
  if(material.y>.001 && material.y<.9999)sampled=true;
  if(material.y>=.9999 || (material.y>.001 && draw(rng)<material.y)){
   vec3 spec=reflect(d,n);
   if(material.x<=.002){d=spec;deterministic=deterministic&&(material.y>=.9999);}
   else{sampled=true;d=normalize(mix(spec,cosine_lobe(n,path_stratum(j,spp,seed,b)),material.x*material.x));deterministic=false;}
  }else{sampled=true;d=cosine_lobe(n,path_stratum(j,spp,seed,b));deterministic=false;}
 }
 if(demodulator!=0u)target.w=demodulator;
 return Traced(depth,slope,primary,first_point,first_normal,target,direct,indirect,sampled);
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
  Traced t=trace_sample(uv,vec2(sz.dst),0u,0u,1u,true);
  if((t.target.w==0u)!=(ref.target.w==0u))continue;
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
 uvec2 px=CAGE_PIXEL,dims=CAGE_DIMS;
 if(any(greaterThanEqual(px,dims)))return;
 if(sz.flags.y!=0){refine_pixel(ivec2(px));return;}
 uint i=px.y*dims.x+px.x;
 uint rng=uhash(i+2593u+uint(cam.temporal.y)*8581u);
 vec2 uv=(vec2(px)+.5)/vec2(dims);
 uint spp=uint(clamp(sz.flags.w,1,16));
 Traced t=trace_sample(uv,vec2(dims),rng,0u,spp,false);
 if(t.sampled && spp>1u){
  vec3 dsum=t.direct,isum=t.indirect;
  for(uint j=1u;j<spp;j++){
   Traced tap=trace_sample(uv,vec2(dims),rng,j,spp,false);
   dsum+=tap.direct;isum+=tap.indirect;
  }
  t.direct=dsum/float(spp);t.indirect=isum/float(spp);
 }

 float count=1.;
 if(t.primary>0u)reuse_indirect(t.first_point,t.first_normal,t.primary,t.target,t.direct,t.indirect,count);
 t.direct=clamp(t.direct,vec3(-60000),vec3(60000));
 t.indirect=clamp(t.indirect,vec3(-60000),vec3(60000));
 current.samples[i]=PixelSample(uvec4(floatBitsToUint(t.depth),packHalf2x16(t.slope),t.primary,encode_normal(t.first_normal)),
  uvec4(packHalf2x16(t.direct.rg),packHalf2x16(vec2(t.direct.b,count)),packHalf2x16(t.indirect.rg),packHalf2x16(vec2(t.indirect.b,0.))),t.target);
}
"""
const RAYGEN := HDR+"#define CAGE_NATIVE 1\n"+TRACE_BODY
const COMPUTE_TRACE := "#version 450\n"+TRACE_BODY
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
const V2_RAYGEN := HDR+"#define CAGE_NATIVE 1\n#define CAGE_V2 1\n"+TRACE_BODY
const V2_COMPUTE_TRACE := "#version 450\n#define CAGE_V2 1\n"+TRACE_BODY
const V2_MISS := HDR+V2_PAYLOAD+"layout(location=0) rayPayloadInEXT Payload p;void main(){p.ids=uvec2(0xffffffffu);}"
const V2_HIT := HDR+V2_PAYLOAD+"""
layout(location=0) rayPayloadInEXT Payload p;
hitAttributeEXT vec2 bary;
void main(){
 p.ids=uvec2(gl_InstanceCustomIndexEXT,gl_PrimitiveID);
 p.hit=vec3(gl_HitTEXT,bary);
}
"""
const V2_ANY_HIT := HDR+V2_PAYLOAD+"""
layout(set=0,binding=1,std430) readonly buffer Faces { vec4 albedo[]; } face;
layout(set=0,binding=2,std430) readonly buffer Frames { vec4 normal[]; } geom;
layout(set=0,binding=5,std430) readonly buffer Atlas { uint rgba[]; } tex;
layout(location=0) rayPayloadInEXT Payload p;
hitAttributeEXT vec2 bary;
"""+V2_MASK+"""
void main(){
 uint rec=uint(gl_InstanceCustomIndexEXT)*10u;
 vec4 meta=face.albedo[rec+1u];
 if(!mask_accepts(rec,uint(meta.z)+uint(gl_PrimitiveID),bary))ignoreIntersectionEXT;
 if(p.shadow!=0u){
  if(meta.y==0. || (uint(meta.x)&p.mask)==0u)ignoreIntersectionEXT;
 }else if(meta.y==3.)ignoreIntersectionEXT;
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
# 4 edge-aware à-trous passes in the trace domain. The unfiltered irradiance
# history remains unbiased by the reconstruction and never feeds back the blur.
const DIFFUSE := "#version 450\n"+SURFACE_HISTORY+"""
layout(local_size_x=8,local_size_y=8) in;
layout(set=0,binding=0,std430) readonly buffer Current {PixelSample sample_data[];} buf;
layout(set=0,binding=1,std430) readonly buffer Source {uvec2 flux[];} src;
layout(set=0,binding=2,std430) writeonly buffer Dest {uvec2 flux[];} dst;
layout(push_constant,std430) uniform K {ivec2 dims;int step_size;int first;} k;
bool eligible(PixelSample p){
 return p.position.z!=0u && ((p.target.w>>24)!=0u || p.target.z==1u);
}
vec3 signal_at(int idx,PixelSample p){
 return k.first!=0?indirect_color(p)/bounce_albedo(p):unpack_bounce(src.flux[idx]);
}
void save_flux(int idx,vec3 c,float variance){
 c=clamp(c,vec3(-60000),vec3(60000));
 dst.flux[idx]=uvec2(packHalf2x16(c.rg),packHalf2x16(vec2(c.b,clamp(variance,0.,60000.))));
}
void main(){
 ivec2 xy=ivec2(gl_GlobalInvocationID.xy);if(any(greaterThanEqual(xy,k.dims)))return;
 int idx=xy.y*k.dims.x+xy.x;PixelSample p=buf.sample_data[idx];
 vec3 center=signal_at(idx,p);
 uint type=p.target.w>>24;
 bool beyond_lobe=(type==253u && k.step_size>2) || (type==254u && k.step_size>4);
 if(!eligible(p) || beyond_lobe){save_flux(idx,center,k.first==0?unpackHalf2x16(src.flux[idx].y).y:0.);return;}
 vec3 sum=vec3(0),n=decode_normal(p.position.w),peak=vec3(0);
 float total=0.,second=0.,propagated=0.,z=uintBitsToFloat(p.position.x),py=luma(center),peak_y=0.,peak_w=0.;
 float pv=k.first==0?unpackHalf2x16(src.flux[idx].y).y:0.;
 int count=0;
 for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++){
  ivec2 offset=k.step_size*ivec2(x,y),q=xy+offset;
  if(any(lessThan(q,ivec2(0)))||any(greaterThanEqual(q,k.dims)))continue;
  int i=q.y*k.dims.x+q.x;PixelSample a=buf.sample_data[i];
  if(a.position.z!=p.position.z || !same_target(p.target,a.target,.04) || (p.target.w>>24)!=(a.target.w>>24))continue;
  float n_dot=dot(n,decode_normal(a.position.w));if(n_dot<.91)continue;
  float err=abs(plane_depth(a,-vec2(offset))-z);
  if(err>max(2e-6,.003*z))continue;
  if(k.step_size>=4){
   ivec2 middle=xy+offset/2;PixelSample m=buf.sample_data[middle.y*k.dims.x+middle.x];
   if(m.position.z!=p.position.z || !same_target(p.target,m.target,.05))continue;
  }
  vec3 c=signal_at(i,a);float cy=luma(c);
  float w=(x==0?2.:1.)*(y==0?2.:1.)*pow(max(0.,n_dot),16.);
  float av=k.first==0?unpackHalf2x16(src.flux[i].y).y:0.;
  // The initial neighborhood estimates variance BEFORE applying a radiometric
  // gate. A lone cold sample cannot declare itself an edge and freeze the noise.
  if(k.first==0){
   float sigma=.006+.12*max(py,cy)+2.5*sqrt(max(pv,av));
   w*=exp(-abs(cy-py)/sigma);
  }
  // Direct light is an edge guide on a traced mirror, never a filtered signal.
  if(p.target.z==1u){
   float da=luma(direct_color(a)),dp=luma(direct_color(p));
   w*=exp(-abs(da-dp)/(.015+.15*max(da,dp)));
  }
  sum+=w*c;total+=w;second+=w*cy*cy;propagated+=w*w*av;count++;
  if(cy>peak_y){peak_y=cy;peak_w=w;peak=c;}
 }
 if(total<.001){save_flux(idx,center,pv);return;}
 if(k.first!=0 && count>=6 && total-peak_w>1.){
  float other=luma((sum-peak*peak_w)/(total-peak_w));
  float bound=.04+5.*other;
  if(peak_y>bound)sum-=peak*peak_w*(1.-max(.25,bound/peak_y));
 }
 vec3 avg=sum/total;float v=max(0.,second/total-luma(avg)*luma(avg));
 // Retain genuine illumination boundaries at coarser strides; do not broaden
 // a converged, stable (low variance) indirect shadow edge indiscriminately.
 float mix_in=k.first!=0?1.:clamp(.65+3.5*sqrt(max(pv,0.))/(.04+py),.65,1.);
 save_flux(idx,mix(center,avg,mix_in),max(propagated/(total*total),v*.32));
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
layout(set=0,binding=6,std430) readonly buffer ReconstructedBounce {uvec2 flux[];} reconstructed;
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
  vec3 gi=(sz.flags.w!=0 && ((p.target.w>>24)!=0u || p.target.z==1u))
   ?unpack_bounce(reconstructed.flux[sz.flags.w!=0?q.y*sz.src.x+q.x:0])*bounce_albedo(p):indirect_color(p);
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
   result=vec3(unpackHalf2x16(aa.x),d.x)+vec3(unpackHalf2x16(aa.z),w.x)+d.y*bounce+(1.-w.y)*(ref.target.w==0u?old.rgb:vec3(0));
  }
 }
 // Preserve native primary direct lighting at the original pixel resolution.
 // For regular surfaces the ray pass stores only measured lighting corrections.
 if(ref.target.w!=0u)result+=old.rgb;
 imageStore(hdr,px,vec4(clamp(result,vec3(0),vec3(65000)),old.a));
}
"""
