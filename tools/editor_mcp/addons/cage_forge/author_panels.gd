@tool
extends PopupPanel
## UI drafts are local. Applying uses Forge's same transaction as MCP.
const K = preload("kernel.gd")
const Stage = preload("stage.gd")
signal apply_ops(ops)
var body
var state = {}
var rows = []
var kind = ""
var selector
var edit_fields = {}


func reset(which, doc, part, face = -1):
	for n in get_children():
		remove_child(n)
		n.queue_free()
	body = VBoxContainer.new()
	body.custom_minimum_size.x = 455
	body.add_theme_constant_override("separation", 7)
	var wrap = HBoxContainer.new()
	add_child(wrap)
	wrap.add_child(body)
	state = {"doc": doc, "part": part, "face": face}
	rows = []
	kind = which
	title = which
	if which == "Modifiers":
		state["stack"] = doc.parts[part].get("mods", []).duplicate(true)
		_stack()
	elif which == "Surface":
		_shade()
	elif which == "Path":
		_path()
	elif which == "Rails":
		_rails()
	elif which == "Round":
		_round()
	else:
		_surface()


func label(text, parent = null):
	var l = Label.new()
	l.text = text
	(body if parent == null else parent).add_child(l)
	return l


func line():
	var l = HBoxContainer.new()
	body.add_child(l)
	return l


func button(text, cb, parent = null):
	var b = Button.new()
	b.text = text
	(body if parent == null else parent).add_child(b)
	b.pressed.connect(cb)
	return b


func menu(values, i = 0, parent = null):
	var b = OptionButton.new()
	for t in values:
		b.add_item(t)
	b.select(i)
	(body if parent == null else parent).add_child(b)
	return b


func spin(min_, max_, step, value, parent = null):
	var f = SpinBox.new()
	f.min_value = min_
	f.max_value = max_
	f.step = step
	(body if parent == null else parent).add_child(f)
	var input = f.get_line_edit()
	var face = input.get_theme_font("font")
	var size_ = input.get_theme_font_size("font_size")
	# LineEdit's minimum only reserves room for a few digits, including
	# neither the sign nor leading digits of an authored decimal. Reserve
	# the widest allowed decimal and the spinner's arrow + inner margins.
	var example = (
		"12"
		if step == 1
		else ("-10000.000000" if min_ < 0 else ("10000.000000" if max_ > 240 else "240.000000"))
	)
	var margin = 31.0 * EditorInterface.get_editor_scale()
	f.custom_minimum_size.x = ceilf(
		face.get_string_size(example, HORIZONTAL_ALIGNMENT_LEFT, -1, size_).x + margin
	)
	set_original(f, value)
	f.value_changed.connect(func(_value): update_literal(f))
	return f


func set_original(field, value):
	# A Range quantizes on assignment. Keep the document value separate
	# from the UI display so reopening/applying never rounds other parameters.
	field.set_value_no_signal(value)
	field.set_meta("_forge_original", value)
	field.set_meta("_forge_displayed", field.value)
	update_literal(field)


func update_literal(field):
	# A quantized display is not a lossy serialization. Include the
	# unrounded, round-trip literal in the tooltip for precise inspection.
	var literal = "Exact value: " + JSON.stringify(read_number(field), "", false, true)
	field.tooltip_text = literal
	field.get_line_edit().tooltip_text = literal


func read_number(field):
	return (
		field.get_meta("_forge_original")
		if field.value == field.get_meta("_forge_displayed")
		else field.value
	)


func replace(edit):
	state.stack = _collect()
	edit.call(state.stack)
	_stack()


