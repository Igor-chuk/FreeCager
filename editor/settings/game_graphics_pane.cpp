/**************************************************************************/
/*  game_graphics_pane.cpp                                              */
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

#include "game_graphics_pane.h"
#include "modules/modules_enabled.gen.h"
#ifdef MODULE_CAGE_RT_PREVIEW_ENABLED
#include "modules/cage_rt_preview/cage_render_bridge.h"
#include "scene/gui/dialogs.h"
#include "core/io/file_access.h"
#endif

#include "core/config/project_settings.h"
#include "core/string/translation_server.h"
#include "editor/docks/scene_tree_dock.h"
#include "editor/script/script_create_dialog.h"
#include "scene/main/scene_tree.h"
#include "core/object/callable_mp.h"
#include "core/object/class_db.h"
#include "editor/editor_data.h"
#include "editor/editor_interface.h"
#include "editor/editor_node.h"
#include "editor/editor_string_names.h"
#include "editor/editor_undo_redo_manager.h"
#include "editor/gui/editor_file_dialog.h"
#include "editor/inspector/editor_inspector.h"
#include "editor/script/script_editor_plugin.h"
#include "editor/settings/project_settings_editor.h"
#include "editor/themes/editor_scale.h"
#ifndef _3D_DISABLED
#include "scene/3d/camera_3d.h"
#include "scene/3d/mesh_instance_3d.h"
#include "scene/3d/world_environment.h"
#endif
#include "scene/gui/button.h"
#include "scene/gui/check_button.h"
#include "scene/gui/flow_container.h"
#include "scene/gui/label.h"
#include "scene/gui/line_edit.h"
#include "scene/gui/margin_container.h"
#include "scene/gui/option_button.h"
#include "scene/gui/panel_container.h"
#include "scene/gui/scroll_container.h"
#include "scene/gui/spin_box.h"
#include "scene/gui/texture_rect.h"
#include "scene/main/window.h"
#include "scene/gui/tab_container.h"
#include "scene/resources/camera_attributes.h"
#include "scene/resources/compositor.h"
#include "scene/resources/environment.h"
#include "scene/resources/image_texture.h"
#include "scene/resources/style_box_flat.h"
#include "servers/rendering/rendering_server.h"

static String studio_text(const char *en, const char *ru) {
	return TranslationServer::get_singleton()->get_tool_locale().begins_with("ru") ? String::utf8(ru) : String::utf8(en);
}
static constexpr const char *STUDIO_KEY = "rendering/cage/studio/mode";
static constexpr const char *STUDIO_SIDE = "rendering/cage/studio/trace_side";
static constexpr const char *STUDIO_BADGE = "rendering/cage/studio/play_status";
static constexpr const char *RENDERER_KEY = "rendering/renderer/rendering_method";
static constexpr const char *MSAA_KEY = "rendering/anti_aliasing/quality/msaa_3d";
static constexpr const char *SCALE_KEY = "rendering/scaling_3d/scale";
static constexpr const char *CAGE_PLANAR_MODE_KEY = "rendering/cage/planar_reflections/mode";
static constexpr const char *CAGE_PATH_VIEW_KEY = "rendering/cage/path_view/enabled";

struct CageQualityPreset {
 double scale;
 int msaa;
};
static constexpr CageQualityPreset CAGE_QUALITY_PRESETS[] = {
 { 0.70, 0 },
 { 0.85, 0 },
 { 1.00, 1 },
};

static constexpr const char *SHADOW_SIZE_KEY = "rendering/lights_and_shadows/directional_shadow/size";
// Logical section order, distinct from resource tabs, to keep save/undo scopes separate.
static constexpr int SECTION_TO_PAGE[5] = { 0, 2, 3, 1, 4 };
static const char *SECTION_ICON[5] = { "Window", "Tools", "DirectionalLight3D", "WorldEnvironment", "GuiTabMenu" };

static String renderer_label(const String &p_method) {
	if (p_method == "forward_plus") {
		return "Forward+";
	}
	if (p_method == "mobile") {
		return TTR("Mobile");
	}
	if (p_method == "gl_compatibility") {
		return TTR("Compatibility");
	}
	return p_method;
}

static VBoxContainer *add_graphics_card(Control *p_parent, const String &p_title) {
	PanelContainer *panel = memnew(PanelContainer);
	p_parent->add_child(panel);
	MarginContainer *padding = memnew(MarginContainer);
	padding->add_theme_constant_override(SNAME("margin_left"), 8 * EDSCALE);
	padding->add_theme_constant_override(SNAME("margin_right"), 8 * EDSCALE);
	padding->add_theme_constant_override(SNAME("margin_top"), 5 * EDSCALE);
	padding->add_theme_constant_override(SNAME("margin_bottom"), 5 * EDSCALE);
	panel->add_child(padding);
	VBoxContainer *column = memnew(VBoxContainer);
	column->add_theme_constant_override(SNAME("separation"), 5 * EDSCALE);
	padding->add_child(column);
	Label *title = memnew(Label);
	title->set_theme_type_variation("HeaderSmall");
	title->set_text(p_title);
	column->add_child(title);
	return column;
}

static Label *add_note(Control *p_parent, const String &p_text) {
	Label *l = memnew(Label);
	l->set_autowrap_mode(TextServer::AUTOWRAP_WORD_SMART);
	l->set_text(p_text);
	p_parent->add_child(l);
	return l;
}

BoxContainer *GameGraphicsPane::_add_responsive_row(VBoxContainer *p_parent) {
	// Start narrow until the first layout: long translations must not dictate the dialog width.
	BoxContainer *row = memnew(BoxContainer(true));
	responsive_rows.push_back(row);
	p_parent->add_child(row);
	return row;
}

void GameGraphicsPane::_add_field(VBoxContainer *p_box, const String &p_label, Control *p_control) {
	BoxContainer *row = _add_responsive_row(p_box);
	row->add_theme_constant_override(SNAME("separation"), 6 * EDSCALE);
	Label *label = memnew(Label);
	label->set_text(p_label);
	label->set_autowrap_mode(TextServer::AUTOWRAP_WORD_SMART);
	label->set_h_size_flags(Control::SIZE_EXPAND_FILL);
	row->add_child(label);
	p_control->set_h_size_flags(Control::SIZE_EXPAND_FILL);
	p_control->set_accessibility_name(p_label);
	row->add_child(p_control);
}

