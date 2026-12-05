#include "cage_render_bridge.h"
#include "provider/cage_render_v1.h"
#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "core/io/dir_access.h"
#include "core/io/file_access.h"
#include "core/os/os.h"
#include "core/os/mutex.h"
#include "servers/rendering/renderer_rd/effects/copy_effects.h"
#include "servers/rendering/renderer_rd/storage_rd/render_scene_buffers_rd.h"
#include "servers/rendering/rendering_server.h"
#ifdef VULKAN_ENABLED
#include "drivers/vulkan/rendering_device_driver_vulkan.h"
#endif
namespace CageRenderBridge {
static constexpr const char *PREFIX="rendering/cage/providers/";
String platform_suffix() {
#if defined(WINDOWS_ENABLED)
	return "windows";
#elif defined(LINUXBSD_ENABLED) && defined(__linux__)
	return "linux";
#else
	return String();
#endif
}
String get_library(const String &p) {return ProjectSettings::get_singleton()->get_setting(String(PREFIX)+"library_"+p,"");}
String get_hash(const String &p) {return ProjectSettings::get_singleton()->get_setting(String(PREFIX)+"sha256_"+p,"");}
bool valid_path(const String &p, const String &platform) {
	if(platform!="linux" && platform!="windows") return false;
	return p.begins_with("res://") && p.simplify_path()==p && p.find("\\")<0 && p.find("..")<0 &&
		p.get_file().ends_with(platform=="linux"?".cagerp.so":".cagerp.dll") && p.length()<4096;
}
static String receipt(const String &p,const String &s) {
	return OS::get_singleton()->get_config_path().path_join("freecager/render-trust")
		.path_join((ProjectSettings::get_singleton()->get_resource_path()+"\n"+p+"\n"+s).sha256_text());
}
bool has_local_trust(const String &p,const String &s){return s.length()==64 && FileAccess::exists(receipt(p,s));}
#ifdef TOOLS_ENABLED
bool trust_for_editor(const String &p,const String &s){
	if(!Engine::get_singleton()->is_editor_hint() || s.length()!=64 || FileAccess::get_sha256(p)!=s) return false;
	const String r=receipt(p,s);
	if(DirAccess::make_dir_recursive_absolute(r.get_base_dir())!=OK) return false;
	Ref<FileAccess> f=FileAccess::open(r,FileAccess::WRITE);
	if(f.is_null()) return false;
	f->store_line("Explicitly trusted by the developer in FreeCager.");return true;
}
#endif
static Mutex lock;
static String last_reason="not_selected";
static String last_id;
static uint64_t frames=0,resets=0,fsr_frames=0,fsr_resets=0,live=0;
static void note(const String &why,const String &id=""){MutexLock l(lock);last_reason=why;last_id=id;}
Dictionary status(){
	MutexLock l(lock);Dictionary d;d["status"]=last_reason;d["adapter"]=last_id;d["external_frames"]=frames;d["external_resets"]=resets;
	d["builtin_fsr2_frames"]=fsr_frames;d["builtin_fsr2_resets"]=fsr_resets;d["live_external_contexts"]=live;return d;
}
class ViewState final : public RenderBufferCustomDataRD {
public:
	void *library=nullptr,*ctx=nullptr;
	const CageRenderV1 *api=nullptr;
	String spec,display;
	RID fence;
	uint64_t last=UINT64_MAX;
	Transform3D transform;
	Projection projection;
	bool first=true,external_was_used=false; SafeFlag declined;
	void configure(RenderSceneBuffersRD *) override {first=true;}
	void close() {
		if(ctx && api) {
			// Rare explicit switch/resize/shutdown only. Flush *before* vendor resource destruction.
			// Normal frames never read back or wait for the GPU.
			if(fence.is_valid() && external_was_used) RD::get_singleton()->buffer_get_data(fence,0,4);
			api->destroy(ctx);ctx=nullptr;MutexLock l(lock);--live;
		}
		if(fence.is_valid()){RD::get_singleton()->free_rid(fence);fence=RID();}
		if(library){OS::get_singleton()->close_dynamic_library(library);library=nullptr;}
		api=nullptr;spec="";display="";external_was_used=false;declined.clear();
	}
	void free_data() override {close();first=true;}
	~ViewState(){close();}
};
static Ref<ViewState> view_state(const Ref<RenderSceneBuffersRD> &rb){
	const StringName &key=SNAME("freecager_render_v1");
	Ref<ViewState> s;
	if(rb->has_custom_data(key)) s=static_cast<ViewState *>(rb->get_custom_data(key).ptr());
	else {s.instantiate();rb->set_custom_data(key,s);}
	return s;
}
bool update_history(const Ref<RenderSceneBuffersRD> &rb,const Transform3D &cam,const Projection &pr,uint64_t frame){
	Ref<ViewState> s=view_state(rb);
	// A smooth dolly retains history. A new camera frame sequence, a cut, or a discontinuous FOV does not.
	const bool reset=s->first||frame!=s->last+1||s->transform.origin.distance_squared_to(cam.origin)>4.0||
		s->transform.basis.get_column(2).dot(cam.basis.get_column(2))<.85||
		Math::abs(pr.columns[1][1]-s->projection.columns[1][1])>.06*MAX(real_t(.001),Math::abs(pr.columns[1][1]))||
		Math::abs(pr.columns[3][3]-s->projection.columns[3][3])>.1;
	s->first=false;s->transform=cam;s->projection=pr;s->last=frame;return reset;
}
#ifdef VULKAN_ENABLED
static CageRenderTextureV1 tex(RID r,uint32_t layout) {
	CageRenderTextureV1 t={};if(r.is_null())return t;auto *rd=RD::get_singleton();
	t.image=rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE,r);t.view=rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_VIEW,r);
	t.format=rd->get_driver_resource(RD::DRIVER_RESOURCE_TEXTURE_DATA_FORMAT,r);t.layout=layout;return t;
}
struct Record { Ref<ViewState> owner; CageRenderFrameV1 data; };
static void record_frame(RDD *,RDD::CommandBufferID cb,void *user) {
	Record *args=static_cast<Record*>(user);
	args->data.command_buffer=(uint64_t)RenderingDeviceDriverVulkan::cage_borrow_command_buffer(cb);
	const int ok=args->owner->api->record(args->owner->ctx,&args->data);
	if (!ok) args->owner->declined.set();
	{ MutexLock l(lock);last_id=args->owner->display;last_reason=ok?"native_vulkan":"adapter_declined_frame";
		if(ok){++frames;if(args->data.reset_history)++resets;} }
	memdelete(args);
}
static bool open(ViewState *s,const Ref<RenderSceneBuffersRD> &rb,const String &p,const String &sha){
	const String os=platform_suffix();
	if(!valid_path(p,os)||sha.length()!=64){note("invalid_adapter_selection");return false;}
	String absolute;
#ifdef TOOLS_ENABLED
	if(!has_local_trust(p,sha)){note("developer_trust_required");return false;}
	absolute=ProjectSettings::get_singleton()->globalize_path(p);
#else
	absolute=OS::get_singleton()->get_executable_path().get_base_dir().path_join("render_providers").path_join(p.get_file());
#endif
	if(!FileAccess::exists(absolute)||FileAccess::get_sha256(absolute)!=sha){note("missing_or_changed_adapter");return false;}
	OS *system=OS::get_singleton();
	if(system->open_dynamic_library(absolute,s->library)!=OK){note("library_load_failed"); return false;}
	void *query=nullptr;
	if(system->get_dynamic_library_symbol_handle(s->library,"cage_render_query_v1",query,true)!=OK||!query){note("missing_adapter_entry");return false;}
	s->api=reinterpret_cast<CageRenderQueryV1>(query)(CAGE_RENDER_ABI);
	if(!s->api||s->api->abi!=CAGE_RENDER_ABI||s->api->size<sizeof(CageRenderV1)||
		(s->api->usage!=CAGE_ADAPTER_COMPUTE&&s->api->usage!=CAGE_ADAPTER_TRANSFER)||!s->api->create||!s->api->record||!s->api->destroy||!s->api->display_name){
		note("incompatible_adapter_abi");return false;
	}
	auto *rd=RD::get_singleton();
	CageRenderDeviceV1 d={};d.abi=CAGE_RENDER_ABI;d.size=sizeof(d);
	d.device=rd->get_driver_resource(RD::DRIVER_RESOURCE_LOGICAL_DEVICE);
	d.physical_device=rd->get_driver_resource(RD::DRIVER_RESOURCE_PHYSICAL_DEVICE);d.instance=rd->get_driver_resource(RD::DRIVER_RESOURCE_TOPMOST_OBJECT);
	d.queue=rd->get_driver_resource(RD::DRIVER_RESOURCE_COMMAND_QUEUE);d.queue_family=rd->get_driver_resource(RD::DRIVER_RESOURCE_QUEUE_FAMILY);
	d.get_device_proc_addr=(uint64_t)vkGetDeviceProcAddr;d.frames_in_flight=rd->get_frame_delay();
	d.input_width=rb->get_internal_size().x;d.input_height=rb->get_internal_size().y;
	d.output_width=rb->get_target_size().x;d.output_height=rb->get_target_size().y;
	s->fence=rd->storage_buffer_create(4);if(s->fence.is_null()){note("retirement_buffer_unavailable");return false;}
	s->ctx=s->api->create(&d);if(!s->ctx){note("unsupported_device_or_dimensions");return false;}
	s->display=String::utf8(s->api->display_name);{MutexLock l(lock);++live;}return true;
}
#endif
bool upscale(const Ref<RenderSceneBuffersRD> &rb,RendererRD::FSR2Effect::Parameters &p,uint32_t v,uint64_t frame){
	auto fallback=[&](){MutexLock l(lock);++fsr_frames;if(p.reset_accumulation)++fsr_resets;return false;};
#ifdef VULKAN_ENABLED
	const String os=platform_suffix();const bool enabled=bool(GLOBAL_GET("rendering/cage/providers/enabled"));
	const String name=enabled?get_library(os):String(),sha=enabled?get_hash(os):String();
	Ref<ViewState> s=view_state(rb);
	if(Engine::get_singleton()->is_editor_hint()||name.is_empty()||os.is_empty()||
		RenderingServer::get_singleton()->get_current_rendering_driver_name()!="vulkan"||rb->get_view_count()!=1){
		if(!s->spec.is_empty()){s->close();p.reset_accumulation=true;note("builtin_fsr2");}return fallback();
	}
	const String sig=name+"|"+sha;
	bool changed=s->spec!=sig;
	if(changed){
		s->close();p.reset_accumulation=true;s->spec=sig;
		if(!open(s.ptr(),rb,name,sha)){s->close();s->spec=sig;return fallback();}
	}
	if(s->declined.is_set()){s->close();s->spec=sig;p.reset_accumulation=true;note("adapter_declined_frame");}
	if(!s->ctx)return fallback();
	const bool transfer=s->api->usage==CAGE_ADAPTER_TRANSFER;
	const auto in=rb->get_internal_size(),out=rb->get_target_size();
	auto *rd=RD::get_singleton();
	Record *rec=memnew(Record);rec->owner=s;rec->data={};auto &f=rec->data;
	f.abi=CAGE_RENDER_ABI;f.size=sizeof(f);f.reset_history=p.reset_accumulation||changed||!s->external_was_used;f.view=v;f.frame=frame;
	f.input_width=in.x;f.input_height=in.y;f.output_width=out.x;f.output_height=out.y;
	f.jitter_pixels_x=p.jitter.x;f.jitter_pixels_y=p.jitter.y;f.delta_seconds=p.delta_time;
	f.z_near=p.z_near;f.z_far=p.z_far;f.vertical_fov_radians=p.fovy;
	for(int a=0;a<4;a++)for(int b=0;b<4;b++)f.reprojection_column_major[a*4+b]=p.reprojection.columns[a][b];
	f.color=tex(p.color,transfer?VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL:VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
	f.output=tex(p.output,transfer?VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL:VK_IMAGE_LAYOUT_GENERAL);
	RD::CallbackResource resources[4]={};
	resources[0].rid=p.color;resources[0].usage=transfer?RD::CALLBACK_RESOURCE_USAGE_COPY_FROM:RD::CALLBACK_RESOURCE_USAGE_TEXTURE_SAMPLE;
	resources[1].rid=p.output;resources[1].usage=transfer?RD::CALLBACK_RESOURCE_USAGE_COPY_TO:RD::CALLBACK_RESOURCE_USAGE_STORAGE_IMAGE_READ_WRITE;
	if(!transfer){
		f.depth=tex(p.depth,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);f.velocity=tex(p.velocity,VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
		resources[2].rid=p.depth;resources[2].usage=RD::CALLBACK_RESOURCE_USAGE_TEXTURE_SAMPLE;
		resources[3].rid=p.velocity;resources[3].usage=RD::CALLBACK_RESOURCE_USAGE_TEXTURE_SAMPLE;
	}
	// Always initialize output. A provider declining a frame (without writing) cannot present garbage.
	RendererRD::CopyEffects::get_singleton()->copy_to_rect(p.color,p.output,Rect2i(Vector2i(),out),false,false,true);
	if(rd->driver_callback_add(record_frame,rec,VectorView<RD::CallbackResource>(resources,transfer?2:4))!=OK){memdelete(rec);note("dispatch_failed");return fallback();}
	s->external_was_used=true;return true;
#else
	return fallback();
#endif
}
} // namespace CageRenderBridge
