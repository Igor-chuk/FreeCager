extends Node

# Dormant in all exports. No networking, arbitrary method invocation, eval,
# mutation of arbitrary runtime objects or machine-wide input injection.
const Channel = preload("channel.gd")
const C = preload("common.gd")
const Log = preload("events.gd")
const TICKET = "res://.godot/freecager_mcp/editor/play"
var bridge = Channel.new()
var logbook = Log.new()
var frames := []
var releases := {}
var last := 0
var editor_session := ""
var paused_by_probe := false
var registered := false
var watch_state := {}
var last_sample := 0


func _ready():
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	if Engine.is_editor_hint() or not OS.has_feature("editor") or not OS.is_debug_build():
		return
	var ticket = Channel.read(TICKET)
	bridge.launch_id = ticket.get("launch", "")
	editor_session = ticket.get("session", "")
	if not _authorized() or Time.get_unix_time_from_system() > ticket.get("expires", 0):
		return
	if not bridge.start("game", dispatch):
		return
	OS.add_logger(logbook)
	registered = true
	set_process(true)


func _authorized():
	var editor = Channel.read(Channel.BASE + "/editor/session")
	return (
		editor_session != ""
		and editor.get("session") == editor_session
		and Time.get_unix_time_from_system() - editor.get("updated", 0) < 15
		and bridge.launch_id != ""
		and Channel.read(TICKET).get("launch") == bridge.launch_id
	)


func _exit_tree():
	if registered:
		OS.remove_logger(logbook)
		registered = false
		bridge.stop()
		for event in releases.values():
			event.pressed = false
			Input.parse_input_event(event)
		releases.clear()
		if paused_by_probe:
			get_tree().paused = false


func _process(_delta):
	var now = Time.get_ticks_usec()
	if last:
		frames.append((now - last) / 1000.0)
		if frames.size() > 360:
			frames.pop_front()
	last = now
	if Engine.get_process_frames() % 30 == 0 and not _authorized():
		set_process(false)
		_exit_tree()
		return
	bridge.tick()
	if not watch_state.is_empty() and watch_state.running:
		_sample()


func dispatch(op: String, a: Dictionary):
	if not _authorized():
		return C.error("PLAY_PERMISSION_REVOKED")
	var root = get_tree().current_scene
	match op:
		"tree":
			return C.tree(root, a)
		"layout":
			var n = C.node(root, a.path)
			return C.layout(n, n.get_viewport() if n else null)
		"inspect":
			return C.inspect(C.node(root, a.path), a)
		"capture":
			return C.capture(get_viewport(), int(a.width))
		"graphics":
			return C.rt()
		"logs":
			return logbook.tail(a)
		"watch":
			return _watch(root, a)
		"performance":
			var times = frames.duplicate()
			times.sort()
			var stats = {}
			for percentile in [50, 95, 99]:
				stats["p%d_ms" % percentile] = (
					times[ceili(times.size() * percentile / 100.0) - 1] if times else null
				)
			stats["sample_count"] = times.size()
			stats["fps"] = Engine.get_frames_per_second()
			for name in [
				"TIME_PROCESS",
				"TIME_PHYSICS_PROCESS",
				"MEMORY_STATIC",
				"OBJECT_NODE_COUNT",
				"RENDER_TOTAL_DRAW_CALLS_IN_FRAME",
				"RENDER_TOTAL_PRIMITIVES_IN_FRAME",
				"PHYSICS_2D_ACTIVE_OBJECTS",
				"PHYSICS_3D_ACTIVE_OBJECTS"
			]:
				var monitor = ClassDB.class_get_integer_constant("Performance", name)
				stats[name.to_lower()] = Performance.get_monitor(monitor)
			if a.reset:
				frames.clear()
			return stats
		"runtime":
			if a.action == "pause":
				if not get_tree().paused:
					paused_by_probe = true
					get_tree().paused = true
			elif a.action == "resume":
				if not paused_by_probe:
					return C.error("NOT_PAUSED_BY_MCP")
				paused_by_probe = false
				get_tree().paused = false
			return {
				"scene": root.scene_file_path if root else null,
				"paused": get_tree().paused,
				"frame": Engine.get_process_frames(),
				"viewport": C.pack(get_viewport().get_visible_rect().size),
				"actions":
				C.pack(InputMap.get_actions().filter(func(action): return not action.begins_with("ui_"))),
				"builtins":
				C.pack(InputMap.get_actions().filter(func(action): return action.begins_with("ui_")))
			}
		"input":
			return _input_event(a)
	return C.error("UNKNOWN_GAME_OPERATION", op)


