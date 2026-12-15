@tool
extends RefCounted


static func error(code: String, hint: String = "") -> Dictionary:
	return {"error": code, "hint": hint}


# Paths are strictly project-local, canonical, visible and free of links.
static func valid(path: String, extensions: Array = []) -> bool:
	if not path.begins_with("res://") or path.length() > 512 or "\\" in path or "::" in path:
		return false
	if not extensions.is_empty() and not path.get_extension().to_lower() in extensions:
		return false
	var base = "res://"
	for segment in path.substr(6).split("/"):
		if not segment.is_valid_filename() or segment.begins_with(".") or private_name(segment):
			return false
		var folder = DirAccess.open(base)
		if not folder or folder.is_link(segment):
			return false
		base = base.path_join(segment)
	return not path.to_lower().begins_with("res://addons/freecager_mcp/")


static func private_name(key: String) -> bool:
	for term in [
		"password",
		"credential",
		"secret",
		"api_key",
		"private_key",
		"access_token",
		"auth_token",
		"bearer ",
		"authorization:",
		"-----begin ",
		"client_secret",
		"apikey",
		"access_key",
		"refresh_token",
		"oauth_token",
		"password=",
		"export_presets.cfg",
		"override.cfg"
	]:
		if key.to_lower().contains(term):
			return true
	return false


static func node(root: Node, path: String):
	if (
		not root
		or path.is_empty()
		or path.begins_with("/")
		or ":" in path
		or "%" in path
		or ".." in path
		or path.length() > 1024
	):
		return null
	var found = root.get_node_or_null(NodePath(path))
	if found and (found == root or root.is_ancestor_of(found)):
		return found
	return null


static func pack(value, depth := 0):
	if depth > 5:
		return "[depth]"
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT:
			return value
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			return "[redacted]" if private_name(str(value)) else str(value).left(4096)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [value.x, value.y]
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return [value.x, value.y, value.z]
		TYPE_VECTOR4, TYPE_VECTOR4I:
			return [value.x, value.y, value.z, value.w]
		TYPE_RECT2, TYPE_RECT2I:
			return [value.position.x, value.position.y, value.size.x, value.size.y]
		TYPE_COLOR:
			return [value.r, value.g, value.b, value.a]
		TYPE_TRANSFORM3D:
			return [pack(value.basis.x), pack(value.basis.y), pack(value.basis.z), pack(value.origin)]
		TYPE_TRANSFORM2D:
			return [pack(value.x), pack(value.y), pack(value.origin)]
		TYPE_OBJECT:
			if not is_instance_valid(value):
				return null
			var data = {"class": value.get_class(), "id": str(value.get_instance_id())}
			if value is Resource:
				data["resource"] = value.resource_path if value.resource_path.begins_with("res://") else ""
				data["name"] = value.resource_name
			if value is InputEvent:
				data["input"] = value.as_text()
			return data
		TYPE_DICTIONARY:
			var data = {}
			for key in value:
				if data.size() == 100:
					break
				if not private_name(str(key)):
					data[str(key)] = pack(value[key], depth + 1)
			return data
		TYPE_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			var items = []
			for item in value:
				if items.size() == 80:
					break
				items.append(pack(item, depth + 1))
			return items
		TYPE_PACKED_BYTE_ARRAY:
			return {"bytes": value.size()}
	return str(value).left(256)


static func tree(root: Node, args: Dictionary) -> Dictionary:
	var start = node(root, args.get("path", "."))
	if not start:
		return error("NODE_NOT_FOUND", "Use '.' for the active root, or a child path relative to it.")
	var offset = int(args.get("offset", 0))
	var limit = clampi(int(args.get("limit", 100)), 1, 500)
	var depth = int(args.get("depth", 64))
	var query = args.get("query", "").to_lower()
	var stack = [[start, 0]]
	var out = []
	var count := 0
	while stack.size() > 0:
		var pair = stack.pop_back()
		var n = pair[0]
		var path = str(root.get_path_to(n))
		if query.is_empty() or query in path.to_lower() or query in n.get_class().to_lower():
			if count >= offset and out.size() < limit:
				var entry = {
					"path": path,
					"type": n.get_class(),
					"id": str(n.get_instance_id()),
					"children": n.get_child_count()
				}
				if n.scene_file_path:
					entry["source"] = n.scene_file_path
				if n.get_script():
					entry["script"] = n.get_script().resource_path
				if n is CanvasItem or n is Node3D:
					entry["visible"] = n.visible
				if n is Node3D or n is Node2D or n is Control:
					entry["position"] = pack(n.position)
				out.append(entry)
			count += 1
		if pair[1] < depth:
			for i in range(n.get_child_count() - 1, -1, -1):
				stack.append([n.get_child(i), pair[1] + 1])
	return {"nodes": out, "total": count, "next_offset": offset + limit if count > offset + limit else null}


