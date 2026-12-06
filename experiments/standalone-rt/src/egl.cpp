// Optional Linux compute adapter, isolated worker + private surfaceless EGL context.
// Loads system EGL/GLES implementations at runtime; CPU configurations never enter here.
#include "internal.hpp"
#include <dlfcn.h>
#include <thread>
#include <mutex>
#include <condition_variable>
#include <algorithm>
#include <cctype>
#include <cstring>
#include <cstdio>
#include <cstddef>
#include <new>
#include <map>
namespace fc { namespace {
using H=void*;using I=int;using U=unsigned;using B=unsigned;using L=long long;using P=std::ptrdiff_t;
static const char* kernel=
#include "query.glsl.inc"
;
// Shared by adapters in this library. A production engine must instead negotiate
// ownership with its external EGL host; the standalone executable owns this display.
std::mutex display_lock;
std::map<H,unsigned> display_users;
struct EGL {
 H lib{},gl{},d{},surface{},ctx{};bool initialized=false;U program=0;I locN=-1,locT=-1,locA=-1;uint64_t block=0;uint32_t dispatch=0;
 H (*proc)(const char*)=nullptr; H (*platform)(U,H,const I*)=nullptr;
 B (*init)(H,I*,I*)=nullptr,(*api)(U)=nullptr,(*choose)(H,const I*,H*,I,I*)=nullptr,(*current)(H,H,H,H)=nullptr,(*dc)(H,H)=nullptr,(*ds)(H,H)=nullptr,(*term)(H)=nullptr;
 H (*makeContext)(H,H,H,const I*)=nullptr,(*pbuffer)(H,H,const I*)=nullptr;
 const unsigned char* (*str)(U)=nullptr;void (*geti)(U,I*)=nullptr,(*get64)(U,L*)=nullptr,(*getindex)(U,U,I*)=nullptr;
 U (*error)()=nullptr,(*shader)(U)=nullptr,(*newprog)()=nullptr;
 void (*source)(U,I,const char*const*,const I*)=nullptr,(*compile)(U)=nullptr,(*shaderiv)(U,U,I*)=nullptr,(*slog)(U,I,I*,char*)=nullptr,(*dshader)(U)=nullptr,
 (*attach)(U,U)=nullptr,(*link)(U)=nullptr,(*programiv)(U,U,I*)=nullptr,(*plog)(U,I,I*,char*)=nullptr,(*dprog)(U)=nullptr,(*use)(U)=nullptr;
 I (*location)(U,const char*)=nullptr;void (*uni)(I,U)=nullptr,(*gen)(I,U*)=nullptr,(*bind)(U,U)=nullptr,(*data)(U,P,const void*,U)=nullptr,(*base)(U,U,U)=nullptr,
 (*launch)(U,U,U)=nullptr,(*barrier)(U)=nullptr,(*del)(I,const U*)=nullptr;void* (*map)(U,P,P,U)=nullptr;unsigned char (*unmap)(U)=nullptr;
 template<class T>bool load(T&v,const char*n,bool isgl=false){v=reinterpret_cast<T>(dlsym(isgl?gl:lib,n));if(!v&&proc)v=reinterpret_cast<T>(proc(n));return !!v;}
 ~EGL(){if(d&&initialized){if(program&&dprog)dprog(program);if(current)current(d,nullptr,nullptr,nullptr);if(ctx&&dc)dc(d,ctx);if(surface&&ds)ds(d,surface);if(term){std::lock_guard<std::mutex> g(display_lock);auto it=display_users.find(d);if(it!=display_users.end()&&--it->second==0){term(d);display_users.erase(it);}}}
 if(gl)dlclose(gl);
 if(lib)dlclose(lib);}
 fcrt_status start(bool allow,fcrt_info& info,std::string& msg){
 lib=dlopen("libEGL.so.1",RTLD_NOW|RTLD_LOCAL);gl=dlopen("libGLESv2.so.2",RTLD_NOW|RTLD_LOCAL);if(!lib||!gl){msg="Optional EGL/GLES libraries absent; no substitution.";return FCRT_UNSUPPORTED;}
#define E(v,n) if(!load(v,n)){msg="Missing " n;return FCRT_UNSUPPORTED;}
 E(proc,"eglGetProcAddress"); E(platform,"eglGetPlatformDisplayEXT");E(init,"eglInitialize");E(api,"eglBindAPI");E(choose,"eglChooseConfig");E(current,"eglMakeCurrent");E(dc,"eglDestroyContext");E(ds,"eglDestroySurface");E(term,"eglTerminate");E(makeContext,"eglCreateContext");E(pbuffer,"eglCreatePbufferSurface");
#undef E
 I ma=0,mi=0;d=platform(0x31DD,nullptr,nullptr);if(!d){msg="No surfaceless EGL display.";return FCRT_UNSUPPORTED;}
 {std::lock_guard<std::mutex> g(display_lock);auto result=display_users.emplace(d,0);
 if(!result.first->second&&!init(d,&ma,&mi)){display_users.erase(result.first);msg="Could not initialize surfaceless EGL display.";return FCRT_UNSUPPORTED;}
 result.first->second++;initialized=true;}H cfg=nullptr;I n=0;const I attrib[]={0x3033,1,0x3040,0x40,0x3024,8,0x3038},context[]={0x3098,3,0x3038},surf[]={0x3057,1,0x3056,1,0x3038};
 if(!api(0x30a0)||!choose(d,attrib,&cfg,1,&n)||n<1||!(ctx=makeContext(d,cfg,nullptr,context))||!(surface=pbuffer(d,cfg,surf))||!current(d,surface,surface,ctx)){msg="Could not create headless ES3 context.";return FCRT_UNSUPPORTED;}
#define G(v,n) if(!load(v,n,true)){msg="Missing " n;return FCRT_UNSUPPORTED;}
 G(str,"glGetString");G(geti,"glGetIntegerv");G(get64,"glGetInteger64v");G(getindex,"glGetIntegeri_v");G(error,"glGetError");G(shader,"glCreateShader");G(newprog,"glCreateProgram");G(source,"glShaderSource");G(compile,"glCompileShader");G(shaderiv,"glGetShaderiv");G(slog,"glGetShaderInfoLog");G(dshader,"glDeleteShader");G(attach,"glAttachShader");G(link,"glLinkProgram");G(programiv,"glGetProgramiv");G(plog,"glGetProgramInfoLog");G(dprog,"glDeleteProgram");G(use,"glUseProgram");G(location,"glGetUniformLocation");G(uni,"glUniform1ui");G(gen,"glGenBuffers");G(bind,"glBindBuffer");G(data,"glBufferData");G(base,"glBindBufferBase");G(launch,"glDispatchCompute");G(barrier,"glMemoryBarrier");G(del,"glDeleteBuffers");G(map,"glMapBufferRange");G(unmap,"glUnmapBuffer");
#undef G
 geti(0x821b,&ma);geti(0x821c,&mi);if(ma<3||(ma==3&&mi<1)){msg="OpenGL ES 3.1 compute required.";return FCRT_UNSUPPORTED;}
 const auto *label=str(0x1f01);std::string name=label?(const char*)label:"unknown";std::string lower=name;
 for(char& c:lower)c=(char)std::tolower((unsigned char)c);
 bool sw=lower.find("llvmpipe")!=std::string::npos||lower.find("softpipe")!=std::string::npos||lower.find("swiftshader")!=std::string::npos||lower.find("swrast")!=std::string::npos;
 using Attr=intptr_t;B(*qd)(H,I,Attr*)=nullptr;const char*(*qs)(H,I)=nullptr;Attr dev=0;
 bool documented_drm=!sw&&load(qd,"eglQueryDisplayAttribEXT")&&load(qs,"eglQueryDeviceStringEXT")&&qd(d,0x322c,&dev)&&dev&&qs((H)dev,0x3377);
 if((sw&&!allow)||(!sw&&!documented_drm)){msg="Explicit compute rejected: "+name+(sw?" is software; allow software explicitly for laboratory use.":" has no verifiable EGL DRM render node.");return FCRT_UNSUPPORTED;}
 L l=0;I groups=0;get64(0x90de,&l);getindex(0x91be,0,&groups);if(l<64||groups<=0){msg="Insufficient compute limits.";return FCRT_UNSUPPORTED;}block=l;dispatch=(uint32_t)std::min<int64_t>(65536,int64_t(groups)*64);
 auto s=shader(0x91b9);source(s,1,&kernel,nullptr);compile(s);I ok=0;shaderiv(s,0x8b81,&ok);
 if(!ok){char log[512]={};slog(s,511,nullptr,log);dshader(s);msg=std::string("Query kernel failed: ")+log;return FCRT_DEVICE_ERROR;}
 program=newprog();attach(program,s);link(program);dshader(s);programiv(program,0x8b82,&ok);if(!ok){char log[512]={};plog(program,511,nullptr,log);msg=std::string("Query link failed: ")+log;return FCRT_DEVICE_ERROR;}
 locN=location(program,"n_rays");locT=location(program,"n_nodes");locA=location(program,"any_hit");
 if(locN<0||locT<0||locA<0||error()){msg="Compute program setup failed.";return FCRT_DEVICE_ERROR;}
 info={FCRT_GL_COMPUTE,(U)sw,0,{}};std::snprintf(info.name,sizeof(info.name),"%s",name.c_str());
 msg="OpenGL ES "+std::to_string(ma)+"."+std::to_string(mi)+" BVH compute: "+name+(sw?" (software, NOT physical GPU)":" (driver exposes a DRM render node; not hardware RT)");return FCRT_OK;
 }
 fcrt_status run(const Mesh&m,const fcrt_ray*r,U n,fcrt_hit*h,uint8_t*o){
 if(m.nodes.empty()){for(U i=0;i<n;i++){if(h)h[i]={r[i].t_max,0,0,FCRT_MISS_ID,FCRT_MISS_ID};else o[i]=0;}return FCRT_OK;}
 constexpr U ssbo=0x90d2; if(m.tris.size()*sizeof(T)>block||m.nodes.size()*sizeof(Node)>block)return FCRT_UNSUPPORTED;
 U names[4]={};gen(4,names);struct Guard{EGL*g;U*b;~Guard(){g->del(4,b);}}cleanup{this,names};
 auto send=[&](U i,P size,const void*p){bind(ssbo,names[i]);data(ssbo,size,p,0x88e0);base(ssbo,i,names[i]);};
 send(0,m.tris.size()*sizeof(T),m.tris.data());send(1,m.nodes.size()*sizeof(Node),m.nodes.data());if(error())return FCRT_DEVICE_ERROR;
 use(program);uni(locT,(U)m.nodes.size());uni(locA,o?1:0);
 struct Result {float tuv[4];U ids[4];};static_assert(sizeof(Result)==32,"std430");
 for(U off=0;off<n;){U cnt=(U)std::min<uint64_t>({n-off,dispatch,block/32});send(2,cnt*sizeof(fcrt_ray),r+off);send(3,cnt*sizeof(Result),nullptr);
 if(error())return FCRT_DEVICE_ERROR;
 uni(locN,cnt);launch((cnt+63)/64,1,1);barrier(0x200|0x2000);bind(ssbo,names[3]);const auto*res=(const Result*)map(ssbo,0,cnt*sizeof(Result),1);
 if(!res)return FCRT_DEVICE_ERROR;
 for(U i=0;i<cnt;i++){auto&v=res[i];if(h)h[off+i]={v.tuv[0],v.tuv[1],v.tuv[2],v.ids[0],v.ids[1]};else o[off+i]=v.ids[0]!=FCRT_MISS_ID;}
 if(!unmap(ssbo)||error())return FCRT_DEVICE_ERROR;
 off+=cnt;}return FCRT_OK;
 }
};
struct Adapter:Backend{
 std::mutex serial,mu;std::condition_variable cv; bool ready=false,job=false,quit=false;fcrt_status status=FCRT_DEVICE_ERROR;fcrt_info info{};std::string message;
 const Mesh*m=nullptr;const fcrt_ray*r=nullptr;U count=0;fcrt_hit*h=nullptr;uint8_t*o=nullptr;std::thread thread;
 explicit Adapter(bool allow):thread([this,allow]{EGL egl;std::unique_lock<std::mutex> l(mu);
 try{status=egl.start(allow,info,message);}catch(const std::bad_alloc&){status=FCRT_NO_MEMORY;}catch(...){status=FCRT_DEVICE_ERROR;}
 ready=true;cv.notify_all();for(;;){cv.wait(l,[&]{return job||quit;});if(quit)break;
 try{status=egl.run(*m,r,count,h,o);}catch(const std::bad_alloc&){status=FCRT_NO_MEMORY;}catch(...){status=FCRT_DEVICE_ERROR;}
 job=false;cv.notify_all();}}){}
 ~Adapter(){ {std::lock_guard<std::mutex> l(mu);quit=true;}cv.notify_all();thread.join();}
 fcrt_status batch(const Mesh&mm,const fcrt_ray*rr,U n,fcrt_hit*hh,uint8_t*oo) override{
 std::lock_guard<std::mutex> single(serial);std::unique_lock<std::mutex> l(mu);m=&mm;r=rr;count=n;h=hh;o=oo;job=true;cv.notify_all();cv.wait(l,[&]{return !job;});return status;}
};
}
fcrt_status gl_create(bool allow,Impl& p,std::string&message){auto a=std::make_unique<Adapter>(allow);
 std::unique_lock<std::mutex> l(a->mu);a->cv.wait(l,[&]{return a->ready;});auto s=a->status;message=a->message;p.info=a->info;l.unlock();
 if(s==FCRT_OK)p.other=std::move(a);
 return s;}
}
