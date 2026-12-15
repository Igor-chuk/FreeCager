@tool
extends RefCounted

const C = preload("common.gd")
const Values = preload("values.gd")
const SOURCE = ["gd", "cager", "gdshader", "gdshaderinc", "cpp", "h", "hpp", "rs", "cs", "glsl"]
const SETTINGS = [
	"display/window/",
	"physics/2d/",
	"physics/3d/",
	"physics/common/",
	"rendering/cage/studio/",
	"rendering/cage/player/",
	"rendering/cage/optimization/",
	"rendering/cage/planar_reflections/",
	"rendering/anti_aliasing/",
	"rendering/environment/",
	"rendering/scaling_3d/",
	"rendering/lights_and_shadows/",
	"application/config/name",
	"application/run/main_scene",
	"layer_names/",
	"input/"
]
var host: EditorPlugin
var importing := false
var editor
var fs


func _init(plugin):
	host = plugin
	fs = EditorInterface.get_resource_filesystem()
	editor = EditorInterface.get_script_editor()
	for op in ["files", "source", "settings", "bindings", "dependencies", "folder"]:
		host.services[op] = Callable(self, op)


func _write(right := "edit") -> Dictionary:
	if host.require():
		return host.require()
	if host.require(right):
		return host.require(right)
	if EditorInterface.is_playing_scene():
		return C.error("PLAYING", "Stop the game first")
	if importing or fs.is_importing() or fs.is_scanning():
		return C.error("IMPORT_BUSY", "Wait for the FileSystem scan")
	return {}


func _page(items, a):
	return {
		"total": items.size(),
		"items": items.slice(int(a.offset), int(a.offset + a.limit)),
		"next_offset": int(a.offset + a.limit) if a.offset + a.limit < items.size() else null
	}


func files(_root, a):
	if a.action == "reveal":
		if host.require():
			return host.require()
		if (
			a.paths.size() != 1
			or not C.valid(a.paths[0])
			or not (FileAccess.file_exists(a.paths[0]) or DirAccess.dir_exists_absolute(a.paths[0]))
		):
			return C.error("NEED_ONE_PROJECT_PATH")
		EditorInterface.get_file_system_dock().navigate_to_path(a.paths[0])
		return {
			"revealed": a.paths[0],
			"hint":
			"Use the Filesystem dock's Move/Duplicate actions to preserve references. Rescan afterwards."
		}
	if a.action == "references":
		if a.paths.size() != 1 or not C.valid(a.paths[0]):
			return C.error("NEED_ONE_PROJECT_PATH")
		var asset = a.paths[0]
		var out = []
		var dirs = [fs.get_filesystem()]
		var offset = int(a.file_offset)
		var visited = 0
		while dirs:
			var dir = dirs.pop_back()
			for i in dir.get_subdir_count():
				var child = dir.get_subdir(i)
				if C.valid(child.get_path().trim_suffix("/")):
					dirs.append(child)
			for i in dir.get_file_count():
				var path = dir.get_file_path(i)
				if (
					not C.valid(path)
					or not path.get_extension() in ["tscn", "scn", "tres", "res", "gd", "cager"]
				):
					continue
				visited += 1
				if visited <= offset:
					continue
				if visited > offset + 1500:
					var result = _page(out, a)
					result["next_file_offset"] = offset + 1500
					return result
				for dep in ResourceLoader.get_dependencies(path):
					if dep.split("::")[-1] == asset:
						out.append({"dependent": path, "reference": asset})
						break
		var result = _page(out, a)
		result["next_file_offset"] = null
		result["limits"] = "Indexed dependencies only; files search can find hard-coded paths not tracked by ResourceLoader"
		return result
	if a.action in ["rescan", "reimport"]:
		var denied = _write()
		if denied:
			return denied
		if a.action == "rescan":
			fs.scan()
			return {"scheduled": true}
		if not a.paths or a.paths.size() > 50:
			return C.error("EXPECTED_1_TO_50_IMPORTS")
		for path in a.paths:
			if (
				not C.valid(path)
				or not C.valid(path + ".import")
				or not FileAccess.file_exists(path + ".import")
			):
				return C.error("NOT_IMPORTED", path)
		importing = true
		fs.reimport_files(PackedStringArray(a.paths))
		importing = false
		return {"reimported": a.paths}
	var matches = []
	var pending = [fs.get_filesystem()]
	var index = 0
	var budget = 8388608
	var query = a.query.to_lower()
	if a.action == "search" and not query:
		return C.error("SEARCH_QUERY_REQUIRED")
	while pending:
		var dir = pending.pop_back()
		for i in dir.get_subdir_count():
			var child = dir.get_subdir(i)
			if (
				not child.get_path().to_lower().begins_with("res://addons/freecager_mcp/")
				and not child.get_name().begins_with(".")
			):
				pending.append(child)
		for i in dir.get_file_count():
			var path = dir.get_file_path(i)
			var type = str(dir.get_file_type(i))
			if not a.base.is_empty() and not path.begins_with(a.base):
				continue
			if not C.valid(path):
				continue
			if a.action == "list":
				if query.is_empty() or query in path.to_lower() or query in type.to_lower():
					matches.append(
						{"path": path, "type": type, "import_valid": dir.get_file_import_is_valid(i)}
					)
			elif path.get_extension() in SOURCE:
				if index < a.file_offset:
					index += 1
					continue
				var file = FileAccess.open(path, FileAccess.READ)
				if file and file.get_length() <= 1000000:
					budget -= file.get_length()
					if budget < 0:
						break
					var lines = file.get_as_text().split("\n")
					for j in lines.size():
						if query in lines[j].to_lower() and not C.private_name(lines[j]):
							matches.append({"path": path, "line": j + 1, "text": lines[j].left(320)})
				index += 1
		if budget < 0:
			break
	var result = _page(matches, a)
	result["next_file_offset"] = index if budget < 0 else null
	return result


