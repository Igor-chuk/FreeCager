#include "cage_path_tracer_3d.h"
#include "scene/main/scene_tree.h"
#include "scene/main/window.h"
#include "cage_path_view_source.gen.h"
#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "scene/3d/camera_3d.h"
#include "scene/resources/3d/world_3d.h"
#include "scene/resources/camera_attributes.h"
#include "core/object/class_db.h"
#include "core/object/script_language.h"

void CagePathTracer3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &CagePathTracer3D::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode"), &CagePathTracer3D::get_mode);
	ClassDB::bind_method(D_METHOD("set_max_trace_side", "pixels"), &CagePathTracer3D::set_max_trace_side);
	ClassDB::bind_method(D_METHOD("get_max_trace_side"), &CagePathTracer3D::get_max_trace_side);
	ClassDB::bind_method(D_METHOD("get_status"), &CagePathTracer3D::get_status);
	ClassDB::bind_method(D_METHOD("_trace_exposure", "camera"), &CagePathTracer3D::trace_exposure);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "mode", PROPERTY_HINT_ENUM, "Project,Disabled,GPU Auto"), "set_mode", "get_mode");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "max_trace_side", PROPERTY_HINT_RANGE, "0,4096,1"), "set_max_trace_side", "get_max_trace_side");
}
void CagePathTracer3D::set_surface_reflections(bool active,bool fallback){
	if(surface_reflections==active&&auto_use_probes==fallback){return;}surface_reflections=active;auto_use_probes=fallback;
	if(driver){driver->set("surface_reflections",active);driver->set("auto_use_probes",fallback);}
}
void CagePathTracer3D::set_global_scope(int p_scope) {
	int value = CLAMP(p_scope,0,3);
	if (global_scope == value) {return;} global_scope = value;
	if (driver) {driver->set("global_scope",value);}
}
void CagePathTracer3D::set_mode(int p_mode) {
	mode = CLAMP(p_mode, 0, 2);
	if (driver) { driver->set("mode", mode); }
}
void CagePathTracer3D::set_max_trace_side(int p_side) {
	int value = p_side > 0 ? CLAMP(p_side, 64, 4096) : 0;
	if (value==max_trace_side) {return;} max_trace_side=value;
	if (driver) { driver->set("max_side", max_trace_side); }
}
void CagePathTracer3D::set_reconstruction_quality(int p_quality) {
	int value = CLAMP(p_quality, 0, 3);
	if (value == reconstruction_quality) { return; }
	reconstruction_quality = value;
	if (driver) { driver->set("quality", reconstruction_quality); }
}
Dictionary CagePathTracer3D::get_status() const {
	if (driver) { return driver->call("get_status"); }
	Dictionary d; d["backend"] = "raster"; d["reason"] = "not_running"; d["camera_color_composed"] = false; return d;
}
float CagePathTracer3D::trace_exposure(Camera3D *p_camera) const {
	if (!p_camera) { return 1.0f; }
	Ref<CameraAttributes> attributes = p_camera->get_attributes();
	if (attributes.is_null() && p_camera->get_world_3d().is_valid()) {
		attributes = p_camera->get_world_3d()->get_camera_attributes();
	}
	if (attributes.is_null()) { return 1.0f; }
	return attributes->get_exposure_multiplier() * (GLOBAL_GET("rendering/lights_and_shadows/use_physical_light_units") ? attributes->calculate_exposure_normalization() : 1.0f);
}
void CagePathTracer3D::_notification(int p_what) {
	if (p_what == NOTIFICATION_READY && !Engine::get_singleton()->is_editor_hint() && !driver) {
		// Embedded GDScript includes inner shader classes. Recompiling for every scene kept
		// ~955 KiB in the language's class cache per transition. The Window outlives scene
		// changes but is destroyed before ScriptServer; this is deliberately not a static Ref.
		Window *window = get_tree()->get_root();
		static ObjectID compiled;
		Ref<Script> script(ObjectDB::get_instance<Script>(compiled));
		if (script.is_null()) {
			script = Object::cast_to<Script>(ClassDB::instantiate("GDScript"));
			if (script.is_null()) return;
			script->set_source_code(String::utf8(CAGE_PATH_VIEW_SOURCE));
			if (script->reload() != OK || !script->can_instantiate()) return;
			compiled = script->get_instance_id();
		}
		window->set_meta(SNAME("_freecager_runtime_controller_script"), script);
		driver = memnew(Node);
		driver->set_script(script);
		driver->set("surface_reflections",surface_reflections);driver->set("auto_use_probes",auto_use_probes);driver->set("global_scope",global_scope); driver->set("mode", mode); driver->set("max_side", max_trace_side); driver->set("quality", reconstruction_quality);
		add_child(driver, false, Node::INTERNAL_MODE_BACK);
	}
}

Dictionary cage_final_capture(Node *root, Camera3D *camera, const Dictionary &options) {
	Ref<Script> script = Object::cast_to<Script>(ClassDB::instantiate("GDScript"));
	if (script.is_null()) {
		return {};
	}
	script->set_source_code(String::utf8(CAGE_PATH_VIEW_SOURCE));
	if (script->reload() != OK || !script->can_instantiate()) {
		return {};
	}
	Node *capture = memnew(Node);
	capture->set_script(script);
	Dictionary packet = capture->call("capture_final", root, camera, options);
	memdelete(capture);
	return packet;
}
