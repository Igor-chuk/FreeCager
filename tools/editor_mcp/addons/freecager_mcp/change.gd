@tool
extends RefCounted

# A transaction is also the receiver of the editor's undo/redo methods. Keep
# detached subtrees alive until their last history entry is discarded.
const C = preload("common.gd")
const Values = preload("values.gd")
const Draft = preload("draft.gd")
var codec = Values.new()
var forwards = []
var backwards = []
var owned = []
var changed = []
var root: Node
var code_enabled: bool
var shadow := false
var before := {}
var freshly_created := {}
var selection_before := []
var selection_after := []


func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		for n in owned:
			if is_instance_valid(n) and not n.get_parent():
				n.free()


func apply(forward: bool, restore_selection := false):
	var current = _selection() if restore_selection and not shadow else []
	for step in forwards if forward else backwards:
		if step.is_valid():
			step.call()
	if restore_selection:
		_restore_undo_selection(current, forward)


func record(do_step: Callable, undo_step: Callable):
	do_step.call()
	forwards.append(do_step)
	backwards.push_front(undo_step)


func commit(label: String, forward: bool, execute: bool):
	var manager = EditorInterface.get_editor_undo_redo()
	manager.create_action(label, UndoRedo.MERGE_DISABLE, root)
	manager.add_do_method(self, "apply", forward, true)
	manager.add_undo_method(self, "apply", not forward, true)
	manager.commit_action(execute)


func run(scene: Node, edits: Array, allow_code: bool, dry_run: bool) -> Dictionary:
	root = scene
	codec.scene_root = root
	code_enabled = allow_code
	shadow = dry_run
	if not root:
		return C.error("NO_SCENE")
	before = Draft.new().stamp(root)
	if before.is_empty():
		return C.error("SCENE_TOO_LARGE")
	if not shadow:
		selection_before = _selection()
	for i in edits.size():
		var op = edits[i]
		var result = _operation(op) if op is Dictionary else C.error("BAD_OPERATION")
		if not result is Dictionary or result.has("error"):
			apply(false)
			var err = result if result is Dictionary else C.error("INVALID_OPERATION")
			err["failed_index"] = i
			if not shadow:
				_restore_selection(selection_before)
			var residual = verify_reversed()
			if residual:
				return residual
			if shadow:
				err["live_unchanged"] = true
				err["phase"] = "preflight"
			else:
				err["rolled_back"] = true
			return err
		if shadow:
			result.erase("id")
		changed.append(result)
	if not shadow:
		selection_after = _selection()
	if dry_run:
		apply(false)
		var residual = verify_reversed()
		if residual:
			return residual
	return {"operations": changed, "dry_run": dry_run}


func _owned_descendants(n: Node) -> Array:
	var result = []
	for child in n.get_children():
		if child.owner == root:
			result.append(child)
		result.append_array(_owned_descendants(child))
	return result


func _attach(parent, n, index, children):
	parent.add_child(n)
	n.owner = root
	if index >= 0:
		parent.move_child(n, index)
	for child in children:
		child.owner = root


func _move(n, parent, index, children):
	n.reparent(parent, false)
	n.owner = root
	if index >= 0:
		parent.move_child(n, index)
	for child in children:
		child.owner = root


# Preserve native setter dependencies as they existed before AND after each step.
# A value setter alone is not generally invertible (e.g. hframes clamps frame).
# Limit the delta to stored properties, and never write hidden/native internals
# on undo. Explicitly refuse known rebuilding/destructive setters.
func _stored(n):
	var fields = {}
	for p in n.get_property_list():
		if p.usage & PROPERTY_USAGE_STORAGE and p.name != "script":
			fields[p.name] = n.get(p.name)
	return fields


func _selection():
	var ids = []
	for n in EditorInterface.get_selection().get_selected_nodes():
		if n.is_inside_tree() and (n == root or root.is_ancestor_of(n)):
			ids.append(n.get_instance_id())
	ids.sort()
	return ids


func _restore_selection(ids):
	var editor_selection = EditorInterface.get_selection()
	if ids == _selection():
		return
	editor_selection.clear()
	for id in ids:
		var n = instance_from_id(id)
		if is_instance_valid(n) and n.is_inside_tree() and (n == root or root.is_ancestor_of(n)):
			editor_selection.add_node(n)


func _restore_undo_selection(live_before, forward):
	if shadow:
		return
	if forward and live_before == selection_before:
		_restore_selection(selection_after)
	if not forward and live_before == selection_after:
		_restore_selection(selection_before)


