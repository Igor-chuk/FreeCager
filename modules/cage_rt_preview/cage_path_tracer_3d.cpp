#include "cage_path_tracer_3d.h"
#include "cage_path_view_source.gen.h"
#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "core/object/script_language.h"

void CagePathTracer3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &CagePathTracer3D::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode"), &CagePathTracer3D::get_mode);
	ClassDB::bind_method(D_METHOD("set_max_trace_side", "pixels"), &CagePathTracer3D::set_max_trace_side);
	ClassDB::bind_method(D_METHOD("get_max_trace_side"), &CagePathTracer3D::get_max_trace_side);
	ClassDB::bind_method(D_METHOD("get_status"), &CagePathTracer3D::get_status);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "mode", PROPERTY_HINT_ENUM, "Project,Disabled,Vulkan Path"), "set_mode", "get_mode");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "max_trace_side", PROPERTY_HINT_RANGE, "64,2048,1"), "set_max_trace_side", "get_max_trace_side");
}
void CagePathTracer3D::set_surface_reflections(bool active,bool fallback){
	if(surface_reflections==active&&auto_use_probes==fallback){return;}surface_reflections=active;auto_use_probes=fallback;
	if(driver){driver->set("surface_reflections",active);driver->set("auto_use_probes",fallback);}
}
void CagePathTracer3D::set_global_scope(int p_scope) {
	int value = CLAMP(p_scope,0,2);
	if (global_scope == value) {return;} global_scope = value;
	if (driver) {driver->set("global_scope",value);}
}
void CagePathTracer3D::set_mode(int p_mode) {
	mode = CLAMP(p_mode, 0, 2);
	if (driver) { driver->set("mode", mode); }
}
void CagePathTracer3D::set_max_trace_side(int p_side) {
	int value=CLAMP(p_side, 64, 2048);
	if (value==max_trace_side) {return;} max_trace_side=value;
	if (driver) { driver->set("max_side", max_trace_side); }
}
Dictionary CagePathTracer3D::get_status() const {
	if (driver) { return driver->call("get_status"); }
	Dictionary d; d["backend"] = "raster"; d["reason"] = "not_running"; d["camera_color_composed"] = false; return d;
}
void CagePathTracer3D::_notification(int p_what) {
	if (p_what == NOTIFICATION_READY && !Engine::get_singleton()->is_editor_hint() && !driver) {
		Ref<Script> script = Object::cast_to<Script>(ClassDB::instantiate("GDScript"));
		if (script.is_null()) { return; }
		script->set_source_code(String::utf8(CAGE_PATH_VIEW_SOURCE));
		if (script->reload() != OK || !script->can_instantiate()) { return; }
		driver = memnew(Node);
		driver->set_script(script);
		driver->set("surface_reflections",surface_reflections);driver->set("auto_use_probes",auto_use_probes);driver->set("global_scope",global_scope); driver->set("mode", mode); driver->set("max_side", max_trace_side);
		add_child(driver, false, Node::INTERNAL_MODE_BACK);
	}
}
