@tool
extends RefCounted

# One editor per checkout. A fresh session ID makes old requests non-replayable
# on restarts; access control is the local OS account, not this ID.
const BASE = "res://.godot/freecager_mcp"
var folder := ""
var session := ""
var last_beat := 0.0
var last_poll := 0
var callback: Callable
var busy := false
var launch_id := ""


func start(target: String, dispatch: Callable) -> bool:
	var path := "res://"
	for segment in [".godot", "freecager_mcp", target]:
		var parent = DirAccess.open(path)
		if not parent or parent.is_link(segment):
			return false
		if not parent.dir_exists(segment) and parent.make_dir(segment) != OK:
			return false
		path = path.path_join(segment)
		if OS.get_name() != "Windows" and segment != ".godot":
			FileAccess.set_unix_permissions(path, 448)
	folder = path
	callback = dispatch
	session = Crypto.new().generate_random_bytes(16).hex_encode()
	var old = read(folder + "/session")
	if (
		old
		and old.get("launch", "") == launch_id
		and Time.get_unix_time_from_system() - old.get("updated", 0) < 10
	):
		folder = ""
		return false
	beat()
	return true


static func read(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var base = DirAccess.open(path.get_base_dir())
	if not base or base.is_link(path.get_file()):
		return {}
	var file = FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 1000000:
		return {}
	var value = JSON.parse_string(file.get_as_text())
	return value if value is Dictionary else {}


func send(name: String, value: Dictionary) -> void:
	var tmp = folder.path_join(Crypto.new().generate_random_bytes(16).hex_encode() + ".part")
	var file = FileAccess.open(tmp, FileAccess.WRITE)
	if not file:
		return
	var output = JSON.stringify(value)
	if output.to_utf8_buffer().size() > 11500000:
		output = '{"error":"REPLY_TOO_LARGE","hint":"Request fewer items or smaller images."}'
	file.store_string(output)
	file.close()
	DirAccess.rename_absolute(tmp, folder.path_join(name))


func beat() -> void:
	last_beat = Time.get_unix_time_from_system()
	send("session", {"session": session, "updated": last_beat, "launch": launch_id})


func tick() -> void:
	if busy or folder == "" or Time.get_ticks_msec() - last_poll < 24:
		return
	last_poll = Time.get_ticks_msec()
	if Time.get_unix_time_from_system() - last_beat > 1:
		if read(folder + "/session").get("session") != session:
			folder = ""
			return
		beat()
	for filename in DirAccess.get_files_at(folder):
		if (
			not filename.ends_with(".in")
			or filename.length() != 35
			or not filename.left(32).is_valid_hex_number()
		):
			continue
		var request = read(folder.path_join(filename))
		DirAccess.remove_absolute(folder.path_join(filename))
		if request.get("session") != session or request.get("expires", 0) < Time.get_unix_time_from_system():
			continue
		if request.get("op") is String and request.get("args") is Dictionary:
			busy = true
			var response = callback.call(request.op, request.args)
			busy = false
			send(
				filename.left(32) + ".out",
				response if response is Dictionary else {"error": "INTERNAL_ERROR"}
			)
		break


func stop() -> void:
	if folder != "" and read(folder + "/session").get("session") == session:
		DirAccess.remove_absolute(folder + "/session")
	folder = ""
