@tool
extends RefCounted

const C = preload("common.gd")
const MAX_NODES = 5000
const MAX_VALUES = 120000
var remaining := MAX_VALUES
var unsafe := false


func _nodes(root):
	var list = [root]
	var i = 0
	while i < list.size():
		if list.size() > MAX_NODES:
			return []
		list.append_array(list[i].get_children())
		i += 1
	return list


func make(live):
	var source = _nodes(live)
	var checked_resources = {}
	if source.is_empty():
		return C.error("SCENE_TOO_LARGE", "Validate in a smaller owned scene")
	for n in source:
		if n is AnimationPlayer and n.is_playing():
			return C.error(
				"ACTIVE_ANIMATION_PREVIEW", "Stop the editor animation preview before changing the scene"
			)
		var script = n.get_script()
		if (script and script.is_tool()) or ClassDB.class_get_api_type(n.get_class()) != ClassDB.API_CORE:
			return C.error(
				"UNSUPPORTED_DRAFT_NODE",
				"Tool scripts or engine extensions cannot be rehearsed safely in a detached tree"
			)
		for p in n.get_property_list():
			if p.usage & PROPERTY_USAGE_STORAGE and p.name != "script":
				_check_value(n.get(p.name), checked_resources)
				if unsafe:
					return C.error(
						"UNSUPPORTED_DRAFT_RESOURCE",
						"A stored resource runs editor code or exceeds draft limits"
					)
	var draft = live.duplicate(Node.DUPLICATE_GROUPS | Node.DUPLICATE_SCRIPTS)
	if not draft:
		return C.error("DRAFT_UNAVAILABLE")
	var map = {}
	for n in source:
		var copy = draft.get_node_or_null(live.get_path_to(n))
		if not copy or copy.get_class() != n.get_class():
			draft.free()
			return C.error("DRAFT_SHAPE_MISMATCH")
		map[n.get_instance_id()] = copy
	var result = _remap_tree(source, map)
	if result:
		draft.free()
		return result
	return {"root": draft}


func _check_value(v, seen, depth := 0):
	remaining -= 1
	if remaining < 0 or depth > 16:
		unsafe = true
		return
	if v is Resource:
		if v is Script:
			unsafe = v.is_tool()
			return
		var script = v.get_script()
		if script and script.is_tool():
			unsafe = true
			return
		var id = v.get_instance_id()
		if id in seen:
			return
		seen[id] = true
		for p in v.get_property_list():
			if p.usage & PROPERTY_USAGE_STORAGE and p.name != "script":
				_check_value(v.get(p.name), seen, depth + 1)
			if unsafe:
				return
	elif v is Array or v is Dictionary:
		for item in v:
			_check_value(item, seen, depth + 1)
			if unsafe:
				return
			if v is Dictionary:
				_check_value(v[item], seen, depth + 1)
				if unsafe:
					return


func _remap_tree(source, map):
	for n in source:
		var copy = map[n.get_instance_id()]
		var owner = n.owner
		if owner and map.has(owner.get_instance_id()):
			copy.owner = map[owner.get_instance_id()]
		for p in n.get_property_list():
			if (
				not p.usage & PROPERTY_USAGE_STORAGE
				or not p.type in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]
			):
				continue
			var initial = n.get(p.name)
			var result = _remap_value(initial, map)
			if result.changed:
				copy.set(p.name, result.value)
		for s in n.get_signal_list():
			for link in n.get_signal_connection_list(s.name):
				if not link.flags & Object.CONNECT_PERSIST:
					continue
				var obj = link.callable.get_object()
				if not obj is Node or not map.has(obj.get_instance_id()):
					return C.error("EXTERNAL_SCENE_CONNECTION", "A stored signal crosses the scene boundary")
				var method = link.callable.get_method()
				if not method:
					return C.error("UNSUPPORTED_SCENE_CONNECTION")
				var callable = Callable(map[obj.get_instance_id()], method)
				var values = _remap_value(link.callable.get_bound_arguments(), map).value
				if link.callable.get_unbound_arguments_count():
					callable = callable.unbind(link.callable.get_unbound_arguments_count())
				if values.size():
					callable = callable.bindv(values)
				if copy.connect(s.name, callable, link.flags) != OK:
					return C.error("DRAFT_CONNECTION_MISMATCH")
	return {}


func _remap_value(value, map, depth := 0):
	if depth > 16:
		return {"value": value, "changed": false}
	if value is Node and map.has(value.get_instance_id()):
		return {"value": map[value.get_instance_id()], "changed": true}
	var changed = false
	var result = value
	if value is Array:
		for i in value.size():
			var item = _remap_value(value[i], map, depth + 1)
			if item.changed:
				if not changed:
					result = value.duplicate()
				result[i] = item.value
				changed = true
	elif value is Dictionary:
		for key in value:
			var item = _remap_value(value[key], map, depth + 1)
			var target = _remap_value(key, map, depth + 1)
			if item.changed or target.changed:
				if not changed:
					result = value.duplicate()
				if target.changed:
					result.erase(key)
				result[target.value] = item.value
				changed = true
	return {"value": result, "changed": changed}


# Fingerprint each node, rather than copying all values into every undo stack
# entry. Include hidden storage, children order, metadata, owners and authored
# signal targets. Resources are references; edits to them must use COW.
func stamp(root):
	var state = {}
	var found = _nodes(root)
	if found.is_empty():
		return {}
	for n in found:
		var fields = {}
		for p in n.get_property_list():
			if p.usage & PROPERTY_USAGE_STORAGE:
				fields[p.name] = n.get(p.name)
		var groups = []
		for group in n.get_groups():
			if not str(group).begins_with("_"):
				groups.append(str(group))
		groups.sort()
		var links = []
		for sig in n.get_signal_list():
			for link in n.get_signal_connection_list(sig.name):
				if link.flags & Object.CONNECT_PERSIST:
					links.append(
						[
							sig.name,
							link.callable.get_object_id(),
							link.callable.get_method(),
							link.flags,
							link.callable.get_bound_arguments(),
							link.callable.get_unbound_arguments_count()
						]
					)
		var order = []
		for child in n.get_children():
			order.append(child.get_instance_id())
		state[str(root.get_path_to(n))] = hash(
			[n.get_instance_id(), n.owner.get_instance_id() if n.owner else 0, fields, groups, links, order]
		)
	return state


func differences(root, expected):
	var actual = stamp(root)
	var result = []
	for path in expected:
		if actual.get(path) != expected[path]:
			result.append(path)
			if result.size() == 12:
				return result
	for path in actual:
		if not expected.has(path):
			result.append(path)
			if result.size() == 12:
				break
	return result
