@tool
extends EditorPlugin
const Interface = preload("interface.gd")
const K = preload("kernel.gd")
const D = preload("document.gd")
const Exporter = preload("exporter.gd")
const Stage = preload("stage.gd")
const AuthorPanels = preload("author_panels.gd")
const MODES = ["Part", "Face", "Edge", "Vertex"]
const VIEWS = ["Studio", "Front", "Side", "Top", "Rear"]
const TEAL = Color("78e1d0")
var panel: VBoxContainer
var stage
var model_menu: OptionButton
var camera_menu: OptionButton
var parts: ItemList
var mode_menu: OptionButton
var finishes: OptionButton
var art_panels
var art_stamp = {}
var finish_keys = []
var label: Label
var status: Label
var feature: HBoxContainer
var amount: SpinBox
var axis: OptionButton
var axis_lock: CheckButton
var snap: CheckBox
var snap_amount: SpinBox
var precision: Array[LineEdit] = []
var transform_kind: OptionButton
var part_search: LineEdit
var part_count: Label
var render_bar: VBoxContainer
var tools_bar: VBoxContainer
var profile: OptionButton
var rail: VBoxContainer
var exposure: SpinBox
var yaw: SpinBox
var light_key: SpinBox
var rig_toggles = {}
var native_info: Label
var mode_buttons: Array[Button] = []
var focus_owned = false
var focus_requested = true
var shot_dialog: EditorFileDialog
var shot_context = {}
var shot_trace: CheckBox
var export_dialog: EditorFileDialog
var reference_dialog: EditorFileDialog
var reference_popup: PopupPanel
var reference_zoom: SpinBox
var reference_opacity: SpinBox
var recipe_dialog: EditorFileDialog
var active = ""
var mesh: ArrayMesh
var part = ""
var face = -1
var edge = []
var vertex = -1
var mode = "Part"
var last_root
var last_names = []
var stored_export = {}
var timer = 0.0


func _has_main_screen():
	return true


func _get_plugin_name():
	return "Forge"


func _get_plugin_icon():
	return EditorInterface.get_base_control().get_theme_icon("MeshInstance3D", "EditorIcons")


func _make_visible(value):
	if not is_instance_valid(panel):
		return
	panel.visible = value
	if value:
		refresh()
		call_deferred("_workspace_fit")
	else:
		_release_focus()


func _workspace_fit():
	if not panel.is_visible_in_tree():
		return
	if focus_requested and not EditorInterface.is_distraction_free_mode_enabled():
		EditorInterface.set_distraction_free_mode(true)
		focus_owned = true
	if not stage.manually_framed:
		stage.call_deferred("fit")


func _release_focus():
	if focus_owned:
		EditorInterface.set_distraction_free_mode(false)
		focus_owned = false


func toggle_focus():
	if EditorInterface.is_distraction_free_mode_enabled():
		EditorInterface.set_distraction_free_mode(false)
		focus_owned = false
		focus_requested = false
	else:
		focus_requested = true
		_workspace_fit()
	stage.call_deferred("fit")


func _enter_tree():
	var prefs = EditorInterface.get_editor_settings()
	if not prefs.has_setting("forge/preview/linked_drafts"):
		prefs.set_setting("forge/preview/linked_drafts", false)
		prefs.set_initial_value("forge/preview/linked_drafts", false, false)
	panel = VBoxContainer.new()
	panel.name = "CageForge"
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.hide()
	EditorInterface.get_editor_main_screen().add_child(panel)
	build()
	add_to_group("_cage_forge_workspace")
	scene_changed.connect(_scene)
	EditorInterface.get_editor_undo_redo().version_changed.connect(_version)
	refresh(true)


func _exit_tree():
	_release_focus()
	remove_from_group("_cage_forge_workspace")
	if scene_changed.is_connected(_scene):
		scene_changed.disconnect(_scene)
	var manager = EditorInterface.get_editor_undo_redo()
	if manager.version_changed.is_connected(_version):
		manager.version_changed.disconnect(_version)
	if is_instance_valid(panel):
		panel.free()


func _scene(_node):
	call_deferred("refresh", true)


func _version():
	call_deferred("refresh")


func _process(dt):
	if not is_instance_valid(panel) or not panel.visible:
		return
	timer += dt
	if timer > 0.33:
		timer = 0.0
		refresh()


func row(parent):
	var bar = HBoxContainer.new()
	parent.add_child(bar)
	return bar


func dropdown(bar, items, width, callback):
	var menu = OptionButton.new()
	menu.fit_to_longest_item = false
	menu.custom_minimum_size.x = width
	for item in items:
		menu.add_item(item)
	menu.item_selected.connect(callback)
	bar.add_child(menu)
	return menu


func button(bar, title, tip, callback, hot = false):
	var b = Button.new()
	b.text = title
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	if hot:
		b.add_theme_color_override("font_color", TEAL)
	b.pressed.connect(callback)
	bar.add_child(b)
	return b


func note(bar, title):
	var l = Label.new()
	l.text = title
	l.clip_text = true
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 12)
	bar.add_child(l)
	return l


func spacer(bar):
	var c = Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(c)