func verify_reversed():
	var drift = Draft.new().differences(root, before)
	if drift.is_empty():
		return {}
	if shadow:
		return {
			"error": "UNSAFE_INVERSE",
			"hint": "The detached rehearsal found a non-reversible action. Make this edit in FreeCager.",
			"paths": drift,
			"phase": "preflight",
			"live_unchanged": true
		}
	EditorInterface.mark_scene_as_unsaved()
	return {
		"error": "ROLLBACK_INCOMPLETE",
		"hint": "Scene verification failed. Check native undo and do not save until reviewed.",
		"paths": drift,
		"rolled_back": false
	}


func _store_property(n, key, value, siblings):
	n.set(key, value)
	for field in siblings:
		if not is_same(n.get(field), siblings[field]):
			n.set(field, siblings[field])


func _set_property(n, key, value) -> Dictionary:
	if (
		key
		in [
			"item_count",
			"tab_count",
			"current_tab",
			"tile_set",
			"terrain_set",
			"skeleton",
			"sprite_frames",
			"animation",
			"theme_owner",
			"polygon",
			"bones",
			"tree_root",
			"process_callback"
		]
	):
		return C.error(
			"COMPOUND_SETTER", "This property can rebuild native state. Use the dedicated editor for " + key
		)
	var before = _stored(n)
	var old = n.get(key)
	n.set(key, value)
	var after = _stored(n)
	var undo = {}
	var redo = {}
	for field in before:
		if field != key and after.has(field) and not is_same(after[field], before[field]):
			undo[field] = before[field]
			redo[field] = after[field]
	# Dependency frames/coords are alternate views of the same state. The saved frame suffices.
	if n is Sprite2D or n is Sprite3D:
		undo.erase("frame_coords")
		redo.erase("frame_coords")
	var canonical = n.get(key)
	forwards.append(_store_property.bind(n, key, canonical, redo))
	backwards.push_front(_store_property.bind(n, key, old, undo))
	if canonical != value and not is_same(old, value) and canonical == old:
		return C.error("SET_REJECTED", key)
	return {}


func _inside(branch, n):
	return n != null and (n == branch or branch.is_ancestor_of(n))


func _stored_reference(value, origin, branch, location, removing, limits, depth := 0):
	if removing and _inside(branch, origin):
		return {}
	limits.remaining -= 1
	if limits.remaining < 0 or depth > 16:
		return C.error(
			"REFERENCE_SCAN_LIMIT", "The scene has nested or cyclic containers; no structural change was made"
		)
	if value is Node:
		if removing and _inside(branch, value) and not _inside(branch, origin):
			return C.error("BOUND_NODE_REFERENCE", "Clear %s before removing the referenced node" % location)
	elif value is NodePath and not value.is_empty():
		# Resolving arbitrary absolute paths from a detached copy is unsafe.
		if value.is_absolute():
			if not _inside(branch, origin) or not removing:
				return C.error(
					"ABSOLUTE_NODE_PATH",
					"Review %s (%s) in FreeCager before structural changes" % [location, value]
				)
		else:
			var names = value.get_concatenated_names()
			var dest = origin.get_node_or_null(NodePath(names)) if names else origin
			if _inside(branch, dest) != _inside(branch, origin):
				return C.error(
					"BOUND_NODE_PATH", "%s → %s. Update in FreeCager before moving it." % [location, value]
				)
	elif value is Array:
		for i in value.size():
			var result = _stored_reference(
				value[i], origin, branch, "%s[%d]" % [location, i], removing, limits, depth + 1
			)
			if result:
				return result
	elif value is Dictionary:
		for key in value:
			var label = (
				str(key).left(80)
				if typeof(key) in [TYPE_INT, TYPE_STRING, TYPE_STRING_NAME] and not C.private_name(str(key))
				else "key"
			)
			var result = _stored_reference(
				key, origin, branch, "%s[key]" % location, removing, limits, depth + 1
			)
			if result:
				return result
			result = _stored_reference(
				value[key], origin, branch, "%s[%s]" % [location, label], removing, limits, depth + 1
			)
			if result:
				return result
	return {}


