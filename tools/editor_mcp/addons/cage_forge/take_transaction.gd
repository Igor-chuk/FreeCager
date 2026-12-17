@tool
extends RefCounted
## Each take is a new, editable snapshot. Never overwrite another take's manual edits.
const K = preload("kernel.gd")
const D = preload("document.gd")
const Builder = preload("take_builder.gd")
var root
var node
var old_mesh
var take
var take_name
var source_name
var previous = []


static func snapshots(scene, source):
	var result = []
	for n in scene.get_children():
		if n is Node3D and n.owner == scene and n.get_script() == Builder.Playback and n.has_meta(Builder.META) and n.get_meta("_forge_source","") == source:
			result.append(n)
	return result


static func identify(scene, name):
	var found = []
	for item in snapshots(scene,name):
		found.append({"name":str(item.name),"visible":item.visible})
	return found


## Read only the bounded authored recipe, not arbitrary scene metadata.
## Seek an isolated re-build so inspectors don't dirty the open scene, play
## audio, evaluate scripts attached to the take or alter any user animation.
static func inspect_take(scene,source,doc,name,frame):
	if not K.identifier(name):
		return K.fail("Choose a take name reported by forge_inspect.")
	for item in snapshots(scene,source):
		if str(item.name)!=name:
			continue
		var metadata = item.get_meta(Builder.META)
		if not metadata is Dictionary:
			return K.fail("Missing Motion recipe.")
		var recipe = metadata.duplicate(true)
		var meshes = Builder.split(doc)
		var err = Builder.normalize(recipe,meshes)
		if err:
			return K.fail("Cannot bind this take onto the current source: "+err)
		if not K.number(frame,0,recipe.frames):
			return K.fail("Choose a frame within this take.")
		var sample = Builder.build(meshes,recipe)
		var rig = sample.get_node("Rig")
		Builder.Motion.pose(sample,recipe,frame)
		var details = {"name":name,"recipe":recipe,"frame":frame,"joints":[]}
		for i in rig.get_bone_count():
			var joint = Builder.Motion.model_pose(rig, i)
			details.joints.append({"bone":str(rig.get_bone_name(i)),"position":K.xyz(joint.origin),
				"orientation_deg":K.xyz(joint.basis.orthonormalized().get_euler()*(180/PI))})
		if recipe.has("panel"):
			var simulation = Builder.Effects.Fracture.new(sample,recipe)
			simulation.sample(frame,recipe.panel.hits)
			details.response={"generated":simulation.cells.size(),"detached":simulation.detached_count(),
				"cut":recipe.panel.get("cut","shell"),"collision":recipe.panel.get("collision","floor"),
				"fragment_contacts":simulation.solver.collisions if simulation.solver else 0}
		sample.free()
		return details
	return K.fail("No such take for this source.")


## Only local, owned Forge takes. Never follow node paths from a recipe.
static func source_options(scene):
	var choices = []
	for n in scene.get_children():
		if n.owner==scene and n is Node3D and n.get_script()==Builder.Playback and n.has_meta(Builder.META) and K.identifier(str(n.name)):
			choices.append(str(n.name))
	return choices


static func transfer(scene,request,recipe):
	if not Builder.only(request,["take","clip","name","remap"]) or not K.identifier(request.get("take")) or not request.take in source_options(scene):
		return K.fail("Select an authored Forge take in this scene.")
	var item = scene.get_node(NodePath(request.take))
	var model = D.read(scene,item.get_meta("_forge_source",""))
	if model.has("error") or not D.consistent(model.node,model.doc):
		return K.fail("The source model needs a clean Forge mesh.")
	var raw = item.get_meta(Builder.META)
	if not raw is Dictionary:
		return K.fail("No authored source recipe.")
	var src = raw.duplicate(true)
	var error = Builder.normalize(src,Builder.split(model.doc))
	if error:
		return K.fail("Source clip: "+error)
	return preload("clip_transfer.gd").bake(src,recipe,request.get("clip",src.active),request.get("name"),request.get("remap",{}))


func prepare(scene, a):
	if EditorInterface.is_playing_scene():
		return K.fail("Stop play first.")
	var current = D.read(scene,a.model)
	if current.has("error"):
		return current
	root = scene
	node = current.node
	source_name = str(node.name)
	old_mesh = node.mesh
	if str(old_mesh.get_instance_id()) != a.get("source_id"):
		return K.fail("Inspect the source mesh again.")
	if not D.consistent(node,current.doc):
		return K.fail("Source changed outside Forge; use a clean Forge model.")
	take_name = a.get("take")
	if not K.identifier(take_name) or scene.has_node(NodePath(take_name)):
		return K.fail("Choose a new, unused take name.")
	if not a.get("recipe") is Dictionary:
		return K.fail("Provide a Motion recipe.")
	var recipe = a.recipe.duplicate(true)
	var import_clip = recipe.has("retarget")
	var request = recipe.get("retarget")
	recipe.erase("retarget")
	var meshes = Builder.split(current.doc)
	var error = Builder.normalize(recipe,meshes)
	if error:
		return K.fail(error)
	if import_clip:
		var copied = transfer(scene,request,recipe)
		if copied.has("error"):
			return copied
		recipe.merge(copied,true)
		error = Builder.normalize(recipe,meshes)
		if error:
			return K.fail(error)
	var dry = a.get("dry_run",true)
	var result = {"model":a.model,"part":current.doc.parts.keys()[0],"take":take_name,
		"dry_run":dry,"bones":recipe.bones.size(),"keys":recipe.keys.size(),"bindings":meshes.size(),
		"ik":recipe.ik.size(),"hidden":[],"frames":recipe.frames,"fps":recipe.fps}
	for n in [node]+snapshots(root,source_name):
		if n.visible:
			previous.append(n)
			result.hidden.append(str(n.name))
	if not dry:
		take = Builder.build(meshes,recipe,true)
		take.name = take_name
		take.set_meta("_forge_source",source_name)
		take.transform = node.transform
		result.transaction = self
	return result


func _notification(what):
	if what == NOTIFICATION_PREDELETE and is_instance_valid(take) and not take.get_parent():
		take.free()


func owned(n):
	n.owner = root
	for child in n.get_children():
		owned(child)


func apply(forward):
	if not is_instance_valid(root) or not is_instance_valid(take):
		return
	if forward and not take.get_parent():
		root.add_child(take)
		owned(take)
	elif not forward and take.get_parent() == root:
		root.remove_child(take)
	for n in previous:
		if is_instance_valid(n) and n.get_parent() == root:
			n.visible = not forward


func commit(label: String, forward: bool, execute: bool):
	var manager = EditorInterface.get_editor_undo_redo()
	manager.create_action(label,UndoRedo.MERGE_DISABLE,root)
	manager.add_do_method(self,"apply",forward)
	manager.add_undo_method(self,"apply",not forward)
	manager.commit_action(execute)


func forge_revision():
	return {"model":source_name,"source_id":str(old_mesh.get_instance_id())}


func can_reverse(undo):
	if not is_instance_valid(root) or not is_instance_valid(node) or not is_instance_valid(take):
		return false
	if node.mesh != old_mesh or node.get_parent() != root or node.name != source_name:
		return false
	for n in previous:
		if not is_instance_valid(n) or n.get_parent() != root or n.visible == undo:
			return false
	if undo:
		return take.get_parent() == root and take.name == take_name and take.owner == root
	return not take.get_parent() and not root.has_node(NodePath(take_name))


func verify_reversed():
	return {} if can_reverse(false) else K.fail("Take undo could not be confirmed.")
