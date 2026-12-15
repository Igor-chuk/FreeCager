@tool
extends RefCounted

const C = preload("common.gd")
const Values = preload("values.gd")
const Change = preload("change.gd")
var host: EditorPlugin
var stacks := {}
var snapshots := {}


func _init(plugin):
	host = plugin
	for op in ["scene", "edit", "history", "select", "snapshot", "asset"]:
		plugin.services[op] = Callable(self, op)


func _guard(root, args, right := "edit") -> Dictionary:
	var access = host.require(right)
	if access:
		return access
	if EditorInterface.is_playing_scene():
		return C.error("PLAYING", "Stop play before modifying the editor")
	if args.get("scene_id") and (not root or str(root.get_instance_id()) != args.scene_id):
		return C.error("STALE_SCENE", "The active scene changed; refresh status")
	if args.get("version") != null and (not root or args.version != _version(root)):
		return C.error("STALE_VERSION", "The user changed the scene; inspect before retrying")
	return {}


func _stack(root):
	var manager = EditorInterface.get_editor_undo_redo()
	return manager.get_history_undo_redo(manager.get_object_history_id(root))


func _version(root):
	var stack = _stack(root)
	return stack.get_version() if stack else null


func scene(root, a):
	var denied = _guard(root, a)
	if denied:
		return denied
	var path = a.get("path", "")
	if a.action == "save":
		if not root:
			return C.error("NO_SCENE")
		if not a.get("confirm"):
			return C.error(
				"CONFIRM_REQUIRED",
				"Review unsaved changes, then use confirm=true to save the complete active scene"
			)
		# The editor save path also invokes ScriptEditor's external-data save hook.
		# Never allow a scene save to commit a user-owned script draft (even when attached).
		var scripts = EditorInterface.get_script_editor().get_unsaved_files()
		if not scripts.is_empty():
			return C.error(
				"UNSAVED_SCRIPTS", "Save or review open script buffers in FreeCager before saving a scene."
			)
		for other in EditorInterface.get_unsaved_scenes():
			if other != root.scene_file_path:
				return (
					C
					. error(
						"OTHER_DIRTY_SCENE",
						"A different scene is unsaved. Save or review it first; scene saving can also flush external resources."
					)
				)
		if path and path != root.scene_file_path:
			if not C.valid(path, ["tscn"]) or FileAccess.file_exists(path):
				return C.error("USE_NEW_TSCN_PATH")
			EditorInterface.save_scene_as(path, false)
			if not FileAccess.file_exists(path):
				return C.error("SAVE_FAILED")
		else:
			path = root.scene_file_path
			if not C.valid(path, ["tscn", "scn"]):
				return C.error("USE_NEW_TSCN_PATH")
			if FileAccess.get_sha256(path) != host.scene_hashes.get(root.get_instance_id(), ""):
				return C.error("CHANGED_ON_DISK", "Resolve the conflict in FreeCager before saving")
			var err = EditorInterface.save_scene()
			if err != OK:
				return C.error("SAVE_FAILED", error_string(err))
		host._saved(path)
		return {"saved": path, "sha256": FileAccess.get_sha256(path)}
	if not C.valid(path, ["tscn", "scn"]):
		return C.error("INVALID_SCENE_PATH", "Use a canonical res:// path under an existing folder")
	if a.action == "create":
		if FileAccess.file_exists(path) or not path.ends_with(".tscn"):
			return C.error("USE_NEW_TSCN_PATH")
		if (
			not Values.allowed_node(a.root_type)
			or a.root_name.is_empty()
			or a.root_name != a.root_name.validate_node_name()
		):
			return C.error("INVALID_ROOT")
		var n = ClassDB.instantiate(a.root_type)
		n.name = a.root_name
		var packed = PackedScene.new()
		var err = packed.pack(n)
		n.free()
		if err == OK:
			err = ResourceSaver.save(packed, path)
		if err != OK:
			return C.error("CREATE_FAILED", error_string(err))
		EditorInterface.get_resource_filesystem().update_file(path)
	elif a.action != "open" or not FileAccess.file_exists(path):
		return C.error("SCENE_NOT_FOUND")
	EditorInterface.open_scene_from_path(path)
	return {"opening": path, "hint": "Wait for status.scene to match before editing."}


func select(root, a):
	var denied = _guard(root, a)
	if denied:
		return denied
	var selection = EditorInterface.get_selection()
	var nodes = []
	for path in a.paths:
		var n = C.node(root, path)
		if not n:
			return C.error("NODE_NOT_FOUND", path)
		nodes.append(n)
	selection.clear()
	if nodes.size() == 1:
		EditorInterface.edit_node(nodes[0])
	for n in nodes:
		if not n in selection.get_selected_nodes():
			selection.add_node(n)
	return {"selected": a.paths}


