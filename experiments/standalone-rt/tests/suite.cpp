#include "fcrt.h"
#include <vector>
#include <array>
#include <random>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <atomic>
#include <stdexcept>
#include <algorithm>
#define CK(x) do{if(!(x)){std::fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);std::exit(2);} }while(0)
struct D{double x,y,z;};
D d(fcrt_vec3 v){return {v.x,v.y,v.z};}D sub(D a,D b){return {a.x-b.x,a.y-b.y,a.z-b.z};}D cross(D a,D b){return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x};}double dot(D a,D b){return a.x*b.x+a.y*b.y+a.z*b.z;}
bool reference(const fcrt_triangle&t,const fcrt_ray&r,double&hit,double&u,double&v){
 // independent double Möller–Trumbore oracle; no BVH and no shear algorithm from production.
 D a=d(t.a),ab=sub(d(t.b),a),ac=sub(d(t.c),a),p=cross(d(r.direction),ac);double det=dot(ab,p);if(std::abs(det)<1e-14)return false;
 D ro=sub(d(r.origin),a),q=cross(ro,ab);u=dot(ro,p)/det;v=dot(d(r.direction),q)/det;
 hit=dot(ac,q)/det;return u>=0&&v>=0&&u+v<=1&&hit>=r.t_min&&hit<=r.t_max;
}
void oracle(fcrt_device*dvc,bool gl){
 std::mt19937 rng(0x5ca7a);auto rnd=[&](float a,float b){return a+(b-a)*float((rng()>>8)/16777216.0);};
 std::vector<fcrt_triangle> ts;for(int i=0;i<321;i++){fcrt_vec3 a={rnd(-12,12),rnd(-10,10),rnd(1,21)},b={a.x+rnd(.02,2),a.y+rnd(-.3,.3),a.z+rnd(-1,1)},c={a.x+rnd(-.5,.5),a.y+rnd(.05,2),a.z+rnd(-1,1)};ts.push_back({a,b,c,71000u+(uint32_t)i*3});}
 std::vector<fcrt_ray>rs;for(int i=0;i<4608;i++){const auto&t=ts[i%ts.size()];fcrt_vec3 o={rnd(-12,12),rnd(-10,10),rnd(-5,5)};
 fcrt_vec3 dir=i%2==0?fcrt_vec3{(t.a.x+t.b.x+t.c.x)/3-o.x,(t.a.y+t.b.y+t.c.y)/3-o.y,(t.a.z+t.b.z+t.c.z)/3-o.z}:fcrt_vec3{rnd(-1,1),rnd(-1,1),rnd(-1,1)};
 rs.push_back({o,i%7==0?.02f:0.0f,dir,i%9==0?.79f:85.0f});}
 fcrt_scene*s=nullptr;CK(fcrt_scene_create(dvc,ts.data(),ts.size(),&s)==0);std::vector<fcrt_hit>hs(rs.size());std::vector<uint8_t>oc(rs.size());CK(fcrt_trace(s,rs.data(),rs.size(),hs.data())==0);CK(fcrt_occluded(s,rs.data(),rs.size(),oc.data())==0);
 int hits=0;double mt=0,mb=0;for(size_t i=0;i<rs.size();i++){double best=rs[i].t_max,U=0,V=0;uint32_t id=FCRT_MISS_ID;for(uint32_t j=0;j<ts.size();j++){double t,u,v;if(reference(ts[j],rs[i],t,u,v)&&(t<best||(t==best&&j<id))){best=t;U=u;V=v;id=j;}}
 const auto&h=hs[i];CK(h.primitive_id==id);CK(oc[i]==(id!=FCRT_MISS_ID));if(id!=FCRT_MISS_ID){hits++;CK(h.user_id==ts[id].user_id);mt=std::max(mt,std::abs(best-h.t));mb=std::max({mb,std::abs(U-h.u),std::abs(V-h.v)});CK(std::abs(h.t-best)<=2e-4*(1+best));CK(std::abs(h.u-U)<4e-4&&std::abs(h.v-V)<4e-4);}else CK(h.t==rs[i].t_max&&h.user_id==FCRT_MISS_ID&&h.u==0&&h.v==0);}
 printf("%s: 321 triangles x 4608 seeded rays, independent exhaustive oracle: hits=%d misses=%zu nearest IDs and occlusions exact, max |dt|=%.8g max barycentric error=%.8g\n",gl?"GL":"CPU",hits,rs.size()-hits,mt,mb);
 // Concurrent callers on the same immutable scene; each owns its buffers.
 std::atomic<int> wrong{0};std::vector<std::thread> threads;for(int j=0;j<4;j++)threads.emplace_back([&,j]{
 for(int k=0;k<8;k++){size_t off=137*(j+k);std::array<fcrt_hit,59> mine;if(fcrt_trace(s,rs.data()+off,mine.size(),mine.data())||std::memcmp(mine.data(),hs.data()+off,mine.size()*sizeof(fcrt_hit)))wrong++;}});for(auto&t:threads)t.join();
 CK(!wrong);fcrt_scene_destroy(s);
}
void contracts(fcrt_device*d){
 fcrt_scene*s=nullptr;CK(!fcrt_scene_create(d,nullptr,0,&s));fcrt_ray r={{.5f,.5f,-1},0,{0,0,1},10};fcrt_hit h{};uint8_t occ=9;
 CK(!fcrt_trace(s,nullptr,0,nullptr)&&!fcrt_occluded(s,nullptr,0,nullptr));CK(!fcrt_trace(s,&r,1,&h)&&h.primitive_id==FCRT_MISS_ID);CK(!fcrt_occluded(s,&r,1,&occ)&&!occ);fcrt_scene_destroy(s);
 fcrt_triangle tri[8];for(int i=0;i<8;i++)tri[i]={{0,0,0},{1,0,0},{0,1,0},(uint32_t)77+i};
 tri[7]={{0,0,0},{0,0,0},{0,0,0},9};CK(!fcrt_scene_create(d,tri,8,&s));
 r.t_min=r.t_max=1;CK(!fcrt_trace(s,&r,1,&h)&&h.primitive_id==0&&h.user_id==77&&h.t==1);
 r.origin={0,0,1};r.direction={-0.0f,0,-1};CK(!fcrt_trace(s,&r,1,&h)&&h.primitive_id==0&&h.u==0&&h.v==0);
 r.t_min=.01f;r.t_max=.95f;CK(!fcrt_occluded(s,&r,1,&occ)&&!occ);r.t_max=2;r.origin.x=1.1;CK(!fcrt_trace(s,&r,1,&h)&&h.primitive_id==FCRT_MISS_ID);
 fcrt_hit sentinel={123,123,123,123,123};fcrt_hit pair[2]={sentinel,sentinel};fcrt_ray invalid[2]={r,r};invalid[1].origin.y=NAN;CK(fcrt_trace(s,invalid,2,pair)==FCRT_INVALID&&pair[0].t==123);
 invalid[1]=r;invalid[1].direction={0,0,0};CK(fcrt_trace(s,invalid,2,pair)==FCRT_INVALID);invalid[1]=r;invalid[1].t_max=INFINITY;CK(fcrt_trace(s,invalid,2,pair)==FCRT_INVALID);invalid[1]=r;invalid[1].t_min=3;CK(fcrt_trace(s,invalid,2,pair)==FCRT_INVALID);
 CK(fcrt_trace(s,&r,1,nullptr)==FCRT_INVALID&&fcrt_trace(nullptr,&r,1,&h)==FCRT_INVALID&&fcrt_trace(s,&r,FCRT_MAX_RAYS+1,&h)==FCRT_INVALID);
 fcrt_scene_destroy(s);s=reinterpret_cast<fcrt_scene*>(1);tri[0].a.x=INFINITY;CK(fcrt_scene_create(d,tri,1,&s)==FCRT_INVALID&&s==nullptr);CK(fcrt_scene_create(d,tri,FCRT_MAX_TRIANGLES+1,&s)==FCRT_INVALID&&s==nullptr);
}
int main(int argc,char**argv){
 bool gl=argc>1&&std::strcmp(argv[1],"--gl")==0;char diag[512];
 fcrt_config c={sizeof(c),1,FCRT_AUTO,0};fcrt_device*d=nullptr;c.abi_version=9;CK(fcrt_device_create(&c,&d,diag,sizeof(diag))==FCRT_BAD_ABI&&!d);
 c.abi_version=1;c.struct_size=1;CK(fcrt_device_create(&c,&d,diag,sizeof(diag))==FCRT_BAD_ABI);c.struct_size=sizeof(c);
 for(auto b:{FCRT_DXR,FCRT_METAL}){c.backend=b;CK(fcrt_device_create(&c,&d,diag,sizeof(diag))==FCRT_UNSUPPORTED&&!d);printf("%s\n",diag);}
 c.backend=999;CK(fcrt_device_create(&c,&d,diag,sizeof(diag))==FCRT_INVALID);c.backend=FCRT_AUTO;c.flags=1;CK(fcrt_device_create(&c,&d,diag,sizeof(diag))==FCRT_INVALID);c.flags=0;
 for(auto b:{FCRT_AUTO,FCRT_CPU}){c.backend=b;CK(!fcrt_device_create(&c,&d,diag,sizeof(diag)));fcrt_info i{};CK(!fcrt_device_info(d,&i)&&i.selected==FCRT_CPU&&i.software==1&&i.native_rt==0);contracts(d);if(b==FCRT_CPU)oracle(d,false);fcrt_device_destroy(d);}
 c.backend=FCRT_GL_COMPUTE;c.flags=0;auto strict=fcrt_device_create(&c,&d,diag,sizeof(diag));printf("Explicit GL strict: %s | %s\n",fcrt_status_name(strict),diag);
 if(!strict){fcrt_info i{};CK(gl&&!fcrt_device_info(d,&i)&&!i.software);fcrt_device_destroy(d);}else CK(strict==FCRT_UNSUPPORTED&&!d);
 if(gl){c.flags=FCRT_ALLOW_SOFTWARE_COMPUTE;CK(!fcrt_device_create(&c,&d,diag,sizeof(diag)));puts(diag);fcrt_info i{};CK(!fcrt_device_info(d,&i)&&i.selected==FCRT_GL_COMPUTE&&!i.native_rt);contracts(d);oracle(d,true);fcrt_device_destroy(d);}
 puts("PASS contracts: invalid ABI, unknown/requested unsupported backend, flags, bounds, finite inputs, empty scene/batches, edge/vertex/backface/signed-zero, equal-distance primitive ordering, output stays intact on prevalidation failure, concurrent scene readers.");return 0;
}