func file_dialog(type, filter, title, callback):
	var dialog = EditorFileDialog.new()
	dialog.access = EditorFileDialog.ACCESS_RESOURCES
	dialog.file_mode = type
	dialog.title = title
	dialog.add_filter(filter)
	panel.add_child(dialog)
	dialog.file_selected.connect(callback)
	return dialog


func title(parent, text, color = Color("e5edf6"), size = 14):
	var l = Label.new()
	l.text = text
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", size)
	parent.add_child(l)
	return l


func field(parent, value, min_, max_, step, width, tip):
	var f = SpinBox.new()
	f.min_value = min_
	f.max_value = max_
	f.step = step
	f.value = value
	f.custom_minimum_size.x = width
	f.tooltip_text = tip
	parent.add_child(f)
	return f


func segment(bar, caption, callback):
	var b = button(bar, caption, "", callback)
	b.toggle_mode = true
	return b


func build():
	var ui = Theme.new()
	ui.default_font_size = 15
	panel.theme = ui
	panel.add_theme_constant_override("separation", 6)
	var bar = row(panel)
	title(bar, "  FORGE   ", TEAL, 18)
	model_menu = dropdown(bar, [], 104, _choose)
	model_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_menu.tooltip_text = "Native mesh in this scene"
	mode_buttons.append(segment(bar, "Model", change_mode.bind("Model")))
	mode_buttons.append(segment(bar, "Render", change_mode.bind("Render")))
	button(bar, "Motion", "Animate a Forge model and create a native take.", open_motion, true)
	button(bar, "Docks", "Toggle FreeCager’s distraction-free mode.", toggle_focus)
	button(bar, "Sidebar", "Show or hide part library and tool settings.", toggle_rail)
	var main = row(panel)
	main.add_theme_constant_override("separation", 10)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var view = VBoxContainer.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_child(view)
	bar = row(view)
	camera_menu = dropdown(
		bar,
		VIEWS + ["Other side", "Free orbit"],
		126,
		func(i): choose_view((VIEWS + ["Other side"])[i])
	)
	camera_menu.tooltip_text = "Perspective or an orthographic view"
	camera_menu.set_item_disabled(camera_menu.item_count - 1, true)
	button(bar, "Fit all", "Frame the full model.", func(): stage.fit())
	button(bar, "Frame part", "Frame selection (F)", frame_part)
	spacer(bar)
	button(bar, "Reference", "Choose a project image for the viewport.", _reference)
	button(bar, "Overlay", "Show controls for a local reference overlay.", _reference_controls)
	button(bar, "Guides", "Toggle grid and selection guides (H).", guides)
	stage = Stage.new()
	view.add_child(stage)
	stage.picked.connect(_picked)
	stage.dragged.connect(_drag)
	stage.shortcut.connect(_shortcut)
	stage.view_changed.connect(sync_camera_menu)
	bar = row(view)
	snap = CheckBox.new()
	snap.text = "Snap"
	snap.button_pressed = true
	snap.tooltip_text = "Quantize dragged moves. Hold Shift to bypass."
	snap.toggled.connect(func(_value): update_snap())
	bar.add_child(snap)
	snap_amount = field(bar, 0.05, 0.001, 100.0, 0.001, 81, "Drag grid step in model units")
	snap_amount.value_changed.connect(func(_v): update_snap())
	axis_lock = CheckButton.new()
	axis_lock.text = "Lock axis"
	axis_lock.tooltip_text = "Limit drag to one axis (X/Y/Z keys)."
	axis_lock.toggled.connect(func(_value): update_snap())
	bar.add_child(axis_lock)
	axis = dropdown(bar, ["X", "Y", "Z"], 57, func(_i): update_snap())
	spacer(bar)
	button(bar, "New", "Create a separate model.", func(): primitive("box", true))
	var recipe_button = button(
		bar,
		"Recipe",
		"Build a model from a local Forge JSON recipe.",
		func(): recipe_dialog.popup_centered_ratio(0.65)
	)
	recipe_button.focus_mode = Control.FOCUS_ALL
	var export_button = button(
		bar, "Export GLB", "Create and round-trip check a .glb.", _export, true
	)
	export_button.focus_mode = Control.FOCUS_ALL
	var rail_frame = PanelContainer.new()
	main.add_child(rail_frame)
	var box = StyleBoxFlat.new()
	box.bg_color = Color("191e27")
	box.corner_radius_top_left = 8
	box.corner_radius_top_right = 8
	box.corner_radius_bottom_left = 8
	box.corner_radius_bottom_right = 8
	for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		box.set_content_margin(side, 9)
	rail_frame.add_theme_stylebox_override("panel", box)
	rail = VBoxContainer.new()
	rail.custom_minimum_size.x = 219
	rail.add_theme_constant_override("separation", 5)
	rail_frame.add_child(rail)
	tools_bar = VBoxContainer.new()
	tools_bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rail.add_child(tools_bar)
	bar = row(tools_bar)
	title(bar, "PART LIBRARY", TEAL, 13)
	spacer(bar)
	part_count = title(bar, "0", Color("aab7c9"), 13)
	part_search = LineEdit.new()
	part_search.placeholder_text = "Search groups or parts…"
	part_search.clear_button_enabled = true
	part_search.text_changed.connect(func(_v): refresh_parts())
	tools_bar.add_child(part_search)
	parts = ItemList.new()
	parts.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parts.custom_minimum_size.y = 74
	parts.item_selected.connect(_part)
	parts.add_theme_constant_override("v_separation", 5)
	tools_bar.add_child(parts)
	bar = row(tools_bar)
	button(bar, "+ Box", "Add a box.", primitive.bind("box"), true)
	var menu = MenuButton.new()
	menu.text = "Add shape ▾"
	bar.add_child(menu)
	menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var kinds = ["cylinder", "loft", "profile", "lathe", "tube", "rails"]
	for text in [
		"Cylinder", "Section loft", "Side profile", "Recessed lathe", "Tube path", "Rail loft"
	]:
		menu.get_popup().add_item(text)
	menu.get_popup().id_pressed.connect(func(i): primitive(kinds[i]))
	label = title(tools_bar, "NO SELECTION")
	label.clip_text = true
	mode_menu = dropdown(tools_bar, MODES, 100, func(i): select_mode(MODES[i]))
	mode_menu.tooltip_text = "1 Part / 2 Face / 3 Edge / 4 Vertex. Delete only removes parts."
	feature = row(tools_bar)
	amount = field(
		tools_bar,
		0.10,
		0.001,
		1000,
		0.001,
		76,
		"Tool amount: units for extrusion/bevel, fraction for inset."
	)
	var transforms = row(tools_bar)
	transform_kind = dropdown(
		transforms, ["Move", "Rotate °", "Scale ×"], 85, update_transform_kind
	)
	transform_kind.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button(
		transforms, "Apply XYZ", "Apply specified values to the selection.", adjust_precision, true
	)
	var values = row(tools_bar)
	for i in 3:
		title(values, "XYZ"[i], Color(["f49099", "9cdbab", "91bdfe"][i]), 12)
		var f = LineEdit.new()
		f.text = "0"
		f.custom_minimum_size.x = 52
		f.expand_to_text_length = false
		f.tooltip_text = "XYZ"[i] + " numeric transform"
		f.text_submitted.connect(func(_v): adjust_precision())
		values.add_child(f)
		f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		precision.append(f)
	bar = row(tools_bar)
	finishes = dropdown(bar, [], 86, func(_i): pass)
	finishes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	refresh_finish_palette(K.empty())
	button(bar, "Assign color", "Apply finish to face or entire part.", paint, true)
	bar = row(tools_bar)
	button(bar, "Duplicate", "Duplicate beside part (D).", duplicate_part.bind(false))
	button(
		bar,
		"Modifiers…",
		"Edit, order and toggle Mirror, Array and Polar instances.",
		open_author.bind("Modifiers")
	)
	button(
		bar,
		"Materials…",
		"Author PBR, Alloy, Hide, Knurl, Enamel, Lacquer, Pearlcoat and Brushed finishes.",
		open_author.bind("Materials")
	)
	art_panels = AuthorPanels.new()
	panel.add_child(art_panels)
	art_panels.apply_ops.connect(apply_author)
	render_bar = VBoxContainer.new()
	render_bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	render_bar.add_theme_constant_override("separation", 6)
	rail.add_child(render_bar)
	title(render_bar, "NATIVE RENDER", TEAL, 14)
	var scroller = ScrollContainer.new()
	scroller.name = "RenderControls"
	scroller.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroller.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroller.follow_focus = true
	render_bar.add_child(scroller)
	var controls = VBoxContainer.new()
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	controls.add_theme_constant_override("separation", 6)
	scroller.add_child(controls)
	native_info = title(controls, "", Color("b8c9df"), 13)
	native_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title(controls, "Lighting preset")
	profile = dropdown(
		controls, stage.look.PRESETS, 94, func(i): set_look({"lighting": stage.look.PRESETS[i]})
	)
	for item in [
		["shadows", "Cast shadows"],
		["ground", "Ground plane"],
		["effects", "Screen effects (Forward+)"]
	]:
		var c = CheckBox.new()
		c.text = item[1]
		rig_toggles[item[0]] = c
		controls.add_child(c)
		var key = item[0]
		c.toggled.connect(func(v): set_look({key: v}))
	var settings = GridContainer.new()
	settings.columns = 2
	settings.add_theme_constant_override("h_separation", 8)
	settings.add_theme_constant_override("v_separation", 6)
	controls.add_child(settings)
	title(settings, "Exposure (EV)")
	exposure = field(
		settings, 0, -2, 2, 0.1, 82, "Relative to the preview lights; not project exposure."
	)
	exposure.value_changed.connect(func(v): set_look({"exposure": v}))
	title(settings, "Light yaw (°)")
	yaw = field(settings, -34, -180, 180, 1, 82, "Orbit the key around the model")
	yaw.value_changed.connect(func(v): set_look({"light_yaw": v}))
	title(settings, "Key strength")
	light_key = field(settings, stage.look.settings.key, 0.1, 4.0, 0.001, 82, "Key brightness")
	light_key.custom_arrow_step = 0.05
	light_key.value_changed.connect(func(v): set_look({"key": v}))
	shot_trace = CheckBox.new()
	shot_trace.text = "GPU Auto in saved shot"
	shot_trace.tooltip_text = "Adds FreeCager’s runtime path tracer. The editor stays raster; unsupported devices fall back."
	shot_trace.disabled = not ClassDB.class_exists("CagePathTracer3D")
	render_bar.add_child(shot_trace)
	var shot_button = button(
		render_bar,
		"Save render scene…",
		"Save a separate, native .tscn with stage camera, lamps and mesh.",
		_export_shot,
		true
	)
	shot_button.focus_mode = Control.FOCUS_ALL
	status = note(panel, "")
	status.add_theme_font_size_override("font_size", 13)
	status.add_theme_color_override("font_color", Color("c8d6e8"))
	export_dialog = file_dialog(
		EditorFileDialog.FILE_MODE_SAVE_FILE, "*.glb", "Export verified model", _save_file
	)
	shot_dialog = file_dialog(
		EditorFileDialog.FILE_MODE_SAVE_FILE, "*.tscn", "Save new render scene", _save_shot
	)
	reference_popup = PopupPanel.new()
	reference_popup.title = "Reference overlay"
	panel.add_child(reference_popup)
	var ref_box = VBoxContainer.new()
	ref_box.custom_minimum_size = Vector2(230, 0)
	reference_popup.add_child(ref_box)
	title(ref_box, "REFERENCE OVERLAY")
	button(
		ref_box, "Choose image…", "Use a cropped orthographic PNG from this project.", _reference
	)
	button(
		ref_box, "Show / hide", "Toggle without losing the current alignment.", _toggle_reference
	)
	title(ref_box, "Opacity (%)")
	reference_opacity = field(ref_box, 40, 0, 95, 1, 88, "See the model through the reference")
	reference_opacity.value_changed.connect(func(v): stage.reference.modulate.a = v / 100.0)
	title(ref_box, "Reference image scale (%)")
	reference_zoom = field(
		ref_box,
		94,
		10,
		250,
		1,
		88,
		"Slide to match the loaded reference scale. Alt-drag the image to align."
	)
	reference_zoom.value_changed.connect(
		func(v):
			stage.reference_scale = v / 100.0
			stage.sync_reference()
	)
	recipe_dialog = file_dialog(
		EditorFileDialog.FILE_MODE_OPEN_FILE, "*.json", "Build from Forge recipe", _load_recipe
	)
	reference_dialog = file_dialog(
		EditorFileDialog.FILE_MODE_OPEN_FILE,
		"*.png,*.jpg,*.jpeg,*.webp",
		"Place reference",
		_set_reference
	)
	select_mode("Part")
	reflect_look()


