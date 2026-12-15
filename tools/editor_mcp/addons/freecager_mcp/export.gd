@tool
extends EditorExportPlugin

const C = preload("common.gd")
const FOLDER = "res://.godot/freecager_mcp/artifacts"
var platforms := {}
var export_omissions: Array[Dictionary] = []
var host: EditorPlugin


func _init(plugin):
	host = plugin
	plugin.services["export_data"] = export_data


func _get_name() -> String:
	return "FreeCagerMCPCatalog"


func _get_export_options(platform) -> Array[Dictionary]:
	platforms[platform.get_os_name()] = platform
	return []


func _export_begin(_features, _debug, _path, _flags):
	# Native export serializes current ProjectSettings into project.binary.
	# Omit just our editor-only autoload for that synchronous serialization.
	# Never save settings to disk here, and never touch foreign collisions.
	var saved = {}
	if host.probe_status().get("owned", false):
		var key = host.PROBE_KEY
		saved = {"value": ProjectSettings.get_setting(key), "order": ProjectSettings.get_order(key)}
		ProjectSettings.set_setting(key, null)
	export_omissions.append(saved)


func _export_file(path, _type, _features):
	if (
		path in [host.PROBE_PATH, host.PROBE_PATH + ".uid"]
		and export_omissions.any(func(entry): return not entry.is_empty())
	):
		skip()


func _export_end():
	if export_omissions.is_empty():
		return
	var saved = export_omissions.pop_back()
	if saved and not ProjectSettings.has_setting(host.PROBE_KEY):
		ProjectSettings.set_setting(host.PROBE_KEY, saved.value)
		ProjectSettings.set_order(host.PROBE_KEY, saved.order)


func _directory() -> bool:
	var path = "res://"
	for segment in [".godot", "freecager_mcp", "artifacts"]:
		var dir = DirAccess.open(path)
		if not dir or dir.is_link(segment):
			return false
		if not dir.dir_exists(segment) and dir.make_dir(segment) != OK:
			return false
		path = path.path_join(segment)
	if OS.get_name() != "Windows":
		FileAccess.set_unix_permissions(path, 448)
	return path == FOLDER


func export_data(_root, a):
	var known = []
	var matches = []
	for key in platforms:
		var platform = platforms[key]
		for preset in platform.get_current_presets():
			var name = preset.get_preset_name()
			if C.private_name(name):
				continue
			known.append({"name": name, "platform": key, "runnable": preset.is_runnable()})
			if a.preset == name and (a.platform.is_empty() or a.platform == key):
				matches.append([platform, preset])
	if a.action == "list":
		return {
			"presets": known,
			"hint": "Create presets in Project → Export; details and credentials are not exposed."
		}
	var denied = host.require("edit")
	if denied:
		return denied
	if host.require("code"):
		return C.error("PERMISSION_REQUIRED", "Trusted export plugins can run; enable code as well as edit.")
	if not a.confirm:
		return C.error("CONFIRM_LOCAL_EXPORT", "Review the preset's included project data, then confirm=true")
	if matches.size() != 1:
		return C.error("NEED_ONE_PRESET")
	var fs = EditorInterface.get_resource_filesystem()
	if EditorInterface.is_playing_scene() or fs.is_scanning() or fs.is_importing():
		return C.error("EDITOR_BUSY", "Stop play and wait for imports")
	if (
		EditorInterface.get_unsaved_scenes().size()
		or EditorInterface.get_script_editor().get_unsaved_files().size()
	):
		return C.error("DIRTY_EDITOR", "Export only exports saved data")
	var preset = matches[0][1]
	if preset.get_include_filter() or preset.get_encrypt_pck() or preset.get_encrypt_directory():
		return C.error(
			"USE_STANDARD_PACK_PRESET", "Use native Project → Export for custom inclusions or encryption"
		)
	if (
		not a.name.is_valid_filename()
		or a.name.begins_with(".")
		or C.private_name(a.name)
		or not a.name.ends_with(".pck")
	):
		return C.error("USE_PCK_BASENAME")
	if not _directory():
		return C.error("UNSAFE_ARTIFACT_DIRECTORY")
	var dir = DirAccess.open(FOLDER)
	if dir.is_link(a.name) or dir.file_exists(a.name) or dir.dir_exists(a.name):
		return C.error("OUTPUT_EXISTS")
	var temporary = FOLDER.path_join(".mcp-" + Crypto.new().generate_random_bytes(12).hex_encode() + ".pck")
	var platform = matches[0][0]
	platform.clear_messages()
	var err = platform.export_pack(preset, false, temporary)
	var notes = []
	for i in mini(platform.get_message_count(), 30):
		notes.append({"kind": platform.get_message_type(i), "message": C.pack(platform.get_message_text(i))})
	var final_path = FOLDER.path_join(a.name)
	if err == OK and not dir.file_exists(a.name) and not dir.is_link(a.name):
		err = DirAccess.rename_absolute(temporary, final_path)
	if err != OK or not FileAccess.file_exists(final_path):
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)
		return {"error": "PACK_FAILED", "hint": error_string(err), "messages": notes}
	var fd = FileAccess.open(final_path, FileAccess.READ)
	if not fd or fd.get_buffer(4).get_string_from_ascii() != "GDPC":
		return C.error("INVALID_PACK")
	return {
		"file": final_path,
		"bytes": fd.get_length(),
		"sha256": FileAccess.get_sha256(final_path),
		"messages": notes
	}