func _path_conflict(branch, removing := false):
	# A bound NodePath may be in an animation or a native/exported property.
	# There is no public editor API to update these atomically across owners.
	var queue = [root]
	var limits = {"remaining": 120000}
	while queue:
		var n = queue.pop_back()
		queue.append_array(n.get_children())
		if n is AnimationMixer and not (removing and _inside(branch, n)):
			var base = n.get_node_or_null(n.root_node)
			for clip in n.get_animation_list():
				var anim = n.get_animation(clip)
				if not anim or not base:
					continue
				for i in anim.get_track_count():
					var at = base.get_node_or_null(NodePath(anim.track_get_path(i).get_concatenated_names()))
					if _inside(branch, base) or _inside(branch, at):
						return C.error(
							"BOUND_ANIMATION_PATH",
							(
								"%s → %s track %d (%s). Repath it in FreeCager before structural changes."
								% [root.get_path_to(n), clip, i, anim.track_get_path(i)]
							)
						)
		for p in n.get_property_list():
			if not p.usage & PROPERTY_USAGE_STORAGE or str(p.name).begins_with("_"):
				continue
			if not p.type in [TYPE_OBJECT, TYPE_NODE_PATH, TYPE_ARRAY, TYPE_DICTIONARY, TYPE_NIL]:
				continue
			var result = _stored_reference(
				n.get(p.name), n, branch, "%s.%s" % [root.get_path_to(n), p.name], removing, limits
			)
			if result:
				return result
		if removing and not _inside(branch, n):
			for sig in n.get_signal_list():
				for link in n.get_signal_connection_list(sig.name):
					if link.flags & Object.CONNECT_PERSIST:
						var target = link.callable.get_object()
						if target is Node and _inside(branch, target):
							return C.error(
								"BOUND_SIGNAL_TARGET",
								(
									"Disconnect %s.%s from the removed node first"
									% [root.get_path_to(n), sig.name]
								)
							)
	return {}


func _structure_allowed(parent):
	if not parent or freshly_created.has(parent.get_instance_id()):
		return true
	return not (
		parent is TabContainer
		or parent is TabBar
		or parent is GraphEdit
		or parent is GraphElement
		or parent is ItemList
		or parent is Tree
		or parent is MenuBar
		or parent is SubViewportContainer
	)


func _name_ok(name):
	return (
		name is String
		and name.length() in range(1, 101)
		and name == name.validate_node_name()
		and name == name.strip_edges()
		and not name.begins_with("@")
	)


