@tool
extends PopupPanel
## UI drafts are local. Applying uses Forge's same transaction as MCP.
const K = preload("kernel.gd")
signal apply_ops(ops)
var body
var state = {}
var rows = []
var kind = ""
var selector
var edit_fields = {}


func reset(which, doc, part):
	for n in get_children():
		remove_child(n)
		n.queue_free()
	body = VBoxContainer.new()
	body.custom_minimum_size.x = 455
	body.add_theme_constant_override("separation", 7)
	add_child(body)
	state = {"doc": doc, "part": part}
	rows = []
	kind = which
	title = which
	if which == "Modifiers":
		state["stack"] = doc.parts[part].get("mods", []).duplicate(true)
		_stack()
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
	var example = "12" if step == 1 else ("-10000.000000" if min_ < 0 else "240.000000")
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
		label("Plane axis / location" if m.kind == "Mirror" else "Copies / XYZ offset", param)
		var data = {"kind": m.kind, "enabled": active, "original": m}
		if m.kind == "Mirror":
			data["axis"] = menu(["X", "Y", "Z"], ["x", "y", "z"].find(m.axis), param)
			data["pivot"] = spin(-10000, 10000, 0.00001, m.get("pivot", 0), param)
		else:
			data["count"] = spin(2, 12, 1, m.count, param)
			data["offset"] = []
			for v in m.offset:
				data.offset.append(spin(-10000, 10000, 0.00001, v, param))
		rows.append(data)
	var add = line()
	button("+ Mirror", _append.bind({"kind": "Mirror", "axis": "z", "pivot": 0}), add).disabled = (
		rows.size() >= K.Mods.MAX_STACK
	)
	button("+ Array", _append.bind({"kind": "Array", "count": 2, "offset": [1, 0, 0]}), add).disabled = (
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
			v["offset"] = r.offset.map(read_number)
		list.append(v)
	return list


func _commit_stack():
	apply_ops.emit([{"op": "modifiers", "part": state.part, "stack": _collect()}])


func _surface():
	label("MATERIAL  /  " + state.part)
	label("Local PBR or Brushed shader. Applying assigns it to the whole part.")
	var styles = state.doc.get("materials", {})
	selector = menu(["Create material"] + styles.keys())
	var n = LineEdit.new()
	n.placeholder_text = "Name e.g. Anodized"
	body.add_child(n)
	var m = menu(["PBR", "Brushed"])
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
	edit_fields.type.select(1 if style.type == "Brushed" else 0)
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
