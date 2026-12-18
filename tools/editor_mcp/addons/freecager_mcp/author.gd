@tool
extends RefCounted

const C = preload("common.gd")
const Values = preload("values.gd")
const Change = preload("change.gd")
const Draft = preload("draft.gd")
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
				"UNSAVED_SCRIPTS",
				"Save or review open script buffers in FreeCager before saving a scene."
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
		if (
			root.scene_file_path != path
			or path in EditorInterface.get_unsaved_scenes()
			or not FileAccess.file_exists(path)
		):
			return C.error(
				"SCENE_SAVE_NOT_CONFIRMED", "Check the scene tab and editor errors before retrying"
			)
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
	# No draft operation is ever run against the open scene. Preflight also
	# proves the inverse on the detached copy before permitting a live commit.
	var builder = Draft.new()
	var result = builder.make(root)
	if result.has("error"):
		return result
	var shadow = result.root
	var trial = Change.new()
	var rehearsal = trial.run(shadow, a.changes, host.rights.code, true)
	trial = null
	shadow.free()
	if rehearsal.has("error") or a.dry_run:
		return rehearsal
	var tx = Change.new()
	result = tx.run(root, a.changes, host.rights.code, false)
	if result.has("error"):
		return result
	return _register_edit(root, result, tx, "MCP: " + a.label.left(80), false)


# Only report observed successful state. Never substitute newer stamps
# into an old request, auto-retry a failed write, or grant access here.
func _forge_stamp(root, model, source = ""):
	var revision = {"scene_id": str(root.get_instance_id()), "version": _version(root)}
	if model:
		revision["model"] = model
	if source:
		revision["source_id"] = source
	return revision


func forge(op, root, a):
	if not root and op != "forge_capabilities":
		return C.error("NO_SCENE")
	if (
		op not in ["forge_capabilities", "forge_inspect", "forge_capture"]
		and not (op == "forge_render" and a.get("settings") == null)
	):
		var denied = _guard(root, a)
		if denied:
			return denied
		if not a.get("scene_id") or a.get("version") == null:
			return C.error(
				"FORGE_CONTEXT_REQUIRED", "Pass scene_id and version from forge_inspect."
			)
		if (
			(
				op in ["forge_export", "forge_shot"]
				or (op in ["forge_edit","forge_take"] and not a.get("dry_run", true))
			)
			and (not a.get("confirm") is bool or not a.confirm)
		):
			return C.error("CONFIRM_REQUIRED", "Review first, then pass confirm=true.")
		if (
			op in ["forge_export", "forge_shot"]
			and not C.valid(a.get("path", ""), ["glb"] if op == "forge_export" else ["tscn"])
		):
			return C.error("BAD_PATH")
	var ui = host.get_tree().get_first_node_in_group("_cage_forge_workspace")
	if (
		not ui is EditorPlugin
		or not ui.get_script()
		or ui.get_script().resource_path != "res://addons/cage_forge/plugin.gd"
	):
		return C.error(
			"FORGE_UNAVAILABLE", "Install and enable CAGE Forge alongside FreeCager MCP."
		)
	if op == "forge_capabilities":
		return ui.Interface.request(ui, op, root, a)
	if op == "forge_capture":
		if a.has("ticket"):
			var render = ui.stage.take_render(a.ticket)
			if not render.has("image"):
				return render
			var photo = C.image_result(render.image, 1920)
			photo["guard"] = render.guard
			photo["camera"] = render.camera
			photo["offscreen"] = true
			photo.merge(render.get("draft_info", {}))
			return photo
		if not ui.panel.is_visible_in_tree():
			return C.error("NO_FRAME", "Switch to Forge first and wait for a rendered frame.")
		var width = a.get("width", 960)
		var height = a.get("height")
		if not ui.K.index(width, 1921) or width < 160:
			return C.error("INVALID_SIZE", "Choose an integer width 160..1920.")
		var capture
		ui.refresh()
		var revision = _forge_stamp(root, ui.active, ui.Interface.source(ui, root, ui.active))
		if height != null:
			if not ui.K.index(height, 1081) or height < 160:
				return C.error("INVALID_SIZE", "Choose an integer height 160..1080.")
			if DisplayServer.get_name() == "headless":
				return C.error("NO_DISPLAY", "Use a graphical FreeCager editor.")
			return ui.stage.begin_render(Vector2i(width, height), revision)
		capture = C.capture(ui.stage.viewport, int(width))
		if not capture.has("error"):
			capture["guard"] = revision
			capture["camera"] = ui.stage.camera_state()
			capture["offscreen"] = false
		return capture
	var result = ui.Interface.request(ui, op, root, a)
	if result.has("error"):
		return result
	if result.has("transaction"):
		var tx = result.transaction
		result.erase("transaction")
		result = _register_edit(root, result, tx, "MCP: Forge " + a.model, true)
		var switched = ui.active != a.model
		ui.active = a.model
		ui.part = result.part
		ui.refresh(switched)
		ui.select_mode("Part")
		result["source_id"] = str(tx.node.mesh.get_instance_id())
	var model_id = result.get("model", a.get("model", ui.active))
	var revision = _forge_stamp(root, model_id, ui.Interface.source(ui, root, model_id))
	result["guard"] = revision
	result["scene_id"] = revision.scene_id
	result["version"] = revision.version
	if result.has("_draft"):
		var draft = result._draft
		var cache = result.get("_evaluation")
		result.erase("_draft")
		result.erase("_evaluation")
		return ui.stage.begin_render(Vector2i(960, 640), revision, draft, result, cache)
	return result


