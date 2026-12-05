/* MIT. FreeCager native rendering adapter ABI v1. Plain C, 64-bit Windows/Linux.
 * No STL, exceptions, engine pointers, driver interception or Vulkan loader replacement. */
#ifndef CAGE_RENDER_V1_INCLUDED
#define CAGE_RENDER_V1_INCLUDED
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define CAGE_RENDER_ABI 1u
/* ADAPTER_TRANSFER uses color/destination TRANSFER_SRC/DST and no other textures.
 * ADAPTER_COMPUTE uses sampled color/depth/velocity (SHADER_READ_ONLY_OPTIMAL)
 * and writable output (GENERAL). All resources valid only for this callback. */
enum { CAGE_ADAPTER_TRANSFER=1, CAGE_ADAPTER_COMPUTE=2 };
typedef struct {
	uint32_t abi,size,queue_family,frames_in_flight;
	uint64_t instance,physical_device,device,queue,get_device_proc_addr;
	uint32_t input_width,input_height,output_width,output_height;
} CageRenderDeviceV1;
typedef struct { uint64_t image,view; uint32_t format,layout; } CageRenderTextureV1;
typedef struct {
	uint32_t abi,size,reset_history,view;
	uint64_t frame,command_buffer;
	uint32_t input_width,input_height,output_width,output_height;
	float jitter_pixels_x,jitter_pixels_y,delta_seconds,vertical_fov_radians,z_near,z_far;
	float reprojection_column_major[16];
	CageRenderTextureV1 color,depth,velocity,output;
} CageRenderFrameV1;
typedef struct {
	uint32_t abi,size,usage;
	const char *display_name; /* NUL-terminated constant, valid until library closes. */
	void *(*create)(const CageRenderDeviceV1 *); /* NULL = unsupported device/size. */
	int (*record)(void *,const CageRenderFrameV1 *); /* no submit / present; nonzero=success */
	void (*destroy)(void *); /* after last GPU use. */
} CageRenderV1;
typedef const CageRenderV1 *(*CageRenderQueryV1)(uint32_t abi);
#ifdef _WIN32
#define CAGE_RENDER_EXPORT __declspec(dllexport)
#else
#define CAGE_RENDER_EXPORT __attribute__((visibility("default")))
#endif
CAGE_RENDER_EXPORT const CageRenderV1 *cage_render_query_v1(uint32_t abi);
#ifdef __cplusplus
}
#endif
#endif