GameGraphicsPane::GameGraphicsPane(ProjectSettingsEditor *p_host) {
	host = p_host;
	section_picker = memnew(OptionButton);
	section_picker->set_name("CageSectionPicker");
	section_picker->set_fit_to_longest_item(false);
	section_picker->set_accessibility_name(TTR("Graphics section"));
	section_picker->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_choose_section));
	add_child(section_picker);
	HBoxContainer *workspace = memnew(HBoxContainer);
	workspace->set_v_size_flags(SIZE_EXPAND_FILL);
	workspace->add_theme_constant_override(SNAME("separation"), 12 * EDSCALE);
	add_child(workspace);
	section_rail = memnew(PanelContainer);
	section_rail->set_name("CageGraphicsRail");
	section_rail->set_custom_minimum_size(Size2(154,0)*EDSCALE);
	workspace->add_child(section_rail);
	MarginContainer *rail_pad = memnew(MarginContainer);
	for (const char *side : { "margin_left", "margin_right", "margin_top", "margin_bottom" }) {
		rail_pad->add_theme_constant_override(side, 8 * EDSCALE);
	}
	section_rail->add_child(rail_pad);
	VBoxContainer *sections = memnew(VBoxContainer);
	sections->add_theme_constant_override(SNAME("separation"), 6 * EDSCALE);
	rail_pad->add_child(sections);
	Label *wordmark = memnew(Label);
	wordmark->set_text("CAGE");
	wordmark->set_theme_type_variation("HeaderSmall");
	sections->add_child(wordmark);
	String names[5] = { TTR("Renderer"), TTR("Image Quality"), TTR("Lighting"), TTR("Environment"), TTR("Advanced") };
	for (int i=0; i<5; i++) {
		Button *button = memnew(Button);
		button->set_name("CageSection" + itos(i));
		button->set_text(names[i]);
		button->set_text_alignment(HORIZONTAL_ALIGNMENT_LEFT);
		button->set_toggle_mode(true);
		button->set_pressed_no_signal(i == 0);
		button->set_custom_minimum_size(Size2(0, 36) * EDSCALE);
		button->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_choose_section).bind(i));
		sections->add_child(button);
		section_buttons[i] = button;
		section_picker->add_item(names[i],i);
	}
	pages = memnew(TabContainer);
	pages->set_name("CageGraphicsPages");
	pages->set_tabs_visible(false);
	pages->set_use_hidden_tabs_for_min_size(false);
	pages->set_h_size_flags(SIZE_EXPAND_FILL);
	pages->set_theme_type_variation("TabContainerInner");
	pages->set_v_size_flags(SIZE_EXPAND_FILL);
	workspace->add_child(pages);
	ScrollContainer *scroll = memnew(ScrollContainer);
	scroll->set_name(TTRC("Project Graphics"));
	scroll->set_horizontal_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
	pages->add_child(scroll);
	scroll->set_follow_focus(true);
	MarginContainer *quick_margin = memnew(MarginContainer);
	quick_margin->set_h_size_flags(SIZE_EXPAND_FILL);
	quick_margin->add_theme_constant_override(SNAME("margin_left"), 4 * EDSCALE);
	quick_margin->add_theme_constant_override(SNAME("margin_right"), 4 * EDSCALE);
	quick_margin->add_theme_constant_override(SNAME("margin_top"), 4 * EDSCALE);
	scroll->add_child(quick_margin);
	VBoxContainer *quick = memnew(VBoxContainer);
	quick->add_theme_constant_override(SNAME("separation"), 12 * EDSCALE);
	quick_margin->add_child(quick);
	// Landing: the scene workflow comes first. The legacy individual node controls live under Advanced.
	Label *quick_title = add_note(quick, studio_text("CAGE Studio", "CAGE Studio"));
	quick_title->set_theme_type_variation("HeaderMedium");
	VBoxContainer *studio = add_graphics_card(quick, studio_text("01   Scene rendering", "01   Рендер сцены"));
	studio_mode=memnew(OptionButton);studio_mode->set_name("CageStudioMode");studio_mode->set_fit_to_longest_item(false);
	studio_mode->add_item(studio_text("Standard raster", "Обычный рендер"));
	studio_mode->add_item(studio_text("Mirrors only", "Только зеркала"));
	studio_mode->add_item(studio_text("Global path tracing","Глобальная трассировка путей"));
	_add_field(studio,studio_text("Game mode","Режим игры"),studio_mode);
	studio_mode->connect("item_selected", callable_mp(this,&GameGraphicsPane::_studio_mode_changed));
	studio_status=add_note(studio,"");studio_status->set_name("CageStudioDeviceStatus");
	studio_scene=add_note(studio,"");studio_scene->set_name("CageStudioSceneStatus");
	auto action_button=[&](VBoxContainer *parent,const char *id,const String &label,int action){
		Button *b=memnew(Button);b->set_name(id);b->set_text(label);b->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);b->set_tooltip_text(label);
		b->set_h_size_flags(SIZE_EXPAND_FILL);b->connect("pressed",callable_mp(this,&GameGraphicsPane::_studio_action).bind(action));parent->add_child(b);return b;
	};
	action_button(studio,"CageStudioWater",studio_text("Add reflective water","Добавить отражающую воду"),5);
	studio_mark=action_button(studio,"CageStudioMark",studio_text("Mark selected mesh as Mirror", "Сделать выбранный меш зеркалом"),0);
	studio_badge=memnew(CheckButton);studio_badge->set_name("CageStudioBadge");studio_badge->set_text(studio_text("Show actual mode during editor play","Показывать фактический режим при запуске из редактора"));studio_badge->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);studio_badge->set_tooltip_text(studio_badge->get_text());studio->add_child(studio_badge);studio_badge->connect("toggled",callable_mp(this,&GameGraphicsPane::_studio_badge_changed));
	studio_resolution=memnew(OptionButton);studio_resolution->set_name("CageStudioResolution");studio_resolution->set_fit_to_longest_item(false);
	studio_resolution->add_item(studio_text("Follow viewport (Balanced)","По размеру кадра (Баланс)"),0);
	for (int v:{360,720,1080,1440,1920,2048,2560,3840,4096}){studio_resolution->add_item(itos(v)+" px",v);}
	_add_field(studio,studio_text("Trace size or manual cap","Разрешение лучей или ручной предел"),studio_resolution);
	studio_resolution->connect("item_selected",callable_mp(this,&GameGraphicsPane::_studio_resolution_changed));
	studio_message=add_note(studio,"");studio_message->hide();
	VBoxContainer *toolbox=add_graphics_card(quick,studio_text("02   Build your scene","02   Инструменты сцены"));
	HFlowContainer *toolf=memnew(HFlowContainer);toolbox->add_child(toolf);
	auto tool=[&](const char *id,const String &caption,int action) {
		Button *b=memnew(Button);b->set_name(id);b->set_text(caption);b->set_tooltip_text(caption);b->connect("pressed",callable_mp(this,&GameGraphicsPane::_studio_action).bind(action));toolf->add_child(b);return b;
	};
	tool("CageStudioPhysics",studio_text("Physics profiles","Профили физики"),1);
	studio_body=tool("CageStudioBody",studio_text("Add deformable body","Добавить деформируемое тело"),2);
	studio_cager=tool("CageStudioCager",studio_text("Attach Cager","Прикрепить Cager"),3);
	tool("CageStudioNative",studio_text("Rust / C++","Rust / C++"),4);
	add_note(toolbox,studio_text("Select a node for Cager; select a 3D scene for a deformable body. Native code is built only with explicit approval.","Для Cager выберите один узел без скрипта, для деформации откройте 3D-сцену. Нативный код собирается только с вашего подтверждения."));
	VBoxContainer *player=add_graphics_card(quick,studio_text("03   Player graphics menu","03   Меню графики для игрока"));
	studio_menu=memnew(CheckButton);studio_menu->set_name("CageStudioPlayerMenu");studio_menu->set_text(studio_text("F10 opens the graphics menu in this game","F10 открывает меню графики в этой игре"));studio_menu->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);studio_menu->set_tooltip_text(studio_menu->get_text());player->add_child(studio_menu);studio_menu->connect("toggled",callable_mp(this,&GameGraphicsPane::_studio_menu_changed));
	auto option=[&](const char *id,const String &title,int which){
		OptionButton *opt=memnew(OptionButton);opt->set_name(id);opt->set_fit_to_longest_item(false);_add_field(player,title,opt);opt->connect("item_selected",callable_mp(this,&GameGraphicsPane::_studio_player_value).bind(which));return opt;};
	studio_player_rt=option("CagePlayerRT",studio_text("Mirror / water reflections","Отражения зеркал и воды"),0);
	studio_player_pt=option("CagePlayerPT",studio_text("Scene path tracing","Трассировка путей сцены"),1);
	for(auto *op:{studio_player_rt,studio_player_pt}){op->add_item(studio_text("Use scene mode above","Как в режиме сцены"));op->add_item(studio_text("Off","Выкл."));op->add_item(studio_text("Auto: GPU and frame budget","Авто: GPU и время кадра"));op->add_item(studio_text("On when supported","Вкл. при поддержке"));}
	studio_tier=option("CagePlayerQuality",studio_text("Starting quality","Качество по умолчанию"),2);
	studio_tier->add_item(studio_text("Use setting above","Как в настройке выше"));
	for(auto label:{studio_text("Performance · 50%","Скорость · 50%"),studio_text("Balanced · 67%","Баланс · 67%"),studio_text("High · 100%*","Высокое · 100%*"),studio_text("Cinematic · 100%*","Кино · 100%*")}){studio_tier->add_item(label);}
	studio_tier->set_tooltip_text(studio_text("Percent of the 3D rendering size per axis. *Up to ≈2 million rays/frame. Cinematic uses a longer lighting history.", "Доля от разрешения 3D по каждой оси. *До ≈2 млн лучей за кадр. Кино накапливает освещение дольше."));
	studio_budget=option("CagePlayerBudget",studio_text("Auto: frame target","Авто: цель кадра"),3);
	for(auto label:{"120 FPS · 8.3 ms","60 FPS · 16.7 ms","30 FPS · 33.3 ms"}){studio_budget->add_item(label);}
	add_note(player,studio_text("Independent switches. Unsupported hardware uses raster and available reflection probes, never an automatic CPU tracer. Players save choices locally.","Переключатели независимы. Без подходящего GPU останутся растр и доступные пробы. На CPU игра трассировку сама не включит. Игрок может сохранить свой выбор."));
	VBoxContainer *engine_card = add_graphics_card(quick, TTR("Renderer"));

	renderer = memnew(OptionButton);
	renderer->set_name("Renderer");
	renderer->set_fit_to_longest_item(false);
	_add_field(engine_card, TTR("Project default"), renderer);
	// Use the registered enum hint, not a hardcoded list of compiled backends.
	List<PropertyInfo> properties;
	ProjectSettings::get_singleton()->get_property_list(&properties);
	for (const PropertyInfo &pi : properties) {
		if (pi.name == RENDERER_KEY) {
			for (const String &value : pi.hint_string.split(",", false)) {
				renderer->add_item(renderer_label(value));
				renderer->set_item_metadata(renderer->get_item_count() - 1, value);
			}
			break;
		}
	}
	renderer->set_disabled(renderer->get_item_count() == 0);
	active = add_note(engine_card, String());
	active->set_name("ActiveRenderer");
	renderer_pending = add_note(engine_card, String());
	renderer_pending->set_name("RendererPending");
	renderer_pending->hide();
	renderer->set_tooltip_text(TTR("Sets the default for this project. Separate mobile and web overrides are preserved."));
	VBoxContainer *device_card = add_graphics_card(quick, TTR("Current device"));
	Label *adapter = add_note(device_card, RenderingServer::get_singleton()->get_video_adapter_name());
	adapter->set_name("CageAdapter");
	add_note(device_card, TTR("The active device is shown for this editor session. Exported games may use a different renderer."));
	auto section_page = [&](const StringName &p_name) {
		ScrollContainer *sc = memnew(ScrollContainer);
		sc->set_name(p_name);
		sc->set_horizontal_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
		sc->set_follow_focus(true);
		pages->add_child(sc);
		VBoxContainer *v = memnew(VBoxContainer);
		v->set_h_size_flags(SIZE_EXPAND_FILL);
		v->add_theme_constant_override(SNAME("separation"), 10 * EDSCALE);
		sc->add_child(v);
		return v;
	};
	VBoxContainer *quality_page = section_page("CageQuality");
	VBoxContainer *quality_card = add_graphics_card(quality_page, TTR("Image Quality"));
	if (ClassDB::class_exists(SNAME("CageGraphicsSettings"))) {
		scene_profile = memnew(OptionButton);
		scene_profile->set_name("CageOptimizationProfile");
		scene_profile->set_fit_to_longest_item(false);
		scene_profile->add_item(studio_text("Existing project settings","Настройки существующего проекта"));
		scene_profile->add_item(studio_text("Auto: match scene","Авто: по сцене"));
		scene_profile->add_item(studio_text("2D: keep canvas crisp","2D: чёткий холст"));
		scene_profile->add_item(studio_text("3D: native edges and culling","3D: сглаживание и отсечение"));
		scene_profile->add_item(studio_text("Off","Выкл."));
		scene_profile->add_item(studio_text("Custom: manual settings","Вручную"));
		scene_profile->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_scene_profile_changed));
		_add_field(quality_card, studio_text("Optimization profile","Профиль оптимизации"), scene_profile);
		add_note(quality_card, studio_text("Auto leaves canvas/UI sharp. In 3D it smooths native-resolution edges and uses authored occluders. It never lowers resolution or enables path tracing.", "Авто не размывает 2D и интерфейс. В 3D сглаживает края при родном разрешении и использует подготовленные окклюдеры. Разрешение не снижается, трассировка путей не включается."));
	}
