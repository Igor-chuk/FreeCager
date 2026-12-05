/**************************************************************************/
/*  game_graphics_pane.h                                                */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#pragma once

#include "core/io/image.h"
#include "scene/gui/box_container.h"

class Button;
class PanelContainer;
class HBoxContainer;
class CheckButton;
class EditorInspector;
class EditorFileDialog;
class ConfirmationDialog;
class TextureRect;
class TabContainer;
class Resource;
class Label;
class LineEdit;
class OptionButton;
class ProjectSettingsEditor;
class SpinBox;
class ScrollContainer;

class GameGraphicsPane : public VBoxContainer {
	GDCLASS(GameGraphicsPane, VBoxContainer);

	ProjectSettingsEditor *host = nullptr;
	OptionButton *studio_mode = nullptr;
	OptionButton *studio_resolution = nullptr;
	OptionButton *studio_player_rt=nullptr,*studio_player_pt=nullptr,*studio_tier=nullptr,*studio_budget=nullptr;CheckButton *studio_menu=nullptr;
	void _studio_player_value(int index,int which);void _studio_menu_changed(bool on);
	CheckButton *studio_badge = nullptr;
	Label *studio_status = nullptr;
	Label *studio_scene = nullptr;
	Label *studio_message = nullptr;
	Button *studio_mark = nullptr;
	Button *studio_cager = nullptr;
	Button *studio_body = nullptr;
	void _studio_sync();
	void _studio_mode_changed(int p_index);
	void _studio_resolution_changed(int p_index);
	void _studio_badge_changed(bool p_enabled);
	void _studio_action(int p_action);
	OptionButton *renderer = nullptr;
	OptionButton *msaa = nullptr;
	OptionButton *quality_preset = nullptr;
	OptionButton *scene_profile = nullptr;
	OptionButton *provider_mode = nullptr;
	EditorFileDialog *provider_picker = nullptr;
	ConfirmationDialog *provider_confirm = nullptr;
	Label *provider_status = nullptr;
	String provider_selected, provider_sha;
	void _provider_choose(int p_index);
	void _provider_selected(const String &p_file);
	void _provider_confirm();
	void _provider_sync();
	void _scene_profile_changed(int p_index);
	OptionButton *planar_mode = nullptr;
	CheckButton *path_view = nullptr;
	OptionButton *trace_backend = nullptr;
	Label *trace_status = nullptr;
	TextureRect *trace_image = nullptr;
	Button *trace_save = nullptr;
	EditorFileDialog *trace_save_dialog = nullptr;
	Ref<Image> trace_result;
	OptionButton *world_picker = nullptr;
	OptionButton *kind_picker = nullptr;
	SpinBox *scale = nullptr;
	TabContainer *pages = nullptr;
	LineEdit *env_filter = nullptr;
	Button *advanced_rendering = nullptr;
	Button *advanced_display = nullptr;
	Button *graphics_return_focus = nullptr;
	Label *active = nullptr;
	Label *renderer_pending = nullptr;
	Label *target = nullptr;
	Label *ssr_status = nullptr;
	CheckButton *ssr_quick = nullptr;
	Button *edit_target = nullptr;
	Button *save_external = nullptr;
	EditorInspector *inspector = nullptr;
	Ref<Resource> bound;
	ObjectID explicit_world;
	ObjectID selected_owner;

	PanelContainer *section_rail = nullptr;
	OptionButton *section_picker = nullptr;
	Button *section_buttons[5] = {};
	SpinBox *shadow_size = nullptr;
	Vector<BoxContainer *> responsive_rows;
	ScrollContainer *environment_scroll = nullptr;
	BoxContainer *_add_responsive_row(VBoxContainer *p_parent);
	void _add_field(VBoxContainer *p_box, const String &p_label, Control *p_control);
	void _choose_section(int p_section);
	void _sync_layout();
	void _shadow_size_changed(double p_size);
	void _populate_worlds();
	void _world_chosen(int p_index);
	void _kind_chosen(int p_index);
	Ref<Resource> _candidate(String &r_label, ObjectID &r_owner) const;
	void _open_target();
	void _open_feature_docs(const String &p_class);
	void _capture_trace();
	void _open_trace_save();
	void _save_trace(const String &p_path);
	void _ssr_toggled(bool p_enabled);
	void _save_external();
	void _sync_target();
	void _sync_quick();
	void _change_project(const StringName &p_key, const Variant &p_value);
	void _renderer_chosen(int p_index);
	void _msaa_chosen(int p_index);
	void _quality_preset_chosen(int p_index);
	void _planar_mode_chosen(int p_index);
	void _path_view_toggled(bool p_enabled);
	void _scale_changed(double p_value);
	void _advanced(bool p_display);
	void _update_theme();

protected:
	void _notification(int p_what);

public:
	void refresh();
	void focus_landing();
	void focus_search();
	void focus_from_advanced();
	GameGraphicsPane(ProjectSettingsEditor *p_host);
	~GameGraphicsPane();
};
