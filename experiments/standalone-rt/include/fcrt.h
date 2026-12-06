#ifndef FCRT_H
#define FCRT_H
#include <stdint.h>
#if defined(_WIN32) && defined(FCRT_SHARED)
# if defined(FCRT_BUILD)
#  define FCRT_API __declspec(dllexport)
# else
#  define FCRT_API __declspec(dllimport)
# endif
#elif defined(__GNUC__)
# define FCRT_API __attribute__((visibility("default")))
#else
# define FCRT_API
#endif
#ifdef __cplusplus
extern "C" {
#endif
#define FCRT_ABI_VERSION 1u
#define FCRT_MISS_ID UINT32_MAX
#define FCRT_MAX_TRIANGLES 4194304u
#define FCRT_MAX_RAYS 4194304u
typedef int32_t fcrt_status;
enum { FCRT_OK=0, FCRT_INVALID=1, FCRT_BAD_ABI=2, FCRT_UNSUPPORTED=3, FCRT_NO_MEMORY=4, FCRT_DEVICE_ERROR=5 };
typedef uint32_t fcrt_backend;
enum { FCRT_AUTO=0, FCRT_CPU=1, FCRT_GL_COMPUTE=2, FCRT_DXR=3, FCRT_METAL=4 };
enum { FCRT_ALLOW_SOFTWARE_COMPUTE=1u }; /* opt-in, explicit GL only, never automatic */
typedef struct fcrt_device fcrt_device;
typedef struct fcrt_scene fcrt_scene;
typedef struct { uint32_t struct_size, abi_version; fcrt_backend backend; uint32_t flags; } fcrt_config;
typedef struct { float x,y,z; } fcrt_vec3;
typedef struct { fcrt_vec3 a,b,c; uint32_t user_id; } fcrt_triangle; /* user_id is payload, duplicates allowed */
typedef struct { fcrt_vec3 origin; float t_min; fcrt_vec3 direction; float t_max; } fcrt_ray;
typedef struct { float t,u,v; uint32_t primitive_id, user_id; } fcrt_hit;
typedef struct { fcrt_backend selected; uint32_t software, native_rt; char name[192]; } fcrt_info;
/* All input arrays are borrowed only during the call. ABI v1 limits: abs(vertex/origin)<=1e8,
   1e-8 <= max(abs(direction components)) <= 1e8 (not normalized for you),
   0 <= t_min <= t_max <= 1e20 (finite). Inclusive endpoints. Two-sided triangles.
   primitive_id is original array index. u,v weight b,c; weight a=1-u-v.
   Miss: t=t_max, u=v=0, both IDs=FCRT_MISS_ID. Occluded bytes are exactly 0 or 1.
   CPU is independent of every graphics API. AUTO currently selects CPU. Explicit backend
   never substitutes another. Diagnostics on creation are optional, caller-owned, NUL-terminated
   if capacity >0. Use a distinct output range for each batch; do not overlap inputs/outputs.
   Public calls are synchronous. Completed scenes are immutable, keep their device alive,
   and support simultaneous queries. Do not destroy a handle while a call uses it. */
FCRT_API uint32_t fcrt_abi_version(void);
FCRT_API const char *fcrt_status_name(fcrt_status status);
FCRT_API fcrt_status fcrt_device_create(const fcrt_config *config, fcrt_device **out, char *diagnostic, uint32_t capacity);
FCRT_API void fcrt_device_destroy(fcrt_device *device);
FCRT_API fcrt_status fcrt_device_info(const fcrt_device *device, fcrt_info *out);
FCRT_API fcrt_status fcrt_scene_create(const fcrt_device *device,const fcrt_triangle *triangles,uint32_t count,fcrt_scene **out);
FCRT_API void fcrt_scene_destroy(fcrt_scene *scene);
FCRT_API fcrt_status fcrt_trace(const fcrt_scene *scene,const fcrt_ray *rays,uint32_t count,fcrt_hit *out);
FCRT_API fcrt_status fcrt_occluded(const fcrt_scene *scene,const fcrt_ray *rays,uint32_t count,uint8_t *out);
#ifdef __cplusplus
}
#endif
#endif