func edit(root, a):
	var denied = _guard(root, a)
	if denied:
		return denied
	if not root:
		return C.error("NO_SCENE")
	if not a.get("changes") is Array or a.changes.is_empty() or a.changes.size() > 128:
		return C.error("EXPECTED_1_TO_128_EDITS")
	var tx = Change.new()
	var result = tx.run(root, a.changes, host.rights.code, a.dry_run)
	if result.has("error") or a.dry_run:
		return result
	var id = root.get_instance_id()
	var stack = stacks.get(id, {"done": [], "undone": [], "version": _version(root)})
	if stack.version != _version(root):
		stack = {"done": [], "undone": []}
	var label = "MCP: " + a.label.left(80)
	tx.commit(label, true, false)
	stack["done"].append({"tx": tx, "title": label})
	if stack.done.size() > 50:
		stack.done.pop_front()
	stack.undone.clear()
	stack.version = _version(root)
	stack["latest"] = _stack(root).get_current_action_name()
	stacks[id] = stack
	result["version"] = stack.version
	result["scene_id"] = str(id)
	return result


func history(root, a):
	var denied = _guard(root, a)
	if denied:
		return denied
	if not root:
		return C.error("NO_SCENE")
	var stack = stacks.get(root.get_instance_id(), {})
	if not stack or _version(root) != stack.version or _stack(root).get_current_action_name() != stack.latest:
		return C.error("HISTORY_CHANGED", "Only undo contiguous MCP edits. Use the editor for other actions.")
	var undo = a.action == "undo"
	var source = stack.done if undo else stack.undone
	if not source:
		return C.error("NO_ACTION")
	var entry = source.pop_back()
	# EditorUndoRedoManager has no bound undo_history method in 4.7. Never
	# manipulate its inner UndoRedo: that would bypass the editor's saved stack.
	entry.tx.commit(("Reverse " if undo else "Restore ") + entry.title, not undo, true)
	var destination = stack.undone if undo else stack.done
	destination.append(entry)
	stack.version = _version(root)
	stack.latest = _stack(root).get_current_action_name()
	return {"action": a.action, "change": entry.title, "version": stack.version}


func snapshot(root, a):
	if not root:
		return C.error("NO_SCENE")
	var nodes = {}
	var todo = [root]
	while todo:
		if nodes.size() >= 5000:
			return C.error("SCENE_TOO_LARGE")
		var n = todo.pop_back()
		var entry = {
			"trace": n.get_meta("_cage_scene_trace", -1),
			"mirror": n.get_meta("cage_mirror", "inherit"),
			"class": n.get_class(),
			"groups": C.pack(n.get_groups())
		}
		for p in n.get_property_list():
			if (
				p.usage & PROPERTY_USAGE_STORAGE
				and p.usage & PROPERTY_USAGE_EDITOR
				and not C.private_name(p.name)
			):
				entry[p.name] = C.pack(n.get(p.name))
		var links = []
		for sig in n.get_signal_list():
			for link in n.get_signal_connection_list(sig.name):
				if link.flags & Object.CONNECT_PERSIST:
					var object = link.callable.get_object()
					if object is Node:
						links.append(
							[str(sig.name), str(root.get_path_to(object)), str(link.callable.get_method())]
						)
		if links:
			entry["signal_connections"] = links
		if n is AnimationPlayer:
			entry["animation_clips"] = C.pack(n.get_animation_list())
		nodes[str(root.get_path_to(n))] = entry
		todo.append_array(n.get_children())
	var id = root.get_instance_id()
	if a.action == "record":
		if snapshots.size() >= 4:
			snapshots.erase(snapshots.keys()[0])
		snapshots[a.name] = [id, nodes]
		return {"snapshot": a.name, "nodes": nodes.size(), "version": _version(root)}
	if not a.name in snapshots or snapshots[a.name][0] != id:
		return C.error("SNAPSHOT_NOT_FOUND")
	var prev = snapshots[a.name][1]
	var diff = []
	for path in nodes:
		if not path in prev:
			diff.append({"added": path})
		else:
			for prop in prev[path]:
				if prop not in nodes[path]:
					diff.append({"path": path, "property": prop, "from": prev[path][prop], "removed": true})
			for prop in nodes[path]:
				if prev[path].get(prop) != nodes[path][prop]:
					diff.append(
						{
							"path": path,
							"property": prop,
							"from": prev[path].get(prop),
							"to": nodes[path][prop]
						}
					)
	for path in prev:
		if not path in nodes:
			diff.append({"removed": path})
	return {"total": diff.size(), "diff": diff.slice(int(a.offset), int(a.offset + a.limit))}


func asset(_root, a):
	var path = a.path
	if a.action == "create":
		var denied = _guard(_root, a)
		if denied:
			return denied
		if not C.valid(path, ["tres"]) or FileAccess.file_exists(path):
			return C.error("USE_NEW_TRES_PATH")
		var codec = Values.new()
		var asset_object = codec.resource({"new": a.type, "properties": a.properties})
		if codec.failure:
			return codec.failure
		var err = ResourceSaver.save(asset_object, path)
		if err != OK:
			return C.error("SAVE_FAILED", error_string(err))
		EditorInterface.get_resource_filesystem().update_file(path)
		return {"created": path, "type": asset_object.get_class()}
	if not C.valid(path, Values.ASSETS) or not ResourceLoader.exists(path):
		return C.error("INVALID_RESOURCE_PATH")
	return C.inspect(ResourceLoader.load(path), a)
