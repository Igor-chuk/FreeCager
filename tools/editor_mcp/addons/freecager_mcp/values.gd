@tool
extends RefCounted

const C = preload("common.gd")
const ASSETS = [
	"tres",
	"res",
	"png",
	"webp",
	"jpg",
	"jpeg",
	"svg",
	"ogg",
	"wav",
	"mp3",
	"ttf",
	"otf",
	"gdshader",
	"material",
	"mesh",
	"glb",
	"gltf",
	"obj",
	"fbx",
	"anim",
	"atlastex"
]
const TYPES = [
	"Material",
	"Mesh",
	"Shape2D",
	"Shape3D",
	"Texture2D",
	"Texture3D",
	"Gradient",
	"Curve",
	"Curve2D",
	"Curve3D",
	"Environment",
	"CameraAttributes",
	"WorldBoundaryShape2D",
	"FontVariation",
	"LabelSettings",
	"Theme",
	"StyleBox",
	"Animation",
	"AnimationLibrary",
	"SpriteFrames",
	"AudioStreamRandomizer",
	"FastNoiseLite",
	"Sky",
	"NavigationMesh",
	"NavigationPolygon",
	"TileSet",
	"ParticleProcessMaterial",
	"PhysicsMaterial",
	"SkeletonProfile",
	"ShaderMaterial"
]
var failure := {}
var scene_root: Node


func reject(why):
	failure = C.error("INVALID_VALUE", why)
	return null


static func allowed_node(kind: String) -> bool:
	if (
		not ClassDB.class_exists(kind)
		or not ClassDB.is_parent_class(kind, "Node")
		or not ClassDB.can_instantiate(kind)
	):
		return false
	if ClassDB.class_get_api_type(kind) != ClassDB.API_CORE:
		return false
	if (
		kind.begins_with("Editor")
		or kind.ends_with("Plugin")
		or kind.begins_with("ScriptEditor")
		or kind == "Window"
	):
		return false
	for base in [
		"Node3D",
		"Node2D",
		"Control",
		"CanvasLayer",
		"AnimationMixer",
		"AnimationTree",
		"AudioStreamPlayer",
		"Timer",
		"SubViewport",
		"WorldEnvironment",
		"NavigationAgent2D",
		"NavigationAgent3D",
		"CanvasModulate",
		"MultiplayerSynchronizer",
		"Tween",
		"Node"
	]:
		if kind == base or (base != "Node" and ClassDB.is_parent_class(kind, base)):
			return true
	return false


func resource(value: Dictionary, depth := 0):
	if depth > 8:
		return reject("Resources nested too deeply")
	if value.has("resource"):
		var path = value.resource
		if (
			not path is String
			or not C.valid(path, ASSETS + ["tscn", "scn"])
			or not ResourceLoader.exists(path)
		):
			return reject("Use an existing project resource, not a script or scene")
		var asset = ResourceLoader.load(path)
		if not asset or asset is Script:
			return reject("Resource cannot be loaded")
		return asset
	var kind = value.get("new", "")
	if not kind is String or not ClassDB.class_exists(kind) or not ClassDB.can_instantiate(kind):
		return reject("Unknown resource type " + str(kind))
	var allowed = false
	for base in TYPES:
		if ClassDB.is_parent_class(kind, base):
			allowed = true
	if not allowed or not ClassDB.is_parent_class(kind, "Resource"):
		return reject("Unsupported resource type " + kind)
	var asset = ClassDB.instantiate(kind)
	var props = value.get("properties", {})
	if not props is Dictionary:
		return reject("properties must be a dictionary")
	for key in props:
		var result = property(asset, key, props[key], depth + 1)
		if failure:
			return null
		asset.set(key, result)
	return asset


func property(target, key, value, depth := 0):
	if (
		not key is String
		or C.private_name(key)
		or (
			key
			in [
				"name",
				"owner",
				"scene_file_path",
				"script",
				"text_editor",
				"current_dir",
				"current_path",
				"current_file",
				"root_subfolder",
				"resource_path",
				"resource_local_to_scene",
				"multiplayer"
			]
		)
		or key.begins_with("_")
	):
		return reject("Not a writable inspector property: " + str(key))
	for p in target.get_property_list():
		if p.name != key:
			continue
		if not p.usage & PROPERTY_USAGE_EDITOR or p.usage & PROPERTY_USAGE_READ_ONLY:
			return reject("Read-only/hidden property: " + key)
		if (
			p.hint
			in [PROPERTY_HINT_GLOBAL_FILE, PROPERTY_HINT_GLOBAL_DIR, PROPERTY_HINT_DIR, PROPERTY_HINT_FILE]
		):
			if not value is String or not C.valid(value):
				return reject("This property needs a local resource path")
		var output
		if p.type == TYPE_OBJECT and p.hint == PROPERTY_HINT_NODE_TYPE:
			output = _node_ref(value, p.hint_string, target)
		elif p.type == TYPE_ARRAY:
			output = _typed_array(target, p, value, depth)
		else:
			output = convert_value(p.type, value, depth)
		if failure:
			return null
		if (
			p.type == TYPE_OBJECT
			and output != null
			and p.hint == PROPERTY_HINT_RESOURCE_TYPE
			and p.hint_string
			and not _is_type(output, p.hint_string)
		):
			return reject("Expected " + p.hint_string + ", received " + output.get_class())
		return output
	return reject("Unknown inspector property " + key + "; call inspect first")


