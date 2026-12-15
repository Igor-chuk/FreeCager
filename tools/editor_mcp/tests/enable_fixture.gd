@tool
extends EditorPlugin

const PROBE_PATH = "res://addons/freecager_mcp/probe.gd"
const KEY = "autoload/FreeCagerDebugProbe"
const REQUEST = "res://.test_probe_request"
const RESULT = "res://.test_probe_result"

var enabled_after_scan := false
var drafted := false
var discarded := false


func _process(_delta):
	if not enabled_after_scan:
		var fs = EditorInterface.get_resource_filesystem()
		var uid = ResourceLoader.get_resource_uid(PROBE_PATH)
		if fs.is_scanning() or fs.is_importing() or uid == ResourceUID.INVALID_ID or not ResourceUID.has_id(uid):
			return
		enabled_after_scan = true
		# The Project Settings → Plugins toggle calls this same native method.
		# Run after the scanner registered the UID, unlike a startup toggle.
		EditorInterface.set_plugin_enabled("freecager_mcp", true)
	if FileAccess.file_exists(REQUEST):
		var action = FileAccess.get_file_as_string(REQUEST).strip_edges()
		DirAccess.remove_absolute(REQUEST)
		match action:
			"enable": EditorInterface.set_plugin_enabled("freecager_mcp", true)
			"disable": EditorInterface.set_plugin_enabled("freecager_mcp", false)
			"foreign": add_autoload_singleton("FreeCagerDebugProbe", "res://foreign.gd")
			"missing_uid":
				var unknown = ResourceUID.id_to_text(ResourceUID.create_id())
				ProjectSettings.set_setting(KEY, "*" + unknown)
				ProjectSettings.save()
			"legacy":
				ProjectSettings.set_setting(KEY,"*" + PROBE_PATH)
				ProjectSettings.save()
			"clear_fixture":
				ProjectSettings.set_setting(KEY, null)
				ProjectSettings.save()
		var reply = FileAccess.open(RESULT, FileAccess.WRITE)
		reply.store_string(JSON.stringify({"action":action,"value":ProjectSettings.get_setting(KEY, null),"companion": ProjectSettings.get_setting("autoload/Companion",null)}))
		reply.close()
	var script_editor = EditorInterface.get_script_editor()
	if not drafted and FileAccess.file_exists("res://.test_unsaved"):
		drafted = true
		var editor = script_editor.get_current_editor().get_base_editor()
		editor.set_caret_line(1)
		editor.insert_text_at_caret("#UNSAVED_DRAFT ")
	if drafted and not discarded and FileAccess.file_exists("res://.test_discard"):
		discarded = true
		script_editor.close_file("res://draft.gd")