#ifdef MODULE_CAGE_RT_PREVIEW_ENABLED
		if (!CageRenderBridge::platform_suffix().is_empty()) {
			provider_mode = memnew(OptionButton);provider_mode->set_name("CageRenderProvider");
			provider_mode->set_fit_to_longest_item(false);
			provider_mode->add_item(studio_text("Native / bilinear","Нативный / билинейный"));
			provider_mode->add_item("AMD FSR 1");provider_mode->add_item("AMD FSR 2");
			provider_mode->add_item(studio_text("Trusted native adapter…","Доверенный нативный адаптер…"));
			provider_mode->connect(SNAME("item_selected"),callable_mp(this,&GameGraphicsPane::_provider_choose));
			_add_field(quality_card,studio_text("Frame reconstruction","Реконструкция кадра"),provider_mode);
			provider_status=memnew(Label);provider_status->set_autowrap_mode(TextServer::AUTOWRAP_WORD_SMART);quality_card->add_child(provider_status);
			Button *pick=memnew(Button);pick->set_text(studio_text("Choose / replace native adapter…","Выбрать / заменить нативный адаптер…"));pick->set_name("CageRenderProviderBrowse");pick->connect(SNAME("pressed"),callable_mp(this,&GameGraphicsPane::_provider_choose).bind(3));quality_card->add_child(pick);
			provider_picker=memnew(EditorFileDialog);provider_picker->set_name("CageRenderProviderPicker");provider_picker->set_access(FileDialog::ACCESS_RESOURCES);
			provider_picker->set_file_mode(FileDialog::FILE_MODE_OPEN_FILE);
			provider_picker->add_filter(CageRenderBridge::platform_suffix()=="linux"?"*.cagerp.so":"*.cagerp.dll","FreeCager ABI v1");
			provider_picker->connect(SNAME("file_selected"),callable_mp(this,&GameGraphicsPane::_provider_selected));add_child(provider_picker);
			provider_confirm=memnew(ConfirmationDialog);provider_confirm->set_name("CageRenderProviderTrust");provider_confirm->set_title(studio_text("Trust native code?","Доверять нативному коду?"));
			provider_confirm->connect(SNAME("confirmed"),callable_mp(this,&GameGraphicsPane::_provider_confirm));add_child(provider_confirm);
		}
#endif
	quality_preset = memnew(OptionButton);
	quality_preset->set_name("CageQualityPreset");
	quality_preset->add_item(TTR("Custom"));
	quality_preset->set_item_disabled(0, true);
	quality_preset->add_item(TTR("Performance: 70%, no MSAA"));
	quality_preset->add_item(TTR("Balanced: 85%, no MSAA"));
	quality_preset->add_item(TTR("Quality: 100%, 2x MSAA"));
	quality_preset->set_fit_to_longest_item(false);
	quality_preset->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
	quality_preset->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_quality_preset_chosen));
	_add_field(quality_card, TTR("Starting point"), quality_preset);
	add_note(quality_card, TTR("Presets change only the project default resolution scale and MSAA. The renderer and platform overrides are unchanged."));
	scale = memnew(SpinBox);
	scale->set_name("ResolutionScale");
	scale->set_min(0.1);
	scale->set_max(2.0);
	scale->set_step(0.0001);
	scale->set_custom_arrow_step(0.05);
	_add_field(quality_card, TTR("3D resolution scale"), scale);
	scale->set_tooltip_text(TTR("1.0 uses the viewport resolution. Lower values render fewer pixels."));
	msaa = memnew(OptionButton);
	msaa->set_name("MSAA3D");
	msaa->add_item(TTR("Disabled"));
	msaa->add_item(String::utf8("2×"));
	msaa->add_item(String::utf8("4×"));
	msaa->add_item(String::utf8("8×"));
	_add_field(quality_card, TTR("3D multisample anti-aliasing (MSAA)"), msaa);
	msaa->set_tooltip_text(TTR("Higher levels can smooth geometry edges at the cost of GPU time and memory."));
	add_note(quality_card, TTR("Lower resolution scale can improve performance. Higher MSAA smooths geometry edges."));

	VBoxContainer *lighting_page = section_page("CageLighting");
	VBoxContainer *lighting = add_graphics_card(lighting_page, TTR("Lighting"));
	add_note(lighting, TTR("Sharper directional shadows use more video memory. Choose a budget for sunlight and other directional lights."));
	shadow_size = memnew(SpinBox);
	shadow_size->set_name("CageDirectionalAtlas");
	shadow_size->set_min(256);
	shadow_size->set_max(16384);
	shadow_size->set_step(1);
	shadow_size->set_custom_arrow_step(256);
	shadow_size->set_suffix("px");
	_add_field(lighting, TTR("Directional shadow atlas"), shadow_size);
	shadow_size->connect(SNAME("value_changed"), callable_mp(this, &GameGraphicsPane::_shadow_size_changed));
	add_note(lighting, TTR("This is a project setting. For sky, ambient light, fog and reflections, use Environment."));
	VBoxContainer *advanced_page = section_page("CageAdvanced");
	VBoxContainer *more_card = add_graphics_card(advanced_page, TTR("More Settings"));
	HFlowContainer *links = memnew(HFlowContainer);
	links->set_alignment(FlowContainer::ALIGNMENT_BEGIN);
	more_card->add_child(links);
	advanced_rendering = memnew(Button);
	advanced_rendering->set_name("AdvancedRendering");
	advanced_rendering->set_text(TTR("All Rendering Settings..."));
	advanced_rendering->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_advanced).bind(false));
	links->add_child(advanced_rendering);
	advanced_display = memnew(Button);
	advanced_display->set_name("AdvancedDisplay");
	advanced_display->set_text(TTR("Display and Window Settings..."));
	advanced_display->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_advanced).bind(true));
	links->add_child(advanced_display);
	add_note(more_card, TTR("Search the full settings without leaving this dialog."));

	if (ClassDB::class_exists(SNAME("CageReflectionPlane3D")) && ProjectSettings::get_singleton()->has_setting(CAGE_PLANAR_MODE_KEY)) {
		VBoxContainer *reflection_card = add_graphics_card(advanced_page, TTR("CAGE planar reflections"));
		planar_mode = memnew(OptionButton);
		planar_mode->set_name("CagePlanarMode");
		planar_mode->add_item(TTR("Disabled"), 0);
		planar_mode->add_item(TTR("Screen space"), 1);
		planar_mode->add_item(TTR("Auto hybrid"), 2);
		planar_mode->set_fit_to_longest_item(false);
		planar_mode->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
		planar_mode->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_planar_mode_chosen));
		_add_field(reflection_card, TTR("Project default"), planar_mode);
		add_note(reflection_card, TTR("Applies only to CageReflectionPlane3D nodes using the project default. Auto uses Vulkan RT for screen-space misses when supported; otherwise it stays screen-space. Does not enable global path tracing."));
	}
	if (ClassDB::class_exists(SNAME("CagePathTracer3D")) && ProjectSettings::get_singleton()->has_setting(CAGE_PATH_VIEW_KEY)) {
		VBoxContainer *path_card = add_graphics_card(advanced_page, TTR("Progressive path rendering"));
		path_view = memnew(CheckButton);
		path_view->set_name("CagePathView");
		path_view->set_text(TTR("Allow progressive path rendering"));
		path_view->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
		path_view->connect(SNAME("toggled"), callable_mp(this, &GameGraphicsPane::_path_view_toggled));
		path_card->add_child(path_view);
		add_note(path_card, TTR("Choose Scene rendering on the root of a 3D scene. Existing CagePathTracer3D nodes remain supported. Unsupported devices keep raster rendering; CPU tracing never starts automatically."));
	}
	VBoxContainer *feature_card = add_graphics_card(advanced_page, TTR("Experimental CAGE features"));
	add_note(feature_card, TTR("For screen-space reflections, open Environment and select a WorldEnvironment. For a local hybrid reflection, add a CageReflectionPlane3D node. This is not a switch for the whole game."));
	auto add_feature = [&](const String &p_name, const String &p_explanation, const String &p_class, const char *p_control_name) {
		Label *heading = add_note(feature_card, p_name);
		heading->set_theme_type_variation("HeaderSmall");
		if (!ClassDB::class_exists(p_class)) {
			add_note(feature_card, TTR("This module is not included in this editor build."));
			return;
		}
		add_note(feature_card, p_explanation);
		Button *docs = memnew(Button);
		docs->set_name(p_control_name);
		docs->set_text(TTR("Open class reference") + ": " + p_class);
		docs->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
		docs->set_tooltip_text(docs->get_text());
		docs->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_open_feature_docs).bind(p_class));
		feature_card->add_child(docs);
	};
	add_feature(TTR("Ray and path preview"), TTR("Capture selected static meshes from a script. CPU renders a bounded offline path preview. GPU uses a compatible Vulkan ray-tracing pipeline. Neither replaces the game renderer."), "BrutoRTPreview", "CageTracingReference");
	add_feature(TTR("Local deformation"), TTR("Add a deformable node, assign its node-and-beam asset, and enable it. It is not a replacement for the rigid-body physics server."), "BrutoDeformable3D", "CagePhysicsReference");

