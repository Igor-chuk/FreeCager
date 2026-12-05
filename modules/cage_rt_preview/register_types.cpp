#include "register_types.h"

#include "cage_rt_preview.h"
#include "cage_graphics_settings.h"
#include "cage_water_surface_3d.h"
#include "core/input/input.h"
#include "cage_reflection_plane_3d.h"
#include "cage_path_tracer_3d.h"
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
static void tick_global_cage_rendering() {
	if (Engine::get_singleton()->is_editor_hint()) { return; }
	SceneTree *tree = SceneTree::get_singleton();
	if (!tree || !tree->get_root() || !tree->get_root()->is_inside_tree()) { return; }
	if(!player_settings){return;}
	player_settings->tick();int requested=player_settings->effective_mode();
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
		driver->set_global_scope(requested == 2 ? 1 : 2);
		driver->set_mode(2);
		driver->set_max_trace_side(player_settings->trace_side());
		driver->set_reconstruction_quality(player_settings->get_quality());
		driver->set_surface_reflections(player_settings->mirrors_requested(),player_settings->use_probe_fallback());
		tree->get_root()->add_child(driver, false, Node::INTERNAL_MODE_BACK);
		scene_driver = driver->get_instance_id();
	} else {
		driver->set_global_scope(requested == 2 ? 1 : 2);
		driver->set_max_trace_side(player_settings->trace_side());
		driver->set_reconstruction_quality(player_settings->get_quality());
		driver->set_surface_reflections(player_settings->mirrors_requested(),player_settings->use_probe_fallback());
	}
}

void initialize_cage_rt_preview_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		GDREGISTER_CLASS(BrutoRTPreview);
		GDREGISTER_CLASS(CageOfflinePathJob);
		GDREGISTER_CLASS(CageTraceService);
		GDREGISTER_CLASS(CageReflectionPlane3D);
		GDREGISTER_CLASS(CagePathTracer3D);
		GDREGISTER_CLASS(CageWaterSurface3D);
		GLOBAL_DEF("rendering/cage/path_view/enabled", false);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/studio/mode", PROPERTY_HINT_ENUM, "Project raster,Scene mirrors,Global path tracing"), 0);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/studio/trace_side", PROPERTY_HINT_RANGE, "0,4096,1"), 0);
		GLOBAL_DEF("rendering/cage/studio/play_status", true);
		GLOBAL_DEF("rendering/cage/studio/trace_edge_aa", true);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/reflections_policy",PROPERTY_HINT_ENUM,"Project:-1,Off:0,Auto:1,On:2"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/path_policy",PROPERTY_HINT_ENUM,"Project:-1,Off:0,Auto:1,On:2"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::INT,"rendering/cage/player/quality",PROPERTY_HINT_ENUM,"Use scene setting:-1,Performance:0,Balanced:1,High:2,Cinematic:3"),-1);
		GLOBAL_DEF(PropertyInfo(Variant::FLOAT,"rendering/cage/player/frame_budget_ms",PROPERTY_HINT_RANGE,"8,50,0.1"),16.7);
		GLOBAL_DEF("rendering/cage/player/enable_menu",false);
		GDREGISTER_ABSTRACT_CLASS(CageGraphicsSettings);player_settings=memnew(CageGraphicsSettings); Engine::get_singleton()->add_singleton(Engine::Singleton("CageGraphicsSettings",player_settings));
		SceneTree::add_idle_callback(tick_global_cage_rendering);
		GLOBAL_DEF(PropertyInfo(Variant::INT, "rendering/cage/planar_reflections/mode", PROPERTY_HINT_ENUM, "Disabled,Screen Space,Auto Hybrid"), 2);
	}
}

void uninitialize_cage_rt_preview_module(ModuleInitializationLevel p_level) {
	if(p_level==MODULE_INITIALIZATION_LEVEL_SCENE && player_settings){Engine::get_singleton()->remove_singleton("CageGraphicsSettings");memdelete(player_settings);player_settings=nullptr;}
}
