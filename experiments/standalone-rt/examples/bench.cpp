#include "fcrt.h"
#include <vector>
#include <chrono>
#include <algorithm>
#include <random>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
using Clock=std::chrono::steady_clock;
double elapsed(Clock::time_point t){return std::chrono::duration<double,std::milli>(Clock::now()-t).count();}
void must(int status){if(status){std::fprintf(stderr,"bench: %s\n",fcrt_status_name(status));std::exit(2);}}
int main(int argc,char**argv){
 bool gl=argc>1&&std::strcmp(argv[1],"gl")==0;constexpr int side=96,N=131072,reps=9;
 std::vector<fcrt_triangle> tris;auto pt=[](int x,int y){return fcrt_vec3{float(x),float(y),.6f*std::sin(.1f*x)*std::cos(.14f*y)};};
 for(int y=0;y<side;y++)for(int x=0;x<side;x++){uint32_t j=tris.size();tris.push_back({pt(x,y),pt(x+1,y),pt(x+1,y+1),j});tris.push_back({pt(x,y),pt(x+1,y+1),pt(x,y+1),j+1});}
 std::mt19937 rand(582);auto u=[&](){return float((rand()>>8)/16777216.0);};
 std::vector<fcrt_ray> rays(N);for(auto&r:rays){r={{-11+119*u(),-11+119*u(),6+3*u()},0,{(u()-.5f)*.7f,(u()-.5f)*.7f,-1},18};}
 auto cfg=fcrt_config{sizeof(fcrt_config),1,(fcrt_backend)(gl?FCRT_GL_COMPUTE:FCRT_CPU),gl?(uint32_t)FCRT_ALLOW_SOFTWARE_COMPUTE:0u};
 char msg[512];fcrt_device*d=nullptr;fcrt_scene*s=nullptr;must(fcrt_device_create(&cfg,&d,msg,sizeof(msg)));puts(msg);auto t=Clock::now();must(fcrt_scene_create(d,tris.data(),tris.size(),&s));double build=elapsed(t);
 std::vector<fcrt_hit> hits(N);std::vector<uint8_t> oc(N);std::vector<double> near,any;for(int rep=-1;rep<reps;rep++){
 auto nm=[&](){t=Clock::now();must(fcrt_trace(s,rays.data(),N,hits.data()));if(rep>=0)near.push_back(elapsed(t));};
 auto am=[&](){t=Clock::now();must(fcrt_occluded(s,rays.data(),N,oc.data()));if(rep>=0)any.push_back(elapsed(t));};
 if(rep%2){am();nm();}else{nm();am();}}
 int hit=0;uint64_t idsum=0;for(int i=0;i<N;i++){if((hits[i].primitive_id!=FCRT_MISS_ID)!=oc[i])return 3;if(oc[i]){hit++;idsum+=hits[i].primitive_id;}}
 auto report=[&](const char*label,std::vector<double>&dt){for(double v:dt)printf("%.2f ",v);std::sort(dt.begin(),dt.end());printf("| %s p50=%.3f ms max=%.3f ms %.3f Mray/s |",label,dt[reps/2],dt.back(),N/(dt[reps/2]*1000));puts("");};
 printf("synchronous batch, triangles=%zu rays=%d hit=%d nearest_id_sum=%llu BVH_build_ms=%.3f warmup=1 reps=%d\n",tris.size(),N,hit,(unsigned long long)idsum,build,reps);
 report("closest",near);report("occlusion",any);fcrt_scene_destroy(s);fcrt_device_destroy(d);return 0;}