#ifndef _3D_DISABLED
	if (ClassDB::class_exists(SNAME("CageTraceService"))) {
		VBoxContainer *capture_card = add_graphics_card(advanced_page, TTR("One-shot path capture"));
		add_note(capture_card, TTR("Select one Camera3D and one or more static mesh nodes of the edited scene. Capture renders a 96 x 64 image on request; it does not change the game renderer."));
		trace_backend = memnew(OptionButton);
		trace_backend->set_name("CageTraceBackend");
		trace_backend->add_item(TTR("Auto: GPU if supported, otherwise CPU"));
		trace_backend->add_item(TTR("CPU"));
		trace_backend->add_item(TTR("Vulkan GPU"));
		trace_backend->set_fit_to_longest_item(false);
		trace_backend->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
		_add_field(capture_card, TTR("Snapshot backend"), trace_backend);

		Button *take = memnew(Button);
		take->set_name("CageTraceCapture");
		take->set_text(TTR("Capture selected scene meshes"));
		take->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
		take->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_capture_trace));
		capture_card->add_child(take);
		trace_status = add_note(capture_card, TTR("No capture yet."));
		trace_status->set_name("CageTraceStatus");
		trace_image = memnew(TextureRect);
		trace_image->set_name("CageTraceImage");
		trace_image->set_expand_mode(TextureRect::EXPAND_IGNORE_SIZE);
		trace_image->set_stretch_mode(TextureRect::STRETCH_KEEP_ASPECT_CENTERED);
		trace_image->set_texture_filter(CanvasItem::TEXTURE_FILTER_NEAREST);
		trace_image->set_custom_minimum_size(Size2(0, 112 * EDSCALE));
		trace_image->hide();
		capture_card->add_child(trace_image);
		trace_save = memnew(Button);
		trace_save->set_name("CageTraceSave");
		trace_save->set_text(TTR("Save preview as PNG..."));
		trace_save->set_disabled(true);
		trace_save->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_open_trace_save));
		capture_card->add_child(trace_save);
		trace_save_dialog = memnew(EditorFileDialog);
		trace_save_dialog->set_access(FileDialog::ACCESS_RESOURCES);
		trace_save_dialog->set_file_mode(FileDialog::FILE_MODE_SAVE_FILE);
		trace_save_dialog->add_filter("*.png", TTR("PNG image"));
		trace_save_dialog->connect(SNAME("file_selected"), callable_mp(this, &GameGraphicsPane::_save_trace));
		add_child(trace_save_dialog);
	}
#endif

	environment_scroll = memnew(ScrollContainer);
	environment_scroll->set_name(TTRC("Scene Environment"));
	environment_scroll->set_horizontal_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
	environment_scroll->set_follow_focus(true);
	pages->add_child(environment_scroll);
	pages->move_child(environment_scroll, 1);
	VBoxContainer *env = memnew(VBoxContainer);
	env->set_h_size_flags(SIZE_EXPAND_FILL);
	env->set_v_size_flags(SIZE_EXPAND_FILL);
	environment_scroll->add_child(env);
	BoxContainer *selection = _add_responsive_row(env);

	world_picker = memnew(OptionButton);
	world_picker->set_name("WorldEnvironmentPicker");
	world_picker->set_fit_to_longest_item(false);
	world_picker->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
	world_picker->set_accessibility_name(TTR("WorldEnvironment in this scene"));
	world_picker->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_world_chosen));
	world_picker->set_h_size_flags(SIZE_EXPAND_FILL);
	selection->add_child(world_picker);
	kind_picker = memnew(OptionButton);
	kind_picker->set_name("EnvironmentKind");
	kind_picker->set_accessibility_name(TTR("Resource to inspect"));
	kind_picker->add_item(TTR("Environment: reflections, fog and lighting"));
	kind_picker->add_item(TTR("Camera attributes: exposure and depth of field"));
	kind_picker->add_item(TTR("Compositor: custom effects"));
	kind_picker->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_kind_chosen));
	kind_picker->set_fit_to_longest_item(false);
	kind_picker->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
	kind_picker->set_h_size_flags(SIZE_EXPAND_FILL);
	kind_picker->set_tooltip_text(kind_picker->get_item_text(0));
	selection->add_child(kind_picker);
	target = add_note(env, String());
	target->set_name("EnvironmentTarget");
	BoxContainer *actions = _add_responsive_row(env);
	edit_target = memnew(Button);
	edit_target->set_name("EditEnvironment");
	edit_target->set_text(TTR("Edit Selected Resource"));
	edit_target->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_open_target));
	edit_target->set_h_size_flags(SIZE_EXPAND_FILL);
	actions->add_child(edit_target);
	save_external = memnew(Button);
	save_external->set_name("SaveExternalEnvironment");
	save_external->set_text(TTR("Save External Resource"));
	save_external->connect(SNAME("pressed"), callable_mp(this, &GameGraphicsPane::_save_external));
	save_external->set_h_size_flags(SIZE_EXPAND_FILL);
	actions->add_child(save_external);
	ssr_quick = memnew(CheckButton);
	ssr_quick->set_name("SSRQuick");
	ssr_quick->set_text(TTR("Screen-space reflections (SSR)"));
	ssr_quick->connect(SNAME("toggled"), callable_mp(this, &GameGraphicsPane::_ssr_toggled));
	env->add_child(ssr_quick);
	// On small displays a single focus-following scrollbar serves the whole page.
	ssr_status = memnew(Label);
	ssr_status->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
	env->add_child(ssr_status);
	ssr_status->set_name("SSRSupport");
	env_filter = memnew(LineEdit);
	env_filter->set_name("EnvironmentFilter");
	env_filter->set_placeholder(TTR("Filter environment properties (e.g. SSR or fog)"));
	env_filter->set_accessibility_name(TTR("Filter environment properties"));
	env_filter->set_virtual_keyboard_show_on_focus(false);
	env_filter->set_clear_button_enabled(true);
	env->add_child(env_filter);
	inspector = memnew(EditorInspector);
	inspector->set_name("EnvironmentInspector");
	inspector->connect(SNAME("property_edited"), callable_mp(this, &GameGraphicsPane::_sync_target).unbind(1));
	inspector->set_use_doc_hints(true);
	inspector->set_hide_script(true);
	inspector->set_hide_metadata(true);
	inspector->set_use_filter(true);
	inspector->register_text_enter(env_filter);
	inspector->set_vertical_scroll_mode(ScrollContainer::SCROLL_MODE_AUTO);
	inspector->set_v_size_flags(SIZE_EXPAND_FILL);
	env->add_child(inspector);
	renderer->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_renderer_chosen));
	msaa->connect(SNAME("item_selected"), callable_mp(this, &GameGraphicsPane::_msaa_chosen));
	scale->connect(SNAME("value_changed"), callable_mp(this, &GameGraphicsPane::_scale_changed));
	ProjectSettings::get_singleton()->connect(SNAME("settings_changed"), callable_mp(this, &GameGraphicsPane::_sync_quick));
}

void GameGraphicsPane::_choose_section(int p_section) {
	ERR_FAIL_INDEX(p_section,5);
	pages->set_current_tab(SECTION_TO_PAGE[p_section]);
	for (int i = 0; i < 5; i++) {
		section_buttons[i]->set_pressed_no_signal(i == p_section);
	}
	section_picker->select(p_section);
	if (p_section == 3) { _populate_worlds(); _sync_target(); }
}

void GameGraphicsPane::_sync_layout() {
	if (!section_rail || !get_window()) { return; }
	const bool compact = get_size().x < 730 * EDSCALE || get_window()->get_size().x < 760 * EDSCALE;
	section_picker->set_visible(compact);
	section_rail->set_visible(!compact);
	for (BoxContainer *row : responsive_rows) {
		if (row->is_vertical() != compact) {
			row->set_vertical(compact);
		}
	}
	// One outer scrollbar bounds the dialog in both layouts. Disabling the
	// outer scroll on wide displays would propagate the inspector's height.
	environment_scroll->set_vertical_scroll_mode(ScrollContainer::SCROLL_MODE_AUTO);
	inspector->set_vertical_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
}

void GameGraphicsPane::_shadow_size_changed(double p_size) {
	_change_project(SHADOW_SIZE_KEY, int(p_size));
}

void GameGraphicsPane::_advanced(bool p_display) {
	graphics_return_focus = p_display ? advanced_display : advanced_rendering;
	host->show_advanced_graphics_scope(p_display ? "display/" : "rendering/", p_display ? "display/window" : "rendering/renderer");
}

void GameGraphicsPane::_change_project(const StringName &p_key, const Variant &p_value) {
	ProjectSettings *ps = ProjectSettings::get_singleton();
	Variant previous = ps->get_setting(p_key);
	if (previous == p_value) {
		return;
	}
	EditorUndoRedoManager *undo = EditorUndoRedoManager::get_singleton();
	undo->create_action(vformat(TTR("Set %s"), p_key), UndoRedo::MERGE_DISABLE, ps, false, false);
	undo->add_do_property(ps, p_key, p_value);
	undo->add_undo_property(ps, p_key, previous);
	undo->add_do_method(host, "queue_save");
	undo->add_undo_method(host, "queue_save");
	undo->commit_action();
	_sync_quick();
}

