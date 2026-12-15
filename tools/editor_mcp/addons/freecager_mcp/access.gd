@tool
extends RefCounted

const C = preload("common.gd")
const Values = preload("values.gd")
var host: EditorPlugin


func _init(plugin):
	host = plugin
	for op in ["api", "preview", "layout", "clip", "focus", "zoom2d"]:
		plugin.services[op] = Callable(self, op)


func _page(items, a):
	return {
		"total": items.size(),
		"items": items.slice(int(a.offset), int(a.offset + a.limit)),
		"next_offset": int(a.offset + a.limit) if a.offset + a.limit < items.size() else null
	}


func api(_root, a):
	if not ClassDB.class_exists(a.type):
		return C.error("UNKNOWN_CLASS")
	var records = []
	var symbols = []
	match a.section:
		"properties":
			symbols = ClassDB.class_get_property_list(a.type, not a.inherited)
		"signals":
			symbols = ClassDB.class_get_signal_list(a.type, not a.inherited)
		"methods":
			symbols = ClassDB.class_get_method_list(a.type, not a.inherited)
		"constants":
			for key in ClassDB.class_get_integer_constant_list(a.type, not a.inherited):
				symbols.append({"name": key, "value": ClassDB.class_get_integer_constant(a.type, key)})
	for symbol in symbols:
		if C.private_name(symbol.name) or (a.query and not a.query.to_lower() in symbol.name.to_lower()):
			continue
		var field = {"name": symbol.name}
		if symbol.has("usage"):
			if not symbol.usage & PROPERTY_USAGE_EDITOR:
				continue
			field["type"] = type_string(symbol.type)
			field["hint"] = symbol.hint_string.left(800)
			field["read_only"] = bool(symbol.usage & PROPERTY_USAGE_READ_ONLY)
		elif symbol.has("args"):
			field["parameters"] = []
			for arg in symbol.args:
				field.parameters.append(
					{
						"name": arg.name,
						"type": str(arg.class_name) if arg.class_name else type_string(arg.type)
					}
				)
			if a.section == "methods" and symbol.has("return"):
				var out = symbol["return"]
				field["returns"] = str(out.class_name) if out.class_name else type_string(out.type)
			field["trailing_defaults"] = C.pack(symbol.get("default_args", []))
		else:
			field["value"] = symbol.value
		records.append(field)
	var result = _page(records, a)
	result["parent"] = ClassDB.get_parent_class(a.type)
	result["can_add_node"] = Values.allowed_node(a.type)
	return result


func preview(root, a):
	var item
	if a.path.begins_with("res://"):
		if not C.valid(a.path, Values.ASSETS) or not ResourceLoader.exists(a.path):
			return C.error("INVALID_RESOURCE_PATH")
		item = ResourceLoader.load(a.path)
	else:
		item = C.node(root, a.path)
	if not item:
		return C.error("NOT_FOUND")
	for field in a.resource_chain:
		if C.private_name(field) or not field in item or not item.get(field) is Resource:
			return C.error("NOT_A_RESOURCE", field)
		item = item.get(field)
	if item is MeshInstance3D:
		item = item.mesh
	if item is Mesh:
		if DisplayServer.get_name() == "headless":
			return C.error("NO_DISPLAY")
		var meshes: Array[Mesh] = [item]
		var thumbnails = EditorInterface.make_mesh_previews(meshes, int(a.width))
		if thumbnails.is_empty() or not thumbnails[0]:
			return C.error("PREVIEW_UNAVAILABLE")
		item = thumbnails[0]
	if not item is Texture2D:
		return C.error("EXPECTED_TEXTURE_OR_MESH", "Use e.g. resource_chain=['texture'] for a Sprite2D.")
	if item.get_width() * item.get_height() > 16777216:
		return C.error("IMAGE_TOO_LARGE")
	return C.image_result(item.get_image(), int(a.width))


func layout(root, a):
	var n = C.node(root, a.path)
	if not n:
		return C.error("NODE_NOT_FOUND")
	var view = (
		EditorInterface.get_editor_viewport_3d(int(a.index))
		if n is Node3D
		else EditorInterface.get_editor_viewport_2d()
	)
	return C.layout(n, view)


# Godot's Scene dock exposes its scene Tree and rows through documented
# Control/TreeItem APIs. Adapter intentionally fails closed if a fork changes
# the dock contract (4.7 SceneTreeEditor, NodePath metadata, button ID 5).
static func _scene_tree():
	var main = EditorInterface.get_base_control().get_tree().root
	for dock in main.find_children("*", "SceneTreeDock", true, false):
		for editor in dock.find_children("*", "SceneTreeEditor", true, false):
			for tree in editor.find_children("*", "Tree", false, false):
				if tree.has_signal("item_icon_double_clicked") and tree.get_root():
					return tree
	return null


