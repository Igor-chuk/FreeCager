@tool
extends EditorPlugin

const Bridge = preload("channel.gd")
const PackExporter = preload("export.gd")
const Debug = preload("debug.gd")
const Access = preload("access.gd")
const Projects = preload("project.gd")
const PlayService = preload("play.gd")
const Author = preload("author.gd")
const C = preload("common.gd")
const Log = preload("events.gd")
const PROBE = "FreeCagerDebugProbe"
const PROBE_PATH = "res://addons/freecager_mcp/probe.gd"
const PROBE_KEY = "autoload/" + PROBE
const RIGHTS = ["edit", "play", "code"]
var transport = Bridge.new()
var logbook = Log.new()
var menu: MenuButton
var exporter
var debugger_view = EditorDebuggerPlugin.new()
var rights := {}
var debug
var access
var projects
var playing
var authoring
var services := {}
var scene_hashes := {}


# The editor may store an autoload as *res:// before import and *uid://
# after the FileSystem scan. Resolve without loading the target script.
func probe_status() -> Dictionary:
	if ProjectSettings.has_setting("autoload_prepend/" + PROBE):
		return {
			"state": "collision",
			"error": "PROBE_NAME_CONFLICT",
			"hint":
			"A prepended autoload uses FreeCagerDebugProbe. Rename the conflicting entry in Project Settings → Globals; it was not changed."
		}
	if not ProjectSettings.has_setting(PROBE_KEY):
		if not FileAccess.file_exists(PROBE_PATH):
			return {
				"state": "missing_file",
				"error": "PROBE_FILE_MISSING",
				"hint": "Update the MCP add-on in the closed project."
			}
		return {
			"state": "missing",
			"error": "PROBE_NOT_INSTALLED",
			"hint": "Re-enable FreeCager MCP in Project Settings → Plugins."
		}
	var raw = ProjectSettings.get_setting(PROBE_KEY)
	if not raw is String:
		return {
			"state": "collision",
			"error": "PROBE_NAME_CONFLICT",
			"hint":
			"FreeCagerDebugProbe has an unexpected autoload entry; review it in Project Settings → Globals."
		}
	var path = raw.trim_prefix("*")
	if path.begins_with("uid://"):
		var id = ResourceUID.text_to_id(path)
		if id == ResourceUID.INVALID_ID or not ResourceUID.has_id(id):
			return {
				"state": "unresolved_uid",
				"error": "PROBE_UID_UNRESOLVED",
				"hint":
				"FreeCagerDebugProbe's UID is not mapped. Wait for the FileSystem scan. If it stays unresolved, review the broken autoload under Project Settings → Globals and remove it manually before re-enabling MCP."
			}
		path = ResourceUID.get_id_path(id)
	if not path.begins_with("res://") or path.simplify_path() != PROBE_PATH:
		return {
			"state": "collision",
			"error": "PROBE_NAME_CONFLICT",
			"hint":
			"Another autoload uses FreeCagerDebugProbe. Rename it in Project Settings → Globals; it was not changed."
		}
	if not FileAccess.file_exists(PROBE_PATH):
		return {
			"state": "missing_file",
			"owned": true,
			"error": "PROBE_FILE_MISSING",
			"hint": "Update the MCP add-on in the closed project, then re-enable it."
		}
	return {
		"state": "ready",
		"owned": true,
		"stored_as": "uid" if raw.trim_prefix("*").begins_with("uid://") else "path"
	}


func _enable_plugin() -> void:
	var probe = probe_status()
	if probe.state == "missing":
		add_autoload_singleton(PROBE, PROBE_PATH)
	elif probe.has("error"):
		push_warning(probe.hint)


func _disable_plugin() -> void:
	if probe_status().get("owned", false):
		remove_autoload_singleton(PROBE)


func _enter_tree() -> void:
	menu = MenuButton.new()
	menu.tooltip_text = "Local editor MCP. Enable privileges only for a trusted client and project."
	add_control_to_container(CONTAINER_TOOLBAR, menu)
	var options = menu.get_popup()
	var requested = OS.get_environment("FREECAGER_MCP_PERMISSIONS").split(",")
	for key in RIGHTS:
		rights[key] = key in requested
		options.add_check_item(
			{
				"edit": "Allow editing & saving",
				"play": "Allow debug play & control",
				"code": "Allow trusted source writes (requires edit)"
			}[key]
		)
	options.index_pressed.connect(_toggle)
	_update_label()
	OS.add_logger(logbook)
	add_debugger_plugin(debugger_view)
	scene_changed.connect(_changed)
	scene_saved.connect(_saved)
	_changed(EditorInterface.get_edited_scene_root())
	_install_services()
	if not transport.start("editor", dispatch):
		menu.text = "MCP: offline"
		push_warning("MCP directory unavailable, linked or already in use.")
	set_process(true)


func _install_services():
	authoring = Author.new(self)
	playing = PlayService.new(self)
	projects = Projects.new(self)
	access = Access.new(self)
	debug = Debug.new(self)
	exporter = PackExporter.new(self)
	add_export_plugin(exporter)