void GameGraphicsPane::_renderer_chosen(int p_index) {
	_change_project(RENDERER_KEY, renderer->get_item_metadata(p_index));
}
void GameGraphicsPane::_msaa_chosen(int p_index) {
	_change_project(MSAA_KEY, p_index);
}
void GameGraphicsPane::_quality_preset_chosen(int p_index) {
	if (p_index < 1 || p_index > int(sizeof(CAGE_QUALITY_PRESETS) / sizeof(CAGE_QUALITY_PRESETS[0]))) {
		return;
	}
	const CageQualityPreset &choice = CAGE_QUALITY_PRESETS[p_index - 1];
	ProjectSettings *ps = ProjectSettings::get_singleton();
	const Variant previous_scale = ps->get_setting(SCALE_KEY);
	const Variant previous_msaa = ps->get_setting(MSAA_KEY);
	if (Math::is_equal_approx(double(previous_scale), choice.scale) && int(previous_msaa) == choice.msaa) {
		return;
	}
	EditorUndoRedoManager *undo = EditorUndoRedoManager::get_singleton();
	undo->create_action(TTR("Apply graphics quality preset"), UndoRedo::MERGE_DISABLE, ps, false, false);
	undo->add_do_property(ps, SCALE_KEY, choice.scale);
	undo->add_undo_property(ps, SCALE_KEY, previous_scale);
	undo->add_do_property(ps, MSAA_KEY, choice.msaa);
	undo->add_undo_property(ps, MSAA_KEY, previous_msaa);
	undo->add_do_method(host, "queue_save");
	undo->add_undo_method(host, "queue_save");
	undo->commit_action();
	_sync_quick();
}