func _stack():
	for n in body.get_children():
		body.remove_child(n)
		n.queue_free()
	rows = []
	label("MODIFIERS  /  " + state.part)
	label("Top to bottom • source faces remain editable.")
	var list_area = body
	var max_rows = 4 if state.stack.any(func(m): return m.kind == "Polar") else 5
	if state.stack.size() > max_rows:
		var scroller = ScrollContainer.new()
		scroller.custom_minimum_size = Vector2(835, 320)
		body.add_child(scroller)
		body = VBoxContainer.new()
		scroller.add_child(body)
	for i in state.stack.size():
		var m = state.stack[i]
		var line_ = line()
		var active = CheckBox.new()
		active.button_pressed = m.get("enabled", true)
		active.text = m.kind
		line_.add_child(active)
		button("↑", _shift.bind(i, -1), line_).disabled = i == 0
		button("↓", _shift.bind(i, 1), line_).disabled = i == state.stack.size() - 1
		button("Remove", _remove.bind(i), line_)
		var param = line()
		label(
			{
				"Mirror": "Plane axis / location",
				"Array": "Copies / XYZ offset",
				"Polar": "Axis / copies / XYZ center"
			}[m.kind],
			param
		)
		var data = {"kind": m.kind, "enabled": active, "original": m}
		if m.kind == "Mirror":
			data["axis"] = menu(["X", "Y", "Z"], ["x", "y", "z"].find(m.axis), param)
			data["pivot"] = spin(-10000, 10000, 0.00001, m.get("pivot", 0), param)
		else:
			if m.kind == "Polar":
				data["axis"] = menu(["X", "Y", "Z"], "xyz".find(m.axis), param)
			data["count"] = spin(2, 32 if m.kind == "Polar" else 12, 1, m.count, param)
			data["offset"] = []
			for v in m.origin if m.kind == "Polar" else m.offset:
				data.offset.append(spin(-10000, 10000, 0.00001, v, param))
		rows.append(data)
	body = list_area
	var add = line()
	button("+ Mirror", _append.bind({"kind": "Mirror", "axis": "z", "pivot": 0}), add).disabled = (
		rows.size() >= K.Mods.MAX_STACK
	)
	button("+ Array", _append.bind({"kind": "Array", "count": 2, "offset": [1, 0, 0]}), add).disabled = (
		rows.size() >= K.Mods.MAX_STACK
	)
	button("+ Polar", _append.bind({"kind": "Polar", "axis": "x", "count": 8, "origin": [0, 0, 0]}), add).disabled = (
		rows.size() >= K.Mods.MAX_STACK
	)
	button("Apply stack", _commit_stack)
	button("Cancel", hide)
	call_deferred("_resize_popup")


func _resize_popup():
	reset_size()


func _shift(i, d):
	if i + d < 0 or i + d >= rows.size():
		return
	replace(
		func(list):
			var value = list.pop_at(i)
			list.insert(i + d, value)
	)


func _remove(i):
	replace(func(list): list.remove_at(i))


func _append(value):
	replace(func(list): list.append(value))


func _collect():
	var list = []
	for r in rows:
		var v = r.original.duplicate(true)
		var enabled = r.enabled.button_pressed
		if enabled != v.get("enabled", true):
			v["enabled"] = enabled
		if r.kind == "Mirror":
			v["axis"] = "xyz"[r.axis.selected]
			var pivot = read_number(r.pivot)
			if pivot != v.get("pivot", 0):
				v["pivot"] = pivot
		else:
			v["count"] = read_number(r.count)
			if r.kind == "Polar":
				v["axis"] = "xyz"[r.axis.selected]
				v["origin"] = r.offset.map(read_number)
			else:
				v["offset"] = r.offset.map(read_number)
		list.append(v)
	return list


func _commit_stack():
	apply_ops.emit([{"op": "modifiers", "part": state.part, "stack": _collect()}])


func _surface():
	label("MATERIAL  /  " + state.part)
	label("PBR maps • Grain: relief strength / Scale: density.")
	var styles = state.doc.get("materials", {})
	selector = menu(["Create material"] + styles.keys())
	var n = LineEdit.new()
	n.placeholder_text = "Name e.g. Anodized"
	body.add_child(n)
	var m = menu(["PBR", "Brushed"] + K.Materials.Maps.TYPES)
	edit_fields = {"id": n, "type": m}
	for key in ["color", "metallic", "roughness", "emission", "energy", "grain", "grain_scale"]:
		var row = line()
		var l = label(key.capitalize().replace("_", " "), row)
		l.custom_minimum_size.x = 114
		if key in ["color", "emission"]:
			var picker = ColorPickerButton.new()
			picker.edit_alpha = false
			picker.custom_minimum_size.x = 90
			row.add_child(picker)
			edit_fields[key] = picker
		else:
			var upper = {"energy": 6, "grain_scale": 240}.get(key, 1)
			edit_fields[key] = spin(
				4 if key == "grain_scale" else 0, upper, 0.000001, K.Materials.DEFAULT[key], row
			)
	selector.item_selected.connect(_surface_values)
	var assigned = state.doc.parts[state.part].m
	var first = assigned[0] if not assigned.is_empty() else ""
	var single = assigned.all(func(m): return m == first)
	var index = styles.keys().find(first) + 1 if single else 0
	selector.select(index)
	_surface_values(index)
	button("Apply to selected part", _commit_surface)
	button("Cancel", hide)