func open_motion():
	var desk = preload("motion_desk.gd").new()
	panel.add_child(desk)
	desk.opening(self)


func refresh_finish_palette(doc):
	var palette = K.palette(doc)
	if finish_keys == palette.keys():
		# Material parameter edits can change the swatch but not the key.
		for i in finish_keys.size():
			swatch(finishes.get_item_icon(i), palette[finish_keys[i]].color)
		return
	var current = finishes.get_item_text(finishes.selected) if finishes.selected >= 0 else "slate"
	finishes.clear()
	finish_keys = palette.keys()
	for i in finish_keys.size():
		var key = finish_keys[i]
		finishes.add_item(key)
		var tex = GradientTexture1D.new()
		tex.width = 16
		swatch(tex, palette[key].color)
		finishes.set_item_icon(i, tex)
	finishes.select(maxi(0, finish_keys.find(current)))


func swatch(tex, color_code):
	if tex is GradientTexture1D:
		var g = Gradient.new()
		var c = Color.html(color_code)
		g.colors = PackedColorArray([c, c])
		tex.gradient = g


func open_author(which):
	if not part or not stage.doc.parts.has(part):
		notify_user("Choose a part first.", true)
		return
	art_stamp = {"root": last_root, "model": active, "mesh": mesh, "part": part}
	if which in ["Round","Bridge"] and (mode != "Face" or face < 0):
		notify_user("Select the source face in the viewport.", true)
		return
	if which == "Path" and stage.doc.parts[part].has("rails"):
		which = "Rails"
	if which == "Path" and not stage.doc.parts[part].has("tube"):
		notify_user(
			"Use Add shape → Tube path or Rail loft. Direct mesh edits detach the controls.", true
		)
		return
	if which == "Fillet" and (mode != "Edge" or edge.size() != 2):
		notify_user("Choose an edge to start a chain.", true)
		return
	art_panels.reset(which, stage.doc, part, face, edge)
	art_panels.popup_centered()