func _operation(op: Dictionary):
	var kind = op.get("op")
	var path = op.get("path", ".")
	if not path is String:
		return C.error("INVALID_PATH")
	var n = C.node(root, path)
	if not n:
		return C.error("NODE_NOT_FOUND", path)
	if n.get_script() and n.get_script().is_tool():
		return C.error("TOOL_NODE", "Edit tool-script nodes manually")
	if n != root and n.owner != root:
		return C.error("INSTANCE_CHILD", "Edit the source scene instead")
	if kind in ["add", "instance", "copy", "rename"]:
		var title = op.get("name", "")
		var parent = n.get_parent() if kind in ["rename", "copy"] else n
		if (
			not _name_ok(title)
			or (n == root and kind in ["rename", "copy"])
			or parent.has_node(NodePath(title))
		):
			return C.error("BAD_OR_DUPLICATE_NAME", str(title))
		if not _structure_allowed(parent):
			return C.error(
				"STATEFUL_CONTAINER", "Use native editor UI for structural edits to this existing container"
			)
		if kind == "rename":
			var conflict = _path_conflict(n)
			if conflict:
				return conflict
			record(n.set_name.bind(title), n.set_name.bind(n.name))
		else:
			var child
			if kind == "add":
				var type = op.get("type", "")
				if not type is String or not Values.allowed_node(type):
					return C.error("UNSUPPORTED_NODE", str(type))
				child = ClassDB.instantiate(type)
			elif kind == "copy":
				child = n.duplicate()
			else:
				var resource = op.get("resource", "")
				if (
					not resource is String
					or not C.valid(resource, ["tscn", "scn", "glb", "gltf", "fbx"])
					or not ResourceLoader.exists(resource)
					or resource == root.scene_file_path
				):
					return C.error("INVALID_SCENE_PATH")
				var packed = ResourceLoader.load(resource)
				if not packed is PackedScene:
					return C.error("NOT_PACKED_SCENE")
				child = packed.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
			if not child:
				return C.error("CREATE_FAILED")
			child.name = title
			owned.append(child)
			freshly_created[child.get_instance_id()] = true
			var members = []
			if kind == "copy":
				for item in _owned_descendants(n):
					var copied = child.get_node_or_null(n.get_path_to(item))
					if copied:
						members.append(copied)
			record(_attach.bind(parent, child, -1, members), parent.remove_child.bind(child))
			n = child
	if kind in ["add", "instance", "copy", "set"]:
		var props = op.get("properties", {})
		if not props is Dictionary or (kind == "set" and props.is_empty()):
			return C.error("PROPERTIES_REQUIRED")
		for key in props:
			var value = codec.property(n, key, props[key])
			if codec.failure:
				return codec.failure
			var result = _set_property(n, key, value)
			if not result.is_empty():
				return result
	elif kind == "resource":
		return _resource(n, op)
	elif kind == "remove":
		if n == root:
			return C.error("ROOT_IS_PROTECTED")
		var conflict = _path_conflict(n, true)
		if conflict:
			return conflict
		var parent = n.get_parent()
		if not _structure_allowed(parent):
			return C.error(
				"STATEFUL_CONTAINER", "Use native editor UI for structural edits to this existing container"
			)
		owned.append(n)
		record(parent.remove_child.bind(n), _attach.bind(parent, n, n.get_index(), _owned_descendants(n)))
		return {"removed": path}
	elif kind == "move":
		var parent_path = op.get("parent", "")
		if not parent_path is String:
			return C.error("INVALID_PATH")
		var parent = C.node(root, parent_path)
		if (
			not parent
			or n == root
			or parent == n
			or n.is_ancestor_of(parent)
			or (parent != root and parent.owner != root)
		):
			return C.error("INVALID_PARENT")
		if not _structure_allowed(parent) or not _structure_allowed(n.get_parent()):
			return C.error(
				"STATEFUL_CONTAINER", "Use native editor UI for structural edits to this existing container"
			)
		var index = op.get("index", -1)
		if (
			not (index is float or index is int)
			or index < -1
			or index > parent.get_child_count() - int(parent == n.get_parent())
		):
			return C.error("INVALID_INDEX")
		if parent == n.get_parent():
			record(parent.move_child.bind(n, int(index)), parent.move_child.bind(n, n.get_index()))
		else:
			var conflict = _path_conflict(n)
			if conflict:
				return conflict
			if parent.has_node(NodePath(str(n.name))):
				return C.error("NAME_CONFLICT")
			var members = _owned_descendants(n)
			record(
				_move.bind(n, parent, int(index), members),
				_move.bind(n, n.get_parent(), n.get_index(), members)
			)
	elif kind in ["group", "ungroup"]:
		var group = op.get("name", "")
		if not _name_ok(group) or group.begins_with("_") or n.is_in_group(group) == (kind == "group"):
			return C.error("INVALID_GROUP_CHANGE")
		var add = n.add_to_group.bind(group, true)
		var remove = n.remove_from_group.bind(group)
		if kind == "group":
			record(add, remove)
		else:
			record(remove, add)
	elif kind == "script":
		if not code_enabled:
			return C.error("CODE_PERMISSION_REQUIRED", "Enable trusted source changes in the editor toolbar")
		var script_path = op.get("resource", "")
		if not script_path is String:
			return C.error("INVALID_SCRIPT_PATH")
		var source = null
		if script_path != "":
			if not C.valid(script_path, ["gd", "cager"]) or not FileAccess.file_exists(script_path):
				return C.error("INVALID_SCRIPT_PATH")
			source = ResourceLoader.load(script_path)
			if (
				not source is Script
				or source.is_abstract()
				or not source.get_instance_base_type()
				or source.is_tool()
				or not n.is_class(source.get_instance_base_type())
			):
				return C.error("INVALID_SCRIPT", "Use a compatible, valid, non-tool project script")
		if n.get_script():
			return C.error("SCRIPT_ATTACHED", "Detach or replace it manually to preserve exported values")
		if not source:
			return C.error("INVALID_SCRIPT_PATH")
		record(n.set_script.bind(source), n.set_script.bind(null))
	elif kind in ["connect", "disconnect"]:
		var target = op.get("target", "")
		var sig = op.get("signal", "")
		var method = op.get("method", "")
		if not target is String or not sig is String or not method is String or not n.has_signal(sig):
			return C.error("INVALID_SIGNAL")
		var dest = C.node(root, target)
		if (
			not dest
			or not dest.get_script()
			or dest.get_script().is_tool()
			or not dest.get_script().get_script_method_list().any(func(m): return m.name == method)
		):
			return C.error("INVALID_TARGET", "Signal must target a declared method of a non-tool script")
		var callable = Callable(dest, method)
		if n.is_connected(sig, callable) == (kind == "connect"):
			return C.error("CONNECTION_ALREADY_IN_REQUESTED_STATE")
		var add = n.connect.bind(sig, callable, Object.CONNECT_PERSIST)
		var remove = n.disconnect.bind(sig, callable)
		if kind == "connect":
			record(add, remove)
		else:
			record(remove, add)
	elif kind == "mirror" or kind == "trace":
		if not Engine.has_singleton("CageGraphicsSettings"):
			return C.error("NEEDS_FREECAGER")
		var key = "cage_mirror" if kind == "mirror" else "_cage_scene_trace"
		var value = op.get("enabled", true)
		if kind == "mirror":
			if not n is MeshInstance3D or not value is bool:
				return C.error("EXPECTED_MESH_AND_BOOLEAN")
		else:
			value = ["inherit", "auto", "off", "reflections", "path"].find(op.get("mode", ""))
			if value < 0 or n != root:
				return C.error("TRACE_REQUIRES_ROOT_AND_MODE")
		var restore = n.set_meta.bind(key, n.get_meta(key)) if n.has_meta(key) else n.remove_meta.bind(key)
		record(n.set_meta.bind(key, value), restore)
	elif kind == "animation":
		return _animation(n, op)
	elif kind == "animation_key":
		return _animation_key(n, op)
	elif kind != "rename":
		return C.error("UNKNOWN_OPERATION", str(kind))
	return {"op": kind, "path": str(root.get_path_to(n)), "id": str(n.get_instance_id())}