func folder(_root, a):
	var denied = _write()
	if denied:
		return denied
	if not C.valid(a.path) or DirAccess.dir_exists_absolute(a.path):
		return C.error("INVALID_OR_EXISTING_FOLDER")
	var err = DirAccess.make_dir_absolute(a.path)
	if err != OK:
		return C.error("CREATE_FAILED", error_string(err))
	fs.scan()
	return {"created": a.path}


func dependencies(_root, a):
	if not C.valid(a.path) or not ResourceLoader.exists(a.path):
		return C.error("INVALID_RESOURCE_PATH")
	var paths = []
	for dep in ResourceLoader.get_dependencies(a.path):
		var path = dep.split("::")[-1]
		if C.valid(path):
			paths.append(path)
	return {"path": a.path, "type": fs.get_file_type(a.path), "dependencies": paths}


func _syntax(text, path):
	# A non-tool GDScript parser pass; the project author must trust the source.
	var probe = GDScript.new()
	# Use the canonical source identity for class_name and relative preload.
	# Unlike resource_path/take_over_path, this does not take the live cache slot.
	probe.set_path_cache(path)
	probe.source_code = text
	var err = probe.reload()
	probe.set_path_cache("")
	return {
		"valid": err == OK,
		"message": error_string(err),
		"hint": "See logs(errors_only=true) for compiler lines"
	}