func apply_author(ops):
	if (
		art_stamp.root != EditorInterface.get_edited_scene_root()
		or art_stamp.model != active
		or art_stamp.mesh != mesh
		or art_stamp.part != part
	):
		art_panels.hide()
		notify_user("Selection changed. Reopen the panel.", true)
		return
	# Check the actual recipe against the document, not the widgets. Unchanged
	# Apply closes the popup without replacing the mesh or recording Undo.
	var plan = K.plan(stage.doc, ops)
	if plan.has("error") and art_panels.title in ["Rails", "Fillet", "Bridge"]:
		art_panels.show_issue(plan.hint)
		return
	if plan.has("error") or plan.doc == stage.doc:
		art_panels.hide()
		notify_user(plan.get("hint", "No changes to apply."), plan.has("error"))
		stage.grab_focus()
		return
	var tx = D.new()
	var result = tx.prepare(last_root, active, false, ops, false)
	if result.has("error"):
		art_panels.hide()
		notify_user(result.hint, true)
		return
	tx.commit("Forge: " + art_panels.title, true, true)
	if art_panels.title == "Bridge":
		part = result.part
		select_mode("Part")
	art_panels.hide()
	refresh()
	stage.grab_focus()


func toggle_rail():
	var frame = rail.get_parent()
	frame.visible = not frame.visible
	stage.call_deferred("fit")