static func inspect(target, args: Dictionary) -> Dictionary:
	if not target:
		return error("NOT_FOUND")
	for field in args.get("resource_chain", []):
		if (
			not field is String
			or private_name(field)
			or field == "script"
			or not field in target
			or not target.get(field) is Resource
			or target.get(field) is Script
		):
			return error("NOT_A_RESOURCE", str(field))
		target = target.get(field)
	var items = []
	var offset = int(args.get("offset", 0))
	var limit = clampi(int(args.get("limit", 70)), 1, 300)
	var count = 0
	var query = args.get("query", "").to_lower()
	for p in target.get_property_list():
		if (
			not p.usage & PROPERTY_USAGE_EDITOR
			or (not query.is_empty() and not query in p.name.to_lower())
			or private_name(p.name)
		):
			continue
		if count >= offset and items.size() < limit:
			var item = {
				"name": p.name,
				"type": type_string(p.type),
				"value": pack(target.get(p.name)),
				"hint_kind": int(p.hint),
				"read_only": bool(p.usage & PROPERTY_USAGE_READ_ONLY)
			}
			if target is Node and target.get(p.name) is Node:
				var origin = (
					target.get_tree().edited_scene_root
					if Engine.is_editor_hint()
					else target.get_tree().current_scene
				)
				var dest = target.get(p.name)
				if origin and (origin == dest or origin.is_ancestor_of(dest)):
					item["value"]["node"] = str(origin.get_path_to(dest))
			if p.hint_string:
				item["hint"] = p.hint_string.left(800)
			items.append(item)
		count += 1
	var data = {
		"object": pack(target),
		"properties": items,
		"total": count,
		"next_offset": offset + limit if count > offset + limit else null
	}
	if target is Node:
		data["groups"] = pack(target.get_groups())
		if target is OptionButton or target is ItemList:
			var labels = []
			for i in mini(target.get_item_count(), 300):
				labels.append(pack(target.get_item_text(i)))
			data["items"] = labels
			data["item_count"] = target.get_item_count()
		if target is TabContainer:
			data["current_tab"] = target.current_tab
		data["warnings"] = null
		data["warning_source"] = "editor_only"
		var signals = {}
		for sig in target.get_signal_list():
			var links = []
			for link in target.get_signal_connection_list(sig.name):
				if link.flags & Object.CONNECT_PERSIST:
					var object = link.callable.get_object()
					links.append(
						{
							"method": str(link.callable.get_method()),
							"target": str(target.get_path_to(object)) if object is Node else ""
						}
					)
			signals[sig.name] = links
		data["signals"] = signals
	if target is MeshInstance3D:
		data["cage_mirror"] = target.get_meta("cage_mirror", "inherit")
	if target is Node:
		data["cage_scene_trace"] = target.get_meta("_cage_scene_trace", 0)
	if target is AnimationPlayer:
		data["clips"] = pack(target.get_animation_list())
	if target is MeshInstance3D and target.mesh:
		data["surfaces"] = target.mesh.get_surface_count()
		data["aabb"] = str(target.get_aabb())
	if (
		target.has_method("get_status")
		and target.get_class() in ["CagePathTracer3D", "CageReflectionPlane3D"]
	):
		data["status"] = pack(target.call("get_status"))
	return data


static func capture(view: Viewport, width: int) -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return error("NO_DISPLAY", "Use a graphical editor and open the requested viewport.")
	if not view or not view.get_texture():
		return error("VIEWPORT_UNAVAILABLE")
	return image_result(view.get_texture().get_image(), width)


static func image_result(image: Image, width: int) -> Dictionary:
	if image and image.is_compressed() and image.decompress() != OK:
		return error("UNSUPPORTED_TEXTURE")
	if not image or image.is_empty() or image.get_width() <= 2 or image.get_height() <= 2:
		return error("NO_FRAME", "Switch to this workspace and retry after a rendered frame.")
	var original = image.get_size()
	if image.get_width() > width:
		image.resize(
			width, maxi(1, roundi(float(width) * original.y / original.x)), Image.INTERPOLATE_BILINEAR
		)
	return {
		"source_size": pack(original),
		"size": pack(image.get_size()),
		"_png": Marshalls.raw_to_base64(image.save_png_to_buffer())
	}


static func layout(n, view):
	if not n:
		return error("NODE_NOT_FOUND")
	if not view:
		return error("NO_VIEWPORT")
	var data = {"size": pack(view.get_visible_rect().size)}
	if n is CanvasItem:
		var transform = view.get_global_canvas_transform() * n.get_global_transform_with_canvas()
		data["visible"] = n.is_visible_in_tree()
		data["transform"] = pack(transform)
		data["pixel"] = pack(transform.origin)
		if n is Control:
			data["center"] = pack(transform * (n.size / 2))
			data["corners"] = [
				pack(transform.origin),
				pack(transform * Vector2(n.size.x, 0)),
				pack(transform * n.size),
				pack(transform * Vector2(0, n.size.y))
			]
			data["focus"] = n.has_focus()
	elif n is Node3D:
		data["world"] = pack(n.global_transform)
		data["visible"] = n.is_visible_in_tree()
		if n is VisualInstance3D:
			var bounds = n.global_transform * n.get_aabb()
			data["bounds"] = {"min": pack(bounds.position), "max": pack(bounds.end)}
		var camera = view.get_camera_3d()
		if camera:
			data["camera"] = {
				"world": pack(camera.global_transform),
				"fov": camera.fov,
				"near": camera.near,
				"far": camera.far
			}
			var behind = camera.is_position_behind(n.global_position)
			data["behind"] = behind
			if not behind:
				data["pixel"] = pack(camera.unproject_position(n.global_position))
		else:
			data["hint"] = "No 3D camera in this viewport"
	else:
		return error("USE_CANVAS_ITEM_OR_NODE3D")
	return data


static func rt() -> Dictionary:
	var data = {
		"renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"device": RenderingServer.get_video_adapter_name()
	}
	if Engine.has_singleton("CageGraphicsSettings"):
		data["cage"] = pack(Engine.get_singleton("CageGraphicsSettings").call("get_status"))
	else:
		data["cage"] = null
		data["hint"] = "Open this project in FreeCager RT Preview to inspect CAGE policies."
	return data
