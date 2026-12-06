#include "internal.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cstddef>
#include <limits>
#include <new>
namespace {
using namespace fc;
static float axis(const V4& a,int k){return k==0?a.x:k==1?a.y:a.z;}
static float axis(fcrt_vec3 a,int k){return k==0?a.x:k==1?a.y:a.z;}
static V4 cv(fcrt_vec3 a){return {a.x,a.y,a.z,0};}
static void grow(V4& a,V4& b,const V4& p){
 a.x=std::min(a.x,p.x); a.y=std::min(a.y,p.y); a.z=std::min(a.z,p.z);
 b.x=std::max(b.x,p.x); b.y=std::max(b.y,p.y); b.z=std::max(b.z,p.z);
}
static uint32_t build(Mesh& m,uint32_t s,uint32_t e){
 const uint32_t idx=(uint32_t)m.nodes.size(); m.nodes.emplace_back();
 V4 lo={1e30f,1e30f,1e30f,0},hi={-1e30f,-1e30f,-1e30f,0},cl=lo,ch=hi;
 for(uint32_t i=s;i<e;i++){auto& t=m.tris[i]; grow(lo,hi,t.a);grow(lo,hi,t.b);grow(lo,hi,t.c);
   grow(cl,ch,{(t.a.x+t.b.x+t.c.x)/3,(t.a.y+t.b.y+t.c.y)/3,(t.a.z+t.b.z+t.c.z)/3,0});}
 Node n={lo,hi,s,e-s,0,0};
 if(e-s>4){int k=0;for(int a=1;a<3;a++)if(axis(ch,a)-axis(cl,a)>axis(ch,k)-axis(cl,k))k=a;
 uint32_t mid=s+(e-s)/2;
 std::nth_element(m.tris.begin()+s,m.tris.begin()+mid,m.tris.begin()+e,[k](const T& a,const T& b){
 auto c=[k](const T& t){return axis(t.a,k)+axis(t.b,k)+axis(t.c,k);};float x=c(a),y=c(b);return x<y||(x==y&&a.primitive<b.primitive);});
 n.count=0;build(m,s,mid);build(m,mid,e);}
 n.escape=(uint32_t)m.nodes.size();m.nodes[idx]=n;return idx;
}
bool okvec(fcrt_vec3 v){return std::isfinite(v.x)&&std::isfinite(v.y)&&std::isfinite(v.z)&&std::max({std::abs(v.x),std::abs(v.y),std::abs(v.z)})<=1e8f;}
bool okray(const fcrt_ray&r){return okvec(r.origin)&&okvec(r.direction)&&std::max({std::abs(r.direction.x),std::abs(r.direction.y),std::abs(r.direction.z)})>=1e-8f&&
 std::isfinite(r.t_min)&&std::isfinite(r.t_max)&&r.t_min>=0&&r.t_max>=r.t_min&&r.t_max<=1e20f;}
struct Ray {
 double o[3],d[3],inv[3],sx,sy,sz; int kx,ky,kz; double near_,far_;
 explicit Ray(const fcrt_ray&r):near_(r.t_min),far_(r.t_max){for(int i=0;i<3;i++){o[i]=axis(r.origin,i);d[i]=axis(r.direction,i);inv[i]=d[i]!=0?1/d[i]:0;}
 kz=0;for(int i=1;i<3;i++)if(std::abs(d[i])>std::abs(d[kz]))kz=i;kx=(kz+1)%3;ky=(kx+1)%3;if(d[kz]<0)std::swap(kx,ky);
 sx=d[kx]/d[kz];sy=d[ky]/d[kz];sz=inv[kz];}
};
bool box(const Node&n,const Ray&r,double best){double lo=r.near_,hi=best;
 for(int k=0;k<3;k++){double a=axis(n.lo,k)-r.o[k],b=axis(n.hi,k)-r.o[k];if(r.d[k]==0){if(a>0||b<0)return false;continue;}
 a*=r.inv[k];b*=r.inv[k];if(a>b)std::swap(a,b);lo=std::max(lo,a);hi=std::min(hi,b);if(lo>hi)return false;}return true;}
bool triangle(const T&t,const Ray&r,double best,double& dist,double& u,double& v){
 auto rel=[&](const V4& p,int k){return double(axis(p,k))-r.o[k];};
 double az=rel(t.a,r.kz),bz=rel(t.b,r.kz),cz=rel(t.c,r.kz);
 double ax=rel(t.a,r.kx)-r.sx*az,ay=rel(t.a,r.ky)-r.sy*az,bx=rel(t.b,r.kx)-r.sx*bz,by=rel(t.b,r.ky)-r.sy*bz,cx=rel(t.c,r.kx)-r.sx*cz,cy=rel(t.c,r.ky)-r.sy*cz;
 double w=bx*cy-by*cx,p=cx*ay-cy*ax,q=ax*by-ay*bx;
 if((w<0||p<0||q<0)&&(w>0||p>0||q>0))return false;
 double det=w+p+q;if(det==0)return false;
 dist=(w*az+p*bz+q*cz)*r.sz/det;if(dist<r.near_||dist>best)return false;
 u=p/det;v=q/det;return true;
}
void cpu_one(const Mesh&m,const fcrt_ray& in,fcrt_hit* out,uint8_t* oc){
 Ray r(in);double best=r.far_;fcrt_hit h={(float)best,0,0,FCRT_MISS_ID,FCRT_MISS_ID};
 for(uint32_t i=0;i<m.nodes.size();){auto&n=m.nodes[i];if(!box(n,r,best)){i=n.escape;continue;}
 for(uint32_t j=0;j<n.count;j++){auto&t=m.tris[n.begin+j];double d,u,v;
 if(triangle(t,r,best,d,u,v)&&(d<best||t.primitive<h.primitive_id)){
 if(oc){*oc=1;return;}best=d;h={(float)d,(float)u,(float)v,t.primitive,t.user};}}
 ++i;}if(oc)*oc=0;else *out=h;
}
fcrt_status batch(const fcrt_scene*s,const fcrt_ray*r,uint32_t n,fcrt_hit*h,uint8_t*o){
 if(!s||n>FCRT_MAX_RAYS||(n&&(!r||(!h&&!o))))return FCRT_INVALID;
 if(!n)return FCRT_OK;
 for(uint32_t i=0;i<n;i++)if(!okray(r[i]))return FCRT_INVALID;
 try{if(s->device->other)return s->device->other->batch(s->mesh,r,n,h,o);
 for(uint32_t i=0;i<n;i++)cpu_one(s->mesh,r[i],h?h+i:nullptr,o?o+i:nullptr);
 return FCRT_OK;}catch(const std::bad_alloc&){return FCRT_NO_MEMORY;}catch(...){return FCRT_DEVICE_ERROR;}
}
void diag(char*d,uint32_t n,const char*s){if(d&&n){size_t k=std::min<size_t>(n-1,std::strlen(s));std::memcpy(d,s,k);d[k]=0;}}
}
extern "C" {
uint32_t fcrt_abi_version(){return FCRT_ABI_VERSION;}
const char* fcrt_status_name(fcrt_status s){switch(s){case FCRT_OK:return "ok";case FCRT_INVALID:return "invalid argument";case FCRT_BAD_ABI:return "ABI mismatch";case FCRT_UNSUPPORTED:return "unsupported";case FCRT_NO_MEMORY:return "out of memory";case FCRT_DEVICE_ERROR:return "device error";default:return "unknown";}}
fcrt_status fcrt_device_create(const fcrt_config*c,fcrt_device**out,char*d,uint32_t n){
 if(!out)return FCRT_INVALID;
 *out=nullptr;diag(d,n,"");if(!c||(!d&&n))return FCRT_INVALID;
 if(c->struct_size<sizeof(fcrt_config)||c->abi_version!=FCRT_ABI_VERSION){diag(d,n,"Expected ABI v1 configuration");return FCRT_BAD_ABI;}
 if(c->backend>FCRT_METAL||c->flags&~FCRT_ALLOW_SOFTWARE_COMPUTE||(c->flags&&c->backend!=FCRT_GL_COMPUTE))return FCRT_INVALID;
 try{auto p=std::make_shared<fc::Impl>();std::string reason;
 if(c->backend==FCRT_AUTO||c->backend==FCRT_CPU){p->info={FCRT_CPU,1,0,"Portable CPU / triangle BVH"};
 reason=c->backend==FCRT_AUTO?"Auto selected portable CPU (v1 policy); no graphics driver queried.":"Portable CPU selected; no graphics driver required.";}
 else if(c->backend==FCRT_GL_COMPUTE){
#ifdef FCRT_EGL
 auto res=fc::gl_create((c->flags&FCRT_ALLOW_SOFTWARE_COMPUTE)!=0,*p,reason);if(res!=FCRT_OK){diag(d,n,reason.c_str());return res;}
#else
 diag(d,n,"OpenGL ES compute adapter is not compiled; no substitution.");return FCRT_UNSUPPORTED;
#endif
 }else{diag(d,n,c->backend==FCRT_DXR?"DXR adapter not implemented in ABI v1; no substitution.":"Metal RT adapter not implemented in ABI v1; no substitution.");return FCRT_UNSUPPORTED;}
 auto dev=new fcrt_device{std::move(p)};*out=dev;diag(d,n,reason.c_str());return FCRT_OK;
 }catch(const std::bad_alloc&){return FCRT_NO_MEMORY;}catch(...){return FCRT_DEVICE_ERROR;}}
void fcrt_device_destroy(fcrt_device*d){delete d;}
fcrt_status fcrt_device_info(const fcrt_device*d,fcrt_info*out){if(!d||!out)return FCRT_INVALID;*out=d->ptr->info;return FCRT_OK;}
fcrt_status fcrt_scene_create(const fcrt_device*d,const fcrt_triangle*t,uint32_t n,fcrt_scene**out){
 if(!out)return FCRT_INVALID;
 *out=nullptr;if(!d||n>FCRT_MAX_TRIANGLES||(n&&!t))return FCRT_INVALID;
 try{auto s=std::make_unique<fcrt_scene>();s->device=d->ptr;s->mesh.tris.reserve(n);
 for(uint32_t i=0;i<n;i++){if(!okvec(t[i].a)||!okvec(t[i].b)||!okvec(t[i].c))return FCRT_INVALID;
 s->mesh.tris.push_back({cv(t[i].a),cv(t[i].b),cv(t[i].c),i,t[i].user_id});}
 if(n)build(s->mesh,0,n);
 *out=s.release();return FCRT_OK;
 }catch(const std::bad_alloc&){return FCRT_NO_MEMORY;}catch(...){return FCRT_DEVICE_ERROR;}}
void fcrt_scene_destroy(fcrt_scene*s){delete s;}
fcrt_status fcrt_trace(const fcrt_scene*s,const fcrt_ray*r,uint32_t n,fcrt_hit*h){return batch(s,r,n,h,nullptr);}
fcrt_status fcrt_occluded(const fcrt_scene*s,const fcrt_ray*r,uint32_t n,uint8_t*o){return batch(s,r,n,nullptr,o);}
}