void GameGraphicsPane::_planar_mode_chosen(int p_index) {
	if (!planar_mode || p_index < 0 || p_index >= planar_mode->get_item_count()) {
		return;
	}
	_change_project(CAGE_PLANAR_MODE_KEY, planar_mode->get_item_id(p_index));
}
void GameGraphicsPane::_path_view_toggled(bool p_enabled) {
	if (path_view) {
		_change_project(CAGE_PATH_VIEW_KEY, p_enabled);
	}
}
void GameGraphicsPane::_scale_changed(double p_value) {
	_change_project(SCALE_KEY, p_value);
}
void GameGraphicsPane::_studio_mode_changed(int i) {
	if (i>=0 && i<=2) {
		_change_project("rendering/cage/player/reflections_policy",-1);_change_project("rendering/cage/player/path_policy",-1);_change_project(STUDIO_KEY,i);
	}
}
void GameGraphicsPane::_studio_resolution_changed(int i) {
	if(i>=0 && i<studio_resolution->get_item_count()){_change_project("rendering/cage/player/quality",-1);_change_project(STUDIO_SIDE,studio_resolution->get_item_id(i));}
}
void GameGraphicsPane::_studio_menu_changed(bool on){_change_project("rendering/cage/player/enable_menu",on);}
void GameGraphicsPane::_studio_player_value(int index,int which){
	if(which==0||which==1){_change_project(which==0?"rendering/cage/player/reflections_policy":"rendering/cage/player/path_policy",CLAMP(index-1,-1,2));}
	if(which==2){_change_project("rendering/cage/player/quality",CLAMP(index-1,-1,3));}
	if(which==3){const double budgets[]={8.3,16.7,33.3};_change_project("rendering/cage/player/frame_budget_ms",budgets[CLAMP(index,0,2)]);}
}
void GameGraphicsPane::_studio_badge_changed(bool on) { _change_project(STUDIO_BADGE,on); }
void GameGraphicsPane::_studio_sync() {
	if (!studio_mode || !is_visible_in_tree()) {return;}
	ProjectSettings *ps=ProjectSettings::get_singleton();
	const bool present=ps->has_setting(STUDIO_KEY);
	studio_mode->set_disabled(!present);
	int requested=int(ps->get_setting(STUDIO_KEY,0));studio_mode->select(CLAMP(requested,0,2));
	studio_menu->set_pressed_no_signal(bool(ps->get_setting("rendering/cage/player/enable_menu",false)));
	int rtp=int(ps->get_setting("rendering/cage/player/reflections_policy",-1)),ptp=int(ps->get_setting("rendering/cage/player/path_policy",-1));
	studio_player_rt->select(CLAMP(rtp+1,0,3));studio_player_pt->select(CLAMP(ptp+1,0,3));studio_tier->select(CLAMP(int(ps->get_setting("rendering/cage/player/quality",-1))+1,0,4));
	double ms=ps->get_setting("rendering/cage/player/frame_budget_ms",16.7);studio_budget->select(ms<12?0:(ms<25?1:2));
	if(rtp>=0||ptp>=0){int r=rtp<0?(requested>0?2:0):rtp,p=ptp<0?(requested==2?2:0):ptp;requested=p>0?2:(r>0?1:0);}
	studio_badge->set_pressed_no_signal(bool(ps->get_setting(STUDIO_BADGE,true)));
	const int side=int(ps->get_setting(STUDIO_SIDE,0));
	int ix=studio_resolution->get_item_index(side);studio_resolution->select(ix);
	Ref<RefCounted> service; if (ClassDB::class_exists("CageTraceService")) { service=Object::cast_to<RefCounted>(ClassDB::instantiate(SNAME("CageTraceService"))); }
	Dictionary caps=service.is_valid()?Dictionary(service->call("capabilities")):Dictionary();
	RenderingServer *rs=RenderingServer::get_singleton();
	const bool fwd=rs && rs->get_current_rendering_method()=="forward_plus" && rs->get_current_rendering_driver_name()=="vulkan";
	String summary;
	if(!present){summary=studio_text("This build does not include CAGE rendering.","В этой сборке нет модулей рендера CAGE.");}
	else if(!requested){summary=studio_text("Standard raster. Choose Mirrors or Global above to opt this project in.","Работает обычный рендер. Чтобы включить эффект в игре, выберите «Только зеркала» или «Глобальная трассировка путей».");}
	else if(!fwd){summary=studio_text("Live RT requires Forward+ / Vulkan. Change Renderer below and restart. Without it, the game keeps raster.","Для трассировки в игре нужен Forward+ / Vulkan. Выберите его в разделе «Рендерер» ниже и перезапустите редактор. Без него останется растр.");}
	else if(!bool(caps.get("gpu_path_tracing",false))){summary= vformat(studio_text("GPU: %s. %s. The game keeps raster; named mirrors can use reflection probes, not RT. CPU capture is in Advanced.","GPU: %s. %s. Игра останется на растре; для зеркал доступны пробы отражений, это не RT. CPU-снимок есть в «Дополнительно»."),rs->get_video_adapter_name(),bool(caps.get("software_cpu_adapter",false))?studio_text("Software adapter","Программный адаптер"):studio_text("Driver does not expose a compatible RT pipeline","Драйвер не предоставляет совместимый Vulkan RT"));}
	else {summary=vformat(studio_text("Vulkan RT supported: %s. Launch your scene to see the actual mode.","Vulkan RT доступен: %s. Запустите сцену для проверки фактического режима."),rs->get_video_adapter_name());}
	studio_status->set_text(summary);
	Node *root=EditorNode::get_singleton()->get_edited_scene();
	Array sel=EditorNode::get_singleton()->get_editor_selection()->get_selected_nodes();
	Node *selected=sel.size()==1?Object::cast_to<Node>(sel[0]):nullptr;
	bool has_selected=selected && root && (selected==root||root->is_ancestor_of(selected));
	bool local=has_selected && (selected==root || selected->get_owner()==root);
	studio_cager->set_disabled(!local || selected->get_script().get_type()!=Variant::NIL);
#ifndef _3D_DISABLED
	auto *mesh=local?Object::cast_to<MeshInstance3D>(selected):nullptr;
	studio_body->set_disabled(!root || !Object::cast_to<Node3D>(root));
	studio_mark->set_disabled(!mesh);bool mirror=false;
	if(mesh){String name=String(mesh->get_name()).to_lower();mirror=mesh->has_meta("cage_mirror")?bool(mesh->get_meta("cage_mirror")):(name=="mirror"||name.begins_with("mirror_")||name.begins_with("mirror.")||(name.begins_with("mirror")&&name.trim_prefix("mirror").is_valid_int())||mesh->is_in_group("cage_path_mirror"));}
	studio_body->set_text(mesh ? studio_text("Make deformable copy","Сделать деформируемую копию") : studio_text("Add deformable body","Добавить деформируемое тело"));
	studio_mark->set_text(mirror ? studio_text("Remove Mirror mark","Снять метку зеркала") :studio_text("Mark selected mesh as Mirror","Сделать выбранный меш зеркалом"));
	String line;
	if(!root){line=studio_text("Open a 3D scene with a Camera3D. No scene objects or groups need to be registered.","Откройте 3D-сцену с Camera3D. Регистрировать объекты и группы вручную не нужно.");}
	else if(requested==1){line=studio_text("Name a surface Mirror or select it and use the button below. Other visible and off-screen meshes are found automatically. No groups or target lists.","Назовите поверхность Mirror или выберите её и нажмите кнопку ниже. Объекты для отражений, включая находящиеся за кадром, движок найдёт сам.");}
	else if(requested==2){line=studio_text("Applies to the main game camera and supported meshes throughout the scene. The rest keep raster materials. F6 runs this scene.","Применяется к основной камере и поддерживаемым мешам всей сцены. Остальные сохраняют растровый материал. F6 запускает текущую сцену.");}
	else{line=studio_text("Mirrors changes reflective surfaces only. Global lights the scene. Neither requires extra nodes.","«Только зеркала» меняет отражающие поверхности. Глобальный режим рассчитывает освещение сцены. Дополнительные узлы не нужны.");}
	studio_scene->set_text(line);
#endif
}
void GameGraphicsPane::_studio_action(int action) {
	EditorNode *ed=EditorNode::get_singleton();Node *root=ed->get_edited_scene();Array selected=ed->get_editor_selection()->get_selected_nodes();
	Node *n=selected.size()==1?Object::cast_to<Node>(selected[0]):nullptr;
	if(action==1 || action==4) {
		Node *plugin=get_tree()->get_first_node_in_group(action==1?StringName("_cage_physics_tool"):StringName("_cage_native_tool"));
		if(!plugin){studio_message->set_text(studio_text("Tool not included in this editor build.","Инструмент отсутствует в этой сборке."));studio_message->show();return;}
		host->hide();plugin->emit_signal("cage_open");return;
	}
	if(!root){return;}
	const bool local=n && (n==root || (root->is_ancestor_of(n) && n->get_owner()==root));
	if(action==3 && local && n->get_script().get_type()==Variant::NIL){
		host->hide();SceneTreeDock::get_singleton()->attach_script_to_selected(false);
		auto *dialog=SceneTreeDock::get_singleton()->get_script_create_dialog();
		if(dialog && dialog->is_visible()){dialog->select_cager_format();}return;
	}
#ifndef _3D_DISABLED
	EditorUndoRedoManager *undo=EditorUndoRedoManager::get_singleton();
	if(action==5 && Object::cast_to<Node3D>(root)){
		Node3D *water=Object::cast_to<Node3D>(ClassDB::instantiate("CageWaterSurface3D")); if(!water){return;}
		water->set_name("Water");Node *parent=local&&Object::cast_to<Node3D>(n)?n:root;
		undo->create_action(studio_text("Add reflective water","Добавить отражающую воду"),UndoRedo::MERGE_DISABLE,root);
		undo->add_do_method(parent,"add_child",water,true);undo->add_do_method(water,"set_owner",root);undo->add_do_reference(water);undo->add_undo_method(parent,"remove_child",water);undo->commit_action();
		studio_message->set_text(studio_text("Water was added. Resize it in the Inspector, then choose Mirrors or Global to enable traced reflections.","Вода добавлена. Настройте размер в инспекторе и выберите режим зеркал или глобальной трассировки для лучевых отражений."));studio_message->show();return;
	}
	if(action==0 && local && Object::cast_to<MeshInstance3D>(n)){
		bool had=n->has_meta("cage_mirror");Variant old=n->get_meta("cage_mirror",false);
		undo->create_action(studio_text("Toggle Mirror surface","Изменить метку зеркала"),UndoRedo::MERGE_DISABLE,root);
		String name=String(n->get_name()).to_lower();bool active_mirror=had?bool(old):(name=="mirror"||name.begins_with("mirror_")||name.begins_with("mirror.")||(name.begins_with("mirror")&&name.trim_prefix("mirror").is_valid_int())||n->is_in_group("cage_path_mirror"));
		undo->add_do_method(n,"set_meta","cage_mirror",!active_mirror);
		if(had){undo->add_undo_method(n,"set_meta","cage_mirror",old);}else{undo->add_undo_method(n,"remove_meta","cage_mirror");}
		undo->commit_action();_studio_sync();return;
	}
	if(action==2 && Object::cast_to<Node3D>(root)){
		Node3D *body=Object::cast_to<Node3D>(ClassDB::instantiate("CageLatticeBody3D"));if(!body){return;}
		body->set_name("DeformableBody");body->set_position(Vector3(0,2,0));
		MeshInstance3D *source=local?Object::cast_to<MeshInstance3D>(n):nullptr;MeshInstance3D *skin=nullptr;
		if(source) {
			Ref<Mesh> original=source->get_mesh();bool valid=original.is_valid() && source->get_skin().is_null() && original->get_blend_shape_count()==0 && original->get_surface_count()>0 && original->get_surface_count()<=8;
			int vertices=0;
			for(int i=0;valid && i<original->get_surface_count();++i) {
				int64_t fmt=original->surface_get_format(i);
				valid=original->surface_get_primitive_type(i)==Mesh::PRIMITIVE_TRIANGLES && !(fmt & (Mesh::ARRAY_FORMAT_BONES|Mesh::ARRAY_FORMAT_WEIGHTS|Mesh::ARRAY_FORMAT_CUSTOM0|Mesh::ARRAY_FORMAT_CUSTOM1|Mesh::ARRAY_FORMAT_CUSTOM2|Mesh::ARRAY_FORMAT_CUSTOM3));
				vertices+=original->surface_get_array_len(i);valid=valid && original->surface_get_array_index_len(i)<=49152;
			}
			if(!valid || vertices<3 || vertices>8192) {
				memdelete(body);studio_message->set_text(studio_text("Select a static triangle mesh: 1–8 surfaces, up to 8192 vertices, no skin or morphs. Your original was not changed.","Нужен статический треугольный меш: 1–8 поверхностей, до 8192 вершин, без скелета и морфов. Оригинал не изменён."));studio_message->show();return;
			}
			skin=Object::cast_to<MeshInstance3D>(ClassDB::instantiate("CageLatticeSkin3D"));
			if(!skin){memdelete(body);return;}
			skin->set_name("DeformableSkin");
			Node3D *parent=Object::cast_to<Node3D>(root);
			Transform3D src=parent->get_global_transform().affine_inverse()*source->get_global_transform();
			const AABB bounds=original->get_aabb();
			const Vector3 scl=src.basis.get_scale().abs();const Vector3 sz=(bounds.size*scl).max(Vector3(.08,.08,.08));
			Transform3D frame(src.basis.orthonormalized(),src.xform(bounds.get_center()));
			const Vector3 sidestep=frame.basis.get_column(0)*(sz.x+.25);
			body->set_transform(Transform3D(frame.basis,frame.origin+sidestep));body->set("body_size",sz);
			body->set("builtin_skin_visible",false);skin->set("source_mesh",original);skin->set_transform(frame.affine_inverse()*src);
			skin->set_material_override(source->get_material_override());
			for(int si=0;si<original->get_surface_count();++si) {skin->set_surface_override_material(si,source->get_surface_override_material(si));}
			body->add_child(skin,true);
		}
		undo->create_action(studio_text("Add deformable body","Добавить деформируемое тело"),UndoRedo::MERGE_DISABLE,root);
		undo->add_do_method(root,"add_child",body,true);undo->add_do_method(body,"set_owner",root);
		if(skin) {undo->add_do_method(skin,"set_owner",root);}
		undo->add_do_reference(body);undo->add_undo_method(root,"remove_child",body);undo->commit_action();
		ed->get_editor_selection()->clear();ed->get_editor_selection()->add_node(body);host->hide();return;
	}
#endif
}
#ifdef MODULE_CAGE_RT_PREVIEW_ENABLED
void GameGraphicsPane::_provider_sync(){
	if(!provider_mode) return;
	const String os=CageRenderBridge::platform_suffix(),path=CageRenderBridge::get_library(os),hash=CageRenderBridge::get_hash(os);
	bool external=bool(GLOBAL_GET("rendering/cage/providers/enabled"));
	const int mode=GLOBAL_GET("rendering/scaling_3d/mode");
	provider_mode->select(external?3:CLAMP(mode,0,2));
	provider_status->set_text(external?(path.get_file()+" · "+(CageRenderBridge::has_local_trust(path,hash)?studio_text("trusted here","доверен здесь"):studio_text("not trusted on this machine; using FSR2","здесь не доверен; используется FSR2"))):
		studio_text("FSR 2 and native adapters use Forward+. Render scale is unchanged. Vendor SDKs require a matching adapter.","FSR 2 и нативные адаптеры используют Forward+. Масштаб не меняется. Для SDK производителя нужен совместимый адаптер."));
}
void GameGraphicsPane::_provider_choose(int i) {
	if(i==3){_provider_sync();provider_picker->popup_file_dialog();return;}
	if(i<0||i>2)return;
	_change_project("rendering/cage/providers/enabled",false);_change_project("rendering/scaling_3d/mode",i);_provider_sync();
}
void GameGraphicsPane::_provider_selected(const String &file){
	provider_selected=ProjectSettings::get_singleton()->localize_path(file);provider_sha="";
	if (!CageRenderBridge::valid_path(provider_selected,CageRenderBridge::platform_suffix())) return;
	provider_sha=FileAccess::get_sha256(file); if(provider_sha.length()!=64)return;
	provider_confirm->set_text(studio_text("This library runs native code with the game's permissions. Trust only a library you built or verified. The editor will not load it here.","Эта библиотека выполняет нативный код с правами игры. Доверяйте только проверенной или собранной вами библиотеке. Редактор не загрузит её сейчас.")+"\n\n"+provider_selected.get_file()+"\nSHA-256: "+provider_sha.substr(0,32)+"\n                "+provider_sha.substr(32));
	provider_confirm->popup_centered();
}
void GameGraphicsPane::_provider_confirm(){
	if(!CageRenderBridge::trust_for_editor(provider_selected,provider_sha))return;
	const String os=CageRenderBridge::platform_suffix();
	_change_project("rendering/cage/providers/library_"+os,provider_selected);
	_change_project("rendering/cage/providers/sha256_"+os,provider_sha);
	_change_project("rendering/scaling_3d/mode",2);_change_project("rendering/cage/providers/enabled",true);_provider_sync();
}
#endif
void GameGraphicsPane::_scene_profile_changed(int i) {
	if (i >= 0 && i < 6) _change_project("rendering/cage/optimization/profile", i-1);
}
void GameGraphicsPane::_sync_quick() {
#ifdef MODULE_CAGE_RT_PREVIEW_ENABLED
	_provider_sync();
#endif
	if (scene_profile) scene_profile->select(CLAMP(int(GLOBAL_GET("rendering/cage/optimization/profile"))+1, 0, 5));
	if (!is_visible_in_tree()) {
		return;
	}
	ProjectSettings *ps = ProjectSettings::get_singleton();
	_studio_sync();
	int renderer_index = -1;
	for (int i = 0; i < renderer->get_item_count(); i++) {
		if (renderer->get_item_metadata(i) == ps->get_setting(RENDERER_KEY)) {
			renderer_index = i;
			break;
		}
	}
	renderer->select(renderer_index);
	if (planar_mode) {
		planar_mode->select(planar_mode->get_item_index(int(ps->get_setting(CAGE_PLANAR_MODE_KEY))));
	}
	if (path_view) {
		path_view->set_pressed_no_signal(bool(ps->get_setting(CAGE_PATH_VIEW_KEY)));
	}
	shadow_size->set_value_no_signal(ps->get_setting(SHADOW_SIZE_KEY));
	scale->set_value_no_signal(ps->get_setting(SCALE_KEY));
	int msaa_index = ps->get_setting(MSAA_KEY);
	msaa->select(msaa_index >= 0 && msaa_index < msaa->get_item_count() ? msaa_index : -1);
	int preset_index = 0;
	for (int i = 0; i < int(sizeof(CAGE_QUALITY_PRESETS) / sizeof(CAGE_QUALITY_PRESETS[0])); i++) {
		if (msaa_index == CAGE_QUALITY_PRESETS[i].msaa && Math::is_equal_approx(double(ps->get_setting(SCALE_KEY)), CAGE_QUALITY_PRESETS[i].scale)) {
			preset_index = i + 1;
			break;
		}
	}
	quality_preset->select(preset_index);
	RenderingServer *rs = RenderingServer::get_singleton();
	const String active_method = rs->get_current_rendering_method();
	const String configured_default = ps->get_setting(RENDERER_KEY);
	active->set_text(vformat(TTR("Running now: %s (%s)."), renderer_label(active_method), rs->get_current_rendering_driver_name()));
	// Overrides and command-line selection may intentionally differ from the default.
	renderer_pending->set_visible(!configured_default.is_empty() && active_method != configured_default);
	renderer_pending->set_text(TTR("The project default differs from the active renderer. Applying the new default requires restarting; platforms and launch overrides may still select another renderer."));
}

