R"GLSL(#version 310 es
precision highp float;
precision highp int;
layout(local_size_x=64) in;
struct Tri { vec4 a,b,c; uvec4 ids; };
struct Node { vec4 lo,hi; uvec4 ix; };
struct Ray { vec4 o,d; };
struct Hit { vec4 tuv; uvec4 ids; };
layout(std430,binding=0) readonly buffer Triangles { Tri tris[]; };
layout(std430,binding=1) readonly buffer Nodes { Node nodes[]; };
layout(std430,binding=2) readonly buffer Rays { Ray rays[]; };
layout(std430,binding=3) writeonly buffer Hits { Hit hits[]; };
uniform uint n_rays,n_nodes,any_hit;
bool box_hit(Node n,Ray r,float best){
 float a=r.o.w,b=best;
 for(int k=0;k<3;k++){
  if(r.d[k]==0.0){if(r.o[k]<n.lo[k]||r.o[k]>n.hi[k])return false;}
  else {float t0=(n.lo[k]-r.o[k])/r.d[k],t1=(n.hi[k]-r.o[k])/r.d[k];
   // Permit conservative box rounding. Triangle tests still use inclusive requested interval.
   float mn=min(t0,t1),mx=max(t0,t1);a=max(a,mn-abs(mn)*4e-7);b=min(b,mx+abs(mx)*4e-7);}
  if(a>b)return false;
 }return true;
}
bool tri_hit(Tri t,Ray r,float best,out vec3 result){
 int z=0;if(abs(r.d.y)>abs(r.d.x))z=1;if(abs(r.d.z)>abs(r.d[z]))z=2;
 int x=(z+1)%3,y=(x+1)%3;if(r.d[z]<0.0){int tmp=x;x=y;y=tmp;}
 vec3 a=t.a.xyz-r.o.xyz,b=t.b.xyz-r.o.xyz,c=t.c.xyz-r.o.xyz;
 vec2 sh=vec2(r.d[x],r.d[y])/r.d[z];
 vec2 aa=vec2(a[x],a[y])-sh*a[z],bb=vec2(b[x],b[y])-sh*b[z],cc=vec2(c[x],c[y])-sh*c[z];
 vec3 uvw=vec3(bb.x*cc.y-bb.y*cc.x,cc.x*aa.y-cc.y*aa.x,aa.x*bb.y-aa.y*bb.x);
 if((any(lessThan(uvw,vec3(0.0)))&&any(greaterThan(uvw,vec3(0.0)))))return false;
 float det=uvw.x+uvw.y+uvw.z;if(det==0.0)return false;
 vec3 bary=uvw/det;float d=dot(bary,vec3(a[z],b[z],c[z]))/r.d[z];
 if(!(d>=r.o.w && d<=best))return false;
 result=vec3(d,bary.y,bary.z);return true;
}
void main(){uint k=gl_GlobalInvocationID.x;if(k>=n_rays)return;Ray r=rays[k];
 vec3 best=vec3(r.d.w,0,0);uvec2 ids=uvec2(0xffffffffu);uint i=0u;
 while(i<n_nodes){Node n=nodes[i];if(!box_hit(n,r,best.x)){i=n.ix.z;continue;}
  for(uint j=0u;j<n.ix.y;j++){Tri t=tris[n.ix.x+j];vec3 hit;
   if(tri_hit(t,r,best.x,hit)&&(hit.x<best.x||t.ids.x<ids.x)){best=hit;ids=t.ids.xy;
    if(any_hit!=0u){hits[k].tuv=vec4(best,0);hits[k].ids=uvec4(ids,0u,0u);return;}
   }}
  i++;
 } hits[k].tuv=vec4(best,0);hits[k].ids=uvec4(ids,0u,0u);
}
)GLSL"
