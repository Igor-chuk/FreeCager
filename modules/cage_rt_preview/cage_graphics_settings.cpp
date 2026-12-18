#include "cage_graphics_settings.h"
#include "cage_scene_policy.h"
#include "cage_render_bridge.h"
#include "cage_settings_menu_source.gen.h"
#include "pathview/cage_compute_bvh.h"
#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "core/io/config_file.h"
#include "core/object/class_db.h"
#include "core/object/script_language.h"
#include "core/os/time.h"
#include "scene/main/scene_tree.h"
#include "scene/main/canvas_layer.h"
#include "scene/main/window.h"
#include "scene/resources/multimesh.h"
#include "servers/rendering/rendering_server.h"
#include "servers/rendering/rendering_device.h"
#include "core/os/os.h"
bool CageGraphicsSettings::explicit_rt_off() const { return (rt>=0?rt:int(GLOBAL_GET("rendering/cage/player/reflections_policy")))==OFF; }
bool CageGraphicsSettings::explicit_pt_off() const { return (pt>=0?pt:int(GLOBAL_GET("rendering/cage/player/path_policy")))==OFF; }
bool CageGraphicsSettings::explicit_path_on() const { return pt==ON || (pt<0 && int(GLOBAL_GET("rendering/cage/player/path_policy"))==ON); }
bool CageGraphicsSettings::is_local_tracing_allowed(Node *controller) const {
 if (!scene_policy || scene_policy->local_allowed) return true;
 if (!controller) return false; // Public policy status for the main viewport.
 SceneTree *t=SceneTree::get_singleton();
 return !t || controller->get_viewport()!=t->get_root();
}
PackedByteArray CageGraphicsSettings::build_compute_bvh(const PackedFloat32Array &p_vertices) const { return cage_build_compute_bvh(p_vertices); }
void CageGraphicsSettings::_bind_methods(){
 ClassDB::bind_method(D_METHOD("pack_trace_surface", "arrays", "palette"), &CageGraphicsSettings::pack_trace_surface);
 ClassDB::bind_method(D_METHOD("build_compute_bvh","vertices"),&CageGraphicsSettings::build_compute_bvh);
 ClassDB::bind_method(D_METHOD("partition_static_multimesh", "source", "cell_size", "displacement", "max_cells"), &CageGraphicsSettings::partition_static_multimesh, DEFVAL(0.0), DEFVAL(128));
 ClassDB::bind_method(D_METHOD("is_local_tracing_allowed", "controller"), &CageGraphicsSettings::is_local_tracing_allowed, DEFVAL(Variant()));
 ClassDB::bind_method(D_METHOD("set_reflections_policy","policy"),&CageGraphicsSettings::set_reflections_policy);
 ClassDB::bind_method(D_METHOD("set_path_policy","policy"),&CageGraphicsSettings::set_path_policy);
 ClassDB::bind_method(D_METHOD("set_quality","quality"),&CageGraphicsSettings::set_quality);
 ClassDB::bind_method(D_METHOD("get_reflections_policy"),&CageGraphicsSettings::get_reflections_policy);
 ClassDB::bind_method(D_METHOD("get_path_policy"),&CageGraphicsSettings::get_path_policy);
 ClassDB::bind_method(D_METHOD("get_quality"),&CageGraphicsSettings::get_quality);
 ClassDB::bind_method(D_METHOD("uses_project_quality"),&CageGraphicsSettings::uses_project_quality);
 ClassDB::bind_method(D_METHOD("save_user_settings"),&CageGraphicsSettings::save_user_settings);
 ClassDB::bind_method(D_METHOD("load_user_settings"),&CageGraphicsSettings::load_user_settings);
 ClassDB::bind_method(D_METHOD("use_project_defaults"),&CageGraphicsSettings::use_project_defaults);
 ClassDB::bind_method(D_METHOD("get_status"),&CageGraphicsSettings::get_status);
 ClassDB::bind_method(D_METHOD("open_menu"),&CageGraphicsSettings::show_menu);
 BIND_ENUM_CONSTANT(OFF);BIND_ENUM_CONSTANT(AUTO);BIND_ENUM_CONSTANT(ON);
 BIND_ENUM_CONSTANT(PERFORMANCE);BIND_ENUM_CONSTANT(BALANCED);BIND_ENUM_CONSTANT(HIGH);BIND_ENUM_CONSTANT(CINEMATIC);
}
void CageGraphicsSettings::set_reflections_policy(int v){ if(v>=0&&v<=2){rt=v;} }
void CageGraphicsSettings::set_path_policy(int v){ if(v>=0&&v<=2){pt=v;} }
void CageGraphicsSettings::set_quality(int v){ if(v>=-1&&v<=3){quality=v;} }
int CageGraphicsSettings::get_reflections_policy() const {int base=int(GLOBAL_GET("rendering/cage/studio/mode"));int v=int(GLOBAL_GET("rendering/cage/player/reflections_policy"));return rt>=0?rt:(v>=0?CLAMP(v,0,2):(base!=0?ON:OFF));}
int CageGraphicsSettings::get_path_policy() const {int v=int(GLOBAL_GET("rendering/cage/player/path_policy"));return pt>=0?pt:(v>=0?CLAMP(v,0,2):(int(GLOBAL_GET("rendering/cage/studio/mode"))==2?ON:OFF));}
int CageGraphicsSettings::get_quality() const {
 const int project=GLOBAL_GET("rendering/cage/player/quality");
 if(quality>=0||project>=0){return CLAMP(quality>=0?quality:project,0,3);}
 const int edge=GLOBAL_GET("rendering/cage/studio/trace_side");return edge==0?BALANCED:edge<540?0:(edge<900?1:(edge<1500?2:3));
}
bool CageGraphicsSettings::is_hardware_capable() const {
 RenderingServer *rs=RenderingServer::get_singleton();
 if (!rs || rs->get_current_rendering_method() != "forward_plus") return false;
 const String driver = rs->get_current_rendering_driver_name();
 if (driver != "vulkan" && driver != "metal" && driver != "d3d12") return false;
 RenderingDevice *rd = rs->get_rendering_device();
 if (!rd) return false;
 const auto type = rd->get_device_type();
 return type == RenderingDeviceEnums::DEVICE_TYPE_INTEGRATED_GPU || type == RenderingDeviceEnums::DEVICE_TYPE_DISCRETE_GPU;
}
bool CageGraphicsSettings::mirrors_requested() const {return get_reflections_policy()!=OFF;}
int CageGraphicsSettings::effective_mode() const {
 const int p=get_path_policy(),r=get_reflections_policy();
 // Explicit On still goes through the renderer hardware guard; never enable a live CPU pass.
 if(p==ON || (p==AUTO && auto_pt)){return 2;}
 if(r!=OFF){return 1;} // Auto can select a cubemap fallback instead of tracing.
 return 0;
}
int CageGraphicsSettings::trace_side() const {
 const int raw=int(GLOBAL_GET("rendering/cage/studio/trace_side"));
 // Zero follows the current viewport/preset. Preserve manual limits in existing projects.
 return quality>=0||int(GLOBAL_GET("rendering/cage/player/quality"))>=0||raw<=0 ? 0 : CLAMP(raw,64,4096);
}
void CageGraphicsSettings::use_project_defaults(){rt=-1;pt=-1;quality=-1;}
bool CageGraphicsSettings::save_user_settings(){
 Ref<ConfigFile> c;c.instantiate();c->set_value("render","rt",rt);c->set_value("render","pt",pt);c->set_value("render","quality",quality);
 return c->save("user://cage-graphics.cfg")==OK;
}
bool CageGraphicsSettings::load_user_settings(){
 Ref<ConfigFile> c;c.instantiate();if(c->load("user://cage-graphics.cfg")!=OK){return false;}
 const int a=c->get_value("render","rt",-1),b=c->get_value("render","pt",-1),q=c->get_value("render","quality",-1);
 if(a< -1||a>2||b< -1||b>2||q< -1||q>3){return false;}
 rt=a;pt=b;quality=q;return true;
}
Dictionary CageGraphicsSettings::get_status() const {
 Dictionary d; d["providers"]=CageRenderBridge::status(); if(scene_policy) d["scene"]=scene_policy->status(); d["reflections_policy"]=get_reflections_policy();d["path_policy"]=get_path_policy();d["quality"]=get_quality();
 d["project_mode"]=effective_mode(); d["mode"]=scene_policy?scene_policy->request:effective_mode(); d["physical_rt_capable"]=is_hardware_capable();d["mean_frame_ms"]=mean_ms;d["target_ms"]=double(GLOBAL_GET("rendering/cage/player/frame_budget_ms"));d["auto_rt"]=auto_rt;d["auto_pt"]=auto_pt;d["trace_side"]=trace_side();
 SceneTree *t=SceneTree::get_singleton();Node *n=t?t->get_first_node_in_group("_cage_live_rendering"):nullptr;
 Dictionary b;if(n){b=n->call("get_status");}else{b["backend"]="raster";b["reason"]=(get_path_policy()==AUTO||get_reflections_policy()==AUTO)?"auto_raster_budget_or_device":"effects_off";}
 const RenderingServer *rs = RenderingServer::get_singleton();
 const String driver = rs ? rs->get_current_rendering_driver_name() : String();
 const RenderingDevice *rd = rs ? rs->get_rendering_device() : nullptr;
 d["rendering_driver"] = driver;
 d["gpu_compute_candidate"] = is_hardware_capable();
 d["native_vulkan_rt_capable"] = is_hardware_capable() && driver == "vulkan" && rd &&
		rd->has_feature(RenderingDevice::SUPPORTS_RAYTRACING_PIPELINE) &&
		rd->has_feature(RenderingDevice::SUPPORTS_BUFFER_DEVICE_ADDRESS);
 d["runtime"]=b;return d;
}
void CageGraphicsSettings::show_menu(){
 SceneTree *t=SceneTree::get_singleton(); if(Engine::get_singleton()->is_editor_hint() || !t || !t->get_root() || !t->get_root()->is_inside_tree()){return;}
 CanvasLayer *layer=ObjectDB::get_instance<CanvasLayer>(menu);
 if(!layer){
  Ref<Script> scr=Object::cast_to<Script>(ClassDB::instantiate("GDScript"));if(scr.is_null()){return;}
  scr->set_source_code(String::utf8(CAGE_PLAYER_MENU));if(scr->reload()!=OK||!scr->can_instantiate()){return;}
  layer=memnew(CanvasLayer);layer->set_name("_CAGEPlayerSettings");layer->set_script(scr);t->get_root()->add_child(layer,false,Node::INTERNAL_MODE_BACK);menu=layer->get_instance_id();
 }
 layer->call("open");
}
void CageGraphicsSettings::tick(){
 Engine *e=Engine::get_singleton();const uint64_t frame=e->get_process_frames();if(frame==previous_frame){return;}previous_frame=frame;
 if(!attempted_load){attempted_load=true;if(bool(GLOBAL_GET("rendering/cage/player/enable_menu"))){load_user_settings();}}
 const int r=get_reflections_policy(),p=get_path_policy();
 if(r!=AUTO&&p!=AUTO){auto_rt=false;auto_pt=false;previous_us=0;headroom=0;overload=0;cooldown=2.;return;}
 const uint64_t us=OS::get_singleton()->get_ticks_usec();if(!previous_us){previous_us=us;return;}
 const double dt=(us-previous_us)*.000001;previous_us=us;
 if(dt<=0.){return;}
 // A switch or breakpoint can stall a frame. Never reward a long frame or keep heavy Auto
 // effects forever just because the overloaded GPU runs below three frames per second.
 if(dt>2.){auto_rt=false;auto_pt=false;headroom=0.;overload=0.;cooldown=6.;return;}
 if(!is_hardware_capable()){auto_rt=false;auto_pt=false;return;}
 if(r!=AUTO){auto_rt=false;}if(p!=AUTO){auto_pt=false;}
 const double ms=dt*1000.;mean_ms=mean_ms==0?ms:Math::lerp(mean_ms,ms,CLAMP(dt*3.,.01,1.));
 const double budget=CLAMP(double(GLOBAL_GET("rendering/cage/player/frame_budget_ms")),8.,50.);
 cooldown=MAX(0.,cooldown-dt);
 headroom=mean_ms<=budget*1.04?headroom+dt:0.;
 overload=mean_ms>budget*1.25?overload+dt:0.;
 if(overload>=1.5){if(auto_pt){auto_pt=false;}else{auto_rt=false;}overload=0.;headroom=0.;cooldown=6.;}
 if(cooldown==0. && headroom>=3.0){if(r==AUTO&&!auto_rt){auto_rt=true;}else if(p==AUTO&&!auto_pt){auto_pt=true;}headroom=0.;cooldown=3.;}
}