func _register_edit(root, result, tx, label, execute):
	var id = root.get_instance_id()
	var stack = stacks.get(id, {"done": [], "undone": [], "version": _version(root)})
	if stack.version != _version(root):
		stack = {"done": [], "undone": []}
	tx.commit(label, true, execute)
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
	if (
		not stack
		or _version(root) != stack.version
		or _stack(root).get_current_action_name() != stack.latest
	):
		return C.error(
			"HISTORY_CHANGED", "Only undo contiguous MCP edits. Use the editor for other actions."
		)
	var undo = a.action == "undo"
	var source = stack.done if undo else stack.undone
	if not source:
		return C.error("NO_ACTION")
	if source.back().tx.has_method("can_reverse") and not source.back().tx.can_reverse(undo):
		return C.error("HISTORY_CHANGED", "Forge model was changed outside this history.")
	var entry = source.pop_back()
	# EditorUndoRedoManager has no bound undo_history method in 4.7. Never
	# manipulate its inner UndoRedo: that would bypass the editor's saved stack.
	entry.tx.commit(("Reverse " if undo else "Restore ") + entry.title, not undo, true)
	var destination = stack.undone if undo else stack.done
	destination.append(entry)
	stack.version = _version(root)
	stack.latest = _stack(root).get_current_action_name()
	if undo:
		var problem = entry.tx.verify_reversed()
		if problem:
			stacks.erase(root.get_instance_id())
			return problem
	var result = {"action": a.action, "change": entry.title, "version": stack.version}
	if entry.tx.has_method("forge_revision"):
		var revision = entry.tx.forge_revision()
		result["guard"] = _forge_stamp(root, revision.model, revision.source_id)
	return result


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
			"groups": C.pack(n.get_groups()),
			"children_order": Array(n.get_children()).map(func(child): return str(child.name))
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
							[
								str(sig.name),
								str(root.get_path_to(object)),
								str(link.callable.get_method())
							]
						)
		if links:
			entry["signal_connections"] = links
		if n is AnimationPlayer:
			entry["animation_clips"] = Array(n.get_animation_list()).map(
				func(name):
					var clip = n.get_animation(name)
					return {
						"name": name,
						"id": str(clip.get_instance_id()),
						"length": clip.length,
						"tracks": clip.get_track_count()
					}
			)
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
					diff.append(
						{"path": path, "property": prop, "from": prev[path][prop], "removed": true}
					)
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


# A shared edit is opt-in and separate from undoable per-instance resource edits.
# Compare the live cached asset to the freshly loaded disk object before touching
# it. This adapter intentionally handles native text resources, not tool scripts,
# imported assets, animation libraries or resources edited in a dirty scene.
func _asset_state(resource, seen, depth := 0):
	if resource == null:
		return null
	if resource.get_script() or depth > 12 or seen.size() > 1024:
		return {"unsupported": true}
	var id = resource.get_instance_id()
	if seen.has(id):
		return {"same_as": seen[id]}
	seen[id] = seen.size()
	var data = {"class": resource.get_class(), "properties": {}}
	for p in resource.get_property_list():
		if (
			not p.usage & PROPERTY_USAGE_STORAGE
			or p.name in ["resource_path", "resource_scene_unique_id", "script"]
		):
			continue
		data.properties[p.name] = _asset_value(resource.get(p.name), seen, depth + 1)
	return data