void GameGraphicsPane::_populate_worlds() {
	world_picker->clear();
	world_picker->add_item(TTR("Use editor selection"));
	int selected = 0;
#ifndef _3D_DISABLED
	Node *root = EditorNode::get_singleton()->get_edited_scene();
	List<Node *> pending;
	if (root) {
		pending.push_back(root);
	}
	while (!pending.is_empty()) {
		Node *node = pending.front()->get();
		pending.pop_front();
		if (Object::cast_to<WorldEnvironment>(node)) {
			int i = world_picker->get_item_count();
			const String full_path = String(root->get_path_to(node));
			// A PopupMenu sizes itself to its longest entry as well. Keep the node
			// name for identification, with the exact path available in both places.
			world_picker->add_item(vformat(TTR("WorldEnvironment: %s"), full_path.length() > 52 ? String::utf8("…/") + full_path.right(49) : full_path));
			world_picker->set_item_tooltip(i, full_path);
			world_picker->set_item_metadata(i, node->get_instance_id());
			if (node->get_instance_id() == explicit_world) {
				selected = i;
			}
		}
		for (int i = 0, count = node->get_child_count(false); i < count; i++) {
			pending.push_back(node->get_child(i, false));
		}
	}
#endif
	if (!selected) {
		explicit_world = ObjectID();
	}
	world_picker->select(selected);
	world_picker->set_tooltip_text(selected > 0 ? world_picker->get_item_tooltip(selected) : world_picker->get_item_text(0));
}

void GameGraphicsPane::_world_chosen(int p_index) {
	world_picker->set_tooltip_text(p_index > 0 ? world_picker->get_item_tooltip(p_index) : world_picker->get_item_text(0));
	explicit_world = p_index > 0 ? world_picker->get_item_metadata(p_index).operator ObjectID() : ObjectID();
	_sync_target();
}

void GameGraphicsPane::_kind_chosen(int p_index) {
	kind_picker->set_tooltip_text(kind_picker->get_item_text(p_index));
	env_filter->clear();
	_sync_target();
}

Ref<Resource> GameGraphicsPane::_candidate(String &r_label, ObjectID &r_owner) const {
	r_owner = ObjectID();
	EditorNode *ed = EditorNode::get_singleton();
#ifndef _3D_DISABLED
	Node *root = ed->get_edited_scene();
	if (root) {
		WorldEnvironment *world = nullptr;
		if (explicit_world.is_valid()) {
			world = ObjectDB::get_instance<WorldEnvironment>(explicit_world);
		} else {
			List<Node *> nodes = ed->get_editor_selection()->get_full_selected_node_list();
			if (nodes.size() == 1) {
				world = Object::cast_to<WorldEnvironment>(nodes.front()->get());
			}
		}
		if (world && (world == root || root->is_ancestor_of(world))) {
			r_owner = world->get_instance_id();
			r_label = vformat(TTR("Scene: %s | Node: %s"), root->get_scene_file_path().is_empty() ? TTR("Unsaved") : root->get_scene_file_path(), String(root->get_path_to(world)));
			switch (kind_picker->get_selected()) {
				case 1: return world->get_camera_attributes();
				case 2: return world->get_compositor();
				default: return world->get_environment();
			}
		}
	}
#endif
	if (!explicit_world.is_valid()) {
		EditorInspector *main_inspector = EditorInterface::get_singleton()->get_inspector();
		Resource *res = main_inspector ? Object::cast_to<Resource>(main_inspector->get_edited_object()) : nullptr;
		if (res && ((kind_picker->get_selected() == 0 && Object::cast_to<Environment>(res)) ||
						   (kind_picker->get_selected() == 1 && Object::cast_to<CameraAttributes>(res)) ||
						   (kind_picker->get_selected() == 2 && Object::cast_to<Compositor>(res)))) {
			r_label = TTR("Resource selected in the editor Inspector");
			return Ref<Resource>(res);
		}
	}
	r_label = TTR("Choose a WorldEnvironment above, or select a corresponding resource in the editor Inspector. Nothing is created automatically.");
	return Ref<Resource>();
}

void GameGraphicsPane::_sync_target() {
	if (!is_visible_in_tree() || !inspector) {
		return;
	}
	String description;
	ObjectID owner;
	Ref<Resource> candidate = _candidate(description, owner);
	if (candidate != bound || selected_owner != owner) {
		inspector->edit(nullptr);
		if (bound.is_valid()) {
			env_filter->clear();
		}
		bound.unref();
		selected_owner = ObjectID();
	}
	if (candidate.is_valid()) {
		String path = candidate->get_path();
		if (path.is_empty()) {
			path = TTR("Built-in, not saved");
		}
		description += "\n" + vformat(TTR("Resource: %s"), path);
		description += "\n" + TTR("Edits affect all users of this same resource. Save built-in resources with their scene.");
	} else if (owner.is_valid()) {
		description += "\n" + TTR("No resource assigned for this entry. Nothing will be created automatically.");
	}
	target->set_text(description);
	bool read_only = candidate.is_valid() && EditorNode::get_singleton()->is_resource_read_only(candidate);
	edit_target->set_disabled(candidate.is_null() || bound.is_valid() || read_only);
	edit_target->set_text(bound.is_valid() ? TTR("Editing Selected Resource") : TTR("Edit Selected Resource"));
	env_filter->set_editable(bound.is_valid());
	if (read_only) {
		target->set_text(description + "\n" + TTR("This resource is read-only here."));
	}
	Ref<Environment> selected_env = bound;
	bool supports_ssr = RenderingServer::get_singleton()->get_current_rendering_method() == "forward_plus";
	ssr_quick->set_visible(kind_picker->get_selected() == 0);
	ssr_quick->set_disabled(selected_env.is_null() || !supports_ssr || read_only);
	ssr_quick->set_pressed_no_signal(selected_env.is_valid() && selected_env->is_ssr_enabled());
	ssr_status->set_visible(kind_picker->get_selected() == 0);
	save_external->set_visible(bound.is_valid() && !bound->is_built_in() && !read_only);
	const String status = supports_ssr ?
			TTR("The active Forward+ renderer supports SSR on opaque viewports. Transparent viewports do not display SSR.") :
			TTR("Screen-space reflections (SSR) will not render with the active renderer. Forward+ is required.");
	ssr_status->set_text(status);
	ssr_status->set_tooltip_text(status);
	ssr_quick->set_tooltip_text(status);
}

void GameGraphicsPane::_open_feature_docs(const String &p_class) {
	if (!ClassDB::class_exists(p_class)) {
		return;
	}
	host->hide();
	ScriptEditor::get_singleton()->goto_help("class:" + p_class);
	EditorInterface::get_singleton()->set_main_screen_editor("Script");
}