func source(_root, a):
	var path = a.path
	if a.action == "tabs":
		var tabs = []
		for script in editor.get_open_scripts():
			if script and C.valid(script.resource_path, SOURCE):
				tabs.append(script.resource_path)
		var active = editor.get_current_script()
		var result = {
			"open": tabs,
			"unsaved": C.pack(editor.get_unsaved_files()),
			"breakpoints": C.pack(editor.get_breakpoints()),
			"current": null
		}
		if active and C.valid(active.resource_path, SOURCE):
			result.current = active.resource_path
			var base = editor.get_current_editor().get_base_editor()
			if base is CodeEdit:
				result["cursor_line"] = base.get_caret_line() + 1
				result["selected"] = C.pack(base.get_selected_text())
				result["buffer"] = _lines(base.text, a)
		return result
	if not C.valid(path, SOURCE):
		return C.error("INVALID_SOURCE_PATH")
	var ext = path.get_extension()
	var exists = FileAccess.file_exists(path)
	var file = FileAccess.open(path, FileAccess.READ) if exists else null
	if exists and (not file or file.get_length() > 1000000):
		return C.error("SOURCE_UNREADABLE_OR_OVER_1MB")
	var current = file.get_as_text() if exists else ""
	file = null
	var sha = FileAccess.get_sha256(path) if exists else ""
	var dirty = path in editor.get_unsaved_files()
	if a.action == "read":
		if not exists:
			return C.error("NOT_FOUND")
		var result = _lines(current, a)
		result["sha256"] = sha
		result["unsaved_editor_buffer"] = dirty
		return result
	var denied = _write("edit" if a.action in ["open", "close_clean", "breakpoint"] else "code")
	if denied:
		return denied
	if a.action == "open":
		if not exists or not ext in ["gd", "cager"]:
			return C.error("USE_EXISTING_SCRIPT")
		var script = ResourceLoader.load(path)
		if not script is Script:
			return C.error("INVALID_SCRIPT")
		EditorInterface.edit_script(script, int(a.line), 1)
		return {"opened": path}
	if dirty:
		return C.error("UNSAVED_SCRIPT", "Review active buffer via source tabs; save or close in editor")
	if a.action in ["close_clean", "breakpoint"]:
		var active = editor.get_current_script()
		if not active or active.resource_path != path:
			return C.error("OPEN_SCRIPT_FIRST")
		var base = editor.get_current_editor().get_base_editor()
		if not base is CodeEdit:
			return C.error("NOT_CODE_EDITOR")
		if a.action == "breakpoint":
			if a.line > base.get_line_count() or not a.enabled is bool:
				return C.error("NEED_LINE_AND_ENABLED")
			base.set_line_as_breakpoint(int(a.line) - 1, a.enabled)
			return {
				"breakpoints": C.pack(editor.get_breakpoints()),
				"line": a.line,
				"enabled": base.is_line_breakpointed(int(a.line) - 1)
			}
		if (
			not exists
			or sha != a.expected_sha256
			or base.text.replace("\r\n", "\n") != current.replace("\r\n", "\n")
		):
			return C.error(
				"BUFFER_OR_FILE_CHANGED", "Only an identical saved tab with the disk hash can be closed"
			)
		if editor.close_file(path) != OK:
			return C.error("CLOSE_FAILED")
		return {"closed": path}
	if a.action == "replace":
		if not exists or not a.match_text or current.count(a.match_text) != 1:
			return C.error("NEED_ONE_EXACT_MATCH")
		if C.private_name(a.match_text):
			return C.error("PROTECTED_SOURCE")
		a.text = current.replace(a.match_text, a.text)
	elif a.action == "write" and C.private_name(current):
		return C.error(
			"PROTECTED_SOURCE", "The file contains redactions. Use replace on a unique non-sensitive segment."
		)
	if (
		path.begins_with("res://addons/")
		or "@tool" in current
		or "@tool" in a.text
		or "_static_init" in a.text
		or "_static_init" in current
	):
		return C.error("PROTECTED_SOURCE", "No plugin, tool or static initializer authoring")
	if a.action == "validate":
		if not ext in ["gd", "cager"]:
			return C.error("VALIDATION_REQUIRES_GD_OR_CAGER")
		return _syntax(a.text if a.text else current, path)
	if not a.action in ["write", "replace"] or not a.text.strip_edges():
		return C.error("EXPECTED_SOURCE")
	if exists and (not a.expected_sha256 or sha != a.expected_sha256):
		return C.error("STALE_SOURCE", "Read again and supply expected_sha256")
	if not exists and a.expected_sha256:
		return C.error("NOT_FOUND")
	for script in editor.get_open_scripts():
		if script and script.resource_path == path:
			return C.error(
				"OPEN_SCRIPT",
				"Use close_clean on a saved active script with expected_sha256, or close the tab manually"
			)
	if a.text.to_utf8_buffer().size() > 1000000:
		return C.error("SOURCE_OVER_1MB")
	if ext in ["gd", "cager"]:
		var check = _syntax(a.text, path)
		if not check.valid:
			return C.error("PARSE_ERROR", "No change; use logs(errors_only=true)")
	var temp = path.get_base_dir().path_join(
		".mcp-" + Crypto.new().generate_random_bytes(12).hex_encode() + ".tmp"
	)
	var output = FileAccess.open(temp, FileAccess.WRITE)
	if not output:
		return C.error("WRITE_FAILED")
	output.store_string(a.text)
	output.close()
	if (
		FileAccess.get_sha256(temp) != a.text.sha256_text()
		or (FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "") != sha
	):
		DirAccess.remove_absolute(temp)
		return C.error("DISK_CHANGED")
	var err = DirAccess.rename_absolute(temp, path)
	if err != OK:
		return C.error("WRITE_FAILED", error_string(err))
	fs.update_file(path)
	var info = {"written": path, "sha256": FileAccess.get_sha256(path)}
	if ext in ["gd", "cager"]:
		var script = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
		info["valid"] = script is Script and not script.is_tool() and script.get_instance_base_type() != ""
	return info


