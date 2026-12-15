@tool
extends RefCounted

# A transaction is also the receiver of the editor's undo/redo methods. Keep
# detached subtrees alive until their last history entry is discarded.
const C = preload("common.gd")
const Values = preload("values.gd")
var codec = Values.new()
var forwards = []
var backwards = []
var owned = []
var changed = []
var root: Node
var code_enabled: bool
var prior_fields := {}


func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		for n in owned:
			if is_instance_valid(n) and not n.get_parent():
				n.free()


func apply(forward: bool):
	for step in forwards if forward else backwards:
		if step.is_valid():
			step.call()


func record(do_step: Callable, undo_step: Callable):
	do_step.call()
	forwards.append(do_step)
	backwards.push_front(undo_step)


func commit(label: String, forward: bool, execute: bool):
	var manager = EditorInterface.get_editor_undo_redo()
	manager.create_action(label, UndoRedo.MERGE_DISABLE, root)
	manager.add_do_method(self, "apply", forward)
	manager.add_undo_method(self, "apply", not forward)
	manager.commit_action(execute)


func run(scene: Node, edits: Array, allow_code: bool, dry_run: bool) -> Dictionary:
	root = scene
	codec.scene_root = root
	code_enabled = allow_code
	if not root:
		return C.error("NO_SCENE")
	for i in edits.size():
		var op = edits[i]
		var result = _operation(op) if op is Dictionary else C.error("BAD_OPERATION")
		if not result is Dictionary or result.has("error"):
			apply(false)
			var err = result if result is Dictionary else C.error("INVALID_OPERATION")
			err["failed_index"] = i
			var residual = verify_reversed()
			if residual:
				return residual
			err["rolled_back"] = true
			return err
		changed.append(result)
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


func verify_reversed():
	for id in prior_fields:
		var n = instance_from_id(id)
		if not is_instance_valid(n) or not n.is_inside_tree() or not (n == root or root.is_ancestor_of(n)):
			continue
		var restored = _stored(n)
		var saved = prior_fields[id]
		if n.get_script() != saved[0]:
			continue  # A script attachment was undone; its placeholders no longer exist.
		var before = saved[1]
		for key in before:
			if key not in restored or restored[key] != before[key]:
				EditorInterface.mark_scene_as_unsaved()
				return {
					"error": "ROLLBACK_INCOMPLETE",
					"hint": "A native setter retained a side effect. Review this node before saving.",
					"path": str(root.get_path_to(n)),
					"property": key,
					"rolled_back": false
				}
	return {}


func _store_property(n, key, value, siblings):
	n.set(key, value)
	for field in siblings:
		if not is_same(n.get(field), siblings[field]):
			n.set(field, siblings[field])


func _set_property(n, key, value) -> Dictionary:
	if (
		key
		in [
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
	if not prior_fields.has(n.get_instance_id()):
		prior_fields[n.get_instance_id()] = [n.get_script(), before]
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


func _path_conflict(branch, removing := false):
	# A bound NodePath may be in an animation or a native/exported property.
	# There is no public editor API to update these atomically across owners.
	var queue = [root]
	while queue:
		var n = queue.pop_back()
		queue.append_array(n.get_children())
		if n is AnimationMixer:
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
			if removing and p.usage & PROPERTY_USAGE_STORAGE and p.hint == PROPERTY_HINT_NODE_TYPE:
				var referenced = n.get(p.name)
				if referenced is Node and _inside(branch, referenced) and not _inside(branch, n):
					return C.error(
						"BOUND_NODE_REFERENCE",
						"Clear %s.%s before removing the referenced node" % [root.get_path_to(n), p.name]
					)
			if p.type != TYPE_NODE_PATH or not p.usage & PROPERTY_USAGE_STORAGE:
				continue
			var path = n.get(p.name)
			if not path is NodePath or path.is_empty():
				continue
			var dest = n.get_node_or_null(NodePath(path.get_concatenated_names()))
			if _inside(branch, dest) != _inside(branch, n):
				return C.error(
					"BOUND_NODE_PATH",
					"%s.%s → %s. Update in FreeCager before moving it." % [root.get_path_to(n), p.name, path]
				)
	return {}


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


func _set_clip(lib, name, clip):
	if lib.has_animation(name):
		lib.remove_animation(name)
	lib.add_animation(name, clip)


func _animation_key(player, op):
	if not player is AnimationPlayer:
		return C.error("NOT_ANIMATION_PLAYER")
	var title = op.get("name", "")
	var library = (
		player.get_animation_library(title.get_slice("/", 0) if "/" in title else "")
		if player.has_animation(title)
		else null
	)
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
	record(_set_clip.bind(library, short_name, copy_clip), _set_clip.bind(library, short_name, original))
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
	if not library:
		library = AnimationLibrary.new()
		record(player.add_animation_library.bind("", library), player.remove_animation_library.bind(""))
	if not library.is_built_in():
		return C.error("EXTERNAL_LIBRARY")
	if library.has_animation(title):
		var original = library.get_animation(title)
		if not op.get("replace", false) or not original.is_built_in():
			return C.error("CLIP_EXISTS_OR_EXTERNAL")
		record(_set_clip.bind(library, title, anim), _set_clip.bind(library, title, original))
	else:
		record(library.add_animation.bind(title, anim), library.remove_animation.bind(title))
	return {"op": "animation", "name": title, "tracks": tracks.size()}