void GameGraphicsPane::_capture_trace() {
#ifndef _3D_DISABLED
	if (!trace_backend || !trace_status) {
		return;
	}
	trace_result.unref();
	trace_save->set_disabled(true);
	trace_image->set_texture(Ref<Texture2D>());
	trace_image->hide();
	EditorNode *ed = EditorNode::get_singleton();
	Node *root = ed->get_edited_scene();
	Camera3D *camera = nullptr;
	TypedArray<MeshInstance3D> meshes;
	const TypedArray<Node> selected = ed->get_editor_selection()->get_selected_nodes();
	for (int i = 0; i < selected.size(); i++) {
		Node *node = Object::cast_to<Node>(selected[i]);
		if (!node || !root || (node != root && !root->is_ancestor_of(node))) {
			continue;
		}
		if (Camera3D *view = Object::cast_to<Camera3D>(node)) {
			if (camera) {
				trace_status->set_text(TTR("Select only one camera."));
				return;
			}
			camera = view;
		} else if (MeshInstance3D *mesh = Object::cast_to<MeshInstance3D>(node)) {
			meshes.push_back(mesh);
		}
	}
	if (!camera || meshes.is_empty() || meshes.size() > 256) {
		trace_status->set_text(TTR("Select one Camera3D and 1 to 256 static mesh nodes in the current scene."));
		return;
	}
	Ref<RefCounted> service(Object::cast_to<RefCounted>(ClassDB::instantiate(SNAME("CageTraceService"))));
	if (service.is_null()) {
		trace_status->set_text(TTR("The CAGE capture service is not available in this build."));
		return;
	}
	const int index = trace_backend->get_selected();
	const String backend = index == 1 ? "cpu" : index == 2 ? "gpu_path" : "path_auto";
	const Dictionary result = service->call(SNAME("capture"), camera, meshes, Variant(), Vector2i(96, 64), backend, false);
	if (!bool(result.get("captured", false))) {
		trace_status->set_text(vformat(TTR("Capture not available: %s"), result.get("reason", "unknown")));
		return;
	}
	trace_result = result.get("image", Variant());
	if (trace_result.is_null() || trace_result->is_empty()) {
		trace_status->set_text(TTR("The capture returned no image."));
		return;
	}
	trace_image->set_texture(ImageTexture::create_from_image(trace_result));
	trace_image->show();
	trace_save->set_disabled(false);
	const String effective = result.get("effective_backend", String());
	String display_backend = effective;
	if (effective == "cpu_offline_path_preview") {
		display_backend = index == 0 ? TTR("CPU (Auto fallback)") : TTR("CPU");
	} else if (effective == "gpu_vulkan_path_snapshot") {
		display_backend = TTR("Vulkan GPU");
	}
	trace_status->set_text(vformat(TTR("Captured using %s. Triangles: %s. Unsupported surfaces skipped: %s."), display_backend, result.get("triangles", 0), result.get("skipped_surfaces", 0)));
#endif
}

void GameGraphicsPane::_open_trace_save() {
	if (trace_save_dialog && trace_result.is_valid()) {
		trace_save_dialog->set_current_file("cage-path-preview.png");
		trace_save_dialog->popup_centered_ratio();
	}
}

void GameGraphicsPane::_save_trace(const String &p_path) {
	if (trace_result.is_null() || !p_path.begins_with("res://") || p_path.get_extension().to_lower() != "png") {
		return;
	}
	const Error err = trace_result->save_png(p_path);
	trace_status->set_text(err == OK ? vformat(TTR("Saved snapshot: %s"), p_path) : vformat(TTR("Could not save snapshot: %s"), error_names[err]));
}

void GameGraphicsPane::_open_target() {
	String description;
	ObjectID owner;
	Ref<Resource> candidate = _candidate(description, owner);
	if (candidate.is_null() || EditorNode::get_singleton()->is_resource_read_only(candidate)) {
		return;
	}
	bound = candidate;
	selected_owner = owner;
	inspector->edit(bound.ptr());
	_sync_target();
	env_filter->grab_focus();
}

void GameGraphicsPane::_ssr_toggled(bool p_enabled) {
	String description;
	ObjectID owner;
	Ref<Resource> candidate = _candidate(description, owner);
	Ref<Environment> env = bound;
	if (env.is_null() || candidate != bound || selected_owner != owner ||
			RenderingServer::get_singleton()->get_current_rendering_method() != "forward_plus" ||
			EditorNode::get_singleton()->is_resource_read_only(env) || env->is_ssr_enabled() == p_enabled) {
		_sync_target();
		return;
	}
	EditorUndoRedoManager *undo = EditorUndoRedoManager::get_singleton();
	undo->create_action(TTR("Set screen-space reflections"), UndoRedo::MERGE_DISABLE, env.ptr());
	undo->add_do_property(env.ptr(), "ssr_enabled", p_enabled);
	undo->add_undo_property(env.ptr(), "ssr_enabled", env->is_ssr_enabled());
	undo->commit_action();
	inspector->update_tree();
	_sync_target();
}

void GameGraphicsPane::_save_external() {
	_sync_target();
	if (bound.is_valid() && !bound->is_built_in() && !EditorNode::get_singleton()->is_resource_read_only(bound)) {
		EditorNode::get_singleton()->save_resource(bound);
	}
}

void GameGraphicsPane::refresh() {
	if (!inspector) {
		return;
	}
	if (is_visible_in_tree()) {
		_populate_worlds();
	}
	_sync_quick();
	_sync_target();
}

void GameGraphicsPane::_update_theme() {
	for (int i = 0; i < 5; i++) {
		Ref<Texture2D> icon = get_editor_theme_icon(SECTION_ICON[i]);
		section_buttons[i]->set_button_icon(icon);
		// Make persistent selection clearly different from hover and keyboard focus.
		const Color accent = get_theme_color(SNAME("accent_color"), EditorStringName(Editor));
		const Color text = get_theme_color(SNAME("font_color"), SNAME("Button"));
		const bool light_theme = text.get_luminance() < 0.35;
		const Color base = light_theme ? Color(0.90, 0.94, 1.0) : Color(0.15, 0.22, 0.32);
		Ref<StyleBoxFlat> old_pressed = section_buttons[i]->get_theme_stylebox(SNAME("pressed"));
		Ref<StyleBoxFlat> selected;
		if (old_pressed.is_valid()) {
			selected = old_pressed->duplicate();
		} else {
			selected.instantiate();
			selected->set_content_margin_all(7 * EDSCALE);
			selected->set_corner_radius_all(4 * EDSCALE);
		}
		selected->set_bg_color(base.lerp(accent, light_theme ? 0.13 : 0.24));
		selected->set_border_color(accent);
		selected->set_border_width_all(MAX(1, int(Math::round(1 * EDSCALE))));
		selected->set_border_width(SIDE_LEFT, MAX(2, int(Math::round(3 * EDSCALE))));
		section_buttons[i]->add_theme_style_override(SNAME("pressed"), selected);
		section_buttons[i]->add_theme_style_override(SNAME("hover_pressed"), selected);
		section_buttons[i]->add_theme_color_override(SNAME("font_pressed_color"), text);
		section_buttons[i]->add_theme_color_override(SNAME("font_hover_pressed_color"), text);
		section_picker->set_item_icon(i,icon);
	}
	advanced_rendering->set_button_icon(get_editor_theme_icon(SNAME("VisualShader")));
	advanced_display->set_button_icon(get_editor_theme_icon(SNAME("Window")));
	env_filter->set_right_icon(get_editor_theme_icon(SNAME("Search")));
	renderer_pending->add_theme_color_override(SceneStringName(font_color), get_theme_color(SNAME("warning_color"), EditorStringName(Editor)));
}

void GameGraphicsPane::focus_landing() {
	if (pages->get_current_tab() == 0) {
		studio_mode->grab_focus();
	} else if (pages->get_current_tab() == 2) {
		scale->get_line_edit()->grab_focus();
	} else if (pages->get_current_tab() == 3) {
		shadow_size->get_line_edit()->grab_focus();
	} else if (pages->get_current_tab() == 4) {
		advanced_rendering->grab_focus();
	} else if (env_filter->is_editable()) {
		env_filter->grab_focus();
	} else {
		world_picker->grab_focus();
	}
}

void GameGraphicsPane::focus_search() {
	if (pages->get_current_tab() != 1) {
		_advanced(false);
	} else if (env_filter->is_editable()) {
		env_filter->grab_focus();
		env_filter->select_all();
	} else {
		world_picker->grab_focus();
	}
}

void GameGraphicsPane::focus_from_advanced() {
	if (graphics_return_focus && graphics_return_focus->is_visible_in_tree()) {
		graphics_return_focus->grab_focus();
	} else {
		focus_landing();
	}
}

void GameGraphicsPane::_notification(int p_what) {
	if (p_what == NOTIFICATION_READY) {
		_update_theme();
		_sync_layout();
		EditorNode *ed = EditorNode::get_singleton();
		ed->get_editor_selection()->connect(SNAME("selection_changed"), callable_mp(this, &GameGraphicsPane::_sync_target));
		ed->get_editor_selection()->connect(SNAME("selection_changed"), callable_mp(this, &GameGraphicsPane::_studio_sync));
		ed->connect(SNAME("scene_changed"), callable_mp(this, &GameGraphicsPane::refresh));
		EditorUndoRedoManager::get_singleton()->connect(SNAME("version_changed"), callable_mp(this, &GameGraphicsPane::_sync_target));
		EditorUndoRedoManager::get_singleton()->connect(SNAME("version_changed"), callable_mp(this, &GameGraphicsPane::_sync_quick));
	} else if (p_what == NOTIFICATION_RESIZED && is_ready()) {
		_sync_layout();
	} else if (p_what == NOTIFICATION_THEME_CHANGED && is_ready()) {
		_update_theme();
	} else if (p_what == NOTIFICATION_VISIBILITY_CHANGED && is_ready()) {
		if (is_visible_in_tree()) {
			_sync_layout();
			refresh();
		} else {
			inspector->edit(nullptr);
			env_filter->clear();
			bound.unref();
			selected_owner = ObjectID();
		}
	}
}

GameGraphicsPane::~GameGraphicsPane() {}