func _lines(text, a):
	var lines = text.split("\n")
	var start = int(a.line) - 1
	var excerpt = []
	for i in range(start, mini(start + int(a.count), lines.size())):
		excerpt.append("[redacted]" if C.private_name(lines[i]) else lines[i])
	return {"line": start + 1, "total_lines": lines.size(), "text": "\n".join(excerpt)}


func _allowed(key):
	if C.private_name(key):
		return false
	for prefix in SETTINGS:
		if key == prefix or (prefix.ends_with("/") and key.begins_with(prefix)):
			return true
	return false


func _persist(key, value, a):
	var denied = _write()
	if denied:
		return denied
	if not a.confirm or not a.expected_sha256:
		return C.error("REVIEW_CONFIG", "Read settings first and pass expected_sha256 and confirm=true")
	if (
		not C.valid("res://project.godot")
		or FileAccess.get_sha256("res://project.godot") != a.expected_sha256
	):
		return C.error("STALE_CONFIG")
	var old = ProjectSettings.get_setting(key)
	ProjectSettings.set_setting(key, value)
	var err = ProjectSettings.save()
	if err:
		ProjectSettings.set_setting(key, old)
		return C.error("SAVE_FAILED", error_string(err))
	return {
		"saved": key,
		"previous": C.pack(old),
		"current": C.pack(value),
		"sha256": FileAccess.get_sha256("res://project.godot")
	}


func settings(_root, a):
	var list = []
	for p in ProjectSettings.get_property_list():
		if not _allowed(p.name):
			continue
		var value = ProjectSettings.get_setting(p.name)
		if a.action == "set" and p.name == a.key:
			if a.key.begins_with("input/"):
				return C.error("USE_BINDINGS")
			if (
				a.key == "application/run/main_scene"
				and (
					not a.value is String
					or not C.valid(a.value, ["tscn", "scn"])
					or not FileAccess.file_exists(a.value)
				)
			):
				return C.error("INVALID_MAIN_SCENE")
			var codec = Values.new()
			var new_value = codec.convert_value(typeof(value), a.value)
			if codec.failure:
				return codec.failure
			if new_value is Resource:
				return C.error("UNSUPPORTED_SETTING")
			return _persist(a.key, new_value, a)
		if a.query.is_empty() or a.query.to_lower() in p.name.to_lower():
			list.append(
				{
					"name": p.name,
					"value": C.pack(value),
					"type": type_string(typeof(value)),
					"hint": p.hint_string.left(250)
				}
			)
	if a.action == "set":
		return C.error("UNSUPPORTED_SETTING")
	var result = _page(list, a)
	result["sha256"] = FileAccess.get_sha256("res://project.godot")
	return result


func bindings(_root, a):
	if not a.name.is_valid_identifier() or a.name.begins_with("ui_") or C.private_name(a.name):
		return C.error("USE_CUSTOM_ACTION_NAME")
	var events = []
	for name in a.keys:
		var code = OS.find_keycode_from_string(name)
		if code in [KEY_NONE, KEY_UNKNOWN]:
			return C.error("UNKNOWN_KEY", name)
		var event = InputEventKey.new()
		event.physical_keycode = code
		events.append(event)
	for button in a.mouse:
		if button < 1 or button > 9:
			return C.error("INVALID_MOUSE_BUTTON")
		var event = InputEventMouseButton.new()
		event.button_index = int(button)
		events.append(event)
	for button in a.gamepad:
		if button < 0 or button > 20:
			return C.error("INVALID_GAMEPAD_BUTTON")
		var event = InputEventJoypadButton.new()
		event.button_index = int(button)
		events.append(event)
	if events.is_empty():
		return C.error("BIND_AT_LEAST_ONE_INPUT")
	return _persist("input/" + a.name, {"deadzone": a.deadzone, "events": events}, a)
