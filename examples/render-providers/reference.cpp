// MIT. Standalone example, not a DLSS/FSR/XeSS implementation.
// Produces nearest-neighbour scaling on the host device; purposely distinct from FSR2.
#include "../../modules/cage_rt_preview/provider/cage_render_v1.h"
#include <vulkan/vulkan.h>
#include <new>
struct Blit { PFN_vkCmdBlitImage blit; };
static void *create(const CageRenderDeviceV1 *d) {
	if (!d || d->size < sizeof(*d) || d->abi != CAGE_RENDER_ABI) return nullptr;
	auto proc = reinterpret_cast<PFN_vkGetDeviceProcAddr>(d->get_device_proc_addr);
	auto fn = reinterpret_cast<PFN_vkCmdBlitImage>(proc(reinterpret_cast<VkDevice>(d->device),"vkCmdBlitImage"));
	return fn ? new(std::nothrow) Blit{fn} : nullptr;
}
static int record(void *o, const CageRenderFrameV1 *f) {
	if (!o || !f || f->color.format != VK_FORMAT_R16G16B16A16_SFLOAT || f->output.format != f->color.format ||
		!f->color.image || !f->output.image || !f->command_buffer || f->vertical_fov_radians<=0 || f->vertical_fov_radians>=3.142f) return 0;
	VkImageBlit r={};r.srcSubresource.aspectMask=VK_IMAGE_ASPECT_COLOR_BIT;r.srcSubresource.layerCount=1;
	r.dstSubresource=r.srcSubresource;r.srcOffsets[1]={int32_t(f->input_width),int32_t(f->input_height),1};
	r.dstOffsets[1]={int32_t(f->output_width),int32_t(f->output_height),1};
	static_cast<Blit *>(o)->blit(reinterpret_cast<VkCommandBuffer>(f->command_buffer),
		VkImage(f->color.image),VkImageLayout(f->color.layout),VkImage(f->output.image),
		VkImageLayout(f->output.layout),1,&r,VK_FILTER_NEAREST);
	return 1;
}
static void destroy(void *o) { delete static_cast<Blit *>(o); }
static const CageRenderV1 api={CAGE_RENDER_ABI,sizeof(CageRenderV1),CAGE_ADAPTER_TRANSFER,"Reference / nearest Vulkan blit",create,record,destroy};
extern "C" CAGE_RENDER_EXPORT const CageRenderV1 *cage_render_query_v1(uint32_t abi) { return abi==CAGE_RENDER_ABI?&api:nullptr; }
