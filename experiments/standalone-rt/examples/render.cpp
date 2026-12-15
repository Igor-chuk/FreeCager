#include "fcrt.h"
#include <vector>
#include <array>
#include <map>
#include <tuple>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <algorithm>
#include <string>
using V=fcrt_vec3;
V operator+(V a,V b){return {a.x+b.x,a.y+b.y,a.z+b.z};} V operator-(V a,V b){return {a.x-b.x,a.y-b.y,a.z-b.z};}V operator*(V a,float k){return {a.x*k,a.y*k,a.z*k};}
V had(V a,V b){return {a.x*b.x,a.y*b.y,a.z*b.z};}float dot(V a,V b){return a.x*b.x+a.y*b.y+a.z*b.z;}V cross(V a,V b){return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}V norm(V v){return v*(1/std::sqrt(dot(v,v)));}
static constexpr float pi=3.1415926536f;
enum M:unsigned { FLOOR=1,WALL,RIB,BRASS,MIRROR,LEG,PED,TEAL,CLAY,PAPER,GLOW,ART,ART_DARK,PLINTH,BACKDROP,INLAY };
struct World {
 std::vector<fcrt_triangle> tris; std::vector<std::array<V,3>> smooth;
 void normals(){using K=std::tuple<int,int,int,unsigned>;std::map<K,V> sum;auto key=[](V v,unsigned m){return K{int(std::lround(v.x*10000)),int(std::lround(v.y*10000)),int(std::lround(v.z*10000)),m};};
 auto curved=[](unsigned m){return m==ART||m==ART_DARK||m==TEAL||m==CLAY;};smooth.resize(tris.size());
 for(auto&t:tris)if(curved(t.user_id)){V n=cross(t.b-t.a,t.c-t.a);for(auto p:{t.a,t.b,t.c}){auto& v=sum[key(p,t.user_id)];v=v+n;}}
 for(size_t i=0;i<tris.size();i++){auto&t=tris[i];int j=0;for(auto p:{t.a,t.b,t.c}){V n=curved(t.user_id)?sum[key(p,t.user_id)]:cross(t.b-t.a,t.c-t.a);smooth[i][j++]=dot(n,n)>1e-14f?norm(n):V{0,1,0};}}}
 void tri(V a,V b,V c,M m){tris.push_back({a,b,c,m});}
 void quad(V a,V b,V c,V d,M m){tri(a,b,c,m);tri(a,c,d,m);}
 void box(V l,V h,M m){V p[8];for(int i=0;i<8;i++)p[i]={(i&1)?h.x:l.x,(i&2)?h.y:l.y,(i&4)?h.z:l.z};
 for(auto f:std::array<std::array<int,4>,6>{{{0,2,3,1},{4,5,7,6},{0,4,6,2},{1,3,7,5},{2,6,7,3},{0,1,5,4}}})quad(p[f[0]],p[f[1]],p[f[2]],p[f[3]],m);}
 void lathe(V base,const std::vector<std::pair<float,float>>&yr,M m,int seg=48){for(size_t j=1;j<yr.size();j++)for(int i=0;i<seg;i++){auto pt=[&](size_t k,int u){float a=2*pi*u/seg;return base+V{yr[k].second*float(std::cos(a)),yr[k].first,yr[k].second*float(std::sin(a))};};quad(pt(j-1,i),pt(j,i),pt(j,i+1),pt(j-1,i+1),m);}}
 void torus(V ctr,float ring,float tube,float tilt,M m){int na=80,nb=24;auto pt=[&](int i,int j){float a=2*pi*i/na,b=2*pi*j/nb;V v={(ring+tube*float(std::cos(b)))*float(std::cos(a)),(ring+tube*float(std::cos(b)))*float(std::sin(a)),tube*float(std::sin(b))};return ctr+V{v.x*std::cos(tilt)-v.z*std::sin(tilt),v.y,v.x*std::sin(tilt)+v.z*std::cos(tilt)};};for(int i=0;i<na;i++)for(int j=0;j<nb;j++)quad(pt(i,j),pt(i+1,j),pt(i+1,j+1),pt(i,j+1),m);}
 void setup(){
  box({-8,-.25f,-2.5f},{8,0,10},FLOOR);box({-6,0,-1.98f},{6,5,-1.8f},WALL);
  // Flush reed wall with horizontal plinth and individually spaced timber uprights.
  for(int j=0;j<65;j++){float x=-5.4f+j*.17f;box({x,0.12f,-1.80f},{x+.042f,4.7f,-1.735f},RIB);}
  box({-6,0,-1.7f},{6,.11f,-1.58f},RIB);
  box({-4.1f,0,-1.8f},{-4.02f,4.5f,6},WALL);
  // Framed vertical mirror; polygon is optically flat and upright, not a texture.
  const float x=-.25f,X=2.92f,y=.37f,Y=3.64f,z=-1.38f,w=.041f;
  box({x-.09f,y-.09f,z-.13f},{X+.09f,Y+.09f,z-.047f},LEG);
  box({x-w,y-w,z-.05f},{x,Y+w,z+.018f},BRASS);box({X,y-w,z-.05f},{X+w,Y+w,z+.018f},BRASS);
  box({x,y-w,z-.05f},{X,y,z+.018f},BRASS);box({x,Y,z-.05f},{X,Y+w,z+.018f},BRASS);
  quad({x,y,z},{X,y,z},{X,Y,z},{x,Y,z},MIRROR);
  // Foreground ceramic urns and limestone tables cast visible shadows.
  V p={-1.6f,0,.62f};lathe(p,{{0,.59f},{.06f,.61f},{.69f,.61f},{.73f,.57f},{.73f,0}},PED);
  lathe(p+V{0,.73f,0},{{0,.18f},{.035f,.23f},{.16f,.31f},{.42f,.33f},{.62f,.22f},{.73f,.14f},{.80f,.17f},{.83f,.17f},{.83f,.125f},{.77f,.12f},{.70f,.12f},{.70f,0}},TEAL,72);
  p={-2.52f,0,-.17f};lathe(p,{{0,.35f},{.045f,.38f},{1.15f,.38f},{1.19f,.35f},{1.19f,0}},PED);
  lathe(p+V{0,1.19f,0},{{0,.11f},{.02f,.14f},{.14f,.22f},{.26f,.23f},{.44f,.13f},{.54f,.115f},{.57f,.13f},{.57f,.085f},{.51f,.08f},{.51f,0}},CLAY,48);
  box({-3.1f,2.77f,-1.68f},{-1.12f,2.83f,-1.49f},BRASS);box({-3.05f,2.79f,-1.485f},{-1.17f,2.814f,-1.477f},GLOW);
  // Bench at right gives scale and another legible contact shadow.
  box({2.18f,.63f,.38f},{4.32f,.74f,1.02f},PED);
  for(float a:{2.32f,3.98f})box({a,0,.52f},{a+.12f,.64f,.9f},LEG);
  // Orange sculptural ring is BEHIND the camera. It can only be seen in the mirror.
  V a={2.2f,0,8.5f};lathe(a,{{0,.43f},{.035f,.47f},{1.24f,.47f},{1.29f,.42f},{1.29f,0}},PLINTH);
  box({a.x-.08f,1.28f,a.z-.08f},{a.x+.08f,1.55f,a.z+.08f},ART_DARK);
  torus(a+V{0,2.25f,0},.84f,.175f,.26f,ART);torus(a+V{0,2.25f,0},.60f,.054f,1.12f,ART_DARK);
  box({-8,0,10.05f},{8,6,10.2f},BACKDROP);
  for(int j=0;j<13;j++){float x=-7.6f+j*1.25f;box({x,0,10.041f},{x+.014f,6,10.05f},INLAY);}
  box({-8,.13f,9.96f},{8,.17f,10.05f},INLAY);
  box({-8,3.98f,9.99f},{8,4.01f,10.05f},BRASS);
  normals();
 }
};
V up={0,1,0},eye={0,2.21f,5.75f},aim={0,1.62f,-.77f};
V sky(V dir){float t=.5f+.5f*dir.y;return V{.28f,.37f,.47f}*(1-t)+V{.75f,.89f,1.08f}*t;}
V color(M m,V p){switch(m){
 case FLOOR:{float a=p.x/.88f,b=p.z/.88f;float seam=std::min(std::abs(a-std::round(a)),std::abs(b-std::round(b)));float s=seam<.006?0.76f:1;float tint=.98f+.020f*std::sin(std::floor(a)*9.1f+std::floor(b)*4.3f);return V{.49f,.43f,.34f}*(s*tint);}
 case WALL:return {.35f,.38f,.34f};case RIB:return {.33f,.29f,.21f};case BRASS:return {.73f,.50f,.19f};case MIRROR:return {.026f,.066f,.082f};case LEG:return {.076f,.075f,.058f};case PED:return {.60f,.53f,.41f};case TEAL:return {.016f,.255f,.24f};case CLAY:return {.46f,.19f,.095f};case GLOW:return {4,2.1f,.56f};case ART:return {1.38f,.115f,.028f};case ART_DARK:return {.63f,.20f,.052f};case PLINTH:return {.082f,.16f,.17f};case BACKDROP:return {.055f,.145f,.16f};case INLAY:return {.027f,.080f,.084f};default:return {.65f,.57f,.46f};}}
