@tool
extends RefCounted

const C = preload("common.gd")
const SHORTCUTS = {
	"break": "break", "resume": "continue", "into": "step_into", "over": "step_over", "out": "step_out"
}
var host: EditorPlugin


func _init(plugin):
	host = plugin
	plugin.services["debugger"] = call_debugger


func _button(dock, action):
	var shortcut = EditorInterface.get_editor_settings().get_shortcut("debugger/" + SHORTCUTS[action])
	if shortcut == null:
		return null
	for button in dock.find_children("*", "Button", true, false):
		if button.shortcut == shortcut:
			return button
	return null


func _session_dock():
	# Match the unique enabled native control, not a localized label or UI index.
	var candidates = []
	for dock in EditorInterface.get_base_control().get_tree().root.find_children(
		"*", "ScriptEditorDebugger", true, false
	):
		var pause = _button(dock, "break")
		var resume = _button(dock, "resume")
		if pause and resume and (not pause.disabled or not resume.disabled):
			candidates.append(dock)
	return candidates[0] if candidates.size() == 1 else null


func _stack(dock):
	for tree in dock.find_children("*", "Tree", true, false):
		var root = tree.get_root()
		var row = root.get_first_child() if root else null
		if row:
			var meta = row.get_metadata(0)
			if (
				meta is Dictionary
				and meta.has("frame")
				and meta.has("line")
				and meta.has("file")
				and meta.has("function")
			):
				return tree
	return null


func call_debugger(_root, a):
	var denied = host.require("play")
	if denied:
		return denied
	if not host.playing.pending:
		return C.error("NOT_OUR_SESSION")
	var active = []
	for session in host.debugger_view.get_sessions():
		if session.is_active():
			active.append(session)
	if active.size() != 1:
		return C.error("NEED_ONE_DEBUG_SESSION")
	var session = active[0]
	var dock = _session_dock()
	var result = {"paused": session.is_breaked(), "steppable": session.is_debuggable()}
	if not dock:
		if a.action == "status":
			return result
		return C.error("NATIVE_DEBUG_UI_UNAVAILABLE")
	if a.action in SHORTCUTS:
		var button = _button(dock, a.action)
		if not button or button.disabled:
			return C.error("DEBUG_ACTION_UNAVAILABLE")
		button.emit_signal("pressed")
		return {"scheduled": a.action, "hint": "Poll debugger status, then stack and locals."}
	if not session.is_breaked():
		if a.action == "status":
			return result
		return C.error("DEBUGGER_NOT_PAUSED")
	var tree = _stack(dock)
	var frames = []
	var selected = -1
	if tree:
		var row = tree.get_root().get_first_child()
		while row:
			var frame = row.get_metadata(0)
			if not frame is Dictionary:
				break
			if row == tree.get_selected():
				selected = frame.frame
			if C.valid(frame.file):
				frames.append(
					{"index": frame.frame, "line": frame.line, "path": frame.file, "function": frame.function}
				)
				if a.action == "frame" and frame.frame == int(a.frame):
					row.select(0)
					return {"selected": a.frame, "hint": "Poll locals after debugger refresh."}
			row = row.get_next()
	if a.action == "frame":
		return C.error("FRAME_NOT_FOUND")
	result["frames"] = frames
	result["selected"] = selected
	if a.action == "locals":
		var vars = []
		var scopes = ["Locals/", "Members/"]
		for inspector in dock.find_children("*", "EditorDebuggerInspector", true, false):
			var object = inspector.get_edited_object()
			if not object:
				continue
			for p in object.get_property_list():
				if not scopes.any(func(scope): return p.name.begins_with(scope)):
					continue
				var name = str(p.name).uri_decode()
				if not C.private_name(name):
					vars.append(
						{"name": name, "type": type_string(p.type), "value": C.pack(object.get(p.name))}
					)
				if vars.size() >= 200:
					break
		result["variables"] = vars
	return result