func _node_ref(value, type, target):
	if value == null:
		return null
	if not target is Node or not value is Dictionary or not value.get("node") is String or value.size() != 1:
		return reject("Use {node: 'Scene/relative/path'} or null")
	var n = C.node(scene_root, value.node)
	if not n or (n != scene_root and n.owner != scene_root):
		return reject("Only authored nodes in the current scene can be referenced")
	if not _is_type(n, type):
		return reject("Expected " + type + ", received " + n.get_class())
	return n


func _is_type(object, type):
	for name in type.split(","):
		if not name or object.is_class(name):
			return true
		var script = object.get_script()
		while script:
			if script.get_global_name() == name:
				return true
			script = script.get_base_script()
	return false


func _typed_array(target, p, value, depth):
	if depth > 8 or not value is Array or value.size() > 1024:
		return reject("Use a JSON array with at most 1024 elements")
	var current = target.get(p.name)
	var spec = p.hint_string.split(":", false, 1)
	var shape = spec[0].split("/") if not spec.is_empty() else PackedStringArray()
	var type = TYPE_NIL
	var class_name_hint = ""
	var script: Script
	var hint = PROPERTY_HINT_NONE
	if current is Array and current.is_typed():
		type = current.get_typed_builtin()
		class_name_hint = current.get_typed_class_name()
		script = current.get_typed_script()
	elif p.hint == PROPERTY_HINT_TYPE_STRING and not shape.is_empty() and shape[0].is_valid_int():
		type = int(shape[0])
		hint = int(shape[1]) if shape.size() > 1 else PROPERTY_HINT_NONE
		if type == TYPE_OBJECT:
			if spec.size() != 2 or not ClassDB.class_exists(spec[1]):
				return reject("Unsupported typed object array")
			class_name_hint = spec[1]
	if type in [TYPE_ARRAY, TYPE_DICTIONARY, TYPE_CALLABLE, TYPE_RID, TYPE_SIGNAL] or type >= TYPE_MAX:
		return reject("Unsupported element type")
	var items = []
	for v in value:
		if (
			type == TYPE_OBJECT
			and (hint == PROPERTY_HINT_NODE_TYPE or ClassDB.is_parent_class(class_name_hint, "Node"))
		):
			items.append(_node_ref(v, class_name_hint, target))
		elif type != TYPE_NIL:
			items.append(convert_value(type, v, depth + 1))
		else:
			# Untyped arrays are inert JSON values, not implicit object references.
			items.append(v)
		if failure:
			return null
		if type == TYPE_OBJECT and items[-1] != null and not _is_type(items[-1], class_name_hint):
			return reject("Array element must be a " + class_name_hint)
		if type == TYPE_OBJECT and script and items[-1] != null:
			var at = items[-1].get_script()
			while at and at != script:
				at = at.get_base_script()
			if not at:
				return reject("Array element has the wrong script type")
	return Array(items, type, class_name_hint, script) if type != TYPE_NIL else items


func convert_value(type, value, depth := 0):
	var num = value is int or value is float
	var arr = value is Array
	var numeric = arr and value.all(func(n): return n is int or n is float)
	match type:
		TYPE_BOOL:
			if value is bool:
				return value
		TYPE_INT:
			if num and int(value) == value:
				return int(value)
		TYPE_FLOAT:
			if num:
				return float(value)
		TYPE_STRING:
			if value is String:
				return value
		TYPE_STRING_NAME:
			if value is String:
				return StringName(value)
		TYPE_NODE_PATH:
			if value is String and not value.begins_with("/") and not "://" in value:
				return NodePath(value)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			if numeric and value.size() == 2:
				var v = Vector2(value[0], value[1])
				return v if type == TYPE_VECTOR2 else Vector2i(v)
		TYPE_VECTOR3, TYPE_VECTOR3I:
			if numeric and value.size() == 3:
				var v = Vector3(value[0], value[1], value[2])
				return v if type == TYPE_VECTOR3 else Vector3i(v)
		TYPE_VECTOR4, TYPE_VECTOR4I:
			if numeric and value.size() == 4:
				var v = Vector4(value[0], value[1], value[2], value[3])
				return v if type == TYPE_VECTOR4 else Vector4i(v)
		TYPE_RECT2, TYPE_RECT2I:
			if numeric and value.size() == 4:
				var v = Rect2(value[0], value[1], value[2], value[3])
				return v if type == TYPE_RECT2 else Rect2i(v)
		TYPE_COLOR:
			if value is String and value.is_valid_html_color():
				return Color.html(value)
			if numeric and value.size() in [3, 4]:
				return Color(value[0], value[1], value[2], value[3] if value.size() == 4 else 1.0)
		TYPE_OBJECT:
			if value == null:
				return null
			if value is Dictionary:
				return resource(value, depth + 1)
		TYPE_PACKED_STRING_ARRAY:
			if arr and value.all(func(n): return n is String):
				return PackedStringArray(value)
		TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY:
			if arr:
				var points = []
				for n in value:
					points.append(
						convert_value(TYPE_VECTOR2 if type == TYPE_PACKED_VECTOR2_ARRAY else TYPE_VECTOR3, n)
					)
					if failure:
						return null
				return (
					PackedVector2Array(points)
					if type == TYPE_PACKED_VECTOR2_ARRAY
					else PackedVector3Array(points)
				)
		TYPE_PACKED_FLOAT32_ARRAY:
			if numeric:
				return PackedFloat32Array(value)
		TYPE_PACKED_INT32_ARRAY:
			if numeric:
				return PackedInt32Array(value)
	return reject(
		(
			"Expected "
			+ type_string(type)
			+ " (vectors use arrays; resources use {new, properties} or {resource})"
		)
	)
