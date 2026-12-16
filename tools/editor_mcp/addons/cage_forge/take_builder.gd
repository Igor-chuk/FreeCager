@tool
extends RefCounted
const K = preload("kernel.gd")
const Motion = preload("motion.gd")
const Playback = preload("take.gd")
const META = &"_forge_take"
const FIELDS = ["fps", "frames", "loop", "active", "overlay", "mix", "keys", "bones", "bindings", "ik"]


static func only(a, names):
	return a is Dictionary and a.keys().all(func(k): return k in names)


static func defaults():
	return {"fps": 24, "frames": 48, "loop": true, "active": "Main", "overlay": "", "mix": 0.5,
		"keys": [], "bones": [], "bindings": [], "ik": []}


static func split(doc):
	var meshes = {}
	for id in doc.parts:
		var subset = K.empty()
		subset.materials = doc.get("materials", {})
		subset.parts[id] = doc.parts[id]
		meshes[id] = K.bake(subset, false)
	return meshes


static func normalize(r, meshes):
	if not only(r, FIELDS):
		return "Unknown Motion setting."
	r.merge(defaults())
	if not K.index(r.fps, 121) or r.fps < 1 or not K.index(r.frames, 36001) or r.frames < 1:
		return "Choose 1–120 fps and a duration of 1–36000 frames."
	if not r.loop is bool or not K.identifier(r.active) or (r.overlay != "" and not K.identifier(r.overlay)) or not K.number(r.mix, 0, 1):
		return "Use valid clip names, loop on/off and a 0–1 overlay mix."
	for k in ["keys", "bones", "bindings", "ik"]:
		if not r[k] is Array:
			return k + " must be a list."
	if not r.bones:
		for id in meshes:
			r.bones.append({"name": id, "pivot": K.xyz(meshes[id].get_aabb().get_center())})
	if r.bones.size() > 256 or r.keys.size() > 4096 or r.bindings.size() > 256 or r.ik.size() > 16:
		return "Limit: 256 bones, 4096 keys, 256 bindings and 16 IK chains."
	var names = {}
	for bone in r.bones:
		if not only(bone, ["name","parent","pivot","min_deg","max_deg"]) or not K.identifier(bone.get("name")) or names.has(bone.name) or not K.vector(bone.get("pivot")):
			return "Provide a unique bone name and absolute model-space pivot."
		if bone.get("parent","") != "" and not names.has(bone.parent):
			return "Declare parent bones first."
		if bone.has("min_deg") or bone.has("max_deg"):
			if not K.vector(bone.get("min_deg"), -180) or not K.vector(bone.get("max_deg"), -180):
				return "Joint limits require XYZ min and max in degrees."
			for i in 3:
				if bone.min_deg[i] > bone.max_deg[i] or bone.max_deg[i] > 180:
					return "Require -180 ≤ min ≤ max ≤ 180."
		names[bone.name] = bone
	var bound = {}
	for bind in r.bindings:
		if not only(bind, ["part","bone","second","weight","axis","start","end"]) or not meshes.has(bind.get("part")) or bound.has(bind.part):
			return "Name one existing part per binding."
		bound[bind.part] = true
		if not names.has(bind.get("bone")) or (bind.has("second") and not names.has(bind.second)):
			return "Unknown bone in skin binding."
		if bind.has("axis") or bind.has("start") or bind.has("end"):
			if not bind.get("axis") in ["x","y","z"] or not K.number(bind.get("start")) or not K.number(bind.get("end")) or is_equal_approx(float(bind.start), float(bind.end)) or not bind.has("second") or bind.has("weight"):
				return "Gradient requires a second bone, axis, distinct start/end and no constant weight."
		elif bind.has("weight") and (not K.number(bind.weight,0,1) or not bind.has("second")):
			return "Use weight 0–1 for the second bone."
	for id in meshes:
		if not bound.has(id) and not names.has(id):
			return "Bind part " + id + " to a bone or use auto rig."
	var tips = {}
	for goal in r.ik:
		if not only(goal, ["tip","target","weight","iterations","links"]) or not names.has(goal.get("tip")) or tips.has(goal.tip) or not names[goal.tip].get("parent","") or not K.vector(goal.get("target")):
			return "Use a unique child bone as IK tip and a model-space XYZ target."
		goal.merge({"weight":1.0, "iterations":10, "links":2})
		if not K.number(goal.weight,0,1) or not K.index(goal.iterations,33) or goal.iterations < 1 or not K.index(goal.links,17) or goal.links < 1:
			return "IK: 1–32 iterations, 1–16 links and 0–1 weight."
		tips[goal.tip] = true
	var seen = {}
	var curves = {}
	var clips = {r.active:true}
	for key in r.keys:
		if not only(key, ["clip","bone","frame","xyz","curve","channel"]):
			return "Invalid key."
		key.merge({"channel":"rotate","curve":"linear","clip":r.active})
		if not K.identifier(key.clip) or not names.has(key.get("bone")) or not K.index(key.get("frame"), r.frames+1) or not K.vector(key.get("xyz")):
			return "Use a known bone, a frame inside the clip and a finite XYZ key."
		if not key.channel in ["rotate","translate","scale","target"] or not key.curve in ["step","linear","cubic"]:
			return "Unknown channel or curve."
		if key.channel == "target" and not tips.has(key.bone):
			return "Create an IK goal for this tip first."
		if key.channel == "scale" and key.xyz.min() < 0.0001:
			return "Scale must be positive."
		var path = key.clip + "/" + key.bone + "/" + key.channel
		var token = path + "/" + str(int(key.frame))
		if seen.has(token) or curves.get(path,key.curve) != key.curve:
			return "One key per frame and one interpolation style per track."
		seen[token] = true
		curves[path] = key.curve
		clips[key.clip] = true
	if clips.size() > 32 or (r.overlay and not clips.has(r.overlay)):
		return "Use up to 32 clips and key the overlay before mixing."
	return ""


