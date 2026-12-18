@tool
extends RefCounted
## One complete document = one real MeshInstance3D. A transaction swaps
## immutable ArrayMeshes; even a shared/instanced source is never edited.
const K = preload("kernel.gd")
var root: Node3D
var node: MeshInstance3D
var before: ArrayMesh
var after: ArrayMesh
var draft = {}
var draft_cache = null
var is_creation = false
var initial_name: String


static func eligible(scene, n):
	return (
		scene is Node3D
		and n is MeshInstance3D
		and n.get_parent() == scene
		and n.owner == scene
		and n.scene_file_path.is_empty()
		and n.mesh is ArrayMesh
		and n.mesh.has_meta(K.KEY)
	)


static func list(scene):
	var names = []
	if scene is Node3D:
		for n in scene.get_children():
			if eligible(scene, n):
				names.append(str(n.name))
	return names


static func read(scene, path):
	if not K.identifier(path) or not scene is Node3D:
		return K.fail("Choose a Forge node directly under a Node3D scene.")
	var obj = scene.get_node_or_null(NodePath(path))
	if not eligible(scene, obj):
		return K.fail("Unknown Forge model: " + path)
	var doc = obj.mesh.get_meta(K.KEY)
	if not K.valid(doc):
		return K.fail("Invalid or incompatible Forge metadata. Original mesh was left intact.")
	return {"node": obj, "doc": doc}


static func consistent(obj, doc):
	# A face map must never silently erase changes made through Inspector.
	if (
		obj.material_override
		or obj.material_overlay
		or not obj.skeleton.is_empty() and obj.get_node_or_null(obj.skeleton) is Skeleton3D
		or obj.skin
	):
		return false
	var mesh = obj.mesh
	if mesh.get_blend_shape_count() > 0 or mesh.get_script() != null:
		return false
	var expected = K.bake(doc, false)
	if mesh.get_surface_count() != expected.get_surface_count():
		return false
	for i in mesh.get_surface_count():
		if (
			obj.get_surface_override_material(i) != null
			or mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES
		):
			return false
		var m = mesh.surface_get_material(i)
		var ref = expected.surface_get_material(i)
		if not K.Materials.matches(m, ref):
			return false
		var aa = mesh.surface_get_arrays(i)
		var bb = expected.surface_get_arrays(i)
		if aa[Mesh.ARRAY_INDEX] != bb[Mesh.ARRAY_INDEX]:
			return false
		if aa[Mesh.ARRAY_TANGENT] != bb[Mesh.ARRAY_TANGENT]:
			return false
		for key in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV]:
			if aa[key] == null or aa[key].size() != bb[key].size():
				return false
			for j in aa[key].size():
				if aa[key][j].distance_to(bb[key][j]) > 0.00015:
					return false
	return true


func prepare(scene, path, create, ops, dry, is_recipe = false, focus = ""):
	if not scene is Node3D or EditorInterface.is_playing_scene():
		return K.fail("Stop play and open a Node3D scene.")
	if not K.identifier(path):
		return K.fail("Use a short identifier for the model name.")
	root = scene
	is_creation = create
	initial_name = path
	var old = K.empty()
	if create:
		if root.has_node(NodePath(path)):
			return K.fail("That node name is taken. Choose a new name.")
	else:
		var result = read(root, path)
		if result.has("error"):
			return result
		node = result.node
		before = node.mesh
		old = result.doc
		if not consistent(node, old):
			return K.fail(
				"Geometry or materials were changed outside Forge. Restore them or edit a new copy."
			)
	var cache = K.transaction_cache()
	var plan = K.recipe(old, ops, cache) if is_recipe else K.plan(old, ops, cache)
	if plan.has("error"):
		return plan
	if focus:
		if not plan.doc.parts.has(focus):
			return K.fail("select_part must exist in the completed model.")
		plan.part = focus
	var info = K.summary(plan.doc, cache)
	if not plan.get("bevels", []).is_empty():
		info["bevels"] = plan.bevels
	info.merge({"model": path, "part": plan.part, "dry_run": dry, "operations": ops.size()})
	if dry:
		info.merge(K.impact(old, plan.doc, info))
		draft = plan.doc
		draft_cache = cache
	else:
		after = K.bake(plan.doc, true, true, cache)
		after.resource_name = path
		if create:
			node = MeshInstance3D.new()
			node.name = path
	return info


func _notification(what):
	if (
		what == NOTIFICATION_PREDELETE
		and is_creation
		and is_instance_valid(node)
		and not node.get_parent()
	):
		node.free()


func apply(forward):
	if not is_instance_valid(node) or not is_instance_valid(root):
		return
	if is_creation:
		if forward and not node.get_parent():
			node.mesh = after
			root.add_child(node)
			node.owner = root
		elif not forward and node.get_parent() == root:
			root.remove_child(node)
	else:
		node.mesh = after if forward else before


func commit(label: String, forward: bool, execute: bool):
	var manager = EditorInterface.get_editor_undo_redo()
	manager.create_action(label, UndoRedo.MERGE_DISABLE, root)
	manager.add_do_method(self, "apply", forward)
	manager.add_undo_method(self, "apply", not forward)
	manager.commit_action(execute)


func forge_revision():
	var live = is_instance_valid(node) and node.get_parent() == root and node.mesh
	return {"model": initial_name, "source_id": str(node.mesh.get_instance_id()) if live else ""}


func can_reverse(undo):
	if not is_instance_valid(root) or not is_instance_valid(node):
		return false
	if is_creation and not undo:
		return not node.get_parent() and not root.has_node(NodePath(initial_name))
	return (
		node.get_parent() == root
		and node.owner == root
		and node.mesh == (after if undo else before)
		and node.name == initial_name
	)


func verify_reversed():
	return {} if can_reverse(false) else K.fail("Editor state differs after undo.")