struct Surf {V pos,n,view; M mat;};
bool surface(const World&w,fcrt_ray r,fcrt_hit h,Surf&s){if(h.primitive_id==FCRT_MISS_ID)return false;const auto&t=w.tris[h.primitive_id];
 auto& vn=w.smooth[h.primitive_id];V sn=vn[0]*(1-h.u-h.v)+vn[1]*h.u+vn[2]*h.v;s={r.origin+r.direction*h.t,norm(sn),r.direction*( -1),M(t.user_id)};if(dot(s.n,s.view)<0)s.n=s.n*(-1);return true;}
void check(fcrt_status s){if(s){std::fprintf(stderr,"render: %s\n",fcrt_status_name(s));std::exit(2);}}
V ambient(const Surf&s){V al=color(s.mat,s.pos);if(s.mat==GLOW)return al;
 return had(al,V{.22f,.25f,.28f})*(.74f+.3f*std::max(0.f,s.n.y));}
void shade(fcrt_scene*scene,const std::vector<Surf>&surfs,std::vector<V>&cols,long long&blocked,long long&total){
 cols.resize(surfs.size());std::vector<fcrt_ray> q;std::vector<size_t> idx;std::vector<V> term;
 // Four finite emitter samples. Occlusion supplied only by the public RT API.
 for(size_t i=0;i<surfs.size();i++){auto&s=surfs[i];cols[i]=ambient(s);if(s.mat==GLOW)continue;
 for(int k=0;k<4;k++){V light={-2.6f+float(k&1)*.86f,4.72f+float(k>>1)*.68f,3.46f+float(k>>1)*.66f};V to=light-s.pos;float distance=std::sqrt(dot(to,to));V l=to*(1/distance);
 float nd=std::max(0.f,dot(s.n,l));if(nd<=0)continue;V hh=l+s.view;float spec=dot(hh,hh)>1e-12f?std::pow(std::max(0.f,dot(s.n,norm(hh))),s.mat==TEAL||s.mat==ART?70:25):0;
 float strength=6.9f/(1+.075f*distance*distance)*.25f;
 V direct=had(color(s.mat,s.pos),V{1.f,.90f,.75f})*(nd*strength)+V{1.f,.9f,.71f}*(spec*strength*(s.mat==ART||s.mat==TEAL||s.mat==BRASS?.38f:.028f));
 q.push_back({s.pos+s.n*.0015f,.00035f,l,distance-.0008f});idx.push_back(i);term.push_back(direct);}}
 if(q.empty())return;
 std::vector<uint8_t> oc(q.size());check(fcrt_occluded(scene,q.data(),q.size(),oc.data()));for(size_t j=0;j<q.size();j++){total++;blocked+=oc[j];if(!oc[j])cols[idx[j]]=cols[idx[j]]+term[j];}
}
unsigned char encode(float x){x=std::max(0.f,x);float a=(x*(2.51f*x+.03f))/(x*(2.43f*x+.59f)+.14f);a=std::min(1.f,a);float c=a<=.0031308f?a*12.92f:1.055f*std::pow(a,1/2.4f)-.055f;return (unsigned char)std::clamp(int(c*255+.5f),0,255);}
void write(const std::string&fn,int w,int h,const std::vector<V>&im){std::ofstream f(fn,std::ios::binary);f.exceptions(std::ios::badbit|std::ios::failbit);f<<"P6\n"<<w<<" "<<h<<"\n255\n";for(V v:im){unsigned char p[3]={encode(v.x),encode(v.y),encode(v.z)};f.write((char*)p,3);}}
int main(int argc,char**argv){
 if(argc<2){std::fprintf(stderr,"render OUTPUT_PREFIX [cpu|gl] [width 64..1920] [samples 1|4]\n");return 2;}bool gl=argc>2&&std::string(argv[2])=="gl";int W=argc>3?std::atoi(argv[3]):1280,H=W*9/16,sp=argc>4?std::atoi(argv[4]):4;
 if(W<64||W>1920||(sp!=1&&sp!=4))return 2;
 World w;w.setup();fcrt_device*dev=nullptr;fcrt_scene*sc=nullptr;char msg[300];
 fcrt_config cfg={sizeof(cfg),1,(fcrt_backend)(gl?FCRT_GL_COMPUTE:FCRT_CPU),gl?(uint32_t)FCRT_ALLOW_SOFTWARE_COMPUTE:0u};
 auto status=fcrt_device_create(&cfg,&dev,msg,sizeof(msg));puts(msg);check(status);check(fcrt_scene_create(dev,w.tris.data(),w.tris.size(),&sc));
 V fwd=norm(aim-eye),right=norm(cross(fwd,up)),vertical=norm(cross(right,fwd));float focal=.396f;
 std::vector<V> on(W*H),off(W*H);long long primaryArt=0,reflectArt=0,reflectCount=0,occluded=0,shadowN=0;
 for(int y0=0;y0<H;y0+=8){int rows=std::min(8,H-y0);std::vector<fcrt_ray> rays;for(int y=y0;y<y0+rows;y++)for(int x=0;x<W;x++)for(int j=0;j<sp;j++){float ox=sp==1?.5f:((j&1)+.5f)*.5f,oy=sp==1?.5f:((j>>1)+.5f)*.5f;
 V d=norm(fwd+right*((2*(x+ox)/W-1)*focal*W/H)+vertical*((1-2*(y+oy)/H)*focal));rays.push_back({eye,0,d,100});}
 std::vector<fcrt_hit> hits(rays.size());check(fcrt_trace(sc,rays.data(),rays.size(),hits.data()));std::vector<V> base(rays.size()),final(rays.size());
 std::vector<Surf> primary;std::vector<size_t> primaryIx,mirrorIx;std::vector<fcrt_ray> mirrorRays;
 for(size_t i=0;i<rays.size();i++){Surf s;if(!surface(w,rays[i],hits[i],s)){base[i]=sky(rays[i].direction);continue;}
 primaryArt+=(s.mat==ART||s.mat==ART_DARK);primary.push_back(s);primaryIx.push_back(i);if(s.mat==MIRROR){
 V dir=rays[i].direction-s.n*(2*dot(rays[i].direction,s.n));mirrorIx.push_back(i);mirrorRays.push_back({s.pos+s.n*.0004f,0,dir,100});}}
 std::vector<V> cols;shade(sc,primary,cols,occluded,shadowN);for(size_t i=0;i<cols.size();i++)base[primaryIx[i]]=cols[i];final=base;
 std::vector<fcrt_hit> mh(mirrorRays.size());check(fcrt_trace(sc,mirrorRays.data(),mirrorRays.size(),mh.data()));
 std::vector<Surf> reflected;std::vector<size_t> rid;std::vector<V> ref(mh.size());
 for(size_t i=0;i<mh.size();i++){Surf s;if(!surface(w,mirrorRays[i],mh[i],s)){ref[i]=sky(mirrorRays[i].direction);continue;}
 reflectArt+=(s.mat==ART||s.mat==ART_DARK);reflected.push_back(s);rid.push_back(i);}
 shade(sc,reflected,cols,occluded,shadowN);for(size_t i=0;i<cols.size();i++)ref[rid[i]]=cols[i];
 reflectCount+=mh.size();for(size_t i=0;i<mh.size();i++)final[mirrorIx[i]]=had(ref[i],V{.94f,.95f,.91f})+V{.009f,.009f,.009f};
 for(size_t i=0;i<rays.size();i++){size_t p=size_t(y0)*W+i/sp;on[p]=on[p]+final[i]*(1.f/sp);off[p]=off[p]+base[i]*(1.f/sp);}}
 write(std::string(argv[1])+"-on.ppm",W,H,on);write(std::string(argv[1])+"-off.ppm",W,H,off);
 printf("width=%d height=%d samples=%d triangles=%zu primary_rays=%lld primary_hits_hidden_art=%lld mirror_rays=%lld reflected_hits_hidden_art=%lld shadow_rays=%lld occluded_shadow_rays=%lld\n",W,H,sp,w.tris.size(),1LL*W*H*sp,primaryArt,reflectCount,reflectArt,shadowN,occluded);
 fcrt_scene_destroy(sc);fcrt_device_destroy(dev);return primaryArt==0&&reflectArt>0&&reflectCount>reflectArt&&occluded>0?0:3;}
