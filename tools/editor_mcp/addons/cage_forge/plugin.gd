@tool
extends EditorPlugin
const Interface = preload("interface.gd")
const K = preload("kernel.gd")
const D = preload("document.gd")
const Exporter = preload("exporter.gd")
const Stage = preload("stage.gd")
const MODES = ["Part", "Face", "Edge", "Vertex"]
const VIEWS = ["Studio", "Front", "Side", "Top", "Rear"]
const TEAL = Color("78e1d0")
var panel: VBoxContainer
var stage
var model_menu: OptionButton
var parts: ItemList
var mode_menu: OptionButton
var finishes: OptionButton
var label: Label
var status: Label
var feature: HBoxContainer
var amount: SpinBox
var axis: OptionButton
var axis_lock: CheckButton
var snap: CheckBox
var export_dialog: EditorFileDialog
var reference_dialog: EditorFileDialog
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
	if is_instance_valid(panel):
		panel.visible = value
		if value:
			refresh()
			stage.call_deferred("fit")


func _enter_tree():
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


func build():
	var bar = row(panel)
	model_menu = dropdown(bar, [], 110, _choose)
	model_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_menu.tooltip_text = "A model is a native mesh node in this scene. Select or create one."
	button(bar, "New", "Start another model with one shell", func(): primitive("box", true))
	button(bar, "+ Box", "Add a shell beside the selection", primitive.bind("box"), true)
	button(bar, "+ Cyl.", "Add a cylinder aligned with X", primitive.bind("cylinder"), true)
	button(bar, "+ Hull", "Add a chamfered section loft", primitive.bind("loft"), true)
	button(
		bar,
		"Recipe",
		"Create a model from a local JSON operation list",
		func(): recipe_dialog.popup_centered_ratio(0.65)
	)
	button(
		bar, "GLB ↗", "Export local geometry to a new .glb and verify by reimport", _export, true
	)
	var main = row(panel)
	main.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var view = VBoxContainer.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.add_child(view)
	bar = row(view)
	for item in VIEWS:
		button(bar, item, "Frame model • " + item, choose_view.bind(item))
	spacer(bar)
	button(bar, "F", "Frame part (F)", frame_part)
	button(bar, "H", "Clean preview (H)", guides)
	stage = Stage.new()
	view.add_child(stage)
	stage.picked.connect(_picked)
	stage.dragged.connect(_drag)
	stage.shortcut.connect(_shortcut)
	bar = row(view)
	button(bar, "Ref", "Overlay or replace a project image at 40% opacity", _reference)
	button(bar, "◐", "Toggle reference", _toggle_reference)
	snap = CheckBox.new()
	snap.text = "Snap"
	snap.button_pressed = true
	snap.tooltip_text = "Snap drag moves to the amount. Hold Shift to bypass."
	snap.toggled.connect(func(_value): update_snap())
	bar.add_child(snap)
	axis_lock = CheckButton.new()
	axis_lock.text = "Lock"
	axis_lock.tooltip_text = "Lock drags to the current axis (X/Y/Z toggles)."
	axis_lock.toggled.connect(func(_value): update_snap())
	bar.add_child(axis_lock)
	spacer(bar)
	axis = dropdown(bar, ["X", "Y", "Z"], 56, func(_i): update_snap())
	amount = SpinBox.new()
	amount.min_value = 0.001
	amount.max_value = 1000
	amount.step = 0.001
	amount.value = 0.05
	amount.custom_minimum_size.x = 76
	amount.tooltip_text = "Move, snap, extrude and bevel distance. Inset uses a fraction under 1."
	amount.value_changed.connect(func(_v): update_snap())
	bar.add_child(amount)
	var rail = VBoxContainer.new()
	rail.custom_minimum_size.x = 174
	main.add_child(rail)
	label = note(rail, "PARTS")
	label.add_theme_color_override("font_color", TEAL)
	parts = ItemList.new()
	parts.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parts.custom_minimum_size.y = 50
	parts.item_selected.connect(_part)
	rail.add_child(parts)
	mode_menu = dropdown(rail, MODES, 100, func(i): select_mode(MODES[i]))
	mode_menu.tooltip_text = "1–4 select a mode. Delete removes a whole part only in Part mode (1)."
	feature = row(rail)
	for spec in [
		["Move", "delta", "Use amount along selected axis"],
		["Rotate", "rotate", "15° around selection center"],
		["Scale", "scale", "Multiply axis by 1.1 or its inverse"]
	]:
		bar = row(rail)
		note(bar, spec[0])
		button(bar, "−", spec[2], adjust.bind(spec[1], -1))
		button(bar, "+", spec[2], adjust.bind(spec[1], 1))
	bar = row(rail)
	finishes = dropdown(bar, K.FINISH.keys(), 94, func(_i): pass)
	finishes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key in K.FINISH:
		var swatch = GradientTexture1D.new()
		var g = Gradient.new()
		var c = Color(K.FINISH[key][0])
		g.colors = PackedColorArray([c, c])
		swatch.gradient = g
		swatch.width = 16
		finishes.set_item_icon(K.FINISH.keys().find(key), swatch)
	button(bar, "Paint", "Apply to current face or entire part", paint, true)
	bar = row(rail)
	button(bar, "Copy", "Duplicate beside current part (D)", duplicate_part.bind(false))
	button(bar, "Mirror", "Duplicate across selected world axis", duplicate_part.bind(true))
	status = note(panel, "")
	status.add_theme_color_override("font_color", Color("bac6d8"))
	export_dialog = file_dialog(
		EditorFileDialog.FILE_MODE_SAVE_FILE, "*.glb", "Export verified model", _save_file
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
	var result = tx.prepare(root, name_, true, ops, false)
	if result.has("error"):
		notify_user("Recipe: " + result.hint, true)
		return
	tx.commit("Forge: build " + name_, true, true)
	active = name_
	part = result.part
	refresh(true)
	select_mode("Part")


func _reference():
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
		notify_user("Reference in camera space • use Side, Front or Top, then pan and zoom.")
	else:
		notify_user("Image could not be opened.", true)


func _toggle_reference():
	if not stage.reference.texture:
		_reference()
		return
	stage.reference.visible = not stage.reference.visible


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
	parts.clear()
	var doc = K.empty()
	if node:
		var read = D.read(root, active)
		if read.has("error"):
			notify_user(read.hint, true)
			mesh = null
		else:
			doc = read.doc
			for key in doc.parts:
				parts.add_item(key)
	if not doc.parts.has(part):
		part = doc.parts.keys()[0] if doc.parts else ""
	if part:
		parts.select(doc.parts.keys().find(part))
		parts.ensure_current_is_visible()
	clear_selection()
	stage.bind_model(mesh, doc, fit)
	reflect()
	if not mesh:
		notify_user(
			(
				"Start with + Box, + Cyl. or + Hull."
				if root is Node3D
				else "Open or create a 3D scene with a Node3D root."
			)
		)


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
					"%d parts   %dv / %df   •   Drag to move   •   RMB orbit   •   Shift+RMB pan   •   Wheel zoom"
					% [parts.item_count, p.v.size(), p.f.size()]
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
		"Face":
			button(feature, "Extrude", "Push face by amount (E)", component.bind("extrude"), true)
			button(feature, "Inset", "Inset by fraction (I)", component.bind("inset"), true)
		"Edge":
			button(
				feature,
				"Bevel edge",
				"Cut an isolated convex edge (B)",
				component.bind("bevel"),
				true
			)
		_:
			note(feature, "Drag point to move")
	reflect()
	if stage.is_visible_in_tree():
		stage.grab_focus()


func _part(index):
	part = parts.get_item_text(index)
	clear_selection()
	reflect()
	stage.grab_focus()


func _picked(id, f, e, v):
	part = id
	face = f
	edge = e
	vertex = v
	parts.select(stage.doc.parts.keys().find(id))
	parts.ensure_current_is_visible()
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
	stage.snap = amount.value if snap.button_pressed else 0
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
		"cylinder": {"radius": 0.35, "length": 1.25},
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
		{"box": "Box", "cylinder": "Cylinder", "loft": "Hull"}[kind],
		{} if make else stage.doc.parts
	)
	var op = defs[kind]
	op.merge({"op": kind, "part": id, "finish": finishes.get_item_text(finishes.selected)})
	if not make:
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


func adjust(kind, sign_):
	if not part:
		return
	var op = {"op": "transform", "part": part}
	var vec = Vector3.ONE if kind == "scale" else Vector3.ZERO
	vec[axis.selected] = {
		"delta": amount.value * sign_, "rotate": 15 * sign_, "scale": pow(1.1, sign_)
	}[kind]
	op[kind] = K.xyz(vec)
	op.merge(selected())
	run(op, active)


func _drag(id, delta):
	if id != part:
		return
	var op = {"op": "transform", "part": id, "delta": K.xyz(delta)}
	op.merge(selected())
	run(op, active)


func run(op, name_, make = false, fit = false):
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