func change_mode(which):
	set_look({"mode": which})
	stage.grab_focus()


func set_look(changes):
	var err = stage.look.configure(changes)
	if err:
		notify_user(err, true)
		return err
	reflect_look()
	stage.sync()
	return ""


func reflect_look():
	var s = stage.look.settings
	var rendering = s.mode == "Render"
	tools_bar.visible = not rendering
	render_bar.visible = rendering
	mode_buttons[0].set_pressed_no_signal(not rendering)
	mode_buttons[1].set_pressed_no_signal(rendering)
	profile.select(stage.look.PRESETS.find(s.lighting))
	for k in rig_toggles:
		rig_toggles[k].set_pressed_no_signal(s[k])
	rig_toggles.effects.disabled = stage.look.method() != "forward_plus"
	rig_toggles.effects.tooltip_text = "This needs an active Forward+ renderer."
	exposure.set_value_no_signal(s.exposure)
	yaw.set_value_no_signal(s.light_yaw)
	light_key.set_value_no_signal(s.key)
	native_info.text = (
		"%s • %s\n%s"
		% [
			stage.look.method(),
			RenderingServer.get_current_rendering_driver_name(),
			RenderingServer.get_video_adapter_name()
		]
	)
	if rendering:
		notify_user(
			"Native preview • drag to orbit/pan; set a light and exposure. The scene and model are unchanged."
		)
	else:
		reflect()


func sync_camera_menu(which):
	var i = (VIEWS + ["Other side"]).find(which)
	camera_menu.select(i if i >= 0 else camera_menu.item_count - 1)


func choose_view(which):
	stage.set_view(which)
	stage.grab_focus()


func guides():
	stage.show_guides = not stage.show_guides
	stage.sync()
	stage.grab_focus()


func frame_part():
	stage.fit(part)
	stage.grab_focus()


func notify_user(message, bad = false):
	status.text = message
	status.tooltip_text = message
	status.add_theme_color_override("font_color", Color("ffa589") if bad else Color("bac6d8"))


func _load_recipe(path):
	if not path.begins_with("res://") or path.get_extension().to_lower() != "json":
		return
	var file = FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 262144:
		notify_user("Choose a local Forge recipe under 256 KiB.", true)
		return
	var ops = JSON.parse_string(file.get_as_text())
	var root = EditorInterface.get_edited_scene_root()
	if root != last_root:
		notify_user("Scene changed. Reopen the recipe.", true)
		return
	var name_ = next_id("Model", model_names())
	var tx = D.new()
	var result = tx.prepare(root, name_, true, ops, false, true)
	if result.has("error"):
		notify_user("Recipe: " + result.hint, true)
		return
	tx.commit("Forge: build " + name_, true, true)
	active = name_
	part = result.part
	refresh(true)
	select_mode("Part")


func _reference_controls():
	reference_popup.popup_centered()


func _reference():
	if reference_popup.visible:
		reference_popup.hide()
	reference_dialog.popup_centered_ratio(0.65)


func _set_reference(path):
	if (
		path.get_extension().to_lower() not in ["jpg", "jpeg", "png", "webp"]
		or not path.begins_with("res://")
	):
		return
	var image = Image.load_from_file(path)
	if image and not image.is_empty():
		stage.reference.texture = ImageTexture.create_from_image(image)
		stage.reference.visible = true
		stage.reference_offset = Vector2.ZERO
		stage.sync_reference()
		notify_user(
			"Reference in camera space • choose an ortho view; Alt-drag to align, adjust Overlay opacity and scale."
		)
	else:
		notify_user("Image could not be opened.", true)


func _toggle_reference():
	if not stage.reference.texture:
		_reference()
		return
	stage.reference.visible = not stage.reference.visible


func _export_shot():
	if not mesh:
		notify_user("Create a model before saving a render scene.", true)
		return
	shot_context = {
		"root": last_root, "model": active, "mesh": mesh, "trace": shot_trace.button_pressed
	}
	shot_dialog.current_file = active + "_Shot.tscn"
	shot_dialog.popup_centered_ratio(0.65)