func _changed(root):
	if (
		root
		and not root.get_instance_id() in scene_hashes
		and root.scene_file_path
		and C.valid(root.scene_file_path)
	):
		scene_hashes[root.get_instance_id()] = FileAccess.get_sha256(root.scene_file_path)


func _saved(path):
	for tab in EditorInterface.get_open_scene_roots():
		if tab and tab.scene_file_path == path and C.valid(path):
			scene_hashes[tab.get_instance_id()] = FileAccess.get_sha256(path)


func _toggle(index):
	rights[RIGHTS[index]] = not rights[RIGHTS[index]]
	_update_label()


func _update_label():
	var enabled = []
	for key in RIGHTS:
		menu.get_popup().set_item_checked(RIGHTS.find(key), rights[key])
		if rights[key]:
			enabled.append(key)
	menu.text = "MCP: " + ("read" if enabled.is_empty() else "+".join(enabled))


func _exit_tree() -> void:
	if playing:
		playing.revoke()
	transport.stop()
	if exporter:
		remove_export_plugin(exporter)
	remove_debugger_plugin(debugger_view)
	OS.remove_logger(logbook)
	remove_control_from_container(CONTAINER_TOOLBAR, menu)
	menu.queue_free()


func _process(_delta):
	if playing:
		playing.check()
	transport.tick()


func _status(root) -> Dictionary:
	var selected = []
	for n in EditorInterface.get_selection().get_selected_nodes():
		if root and (root == n or root.is_ancestor_of(n)):
			selected.append(str(root.get_path_to(n)))
	var history = EditorInterface.get_editor_undo_redo()
	var state = history.get_history_undo_redo(history.get_object_history_id(root)) if root else null
	var fs = EditorInterface.get_resource_filesystem()
	var debugger_sessions = []
	for session in debugger_view.get_sessions():
		if session.is_active():
			debugger_sessions.append(
				{"debuggable": session.is_debuggable(), "at_breakpoint": session.is_breaked()}
			)
	var selected_files = []
	for path in EditorInterface.get_selected_paths():
		if C.valid(path):
			selected_files.append(path)
	var inspected = EditorInterface.get_inspector().get_edited_object()
	var inspected_resource = (
		C.pack(inspected)
		if inspected is Resource and C.valid(inspected.resource_path.get_slice("::", 0))
		else null
	)
	return {
		"name": ProjectSettings.get_setting("application/config/name", ""),
		"editor": Engine.get_version_info().get("distribution_version", Engine.get_version_info().string),
		"permissions": rights,
		"probe": probe_status(),
		"open": EditorInterface.get_open_scenes(),
		"unsaved": EditorInterface.get_unsaved_scenes(),
		"scene": root.scene_file_path if root else null,
		"root": str(root.name) if root else null,
		"scene_id": str(root.get_instance_id()) if root else null,
		"version": state.get_version() if state else null,
		"inspected_resource": inspected_resource,
		"selected_files": selected_files,
		"debugger_sessions": debugger_sessions,
		"selected": selected,
		"playing": EditorInterface.is_playing_scene(),
		"playing_scene": EditorInterface.get_playing_scene(),
		"import_progress": fs.get_scanning_progress() if fs.is_scanning() else null,
		"rt": C.rt()
	}


func dispatch(op: String, a: Dictionary) -> Dictionary:
	var root = EditorInterface.get_edited_scene_root()
	match op:
		"forge_capabilities", "forge_inspect", "forge_view", "forge_edit", "forge_take", "forge_capture", "forge_export", "forge_render", "forge_shot":
			return authoring.forge(op, root, a)
		"status":
			return _status(root)
		"tree":
			return C.tree(root, a)
		"inspect":
			var n = C.node(root, a.path)
			var result = C.inspect(n, a)
			if not result.has("error") and a.resource_chain.is_empty():
				result.merge(Access.warnings(n), true)
			return result
		"logs":
			return logbook.tail(a)
		"graphics":
			return C.rt()
		"workspace":
			if require():
				return require()
			if not a.screen in ["2D", "3D", "Script"]:
				return C.error("UNKNOWN_SCREEN")
			EditorInterface.set_main_screen_editor(a.screen)
			return {"workspace": a.screen}
		"capture":
			match a.view:
				"2d":
					return C.capture(EditorInterface.get_editor_viewport_2d(), int(a.width))
				"3d":
					return C.capture(EditorInterface.get_editor_viewport_3d(int(a.index)), int(a.width))
				"editor":
					return C.capture(EditorInterface.get_base_control().get_viewport(), int(a.width))
		"classes":
			var names = []
			for name in ClassDB.get_class_list():
				if (
					(a.query.is_empty() or a.query.to_lower() in name.to_lower())
					and ClassDB.is_parent_class(name, a.base)
					and ClassDB.can_instantiate(name)
				):
					names.append(name)
			names.sort()
			return {"classes": names.slice(int(a.offset), int(a.offset + a.limit)), "total": names.size()}
	if op not in services:
		return C.error("UNKNOWN_OPERATION", op)
	return services[op].call(root, a)


func require(right := "edit") -> Dictionary:
	return (
		{}
		if rights.get(right, false)
		else C.error(
			"PERMISSION_REQUIRED",
			"Enable '%s' in the MCP toolbar of the trusted editor for this session." % right
		)
	)
