#include "cage_reflection_plane_3d.h"
#include "cage_planar_source.gen.h"
#include "core/config/engine.h"
#include "core/config/project_settings.h"
#include "core/object/class_db.h"
#include "core/object/script_language.h"
#include "scene/3d/camera_3d.h"
#include "scene/main/scene_tree.h"
#include "scene/main/viewport.h"
#include "scene/main/window.h"
#include "scene/resources/material.h"
#include "scene/resources/camera_attributes.h"
#include "scene/resources/3d/world_3d.h"
#include "scene/resources/3d/primitive_meshes.h"
#include "servers/rendering/rendering_server.h"

static constexpr const char *CAGE_OWNER = "_cage_native_planar_receiver";
void CageReflectionPlane3D::ensure_default_mesh() {
	// ClassDB constructs this class to discover property defaults before editor
	// startup. Instantiating GPU resources there leaves them owned by ClassDB
	// until AFTER RenderingServer teardown. Only real scene receivers get a mesh.
	if (get_mesh().is_valid()) { return; }
	Ref<QuadMesh> q;
	q.instantiate();
	q->set_size(Size2(3, 2));
	Ref<StandardMaterial3D> material;
	material.instantiate();
	material->set_shading_mode(BaseMaterial3D::SHADING_MODE_UNSHADED);
	material->set_albedo(Color(0.10, 0.12, 0.13));
	q->set_material(material);
	set_mesh(q);
}

void CageReflectionPlane3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_mode", "mode"), &CageReflectionPlane3D::set_mode);
	ClassDB::bind_method(D_METHOD("get_mode"), &CageReflectionPlane3D::get_mode);
	ClassDB::bind_method(D_METHOD("set_reflectance", "weight"), &CageReflectionPlane3D::set_reflectance);
	ClassDB::bind_method(D_METHOD("get_reflectance"), &CageReflectionPlane3D::get_reflectance);
	ClassDB::bind_method(D_METHOD("set_debug_counters", "enabled"), &CageReflectionPlane3D::set_debug_counters);
	ClassDB::bind_method(D_METHOD("get_debug_counters"), &CageReflectionPlane3D::get_debug_counters);
	ClassDB::bind_method(D_METHOD("refresh_targets"), &CageReflectionPlane3D::refresh_targets);
	ClassDB::bind_method(D_METHOD("get_status"), &CageReflectionPlane3D::get_status);
	ClassDB::bind_method(D_METHOD("_trace_exposure", "camera"), &CageReflectionPlane3D::trace_exposure);
	ADD_PROPERTY(PropertyInfo(Variant::INT, "mode", PROPERTY_HINT_ENUM, "Project,Disabled,Screen Space,Auto Hybrid"), "set_mode", "get_mode");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "reflectance", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_reflectance", "get_reflectance");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "debug_counters"), "set_debug_counters", "get_debug_counters");
}