func _surface_values(i):
	var id = selector.get_item_text(i) if i else ""
	edit_fields.id.text = id
	var style = state.doc.get("materials", {}).get(id, K.Materials.DEFAULT)
	edit_fields.type.select((["PBR", "Brushed"] + K.Materials.Maps.TYPES).find(style.type))
	for key in ["color", "metallic", "roughness", "emission", "energy", "grain", "grain_scale"]:
		var component = edit_fields[key]
		if component is ColorPickerButton:
			component.color = Color.html(style[key])
		else:
			set_original(component, style[key])


func _commit_surface():
	var id = edit_fields.id.text.strip_edges()
	var params = {"type": edit_fields.type.get_item_text(edit_fields.type.selected)}
	for key in ["color", "metallic", "roughness", "emission", "energy", "grain", "grain_scale"]:
		var component = edit_fields[key]
		params[key] = (
			component.color.to_html(false)
			if component is ColorPickerButton
			else read_number(component)
		)
	apply_ops.emit(
		[
			{"op": "material", "part": id, "params": params},
			{"op": "finish", "part": state.part, "finish": id}
		]
	)


func _shade():
	label("SURFACE  /  " + state.part)
	label("Smooth continuous edges up to this angle. Zero = flat.")
	var s = state.doc.parts[state.part].get("shading", K.Finish.SHADING)
	var line_ = line()
	label("Crease angle °", line_).custom_minimum_size.x = 160
	var angle = spin(0, 89, 0.00001, s.angle, line_)
	var weighted = CheckBox.new()
	weighted.text = "Weight by face area as well as corner angle"
	weighted.button_pressed = s.weighted
	body.add_child(weighted)
	var split = CheckBox.new()
	split.text = "Keep material boundaries sharp"
	split.button_pressed = s.split_material
	body.add_child(split)
	line_ = line()
	label("UV tiling ×", line_).custom_minimum_size.x = 160
	var tiles = spin(0.01, 100, 0.00001, s.uv_scale, line_)
	button(
		"Apply surface",
		func():
			apply_ops.emit(
				[
					{
						"op": "shade",
						"part": state.part,
						"angle": read_number(angle),
						"weighted": weighted.button_pressed,
						"split_material": split.button_pressed,
						"uv_scale": read_number(tiles)
					}
				]
			)
	)
	button("Cancel", hide)


func _round():
	label("ROLL EDGE  /  " + state.part + "   •   Face " + str(state.face))
	label("Extend the selected cap along its outward normal.")
	var row = line()
	label("Inset width", row).custom_minimum_size.x = 150
	var width = spin(0.0001, 10000, 0.00001, 0.02, row)
	row = line()
	label("Height", row).custom_minimum_size.x = 150
	var height = spin(0.0001, 10000, 0.00001, 0.02, row)
	row = line()
	label("Segments", row).custom_minimum_size.x = 150
	var segments = spin(1, 8, 1, 3, row)
	row = line()
	label("Rim finish", row).custom_minimum_size.x = 150
	var styles = K.palette(state.doc).keys()
	var mat = menu(styles, styles.find(state.doc.parts[state.part].m[state.face]), row)
	label("Uses a constant-width inset. The top keeps its finish.")
	button(
		"Roll face edge",
		func():
			apply_ops.emit(
				[
					{
						"op": "round",
						"part": state.part,
						"face": state.face,
						"width": read_number(width),
						"distance": read_number(height),
						"segments": read_number(segments),
						"finish": styles[mat.selected]
					}
				]
			)
	)
	button("Cancel", hide)