func _asset_value(field, seen, depth):
	if field == null:
		return null
	if depth > 12:
		return {"unsupported": true}
	if field is Resource:
		return (
			_asset_state(field, seen, depth)
			if field.is_built_in()
			else {"external": field.resource_path}
		)
	if field is Array:
		if field.size() > 1024:
			return {"unsupported": true}
		return field.map(func(item): return _asset_value(item, seen, depth + 1))
	if field is Dictionary:
		if field.size() > 1024:
			return {"unsupported": true}
		var data = {}
		for key in field:
			if not key is String and not key is StringName and not key is int:
				return {"unsupported": true}
			data[key] = _asset_value(field[key], seen, depth + 1)
		return data
	if typeof(field) in [TYPE_OBJECT, TYPE_RID, TYPE_CALLABLE, TYPE_SIGNAL]:
		return {"unsupported": true}
	return field


func _patch_shared(path, a):
	var denied = _guard(null, a)
	if denied:
		return denied
	if not a.confirm or not a.expected_sha256 or not a.properties:
		return C.error(
			"REVIEW_SHARED_ASSET", "Pass confirm, current expected_sha256 and non-empty properties"
		)
	if not C.valid(path, ["tres"]) or not FileAccess.file_exists(path):
		return C.error("EXPECTED_NATIVE_TRES")
	if (
		EditorInterface.get_unsaved_scenes().size()
		or EditorInterface.get_script_editor().get_unsaved_files().size()
	):
		return C.error("DIRTY_EDITOR", "Save or review open tabs before changing a shared resource")
	if FileAccess.get_sha256(path) != a.expected_sha256:
		return C.error("STALE_ASSET")
	var asset = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if (
		not asset
		or asset.get_script()
		or not (
			asset is BaseMaterial3D
			or asset is CanvasItemMaterial
			or asset is PhysicsMaterial
			or asset is Shape3D
			or asset is Shape2D
			or asset is Environment
			or asset is StyleBoxFlat
		)
	):
		return C.error(
			"UNSUPPORTED_SHARED_TYPE",
			"Use an instance resource edit, or edit the original in Inspector"
		)
	var before = _asset_state(asset, {})
	if "unsupported" in JSON.stringify(before):
		return C.error("UNSUPPORTED_SHARED_STATE")
	var cached = ResourceLoader.get_cached_ref(path)
	if cached and _asset_state(cached, {}) != before:
		return C.error(
			"UNSAVED_SHARED_RESOURCE",
			"Live cached values differ from disk. Resolve in Inspector first."
		)
	var codec = Values.new()
	var previous = {}
	for key in a.properties:
		var value = codec.property(asset, key, a.properties[key])
		if codec.failure:
			return codec.failure
		previous[key] = C.pack(asset.get(key))
		asset.set(key, value)
	var temp = path.get_base_dir().path_join(
		".mcp-" + Crypto.new().generate_random_bytes(12).hex_encode() + ".tres"
	)
	var err = ResourceSaver.save(asset, temp)
	var uid = ResourceLoader.get_resource_uid(path)
	if err == OK and uid >= 0:
		err = ResourceSaver.set_uid(temp, uid)
	if err == OK and FileAccess.get_sha256(path) != a.expected_sha256:
		err = ERR_BUSY
	if err == OK:
		err = DirAccess.rename_absolute(temp, path)
	if err != OK:
		if FileAccess.file_exists(temp):
			DirAccess.remove_absolute(temp)
		return C.error("SHARED_WRITE_FAILED", error_string(err))
	EditorInterface.get_resource_filesystem().update_file(path)
	var refreshed = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	return {
		"saved": path,
		"mode": "shared",
		"sha256": FileAccess.get_sha256(path),
		"previous": previous,
		"refreshed": refreshed != null
	}


func asset(_root, a):
	var path = a.path
	if a.action == "patch_shared":
		return _patch_shared(path, a)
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
	var result = C.inspect(ResourceLoader.load(path), a)
	result["sha256"] = FileAccess.get_sha256(path)
	return result
