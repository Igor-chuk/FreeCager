// SPDX-License-Identifier: MIT
#ifdef TOOLS_ENABLED
#include "cage_physics_editor.h"
#include "editor/gui/cage_dialog_bounds.h"
#include "cage_physics_profiles.h"
#include "core/config/project_settings.h"
#include "core/object/callable_mp.h"
#include "core/string/translation_server.h"
#include "scene/gui/box_container.h"
#include "scene/gui/button.h"
#include "scene/gui/dialogs.h"
#include "scene/gui/label.h"
#include "scene/gui/option_button.h"
#include "scene/gui/scroll_container.h"

void CagePhysicsEditorPlugin::_notification(int p_what) {
	if (p_what == NOTIFICATION_ENTER_TREE) {
		ru = TranslationServer::get_singleton()->get_tool_locale().begins_with("ru");
		entry = ru ? String::utf8("Профили физики CAGE…") : String::utf8("CAGE Physics Profiles…");
		add_to_group("_cage_physics_tool"); add_user_signal(MethodInfo("cage_open")); connect("cage_open", callable_mp(this, &CagePhysicsEditorPlugin::_open));
		add_tool_menu_item(entry, callable_mp(this, &CagePhysicsEditorPlugin::_open));
	} else if (p_what == NOTIFICATION_EXIT_TREE) {
		remove_tool_menu_item(entry);
	}
}
void CagePhysicsEditorPlugin::_open() {
	if (!dialog) {
		dialog = memnew(ConfirmationDialog);
		dialog->set_name("CagePhysicsProfilesDialog");
		dialog->set_title(entry);
		dialog->set_ok_button_text(ru ? String::utf8("Применить") : String("Apply"));
		dialog->set_hide_on_ok(false);
		add_child(dialog);
		ScrollContainer *scroll = memnew(ScrollContainer);
		scroll->set_horizontal_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
		dialog->add_child(scroll);
		VBoxContainer *v = memnew(VBoxContainer);
		scroll->add_child(v);
		v->set_h_size_flags(Control::SIZE_EXPAND_FILL);
		auto label = [&](const String &p_text) {
			Label *l = memnew(Label);
			l->set_autowrap_mode(TextServer::AUTOWRAP_WORD_SMART);
			l->set_text(p_text);
			v->add_child(l);
			return l;
		};
		label(ru ? String::utf8("Частота расчёта мира") : String("World simulation profile"));
		profile = memnew(OptionButton);
		profile->set_fit_to_longest_item(false);
		v->add_child(profile);
		profile->add_item(ru ? String::utf8("Обычные твёрдые тела") : String("Standard rigid bodies"));
		profile->add_item(ru ? String::utf8("Отзывчивые твёрдые тела") : String("Responsive rigid bodies"));
		profile->add_item(ru ? String::utf8("Выборочная узловая деформация") : String("Selective node-beam"));
		label(ru ? String::utf8("Сервер 3D-физики") : String("3D physics backend"));
		backend = memnew(OptionButton);
		backend->set_fit_to_longest_item(false);
		backend->add_item(ru ? String::utf8("Не менять текущий") : String("Keep current backend"));
		for (const String &b : CagePhysicsProfiles::get_backends()) { backend->add_item(b); }
		v->add_child(backend);
		note = label("");
		restore = memnew(Button);
		restore->set_text(ru ? String::utf8("Вернуть предыдущие настройки") : String("Restore previous settings"));
		v->add_child(restore);
		restore->connect("pressed", callable_mp(this, &CagePhysicsEditorPlugin::_restore));
		profile->connect("item_selected", callable_mp(this, &CagePhysicsEditorPlugin::_refresh));
		backend->connect("item_selected", callable_mp(this, &CagePhysicsEditorPlugin::_refresh));
		dialog->connect("confirmed", callable_mp(this, &CagePhysicsEditorPlugin::_apply));
	}
	ProjectSettings *ps = ProjectSettings::get_singleton();
	int current = CagePhysicsProfiles::get_profile_ids().find(ps->get_setting("physics/cage/profile", ""));
	profile->select(MAX(0, current));
	backend->select(0);
	_refresh();
	CageDialogBounds::show(dialog,Size2i(530,390));
}
void CagePhysicsEditorPlugin::_refresh(int p_index) {
	restore->set_visible(!last_before.is_empty());
	const String id = CagePhysicsProfiles::get_profile_ids()[profile->get_selected()];
	Dictionary cfg = CagePhysicsProfiles::get_profile(id);
	ProjectSettings *ps = ProjectSettings::get_singleton();
	const String backend_name = backend->get_selected() > 0 ? backend->get_item_text(backend->get_selected()) : String(ps->get_setting("physics/3d/physics_engine", "DEFAULT"));
	String desc = ru ?
		vformat(String::utf8("Сейчас: %s Гц. После применения: %s Гц, не более %s шагов за кадр. Сервер: %s. Изменения вступят в силу при следующем запуске игры. Существующие тела не изменяются."), ps->get_setting("physics/common/physics_ticks_per_second", 60), cfg["ticks"], cfg["max_steps"], backend_name) :
		vformat("Current: %s Hz. Apply: %s Hz, maximum %s steps per frame. Backend: %s. Takes effect on the next game launch. Existing bodies are not converted.", ps->get_setting("physics/common/physics_ticks_per_second", 60),cfg["ticks"],cfg["max_steps"],backend_name);
	if (id == "selective_lattice") {
		desc += ru ? String::utf8("\nДобавьте CageLatticeBody3D на нужную сцену. Только эти тела используют локальную сетку 120 Гц.") : String("\nAdd CageLatticeBody3D to the chosen scene. Only those bodies use the local 120 Hz lattice.");
	} else if (id == "responsive") {
		desc += ru ? String::utf8("\nБолее частый расчёт повышает требования к CPU.") : String("\nMore frequent simulation increases CPU cost.");
	}
	note->set_text(desc);
}
void CagePhysicsEditorPlugin::_apply() {
	ProjectSettings *ps = ProjectSettings::get_singleton();
	const String id = CagePhysicsProfiles::get_profile_ids()[profile->get_selected()];
	const String b = backend->get_selected() == 0 ? String() : backend->get_item_text(backend->get_selected());
	PackedStringArray keys = { "physics/cage/profile", "physics/common/physics_ticks_per_second", "physics/common/max_physics_steps_per_frame" };
	if (!b.is_empty()) { keys.push_back("physics/3d/physics_engine"); }
	Dictionary before;
	for (const String &key : keys) { before[key] = ps->get_setting(key, Variant()); }
	if (CagePhysicsProfiles::apply_profile(id, b, true) != OK) {
		note->set_text(ru ? String::utf8("Не удалось сохранить project.godot. Настройки не изменены.") : String("Could not save project.godot. Settings unchanged."));
		return;
	}
	last_before = before;
	last_after.clear();
	for (const String &key : keys) { last_after[key] = ps->get_setting(key, Variant()); }
	dialog->hide();
}
void CagePhysicsEditorPlugin::_restore() {
	ProjectSettings *ps = ProjectSettings::get_singleton();
	for (const Variant &k : last_after.keys()) {
		if (ps->get_setting(k, Variant()) != last_after[k]) {
			note->set_text(ru ? String::utf8("Настройки уже изменились. Отмена не перезапишет последующие правки.") : String("Settings have changed since Apply. Later edits were not overwritten."));
			return;
		}
	}
	for (const Variant &k : last_before.keys()) { ps->set_setting(k, last_before[k]); }
	if (ps->save() != OK) {
		for (const Variant &k : last_after.keys()) { ps->set_setting(k, last_after[k]); }
		note->set_text(ru ? String::utf8("Не удалось сохранить project.godot.") : String("Could not save project.godot."));
		return;
	}
	last_before.clear();
	last_after.clear();
	dialog->hide();
}
#endif