void CageReflectionPlane3D::set_mode(int p_value) { mode = CLAMP(p_value, 0, 3); refresh_elapsed = 1.0; }
void CageReflectionPlane3D::set_reflectance(float p_value) {
	reflectance = CLAMP(p_value, 0.f, 1.f);
	if (controller) { controller->set("reflectance", reflectance); }
}
void CageReflectionPlane3D::set_debug_counters(bool p_value) {
	counters = p_value;
	if (controller) { controller->set("debug_every_frame", counters); }
}
void CageReflectionPlane3D::refresh_targets() { refresh_elapsed = 1.0; }
Dictionary CageReflectionPlane3D::get_status() const {
	if (controller) { return controller->call("get_status"); }
	Dictionary d; d["backend"] = "raster"; d["reason"] = reason; d["traced"] = 0; return d;
}
float CageReflectionPlane3D::trace_exposure(Camera3D *p_camera) const {
	if (!p_camera) { return 1.0f; }
	Ref<CameraAttributes> attributes = p_camera->get_attributes();
	if (attributes.is_null() && p_camera->get_world_3d().is_valid()) {
		attributes = p_camera->get_world_3d()->get_camera_attributes();
	}
	if (attributes.is_null()) { return 1.0f; }
	return attributes->get_exposure_multiplier() * (GLOBAL_GET("rendering/lights_and_shadows/use_physical_light_units") ? attributes->calculate_exposure_normalization() : 1.0f);
}
void CageReflectionPlane3D::detach() {
	Camera3D *old = ObjectDB::get_instance<Camera3D>(camera_id);
	if (old && old->has_meta(CAGE_OWNER) && uint64_t(int64_t(old->get_meta(CAGE_OWNER))) == uint64_t(get_instance_id())) { old->remove_meta(CAGE_OWNER); }
	if (controller) {
		controller->call("detach");
		controller->queue_free();
		controller = nullptr;
	}
	camera_id = ObjectID();
	targets.clear();
	active_mode.clear();
}
void CageReflectionPlane3D::synchronize(bool p_force) {
	if (!is_inside_tree() || Engine::get_singleton()->is_editor_hint()) { return; }
	Camera3D *camera = get_viewport()->get_camera_3d();
	const int effective = mode ? mode - 1 : int(GLOBAL_GET("rendering/cage/planar_reflections/mode"));
	if (!camera || !effective || !is_visible_in_tree() || !Object::cast_to<QuadMesh>(get_mesh().ptr())) {
		detach();
		reason = !camera ? "waiting_for_camera" : !effective ? "disabled" : "not_a_visible_quad_receiver"; return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	if (!rs || !rs->get_rendering_device() || rs->get_current_rendering_method() != "forward_plus") {
		detach(); reason = "forward_plus_required"; return;
	}
	if (camera->has_meta("_cage_requested_path")) {
		detach(); reason = "path_camera_has_priority"; return;
	}
	if (camera_id.is_valid() && camera->get_instance_id() != camera_id) { detach(); }
	if (camera->has_meta(CAGE_OWNER) && uint64_t(int64_t(camera->get_meta(CAGE_OWNER))) != uint64_t(get_instance_id())) {
		detach(); reason = "one_active_receiver_per_camera"; return;
	}
	Array list;
	Vector<ObjectID> ids;
	for (Node *n : get_tree()->get_nodes_in_group("cage_reflection_targets")) {
		MeshInstance3D *m = Object::cast_to<MeshInstance3D>(n);
		if (m && m != this && m->get_world_3d() == camera->get_world_3d() && ids.size() < 256) {
			list.push_back(m); ids.push_back(m->get_instance_id());
		}
	}
	const String wanted = effective == 1 ? "ssr" : "hybrid";
	if (controller) {
		if (ids != targets || p_force) {
			controller->call("set_targets", list);
			targets = ids;
		}
		if (wanted != active_mode) { controller->call("set_mode", wanted); active_mode = wanted; }
		return;
	}
	// Keep one compiled embedded controller for this window's lifetime, like the
	// path-view controller. A new receiver still gets its own effect and buffers.
	static ObjectID compiled;
	Ref<Script> logic(ObjectDB::get_instance<Script>(compiled));
	if (logic.is_null()) {
		logic = Object::cast_to<Script>(ClassDB::instantiate("GDScript"));
		if (logic.is_null()) { reason = "embedded_script_language_unavailable"; return; }
		logic->set_source_code(String::utf8(CAGE_PLANAR_SOURCE));
		if (logic->reload() != OK || !logic->can_instantiate()) { reason = "embedded_planar_pass_invalid"; return; }
		compiled = logic->get_instance_id();
	}
	get_tree()->get_root()->set_meta(SNAME("_freecager_planar_controller_script"), logic);
	controller = memnew(Node);
	controller->set_script(logic);
	controller->set("reflectance", reflectance);
	controller->set("debug_every_frame", counters);
	add_child(controller, false, Node::INTERNAL_MODE_BACK);
	if (!bool(controller->call("configure", camera, this, list, wanted))) {
		detach(); reason = "receiver_setup_failed"; return;
	}
	camera_id = camera->get_instance_id(); camera->set_meta(CAGE_OWNER, int64_t(get_instance_id()));
	active_mode = wanted; targets = ids; reason = "";
}
void CageReflectionPlane3D::_notification(int p_what) {
	switch (p_what) {
		case NOTIFICATION_READY:
			ensure_default_mesh();
			refresh_elapsed = 1.0;
			set_process_internal(!Engine::get_singleton()->is_editor_hint());
			break;
		case NOTIFICATION_INTERNAL_PROCESS:
			refresh_elapsed += get_process_delta_time();
			if (refresh_elapsed >= 1.0) { refresh_elapsed = 0; synchronize(false); }
			break;
		case NOTIFICATION_EXIT_TREE:
			detach();
			break;
	}
}
