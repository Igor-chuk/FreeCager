#include "cage_scene_policy.h"
#include "cage_graphics_settings.h"
#include "cage_path_tracer_3d.h"
#include "core/config/project_settings.h"
#include "core/object/callable_mp.h"
#include "scene/3d/node_3d.h"
#include "scene/3d/occluder_instance_3d.h"
#include "scene/main/canvas_item.h"
#include "scene/main/scene_tree.h"
#include "scene/main/window.h"
#include "servers/rendering/rendering_server.h"

CageSceneFacts CageScenePolicy::inspect(Node *root) {
	CageSceneFacts result;
	if (!root) return result;
	Vector<Node *> todo;
	todo.push_back(root);
	while (!todo.is_empty()) {
		Node *n = todo[todo.size() - 1];
		todo.resize(todo.size() - 1);
		if (n != root && Object::cast_to<Viewport>(n)) continue; // Each offscreen world owns its rendering.
		if (n != root && n->is_instance()) ++result.instances;
		result.spatial |= Object::cast_to<Node3D>(n) != nullptr;
		result.canvas |= Object::cast_to<CanvasItem>(n) != nullptr;
		if (const auto *occ = Object::cast_to<OccluderInstance3D>(n)) result.occluder |= occ->get_occluder().is_valid();
		if (const auto *legacy = Object::cast_to<CagePathTracer3D>(n)) result.legacy |= legacy->get_mode() == 2 || (legacy->get_mode() == 0 && bool(GLOBAL_GET("rendering/cage/path_view/enabled")));
		for (int i = 0; i < n->get_child_count(false); ++i) todo.push_back(n->get_child(i, false));
	}
	return result;
}
int CageScenePolicy::get_rule(Node *root) {
	if (root && root->has_meta(KEY)) return CLAMP(int(root->get_meta(KEY)), 0, 4);
	return bool(GLOBAL_GET("rendering/cage/studio/auto_nested_scenes")) ? AUTOMATIC : INHERIT;
}
void CageScenePolicy::node_changed(Node *n) {
	Node *root = ObjectDB::get_instance<Node>(scene);
	if (root && (root == n || root->is_ancestor_of(n))) dirty = true;
}
void CageScenePolicy::update_profile(Viewport *v, int p) {
	if (!v) return;
	if (viewport != v->get_instance_id()) { own_aa = own_no3d = own_occ = false; viewport = v->get_instance_id(); }
	const bool active = p == AUTO || p == CANVAS || p == SPATIAL;
	// Never disable an actual mixed world even if a 2D project later adds a 3D camera.
	const bool canvas = active && p != SPATIAL && facts.canvas && !facts.spatial;
	const bool spatial = active && p != CANVAS && facts.spatial;
	if (!canvas && own_no3d) { if (v->is_3d_disabled()) v->set_disable_3d(false); own_no3d = false; }
	if (canvas && !v->is_3d_disabled()) { v->set_disable_3d(true); own_no3d = true; }
	const bool has_rd = RenderingServer::get_singleton()->get_rendering_device() != nullptr;
	const bool want_aa = spatial && has_rd && v->get_msaa_3d() == Viewport::MSAA_DISABLED && !v->is_using_taa() && v->get_scaling_3d_mode() == Viewport::SCALING_3D_MODE_BILINEAR && v->get_scaling_3d_scale() == 1.0;
	if (!want_aa && own_aa) { if (v->get_screen_space_aa() == Viewport::SCREEN_SPACE_AA_SMAA) v->set_screen_space_aa(Viewport::SCREEN_SPACE_AA_DISABLED); own_aa = false; }
	if (want_aa && v->get_screen_space_aa() == Viewport::SCREEN_SPACE_AA_DISABLED) { v->set_screen_space_aa(Viewport::SCREEN_SPACE_AA_SMAA); own_aa = true; }
	const bool want_occ = spatial && facts.occluder;
	if (!want_occ && own_occ) { if (v->is_using_occlusion_culling()) v->set_use_occlusion_culling(false); own_occ = false; }
	if (want_occ && !v->is_using_occlusion_culling()) { v->set_use_occlusion_culling(true); own_occ = true; }
}
void CageScenePolicy::tick(SceneTree *t, Node *root, CageGraphicsSettings *settings, bool editor) {
	if (tree != t->get_instance_id()) {
		tree = t->get_instance_id();
		t->connect(SNAME("node_added"), callable_mp(this, &CageScenePolicy::node_changed));
		t->connect(SNAME("node_removed"), callable_mp(this, &CageScenePolicy::node_changed));
	}
	const ObjectID id = root ? root->get_instance_id() : ObjectID();
	const int profile = GLOBAL_GET(PROFILE);
	bool refresh = dirty || id != scene || profile != last_profile;
	if (refresh) { scene = id; last_profile = profile; facts = inspect(root); dirty = false; }
	rule = get_rule(root);
	auto_eligible = root && facts.spatial && facts.instances >= 3 && rule == AUTOMATIC;
	if (editor) {
#ifdef TOOLS_ENABLED
		if (auto_eligible) cage_scene_notice(root, true, settings->is_hardware_capable());
#endif
		return;
	}
	if (refresh) update_profile(t->get_root(), profile);
	request = settings->effective_mode();
	scene_surfaces = false; local_allowed = rule != DISABLED;
	if (rule == DISABLED) { request = 0; return; }
	if (!root || !facts.spatial || rule == INHERIT) { if (facts.legacy) request = 0; return; }
	// An explicit root policy, including Auto, owns this camera. Suspend legacy
	// authored controllers without changing the saved scene or their mode.
	local_allowed = false;
	const bool allow_rt = !settings->explicit_rt_off(), allow_pt = !settings->explicit_pt_off();
	if (rule == REFLECTIONS) { request = allow_rt ? 1 : 0; scene_surfaces = allow_rt; }
	if (rule == PATH) { request = allow_pt ? 2 : (allow_rt ? 1 : 0); scene_surfaces = allow_rt; }
	if (rule == AUTOMATIC) request = settings->explicit_path_on() ? request : 0;
	if (auto_eligible && allow_rt && settings->is_hardware_capable()) {
		request = MAX(request, 1); scene_surfaces = true; // Automatic never requests path tracing.
	}
	// Inherit preserves the legacy owner; new root rules own the single global driver.
}
Dictionary CageScenePolicy::status() const {
	Dictionary d; d["rule"] = rule; d["nested_instances"] = facts.instances; d["contains_3d"] = facts.spatial;
	d["eligible_for_auto_rt"] = auto_eligible; d["effective_scene_mode"] = request; d["legacy_owner"] = facts.legacy;
	d["profile"] = last_profile; d["profile_smaa"] = own_aa; d["profile_2d_only"] = own_no3d; d["profile_occlusion"] = own_occ;
	return d;
}