func _save_shot(path):
	if (
		not shot_context
		or shot_context.root != EditorInterface.get_edited_scene_root()
		or shot_context.mesh != mesh
		or active != shot_context.model
		or EditorInterface.is_playing_scene()
	):
		notify_user("Scene changed. Select the model and reopen the export.", true)
		return
	var result = Interface.save_shot(self, last_root, active, path, shot_context.trace)
	shot_context = {}
	if result.has("error"):
		notify_user(result.hint, true)
	else:
		notify_user("Saved " + path + " • open it and Run Current Scene (F6).")


func _export():
	if not mesh:
		notify_user("Create a model before exporting.", true)
		return
	stored_export = {"root": last_root, "model": active, "mesh": mesh}
	export_dialog.current_file = active + ".glb"
	export_dialog.popup_centered_ratio(0.65)


func _save_file(path):
	if (
		not stored_export
		or stored_export.root != EditorInterface.get_edited_scene_root()
		or stored_export.mesh != mesh
		or active != stored_export.model
		or EditorInterface.is_playing_scene()
	):
		notify_user("Scene changed. Check the selection and export again.", true)
		return
	stored_export = {}
	var result = Exporter.save(last_root, active, path)
	if result.has("error"):
		notify_user(result.hint, true)
	else:
		notify_user("Verified %d triangles  •  %s" % [result.triangles, path])


func _choose(index):
	active = model_menu.get_item_text(index)
	refresh(true)


func refresh(force = false):
	if not is_instance_valid(panel):
		return
	var root = EditorInterface.get_edited_scene_root()
	var names = D.list(root)
	if root != last_root:
		last_root = root
		active = ""
		stage.reference.texture = null
		force = true
	if not names.has(active):
		active = names[0] if names else ""
		force = true if mesh else force
	if names != last_names or force:
		model_menu.clear()
		for n in names:
			model_menu.add_item(n)
		if not names:
			model_menu.add_item("No model")
		last_names = names
	model_menu.select(maxi(0, names.find(active)))
	var node = root.get_node_or_null(NodePath(active)) if active else null
	var next = node.mesh if node else null
	if next == mesh and not force:
		return
	var fit = force or mesh == null
	mesh = next
	var doc = K.empty()
	if node:
		var read = D.read(root, active)
		if read.has("error"):
			notify_user(read.hint, true)
			mesh = null
		else:
			doc = read.doc
	if not doc.parts.has(part):
		part = doc.parts.keys()[0] if doc.parts else ""
	clear_selection()
	stage.bind_model(mesh, doc, fit)
	refresh_parts()
	refresh_finish_palette(doc)
	reflect()
	if not mesh:
		notify_user(
			(
				"Start with + Box, + Cyl. or + Hull."
				if root is Node3D
				else "Open or create a 3D scene with a Node3D root."
			)
		)


func refresh_parts():
	if not is_instance_valid(parts):
		return
	parts.clear()
	var groups = {}
	var query = part_search.text.strip_edges().to_lower()
	for key in stage.doc.parts:
		var group = key.get_slice("__", 0) if "__" in key else "Parts"
		if not query.is_empty() and not query in key.to_lower().replace("_", " "):
			continue
		if not groups.has(group):
			groups[group] = []
		groups[group].append(key)
	var ids = groups.keys()
	ids.sort()
	for group in ids:
		var items = groups[group]
		if ids.size() > 1 or group != "Parts":
			var i = parts.add_item(group.capitalize().to_upper() + "  •  " + str(items.size()))
			parts.set_item_selectable(i, false)
			parts.set_item_custom_fg_color(i, TEAL)
		for key in items:
			var shown = key.get_slice("__", 1) if "__" in key else key
			var i = parts.add_item(shown.replace("_", " "))
			parts.set_item_metadata(i, key)
			parts.set_item_tooltip(i, key)
	part_count.text = str(stage.doc.parts.size())
	select_list_part()


func select_list_part():
	parts.deselect_all()
	for i in parts.item_count:
		if parts.get_item_metadata(i) == part:
			parts.select(i)
			parts.ensure_current_is_visible()
			break


func clear_selection():
	face = -1
	edge = []
	vertex = -1


func reflect():
	stage.select(part, mode, face, edge, vertex)
	if part and stage.doc.parts.has(part):
		var p = stage.doc.parts[part]
		var component = {
			"Part": "",
			"Face": " f%d" % face if face >= 0 else "",
			"Edge": " " + str(edge) if edge else "",
			"Vertex": " v%d" % vertex if vertex >= 0 else ""
		}
		label.text = part + component[mode]
		label.tooltip_text = label.text
		if mode != "Part" and component[mode] == "":
			notify_user(
				(
					"Click a "
					+ mode.to_lower()
					+ " in the viewer • 1–4 switch modes • F frames the part."
				)
			)
		else:
			notify_user(
				(
					"%s • %d vertices / %d faces   |   Drag to move, right-drag to orbit, wheel to zoom"
					% [mode, p.v.size(), p.f.size()]
				)
			)
	else:
		label.text = "PARTS"


