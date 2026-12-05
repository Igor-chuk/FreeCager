#pragma once
#include "core/object/object.h"
#include "core/variant/dictionary.h"
#include "scene/main/viewport.h"
class SceneTree;
class Node;
class CageGraphicsSettings;
struct CageSceneFacts {
	int instances = 0;
	bool spatial = false, canvas = false, legacy = false, occluder = false;
};
class CageScenePolicy : public Object {
	ObjectID scene, tree;
	bool dirty = true;
	int last_profile = -99;
	ObjectID viewport;
	bool own_aa = false, own_no3d = false, own_occ = false;
	CageSceneFacts facts;
	void node_changed(Node *p_node);
	void update_profile(Viewport *p_view, int p_profile);
public:
	static constexpr const char *KEY = "_cage_scene_trace";
	static constexpr const char *PROFILE = "rendering/cage/optimization/profile";
	enum Trace { INHERIT, AUTOMATIC, DISABLED, REFLECTIONS, PATH };
	enum Profile { PROJECT = -1, AUTO, CANVAS, SPATIAL, OFF, CUSTOM };
	int request = 0, rule = INHERIT;
	bool scene_surfaces = false, local_allowed = true, auto_eligible = false;
	static CageSceneFacts inspect(Node *p_root);
	static int get_rule(Node *p_root);
	void tick(SceneTree *p_tree, Node *p_root, CageGraphicsSettings *p_settings, bool p_editor);
	Dictionary status() const;
};
#ifdef TOOLS_ENABLED
void cage_scene_inspector_init();
void cage_scene_inspector_finish();
void cage_scene_notice(Node *p_scene, bool p_eligible, bool p_capable);
#endif
