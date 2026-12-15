@tool
extends RefCounted

const C = preload("common.gd")
const Values = preload("values.gd")


func _init(plugin):
	for op in ["api", "preview", "layout", "clip"]:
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