func select_mode(value):
	mode = value
	mode_menu.select(MODES.find(value))
	for child in feature.get_children():
		feature.remove_child(child)
		child.queue_free()
	match value:
		"Part":
			button(
				feature,
				"Delete part",
				"Remove the selected part (Delete). Undo with Ctrl+Z.",
				remove_part
			)
			button(
				feature,
				"Surface…",
				"Adjust split normals, weight and UV tiles.",
				open_author.bind("Surface")
			)
			button(
				feature,
				"Path…",
				"Edit curve radii or rail sections and their finish strips.",
				open_author.bind("Path")
			)
		"Face":
			button(feature, "Extrude", "Push face by amount (E)", component.bind("extrude"), true)
			button(feature, "Inset", "Inset by fraction (I)", component.bind("inset"), true)
			button(
				feature,
				"Round…",
				"Roll this cap edge with a true multi-segment profile.",
				open_author.bind("Round")
			)
			button(feature,"Bridge…","Connect two facing caps.",open_author.bind("Bridge"))
		"Edge":
			button(
				feature,
				"Bevel edge",
				"Cut an isolated convex edge (B)",
				component.bind("bevel"),
				true
			)
			button(
				feature,
				"Fillet…",
				"Preview an inward bevel on this edge or a connected chain.",
				open_author.bind("Fillet")
			)
		_:
			note(feature, "Drag point to move")
	reflect()
	if stage.is_visible_in_tree():
		stage.grab_focus()


func _part(index):
	part = str(parts.get_item_metadata(index))
	clear_selection()
	reflect()
	stage.grab_focus()


func _picked(id, f, e, v):
	part = id
	face = f
	edge = e
	vertex = v
	select_list_part()
	reflect()


func pick_exact(id, m, f = -1, e = [], v = -1):
	if not stage.doc.parts.has(id):
		return K.fail("Unknown part.")
	var p = stage.doc.parts[id]
	if (
		m not in MODES
		or m == "Face" and not K.index(f, p.f.size())
		or m == "Vertex" and not K.index(v, p.v.size())
		or m == "Edge" and K.edge_of(p, e).size() != 2
	):
		return K.fail("Invalid component.")
	_picked(id, int(f), [int(e[0]), int(e[1])] if m == "Edge" else [], int(v))
	select_mode(m)
	return {}


func _input(event):
	# Swallow Delete before the global Scene tree shortcuts, including
	# Shift+Delete ("Delete No Confirm"). Only while focus is inside Forge;
	# text boxes and the actual Scene tree retain their native behavior.
	if (
		not event is InputEventKey
		or event.keycode != KEY_DELETE
		or not is_instance_valid(panel)
		or not panel.is_visible_in_tree()
	):
		return
	var view = panel.get_viewport()
	var focused = view.gui_get_focus_owner()
	if (
		not focused
		or not panel.is_ancestor_of(focused)
		or focused is LineEdit
		or focused is TextEdit
	):
		return
	view.set_input_as_handled()
	if (
		event.pressed
		and not event.echo
		and not event.ctrl_pressed
		and not event.meta_pressed
		and not event.alt_pressed
		and not event.shift_pressed
	):
		remove_part()


func _shortcut(key):
	if stage.look.settings.mode == "Render" and key not in [KEY_F, KEY_H]:
		return
	match key:
		KEY_1, KEY_2, KEY_3, KEY_4:
			select_mode(MODES[key - KEY_1])
		KEY_X, KEY_Y, KEY_Z:
			var id = key - KEY_X
			var was = axis.selected == id and axis_lock.button_pressed
			axis.select(id)
			axis_lock.button_pressed = not was
			update_snap()
		KEY_F:
			frame_part()
		KEY_H:
			guides()
		KEY_E:
			component("extrude")
		KEY_I:
			component("inset")
		KEY_B:
			component("bevel")
		KEY_D:
			duplicate_part(false)


func update_snap():
	stage.snap = snap_amount.value if snap.button_pressed else 0
	stage.axis = axis.selected if axis_lock.button_pressed else -1


func model_names():
	var names = []
	if is_instance_valid(last_root):
		for child in last_root.get_children():
			names.append(str(child.name))
	return names


func next_id(prefix, used):
	var i = 1
	while used.has(prefix + str(i)):
		i += 1
	return prefix + str(i)


