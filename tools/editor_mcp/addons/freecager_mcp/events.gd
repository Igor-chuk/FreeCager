@tool
extends Logger
const C = preload("common.gd")
var events := []
var serial := 0
var lock := Mutex.new()


func record(kind, message, file := "", line := 0) -> void:
	lock.lock()
	serial += 1
	events.append(
		{
			"n": serial,
			"ms": Time.get_ticks_msec(),
			"type": kind,
			"message": "[redacted]" if C.private_name(message) else message.left(1200),
			"source": file if file.begins_with("res://") else file.get_file(),
			"line": line
		}
	)
	if events.size() > 300:
		events.pop_front()
	lock.unlock()


func _log_error(
	_function: String,
	file: String,
	line: int,
	code: String,
	rationale: String,
	_notify: bool,
	kind: int,
	_traces: Array[ScriptBacktrace]
) -> void:
	record(
		["error", "warning", "script", "shader"][clampi(kind, 0, 3)],
		rationale if rationale else code,
		file,
		line
	)


func _log_message(message: String, error: bool) -> void:
	record("stderr" if error else "stdout", message.strip_edges())


func tail(args: Dictionary) -> Dictionary:
	var items = []
	lock.lock()
	for event in events:
		if (
			event.n > args.get("since", 0)
			and (not args.get("errors_only", false) or not event.type in ["stdout", "warning"])
		):
			items.append(event)
	var cursor = serial
	lock.unlock()
	return {"events": items.slice(-clampi(int(args.get("limit", 50)), 1, 200)), "cursor": cursor}