static func skin(mesh, rig, bind):
	var a = rig.find_bone(bind.bone)
	var b = rig.find_bone(bind.get("second",bind.bone))
	var axis = ["x","y","z"].find(bind.get("axis",""))
	var result = ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arrays = mesh.surface_get_arrays(i)
		var bones = PackedInt32Array()
		var weights = PackedFloat32Array()
		for p in arrays[Mesh.ARRAY_VERTEX]:
			var w = bind.get("weight",0.5) if a != b else 0.0
			if axis >= 0:
				w = clampf(inverse_lerp(float(bind.start),float(bind.end),p[axis]),0,1)
			bones.append_array(PackedInt32Array([a,b,0,0]))
			weights.append_array(PackedFloat32Array([1.0-w,w,0,0]))
		arrays[Mesh.ARRAY_BONES] = bones
		arrays[Mesh.ARRAY_WEIGHTS] = weights
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(i,mesh.surface_get_material(i))
		result.surface_set_name(i,mesh.surface_get_name(i))
	return result


static func add(parent, node, id):
	node.name = id
	parent.add_child(node)
	return node


static func build(meshes, recipe, runtime = false):
	var take = Node3D.new()
	take.set_meta(META,recipe.duplicate(true))
	var rig = add(take,Skeleton3D.new(),"Rig")
	var rest = {}
	for spec in recipe.bones:
		var i = rig.add_bone(spec.name)
		var pivot = K.vec(spec.pivot)
		rest[spec.name] = pivot
		if spec.get("parent",""):
			rig.set_bone_parent(i,rig.find_bone(spec.parent))
			pivot -= rest[spec.parent]
		rig.set_bone_rest(i,Transform3D(Basis.IDENTITY,pivot))
	rig.reset_bone_poses()
	var skin_resource = rig.create_skin_from_rest_transforms()
	var bindings = {}
	for bind in recipe.bindings:
		bindings[bind.part] = bind
	for id in meshes:
		var obj = add(rig,MeshInstance3D.new(),id)
		obj.mesh = skin(meshes[id],rig,bindings.get(id,{"bone":id}))
		obj.skeleton = NodePath("..")
		obj.skin = skin_resource
	var goals = add(take,Node3D.new(),"Goals")
	for spec in recipe.ik:
		add(goals,Marker3D.new(),spec.tip).position = K.vec(spec.target)
	var player = add(take,AnimationPlayer.new(),"AnimationPlayer")
	var library = AnimationLibrary.new()
	var clips = {recipe.active:true}
	for key in recipe.keys:
		clips[key.clip] = true
	for name in clips:
		library.add_animation(name,Motion.clip(recipe,name,rig))
	player.add_animation_library("",library)
	if runtime:
		take.set_script(Playback)
	return take