func primitive(kind, new_model = false):
	var make = new_model or active.is_empty()
	var name_ = next_id("Model", model_names()) if make else active
	var defs = {
		"box": {"size": [1, 1, 1]},
		"rails":
		{
			"sections":
			[
				{
					"x": -0.65,
					"yz": [[.05, .14], [0, .25], [-.12, .15], [-.12, -.15], [0, -.25], [.05, -.14]]
				},
				{
					"x": 0.0,
					"yz":
					[[.26, .20], [.01, .37], [-.28, .19], [-.28, -.19], [.01, -.37], [.26, -.20]]
				},
				{
					"x": 0.65,
					"yz":
					[[.12, .15], [-.02, .27], [-.25, .13], [-.25, -.13], [-.02, -.27], [.12, -.15]]
				}
			],
			"strips": ["panel", "carbon", "slate", "carbon", "panel", "gunmetal"]
		},
		"tube":
		{
			"path":
			[
				[-0.65, 0, 0, 0.075],
				[-0.18, 0, 0, 0.075],
				[0.20, 0.34, 0.1, 0.066],
				[0.65, 0.34, 0.1, 0.055]
			]
		},
		"cylinder": {"radius": 0.35, "length": 1.25},
		"profile":
		{"outline": [[-0.6, -0.25], [0.56, -0.28], [0.8, 0.27], [-0.51, 0.43]], "depth": 0.18},
		"lathe":
		{
			"radial": [[-0.55, 0.40], [0.52, 0.43], [0.59, 0.38], [0.57, 0.29], [0.05, 0.27]],
			"bands": ["carbon", "gunmetal", "satin", "void"]
		},
		"loft":
		{
			"rings":
			[
				[-1, -0.08, 0, 0.12, 0.16],
				[-0.35, 0, 0, 0.38, 0.45],
				[0.44, 0, 0, 0.36, 0.4],
				[1, 0.08, 0, 0.18, 0.24]
			],
			"chamfer": 0.34
		}
	}
	var id = next_id(
		{
			"box": "Box",
			"cylinder": "Cylinder",
			"loft": "Hull",
			"profile": "Plate",
			"lathe": "Shell",
			"tube": "Tube",
			"rails": "RailLoft"
		}[kind],
		{} if make else stage.doc.parts
	)
	var op = defs[kind]
	op.merge({"op": kind, "part": id, "finish": finishes.get_item_text(finishes.selected)})
	if not make:
		if kind == "tube":
			for control in op.path:
				control[0] += mesh.get_aabb().end.x + 0.8
		else:
			op["at"] = [mesh.get_aabb().end.x + (1.15 if kind == "loft" else 0.8), 0, 0]
	run(op, name_, make, true)


func duplicate_part(mirror):
	if not part:
		return
	var op = {"op": "duplicate", "part": part, "as": next_id(part.left(38) + "_", stage.doc.parts)}
	if mirror:
		op["mirror"] = "xyz"[axis.selected]
	else:
		var b = AABB(stage.doc.parts[part].v[0], Vector3.ZERO)
		for v in stage.doc.parts[part].v:
			b = b.expand(v)
		var d = Vector3.ZERO
		d[axis.selected] = b.size[axis.selected] + amount.value
		op["delta"] = K.xyz(d)
	run(op, active, false, true)


func remove_part():
	if stage.look.settings.mode == "Render":
		notify_user("Switch to Model to change geometry.", true)
		return
	if mode != "Part":
		notify_user(
			"Component deletion isn’t supported. Use Part mode (1) to remove a whole part.", true
		)
		return
	if part:
		run({"op": "delete", "part": part}, active, false, true)


func selected():
	match mode:
		"Part":
			return {}
		"Face":
			return {"face": face}
		"Edge":
			return {"edge": edge}
		"Vertex":
			return {"vertex": vertex}


func paint():
	if not part:
		return
	var op = {"op": "finish", "part": part, "finish": finishes.get_item_text(finishes.selected)}
	if mode == "Face":
		op["face"] = face
	run(op, active)


func component(kind):
	if not part:
		return
	var op = {"op": kind, "part": part}
	if kind == "bevel":
		op.merge({"edge": edge, "width": amount.value})
	elif kind == "inset":
		op.merge({"face": face, "inset": amount.value})
	else:
		op.merge({"face": face, "distance": amount.value})
	if mode != ("Edge" if kind == "bevel" else "Face"):
		notify_user("Switch to Edge (3) for bevel or Face (2) for extrude/inset.", true)
		return
	run(op, active)


func update_transform_kind(i):
	for field_ in precision:
		field_.text = "1" if i == 2 else "0"


func adjust_precision():
	if not part:
		return
	var k = ["delta", "rotate", "scale"][transform_kind.selected]
	var op = {"op": "transform", "part": part}
	var values = []
	for input in precision:
		if not input.text.is_valid_float():
			notify_user("Enter a number in each XYZ field.", true)
			return
		values.append(input.text.to_float())
	op[k] = values
	op.merge(selected())
	run(op, active)


func _drag(id, delta):
	if id != part:
		return
	var op = {"op": "transform", "part": id, "delta": K.xyz(delta)}
	op.merge(selected())
	run(op, active)


func run(op, name_, make = false, fit = false):
	if stage.look.settings.mode == "Render":
		notify_user("Switch to Model to change geometry.", true)
		return
	var root = EditorInterface.get_edited_scene_root()
	if (
		root != last_root
		or (
			not make
			and (
				not active
				or not root
				or not root.has_node(NodePath(active))
				or root.get_node(NodePath(active)).get("mesh") != mesh
			)
		)
	):
		refresh(true)
		notify_user("Scene changed. Reselect the part.", true)
		return
	var tx = D.new()
	var result = tx.prepare(root, name_, make, [op], false)
	if result.has("error"):
		notify_user(result.hint, true)
		return
	var selected_face = face
	var selected_edge = edge
	var selected_vertex = vertex
	tx.commit("Forge: " + op.op + " " + op.part, true, true)
	active = name_
	part = result.part
	refresh(fit)
	if fit:
		select_mode("Part")
	elif op.op != "bevel":
		if selected_face >= 0 and selected_face < stage.doc.parts[part].f.size():
			face = selected_face
		if op.op in ["transform", "finish"]:
			edge = selected_edge
			vertex = selected_vertex
		reflect()
	stage.grab_focus()