# Copy every link on the edited path. Do not mutate external or shared assets.
func _resource(n, op):
	var chain = op.get("chain", [])
	var props = op.get("properties", {})
	if not chain is Array or chain.is_empty() or chain.size() > 8 or not props is Dictionary or not props:
		return C.error("NEED_CHAIN_AND_PROPERTIES")
	var parent = n
	var original
	var first
	for key in chain:
		if not key is String or C.private_name(key) or not key in parent or not parent.get(key) is Resource:
			return C.error("NOT_A_RESOURCE", str(key))
		var field = parent.get_property_list().filter(func(p): return p.name == key)
		if (
			not field
			or not field[0].usage & PROPERTY_USAGE_EDITOR
			or field[0].usage & PROPERTY_USAGE_READ_ONLY
		):
			return C.error("UNWRITABLE_RESOURCE", key)
		var prev = parent.get(key)
		if (
			prev is Script
			or prev.get_script()
			or prev is PackedScene
			or prev is Shader
			or prev is CompressedTexture2D
		):
			return C.error("UNSUPPORTED_RESOURCE", key)
		var cloned = prev.duplicate(false)
		if not cloned or cloned == prev:
			return C.error("CANNOT_DUPLICATE_RESOURCE", key)
		if parent == n:
			first = cloned
			original = prev
		else:
			parent.set(key, cloned)
			if parent.get(key) != cloned:
				return C.error("UNWRITABLE_RESOURCE", key)
		parent = cloned
	for key in props:
		var value = codec.property(parent, key, props[key])
		if codec.failure:
			return codec.failure
		parent.set(key, value)
	record(n.set.bind(chain[0], first), n.set.bind(chain[0], original))
	if n.get(chain[0]) != first:
		return C.error("UNWRITABLE_RESOURCE", chain[0])
	return {"localized": chain, "class": parent.get_class(), "path": op.path}


func _set_library(player, name, library):
	if player.has_animation_library(name):
		player.remove_animation_library(name)
	if library:
		player.add_animation_library(name, library)


func _put_local_clip(player, library_name, short_name, clip):
	var old = (
		player.get_animation_library(library_name) if player.has_animation_library(library_name) else null
	)
	var local = AnimationLibrary.new()
	if old:
		local.resource_name = old.resource_name
		for previous in old.get_animation_list():
			if previous != short_name:
				local.add_animation(previous, old.get_animation(previous))
	local.add_animation(short_name, clip)
	record(_set_library.bind(player, library_name, local), _set_library.bind(player, library_name, old))