static func warnings(n) -> Dictionary:
	var tree = _scene_tree()
	if not tree or not tree.get_root():
		return {"warnings": null, "warning_source": "unavailable"}
	var pending = [tree.get_root()]
	var path = n.get_path()
	while not pending.is_empty():
		var row = pending.pop_back()
		if row.get_metadata(0) == path:
			var warnings_list = []
			for i in row.get_button_count(0):
				if row.get_button_id(0, i) == 5:
					warnings_list.append(row.get_button_tooltip_text(0, i))
			return {"warnings": warnings_list, "warning_source": "scene_dock"}
		var child = row.get_first_child()
		while child:
			pending.append(child)
			child = child.get_next()
	return {"warnings": null, "warning_source": "not_in_scene_dock"}


func focus(root, a):
	var denied = host.require()
	if denied:
		return denied
	if EditorInterface.is_playing_scene():
		return C.error("PLAYING")
	var n = C.node(root, a.path)
	if not n or not (n is Node3D or n is CanvasItem):
		return C.error("USE_CANVAS_ITEM_OR_NODE3D")
	var tree = _scene_tree()
	if not tree or not tree.has_signal("item_icon_double_clicked"):
		return C.error("NATIVE_FOCUS_UNAVAILABLE", "Select node and press F in the viewport")
	var screen = "3D" if n is Node3D else "2D"
	EditorInterface.set_main_screen_editor(screen)
	var selection = EditorInterface.get_selection()
	selection.clear()
	EditorInterface.edit_node(n)
	if not n in selection.get_selected_nodes():
		selection.add_node(n)
	var row = tree.get_selected()
	if not row or row.get_metadata(0) != n.get_path():
		return C.error(
			"NATIVE_FOCUS_NOT_SELECTED", "Wait for the Scene dock to select this node, or clear its filter"
		)
	tree.emit_signal("item_icon_double_clicked")
	return {"focused": a.path, "screen": screen, "hint": "Capture the viewport on the next rendered frame."}


func zoom2d(_root, a):
	var denied = host.require()
	if denied:
		return denied
	if EditorInterface.is_playing_scene():
		return C.error("PLAYING")
	EditorInterface.set_main_screen_editor("2D")
	var widgets = EditorInterface.get_editor_main_screen().find_children("*", "EditorZoomWidget", true, false)
	for widget in widgets:
		if (
			not widget.is_visible_in_tree()
			or not widget.has_method("set_zoom")
			or not widget.has_signal("zoom_changed")
		):
			continue
		widget.set_zoom(float(a.factor))
		widget.emit_signal("zoom_changed", widget.get_zoom())
		return {"zoom": widget.get_zoom()}
	return C.error("NATIVE_ZOOM_UNAVAILABLE", "Zoom in the 2D viewport")


func clip(root, a):
	var player = C.node(root, a.path)
	if not player is AnimationPlayer:
		return C.error("NOT_ANIMATION_PLAYER")
	if not a.name:
		return {
			"clips": C.pack(player.get_animation_list()),
			"root": str(player.root_node),
			"autoplay": str(player.autoplay)
		}
	if not player.has_animation(a.name):
		return C.error("NO_CLIP")
	var anim = player.get_animation(a.name)
	var items = []
	var index = int(a.track)
	if index < 0:
		for i in anim.get_track_count():
			items.append(
				{
					"index": i,
					"path": str(anim.track_get_path(i)),
					"keys": anim.track_get_key_count(i),
					"type": anim.track_get_type(i),
					"enabled": anim.track_is_enabled(i)
				}
			)
	elif index < anim.get_track_count():
		for i in range(int(a.offset), mini(anim.track_get_key_count(index), int(a.offset + a.limit))):
			items.append(
				{
					"time": anim.track_get_key_time(index, i),
					"value": C.pack(anim.track_get_key_value(index, i))
				}
			)
		var total = anim.track_get_key_count(index)
		return {
			"items": items,
			"total": total,
			"next_offset": int(a.offset + a.limit) if a.offset + a.limit < total else null
		}
	else:
		return C.error("TRACK_NOT_FOUND")
	var result = _page(items, a)
	result["length"] = anim.length
	result["loop_mode"] = anim.loop_mode
	return result
