#include "register_types.h"
#include "cage_scene_policy.h"
#include "cage_render_bridge.h"
#ifdef TOOLS_ENABLED
#include "editor/editor_interface.h"
#endif

#include "cage_rt_preview.h"
#include "cage_graphics_settings.h"
#include "cage_water_surface_3d.h"
#include "core/input/input.h"
#include "cage_reflection_plane_3d.h"
#include "cage_path_tracer_3d.h"
#include "cage_final_renderer.h"
#include "core/config/project_settings.h"
#include "core/config/engine.h"
#include "scene/main/scene_tree.h"
#include "scene/main/window.h"
#include "core/object/class_db.h"

// Only opt-in projects get a runtime scene driver; older projects and editor viewports
// have no new nodes, settings writes or graphics allocations. Scene changes are handled
// by the driver, which tracks node lifetimes in the main window's active World3D.
static ObjectID scene_driver;
static CageGraphicsSettings *player_settings=nullptr;
static bool f10_held=false;
static CageScenePolicy *scene_policy=nullptr;
static void tick_global_cage_rendering() {
	const bool editor = Engine::get_singleton()->is_editor_hint();
	SceneTree *tree = SceneTree::get_singleton();
	if (!tree || !tree->get_root() || !tree->get_root()->is_inside_tree()) { return; }
	if(!player_settings){return;}
	if (!scene_policy) return;
	if (editor) {
#ifdef TOOLS_ENABLED
		cage_scene_inspector_init();
		CageRenderBridge::setup_export();
		if (EditorInterface::get_singleton()) scene_policy->tick(tree, EditorInterface::get_singleton()->get_edited_scene_root(), player_settings, true);
#endif
		return;
	}
	player_settings->tick(); scene_policy->tick(tree, tree->get_current_scene(), player_settings, false);
	int requested=scene_policy->request;
	if(bool(GLOBAL_GET("rendering/cage/player/enable_menu")) && Input::get_singleton()){
		bool pressed=Input::get_singleton()->is_key_pressed(Key::F10);
		if(pressed&&!f10_held){player_settings->show_menu();}f10_held=pressed;
	}
	CagePathTracer3D *driver = ObjectDB::get_instance<CagePathTracer3D>(scene_driver);
	if (requested == 0) {
		if (driver && !driver->is_queued_for_deletion()) { driver->queue_free(); }
		scene_driver = ObjectID();
		return;
	}
	if (!driver) {
		driver = memnew(CagePathTracer3D);
		driver->set_name("_CAGEGlobalRendering");
		driver->add_to_group("_cage_live_rendering");
		driver->set_global_scope(requested == 2 ? 1 : (scene_policy->scene_surfaces ? 3 : 2));
		driver->set_mode(2);
		driver->set_max_trace_side(player_settings->trace_side());
		driver->set_reconstruction_quality(player_settings->get_quality());
		driver->set_surface_reflections((scene_policy->scene_surfaces || player_settings->mirrors_requested()),!scene_policy->scene_surfaces && player_settings->use_probe_fallback());
		tree->get_root()->add_child(driver, false, Node::INTERNAL_MODE_BACK);
		scene_driver = driver->get_instance_id();
	} else {
		driver->set_global_scope(requested == 2 ? 1 : (scene_policy->scene_surfaces ? 3 : 2));
		driver->set_max_trace_side(player_settings->trace_side());
		driver->set_reconstruction_quality(player_settings->get_quality());
		driver->set_surface_reflections((scene_policy->scene_surfaces || player_settings->mirrors_requested()),!scene_policy->scene_surfaces && player_settings->use_probe_fallback());
	}
}

void initialize_cage_rt_preview_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		scene_policy = memnew(CageScenePolicy);
		GLOBAL_DEF("rendering/cage/studio/auto_nested_scenes", false);
		GLOBAL_DEF("rendering/cage/providers/enabled", false);
		for (const String &os : { String("linux"), String("windows") }) {
			GLOBAL_DEF(String("rendering/cage/providers/library_") + os, "");
			GLOBAL_DEF(String("rendering/cage/providers/sha256_") + os, "");
		}
		GLOBAL_DEF(PropertyInfo(Variant::INT, CageScenePolicy::PROFILE, PROPERTY_HINT_ENUM, "Existing project:-1,Auto:0,2D:1,3D:2,Off:3,Custom:4"), -1);
		GDREGISTER_CLASS(BrutoRTPreview);
		GDREGISTER_CLASS(CageOfflinePathJob);
		GDREGISTER_CLASS(CageTraceService);
		GDREGISTER_CLASS(CageReflectionPlane3D);
		GDREGISTER_CLASS(CagePathTracer3D);
		GDREGISTER_CLASS(CageFinalRenderer);
		GDREGISTER_CLASS(CageWaterSurface3D);
		GLOBAL_DEF("rendering/cage/path_view/enabled", false);
		GLOBAL_DEF("rendering/cage/path_view/experimental_snapshot_v2", false);
		GLOBAL_DEF("rendering/cage/path_view/experimental_secondary_lights", false);
		GLOBAL_DEF("rendering/cage/path_view/experimental_stable_history", false);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/studio/mode", PROPERTY_HINT_ENUM, "Project raster,Scene mirrors,Global path tracing"), 0);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/studio/trace_side", PROPERTY_HINT_RANGE, "0,4096,1"), 0);
		GLOBAL_DEF("rendering/cage/studio/play_status", true);
		GLOBAL_DEF("rendering/cage/studio/trace_edge_aa", true);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/reflections_policy",PROPERTY_HINT_ENUM,"Project:-1,Off:0,Auto:1,On:2"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/path_policy",PROPERTY_HINT_ENUM,"Project:-1,Off:0,Auto:1,On:2"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/quality",PROPERTY_HINT_ENUM,"Use scene setting:-1,Performance:0,Balanced:1,High:2,Cinematic:3"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::FLOAT,"rendering/cage/player/frame_budget_ms",PROPERTY_HINT_RANGE,"8,50,0.1"),16.7);
		GLOBAL_DEF("rendering/cage/player/enable_menu",false);
		GDREGISTER_ABSTRACT_CLASS(CageGraphicsSettings);player_settings=memnew(CageGraphicsSettings); player_settings->scene_policy=scene_policy; Engine::get_singleton()->add_singleton(Engine::Singleton("CageGraphicsSettings",player_settings));
		SceneTree::add_idle_callback(tick_global_cage_rendering);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/planar_reflections/mode", PROPERTY_HINT_ENUM, "Disabled,Screen Space,Auto Hybrid"), 2);
	}
}

void uninitialize_cage_rt_preview_module(ModuleInitializationLevel p_level) {
	#ifdef TOOLS_ENABLED
	if (p_level == MODULE_INITIALIZATION_LEVEL_EDITOR) {CageRenderBridge::finish_export(); cage_scene_inspector_finish();}
#endif
	if(p_level==MODULE_INITIALIZATION_LEVEL_SCENE && scene_policy){ memdelete(scene_policy);scene_policy=nullptr; }
	if(p_level==MODULE_INITIALIZATION_LEVEL_SCENE && player_settings){Engine::get_singleton()->remove_singleton("CageGraphicsSettings");memdelete(player_settings);player_settings=nullptr;}
}
