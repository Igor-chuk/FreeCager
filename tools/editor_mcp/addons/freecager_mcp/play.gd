@tool
extends RefCounted

const C = preload("common.gd")
var host: EditorPlugin
var pending := false
var launched := 0


func _init(plugin):
	host = plugin
	plugin.services["play"] = play


func revoke():
	if pending and host.transport.folder:
		DirAccess.remove_absolute(host.transport.folder.path_join("play"))
	pending = false


func check():
	if (
		pending
		and (
			not host.rights.play
			or (Time.get_ticks_msec() - launched > 8000 and not EditorInterface.is_playing_scene())
		)
	):
		revoke()


func play(root, a):
	var denied = host.require("play")
	if denied:
		return denied
	if a.action == "stop":
		if not pending:
			return C.error("NOT_OUR_SESSION")
		EditorInterface.stop_playing_scene()
		revoke()
		return {"stopping": true}
	if EditorInterface.is_playing_scene() or pending:
		return C.error("ALREADY_PLAYING")
	if (
		EditorInterface.get_unsaved_scenes().size()
		or EditorInterface.get_script_editor().get_unsaved_files().size()
	):
		return C.error("DIRTY_EDITOR", "Save or review open local changes first. Play would autosave them.")
	if ProjectSettings.get_setting("autoload/" + host.PROBE, "").trim_prefix("*") != host.PROBE_PATH:
		return C.error("PROBE_NOT_INSTALLED", "Re-enable the plugin in Project Settings → Plugins")
	if a.action == "current" and (not root or not root.scene_file_path):
		return C.error("SAVE_SCENE_FIRST")
	if a.action == "custom" and (not C.valid(a.path, ["tscn", "scn"]) or not FileAccess.file_exists(a.path)):
		return C.error("INVALID_SCENE_PATH")
	if a.action == "main" and not ProjectSettings.get_setting("application/run/main_scene", ""):
		return C.error("NO_MAIN_SCENE")
	if not a.action in ["main", "current", "custom"]:
		return C.error("INVALID_ACTION")
	pending = true
	launched = Time.get_ticks_msec()
	host.transport.send(
		"play",
		{
			"session": host.transport.session,
			"launch": Crypto.new().generate_random_bytes(12).hex_encode(),
			"expires": Time.get_unix_time_from_system() + 60
		}
	)
	match a.action:
		"current":
			EditorInterface.play_current_scene()
		"custom":
			EditorInterface.play_custom_scene(a.path)
		"main":
			EditorInterface.play_main_scene()
	return {
		"starting": a.action,
		"hint": "Poll runtime until the game scene is ready; monitor editor logs for startup issues."
	}