func _animation_key(player, op):
	if not player is AnimationPlayer:
		return C.error("NOT_ANIMATION_PLAYER")
	var title = op.get("name", "")
	var library = (
		player.get_animation_library(title.get_slice("/", 0) if "/" in title else "")
		if player.has_animation(title)
		else null
	)
	var library_name = title.get_slice("/", 0) if "/" in title else ""
	var short_name = title.get_file()
	var original = player.get_animation(title) if library else null
	if not original or not library.is_built_in() or not original.is_built_in() or original.get_script():
		return C.error(
			"EXPECTED_BUILTIN_CLIP",
			"Work on a local animation library; external resources cannot be changed here"
		)
	var track = int(op.get("track", -1))
	if (
		track < 0
		or track >= original.get_track_count()
		or original.track_get_type(track) != Animation.TYPE_VALUE
	):
		return C.error("EXPECTED_VALUE_TRACK")
	var action = op.get("key_action", "")
	var index = int(op.get("key_index", -1))
	if (
		not action in ["insert", "update", "remove"]
		or (action != "insert" and (index < 0 or index >= original.track_get_key_count(track)))
	):
		return C.error("INVALID_KEY_OPERATION")
	var copy_clip = original.duplicate(false)
	if action == "remove":
		copy_clip.track_remove_key(track, index)
	else:
		var has_time = op.has("time")
		var at = float(op.get("time", 0.0))
		if action == "update" and not has_time:
			at = original.track_get_key_time(track, index)
		if (action == "insert" and not has_time) or at < 0 or at > original.length:
			return C.error("INVALID_KEY_TIME")
		var track_path = original.track_get_path(track)
		var base = player.get_node_or_null(player.root_node)
		var target = base.get_node_or_null(NodePath(track_path.get_concatenated_names())) if base else null
		if (
			not target
			or not (root == target or root.is_ancestor_of(target))
			or track_path.get_subname_count() != 1
		):
			return C.error("UNSUPPORTED_TRACK", "Use simple property paths within the active scene")
		var value
		if op.has("key_value"):
			value = codec.property(target, str(track_path.get_subname(0)), op.key_value)
			if codec.failure:
				return codec.failure
		elif action == "update":
			value = original.track_get_key_value(track, index)
		else:
			return C.error("KEY_VALUE_REQUIRED")
		var collision = original.track_find_key(track, at, Animation.FIND_MODE_EXACT)
		if collision != -1 and (action == "insert" or collision != index):
			return C.error("DUPLICATE_KEY_TIME")
		var transition = original.track_get_key_transition(track, index) if action == "update" else 1.0
		if action == "update":
			copy_clip.track_remove_key(track, index)
		copy_clip.track_insert_key(track, at, value, transition)
	_put_local_clip(player, library_name, short_name, copy_clip)
	return {"clip": title, "action": action, "track": track, "keys": copy_clip.track_get_key_count(track)}


func _animation(player, op):
	if not player is AnimationPlayer:
		return C.error("NOT_ANIMATION_PLAYER")
	var title = op.get("name", "")
	var duration = op.get("duration", 1.0)
	var tracks = op.get("tracks", [])
	if (
		not _name_ok(title)
		or not (duration is int or duration is float)
		or duration <= 0
		or duration > 86400
		or not tracks is Array
		or tracks.is_empty()
	):
		return C.error("INVALID_CLIP")
	var anim = Animation.new()
	anim.length = duration
	anim.loop_mode = Animation.LOOP_LINEAR if op.get("loop", false) else Animation.LOOP_NONE
	var animation_root = player.get_node_or_null(player.root_node)
	if not animation_root:
		return C.error("MISSING_ANIMATION_ROOT")
	for track in tracks:
		if (
			not track is Dictionary
			or not track.get("path") is String
			or not track.get("property") is String
			or not track.get("keys") is Array
		):
			return C.error("INVALID_TRACK")
		var target = C.node(root, track.path)
		if not target or track.keys.is_empty():
			return C.error("INVALID_TRACK")
		var i = anim.add_track(Animation.TYPE_VALUE)
		anim.track_set_path(i, NodePath(str(animation_root.get_path_to(target)) + ":" + track.property))
		for pair in track.keys:
			if (
				not pair is Array
				or pair.size() != 2
				or not (pair[0] is float or pair[0] is int)
				or pair[0] < 0
				or pair[0] > duration
			):
				return C.error("INVALID_KEY", "Use [time_seconds,value] inside clip duration")
			var value = codec.property(target, track.property, pair[1])
			if codec.failure:
				return codec.failure
			anim.track_insert_key(i, pair[0], value)
	var library = player.get_animation_library("") if player.has_animation_library("") else null
	if library and not library.is_built_in():
		return C.error("EXTERNAL_LIBRARY")
	if library and library.has_animation(title):
		var original = library.get_animation(title)
		if not op.get("replace", false) or not original.is_built_in():
			return C.error("CLIP_EXISTS_OR_EXTERNAL")
	_put_local_clip(player, "", title, anim)
	return {"op": "animation", "name": title, "tracks": tracks.size()}