func _path():
	label("TUBE PATH  /  " + state.part)
	label("Add a midpoint with +. Direct mesh edits detach the path.")
	var controls = line()
	var tube = state.doc.parts[state.part].tube
	label("Sides", controls)
	state["sides"] = spin(4, 32, 1, tube.sides, controls)
	label("Steps per span", controls)
	state["steps"] = spin(1, 8, 1, tube.steps, controls)
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(790, 225)
	body.add_child(scroll)
	state["grid"] = GridContainer.new()
	state.grid.columns = 6
	scroll.add_child(state.grid)
	_path_rows(tube.path.duplicate(true))
	button(
		"Apply path",
		func():
			apply_ops.emit(
				[
					{
						"op": "tube",
						"replace": true,
						"part": state.part,
						"sides": read_number(state.sides),
						"steps": read_number(state.steps),
						"path": _read_path()
					}
				]
			)
	)
	button("Cancel", hide)


func _read_path():
	var points = []
	for row in rows:
		points.append(row.map(read_number))
	return points


func _path_rows(points):
	for n in state.grid.get_children():
		state.grid.remove_child(n)
		n.queue_free()
	rows = []
	for t in ["X", "Y", "Z", "Radius", "", ""]:
		label(t, state.grid)
	for i in points.size():
		var fields = []
		for j in 4:
			fields.append(
				spin(0.0001 if j == 3 else -10000, 10000, 0.00001, points[i][j], state.grid)
			)
		rows.append(fields)
		button("+", _insert_point.bind(i), state.grid).disabled = (
			i == points.size() - 1 or points.size() >= 32
		)
		button("−", _delete_point.bind(i), state.grid).disabled = points.size() <= 2


func _insert_point(i):
	var points = _read_path()
	var midpoint = []
	for j in 4:
		midpoint.append((points[i][j] + points[i + 1][j]) * 0.5)
	points.insert(i + 1, midpoint)
	_path_rows(points)


func _delete_point(i):
	var points = _read_path()
	points.remove_at(i)
	_path_rows(points)


func _rails():
	label("RAIL LOFT  /  " + state.part)
	var source = state.doc.parts[state.part].rails
	var controls = line()
	label("Curve steps", controls)
	state["steps"] = spin(1, 8, 1, source.get("steps", 1), controls)
	state.steps.tooltip_text = "1 = linear. 2–8 interpolates between stations. Use three or more for a curve."
	state["fixed"] = []
	for i in source.sections.size() - 1:
		state.fixed.append(i in source.get("linear_spans", []))
	state["straight"] = CheckBox.new()
	state.straight.text = "Straight to next station"
	controls.add_child(state.straight)
	button("Preview…", _open_preview, controls)
	state["stations"] = source.sections.duplicate(true)
	state["strips"] = source.strips.duplicate()
	state["finishes"] = K.palette(state.doc).keys()
	state["index"] = 0
	var nav = line()
	state["prev"] = button("‹ Back", _rail_move.bind(-1), nav)
	state["counter"] = label("", nav)
	state["counter"].custom_minimum_size.x = 115
	state["next"] = button("Next ›", _rail_move.bind(1), nav)
	state["add"] = button("+ Midpoint", _rail_move.bind(2), nav)
	state["remove"] = button("Remove", _rail_move.bind(-2), nav)
	label(" X", nav)
	state["x"] = spin(-10000, 10000, 0.00001, state.stations[0].x, nav)
	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(740, 232)
	body.add_child(scroll)
	state["grid"] = GridContainer.new()
	state.grid.columns = 4
	scroll.add_child(state.grid)
	for title_ in ["Corner", "Y", "Z", "Finish to next corner"]:
		label(title_, state.grid)
	for j in state.strips.size():
		label(str(j + 1), state.grid)
		var a = spin(-10000, 10000, 0.00001, 0.0, state.grid)
		var b = spin(-10000, 10000, 0.00001, 0.0, state.grid)
		var finish = menu(state.finishes, state.finishes.find(state.strips[j]), state.grid)
		finish.fit_to_longest_item = false
		finish.custom_minimum_size.x = 280
		finish.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		rows.append([a, b, finish])
	_show_station()
	button("Apply rail loft", _commit_rails)
	button("Cancel", hide)


func _read_station():
	var item = state.stations[state.index]
	if state.index < state.fixed.size():
		state.fixed[state.index] = state.straight.button_pressed
	item.x = read_number(state.x)
	for j in rows.size():
		var row = rows[j]
		item.yz[j] = [read_number(row[0]), read_number(row[1])]
		state.strips[j] = state.finishes[row[2].selected]


