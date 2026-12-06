#pragma once
#include "fcrt.h"
#include <vector>
#include <memory>
#include <string>
namespace fc {
struct alignas(16) V4 { float x,y,z,w; };
struct alignas(16) T { V4 a,b,c; uint32_t primitive, user, pad0=0,pad1=0; };
struct alignas(16) Node { V4 lo,hi; uint32_t begin,count,escape,pad=0; };
struct Mesh { std::vector<T> tris; std::vector<Node> nodes; };
static_assert(sizeof(T)==64 && sizeof(Node)==48 && sizeof(fcrt_ray)==32 && sizeof(fcrt_hit)==20,"ABI layout");
struct Backend { virtual ~Backend()=default; virtual fcrt_status batch(const Mesh&,const fcrt_ray*,uint32_t,fcrt_hit*,uint8_t*)=0; };
struct Impl { fcrt_info info{}; std::unique_ptr<Backend> other; };
#ifdef FCRT_EGL
fcrt_status gl_create(bool allow_software,Impl&,std::string&);
#endif
}
struct fcrt_device { std::shared_ptr<fc::Impl> ptr; };
struct fcrt_scene { std::shared_ptr<fc::Impl> device; fc::Mesh mesh; };