func _watch(root, a):
	if a.action == "clear":
		watch_state = {}
		return {"cleared": true}
	if a.action == "read":
		if not watch_state:
			return C.error("NO_WATCH")
		return watch_state
	var n = C.node(root, a.path)
	if not n:
		return C.error("NODE_NOT_FOUND")
	var allowed = []
	var fields = []
	for p in n.get_property_list():
		if C.private_name(p.name) or p.name.begins_with("_") or p.name == "script":
			continue
		if not p.usage & (PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		if (
			p.type
			in [
				TYPE_CALLABLE,
				TYPE_OBJECT,
				TYPE_RID,
				TYPE_SIGNAL,
				TYPE_DICTIONARY,
				TYPE_ARRAY,
				TYPE_PACKED_BYTE_ARRAY
			]
		):
			continue
		allowed.append(str(p.name))
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			fields.append({"name": p.name, "type": type_string(p.type), "value": C.pack(n.get(p.name))})
	if a.action == "fields":
		return {"variables": fields, "hint": "Use inspect for exported Inspector properties"}
	if a.action != "start" or not a.properties or a.properties.size() > 8:
		return C.error("NEED_1_TO_8_PROPERTIES")
	for key in a.properties:
		if not key in allowed:
			return C.error("UNSUPPORTED_FIELD", key)
	if watch_state and watch_state.running:
		return C.error("WATCH_BUSY", "Read or clear the previous watch")
	var now = Time.get_ticks_msec()
	watch_state = {
		"path": a.path,
		"id": str(n.get_instance_id()),
		"fields": a.properties,
		"started": now,
		"interval_ms": a.interval_ms,
		"count": a.count,
		"samples": [],
		"running": true
	}
	last_sample = -2001
	_sample()
	return watch_state


func _sample():
	var now = Time.get_ticks_msec()
	if now - last_sample < watch_state.interval_ms:
		return
	var n = C.node(get_tree().current_scene, watch_state.path)
	if not n or str(n.get_instance_id()) != watch_state.id:
		watch_state.running = false
		watch_state["reason"] = "NODE_CHANGED"
		return
	var row = {}
	for key in watch_state.fields:
		var value = C.pack(n.get(key))
		row[key] = value if JSON.stringify(value).length() <= 512 else "[too large]"
	watch_state.samples.append(
		{"ms": now - watch_state.started, "frame": Engine.get_process_frames(), "values": row}
	)
	watch_state.running = watch_state.samples.size() < watch_state.count
	last_sample = now


func _input_event(a):
	var event
	match a.kind:
		"action":
			if not InputMap.has_action(a.name):
				return C.error("UNKNOWN_ACTION", "See runtime for action names")
			event = InputEventAction.new()
			event.action = a.name
			event.strength = a.strength
		"key":
			var key = OS.find_keycode_from_string(a.name)
			if key == KEY_NONE or key == KEY_UNKNOWN:
				return C.error("UNKNOWN_KEY")
			event = InputEventKey.new()
			event.keycode = key
			event.physical_keycode = key
			if key >= 32 and key <= 126:
				event.unicode = key
		"click", "motion":
			event = InputEventMouseButton.new() if a.kind == "click" else InputEventMouseMotion.new()
			event.position = Vector2(a.x, a.y)
			event.global_position = event.position
			if a.kind == "click":
				event.button_index = int(a.button)
			else:
				event.relative = Vector2(a.dx, a.dy)
				Input.parse_input_event(event)
				return {"sent": "motion"}
		_:
			return C.error("INVALID_INPUT")
	var id = a.kind + ":" + a.name + ":" + str(a.button)
	event.pressed = a.phase != "release"
	Input.parse_input_event(event)
	if event.pressed:
		releases[id] = event
		_release_later(id, event, a.duration_ms if a.phase == "tap" else 10000)
	else:
		releases.erase(id)
	return {"sent": a.kind, "phase": a.phase, "name": a.name}


func _release_later(id, event, ms):
	await get_tree().create_timer(maxf(0.02, ms / 1000.0), true, false, true).timeout
	if releases.get(id) == event:
		var up = event.duplicate()
		up.pressed = false
		Input.parse_input_event(up)
		releases.erase(id)