func _show_station():
	var i = state.index
	var total = state.stations.size()
	var item = state.stations[i]
	state.counter.text = "Station %d / %d" % [i + 1, total]
	state.prev.disabled = i == 0
	state.next.disabled = i == total - 1
	state.add.disabled = i == total - 1 or total >= 64
	state.remove.disabled = total <= 2
	state.straight.disabled = i == total - 1
	state.straight.set_pressed_no_signal(i < total - 1 and state.fixed[i])
	set_original(state.x, item.x)
	for j in rows.size():
		set_original(rows[j][0], item.yz[j][0])
		set_original(rows[j][1], item.yz[j][1])


func _rail_move(action):
	_read_station()
	var i = state.index
	var list = state.stations
	if action == 2:
		var mid = list[i].duplicate(true)
		mid.x = (mid.x + list[i + 1].x) * 0.5
		for j in mid.yz.size():
			for k in 2:
				mid.yz[j][k] = (mid.yz[j][k] + list[i + 1].yz[j][k]) * 0.5
		list.insert(i + 1, mid)
		state.fixed.insert(i + 1, state.fixed[i])
		state.index += 1
	elif action == -2:
		list.remove_at(i)
		state.fixed.remove_at(mini(i, state.fixed.size() - 1))
		state.index = mini(i, list.size() - 1)
	else:
		state.index += action
	_show_station()
	_schedule_preview()


func _commit_rails():
	apply_ops.emit([_rail_operation()])


func _rail_operation():
	_read_station()
	var fixed = []
	for i in state.fixed.size():
		if state.fixed[i]:
			fixed.append(i)
	return {
		"op": "rails",
		"replace": true,
		"part": state.part,
		"sections": state.stations,
		"strips": state.strips,
		"steps": int(read_number(state.steps)),
		"linear_spans": fixed
	}


# A separate local-world preview. All work happens on copies; never bind
# draft geometry to the saved mesh or put provisional edits on the stack.
func _open_preview():
	if state.has("preview"):
		_preview()
		return
	var column = VBoxContainer.new()
	body.get_parent().add_child(column)
	column.custom_minimum_size.x = 322
	label("DRAFT   /   Right-drag to orbit", column)
	var preview = Stage.new()
	column.add_child(preview)
	preview.custom_minimum_size = Vector2(322, 215)
	# Embedded popups are a second viewport. Visibility feedback from
	# their nested viewport is not available on all renderers.
	preview.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	popup_hide.connect(_end_preview, CONNECT_ONE_SHOT)
	preview.show_guides = false
	preview.sync()
	state["preview"] = preview
	state["report"] = label("", column)
	state.report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	state.report.custom_minimum_size = Vector2(300, 65)
	state["timer"] = Timer.new()
	column.add_child(state.timer)
	state.timer.one_shot = true
	state.timer.timeout.connect(_preview)
	for f in body.find_children("*", "SpinBox", true, false):
		f.value_changed.connect(_schedule_preview)
	for f in body.find_children("*", "OptionButton", true, false):
		f.item_selected.connect(_schedule_preview)
	for f in body.find_children("*", "CheckBox", true, false):
		f.toggled.connect(_schedule_preview)
	reset_size()
	move_to_center()
	_preview()


func _end_preview():
	if state.has("preview"):
		state.timer.stop()
		state.preview.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _schedule_preview(_value = null):
	if state.has("timer") and visible:
		state.timer.start(0.14)


func _preview():
	if not state.has("preview") or not visible:
		return
	var operation = _rail_operation()
	var local = K.empty()
	local.parts[state.part] = state.doc.parts[state.part]
	local["materials"] = state.doc.get("materials", {})
	var result = K.plan(local, [operation])
	if result.has("error"):
		state.preview.display.mesh = null
		state.report.text = result.hint
		state.report.tooltip_text = result.hint
		return
	var info = K.summary(result.doc)
	state.preview.bind_model(K.bake(result.doc, false), result.doc, true)
	state.report.text = (
		"%d vertices • %d triangles (selected part)\nApply to record one undo step."
		% [info.vertices, info.triangles]
	)
	state.report.tooltip_text = ""
