#ifdef TOOLS_ENABLED
#include "cage_scene_policy.h"
#include "core/string/translation_server.h"
#include "core/object/callable_mp.h"
#include "editor/editor_interface.h"
#include "editor/editor_undo_redo_manager.h"
#include "editor/gui/editor_toaster.h"
#include "editor/inspector/editor_inspector.h"
#include "scene/gui/box_container.h"
#include "scene/gui/label.h"
#include "scene/gui/option_button.h"
#include "scene/main/node.h"
static String tr_scene(const char *en, const char *ru) {
	return String::utf8(TranslationServer::get_singleton()->get_tool_locale().begins_with("ru") ? ru : en);
}
class CageSceneInspector : public EditorInspectorPlugin {
	void choice(int index, ObjectID id) {
		Node *root = ObjectDB::get_instance<Node>(id);
		if (!root || root != EditorInterface::get_singleton()->get_edited_scene_root()) return;
		auto *undo = EditorUndoRedoManager::get_singleton();
		undo->create_action(tr_scene("Change scene tracing", "Изменить трассировку сцены"), UndoRedo::MERGE_DISABLE, root);
		undo->add_do_method(root, "set_meta", CageScenePolicy::KEY, index);
		if (root->has_meta(CageScenePolicy::KEY)) undo->add_undo_method(root, "set_meta", CageScenePolicy::KEY, root->get_meta(CageScenePolicy::KEY));
		else undo->add_undo_method(root, "remove_meta", CageScenePolicy::KEY);
		undo->add_do_method(root, "notify_property_list_changed");
		undo->add_undo_method(root, "notify_property_list_changed");
		undo->commit_action();
	}
public:
	bool can_handle(Object *o) override {
		return o && EditorInterface::get_singleton() && EditorInterface::get_singleton()->get_edited_scene_root() == o;
	}
	void parse_begin(Object *o) override {
		Node *root = Object::cast_to<Node>(o);
		if (!root || !CageScenePolicy::inspect(root).spatial) return;
		auto *box = memnew(VBoxContainer);
		auto *title = memnew(Label);
		title->set_text(tr_scene("Scene rendering · Ray tracing","Рендер сцены · Трассировка")); box->add_child(title);
		auto *choice_ui = memnew(OptionButton);
		choice_ui->set_name("CageSceneTracePolicy"); choice_ui->set_fit_to_longest_item(false);
		choice_ui->add_item(tr_scene("Use project mode","Как в проекте"));
		choice_ui->add_item(tr_scene("Auto · nested scenes","Авто · вложенные сцены"));
		choice_ui->add_item(tr_scene("Off for this scene","Выкл. для этой сцены"));
		choice_ui->add_item(tr_scene("Scene ray tracing","Трассировка всей сцены"));
		choice_ui->add_item(tr_scene("Full path tracing","Полная трассировка путей"));
		choice_ui->select(CageScenePolicy::get_rule(root));
		choice_ui->connect(SNAME("item_selected"), callable_mp(this, &CageSceneInspector::choice).bind(root->get_instance_id()));
		box->add_child(choice_ui);
		auto *note = memnew(Label);note->set_autowrap_mode(TextServer::AUTOWRAP_WORD_SMART);
		note->set_text(tr_scene("Auto: 3 or more scene instances request RT shadows and reflections across this location, on a compatible GPU. Player Off wins.", "Авто: от трёх экземпляров вложенных сцен запрашиваются RT-тени и отражения для всей локации на совместимом GPU. Выбор игрока «Выкл.» важнее."));
		box->add_child(note); add_custom_control(box);
	}
};
static Ref<CageSceneInspector> inspector;
static HashSet<ObjectID> notices;
void cage_scene_inspector_init() { if (inspector.is_valid() || !EditorInterface::get_singleton()) return; inspector.instantiate(); EditorInspector::add_inspector_plugin(inspector); }
void cage_scene_inspector_finish() { /* EditorInspector::cleanup_plugins runs before module teardown. */ inspector.unref(); notices.clear(); }
void cage_scene_notice(Node *root, bool eligible, bool capable) {
	if (!root || !eligible || notices.has(root->get_instance_id()) || !EditorToaster::get_singleton()) return;
	if (notices.size() >= 512) {
		Vector<ObjectID> dead;
		for (ObjectID id : notices) if (!ObjectDB::get_instance(id)) dead.push_back(id);
		for (ObjectID id : dead) notices.erase(id);
	}
	notices.insert(root->get_instance_id());
	EditorToaster::get_singleton()->popup_str(capable ?
		tr_scene("Auto: this location now qualifies for RT shadows and reflections. To disable them, select the scene root → Scene rendering.", "Авто: для локации выбраны RT-тени и отражения. Отключение: корень сцены → Рендер сцены.") :
		tr_scene("Auto: multiple scene instances found. No compatible RT GPU here; using raster. Override on the scene root.", "Авто: найдены вложенные сцены. Совместимого RT GPU нет, используется растр. Изменить можно на корне сцены."));
}
#endif
