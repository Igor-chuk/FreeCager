@tool
extends RefCounted
const K = preload("kernel.gd")
const Effects = preload("effects.gd")
const Motion = preload("motion.gd")
const Playback = preload("take.gd")
const META = &"_forge_take"
const FIELDS = ["fps", "frames", "loop", "active", "overlay", "mix", "keys", "bones", "bindings", "ik","flows","panel"]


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
		if bone.get("parent","") != "" and not K.identifier(bone.parent):
			return "Parent must be a bone name."
		if bone.has("min_deg") or bone.has("max_deg"):
			if not K.vector(bone.get("min_deg"), -180) or not K.vector(bone.get("max_deg"), -180):
				return "Joint limits require XYZ min and max in degrees."
			for i in 3:
				if bone.min_deg[i] > bone.max_deg[i] or bone.max_deg[i] > 180:
					return "Require -180 ≤ min ≤ max ≤ 180."
		names[bone.name] = bone
	# The editor may reparent an early part to a bone created much later.
	var ordered = []
	var ready = {}
	while ordered.size() < names.size():
		var previous = ordered.size()
		for bone in r.bones:
			if not ready.has(bone.name) and (not bone.get("parent","") or ready.has(bone.parent)):
				ordered.append(bone)
				ready[bone.name] = true
		if ordered.size() == previous:
			return "Missing parent or cycle in rig."
	r.bones = ordered
	var bound = {}
	for bind in r.bindings:
		if not only(bind, ["part","bone","second","weight","axis","start","end","envelope"]) or not meshes.has(bind.get("part")) or bound.has(bind.part):
			return "Name one existing part per binding."
		bound[bind.part] = true
		if not names.has(bind.get("bone")) or (bind.has("second") and not names.has(bind.second)):
			return "Unknown bone in skin binding."
		if bind.has("envelope"):
			if bind.size()!=4 or not bind.has("second") or not K.number(bind.envelope,0.0001,1000):
				return "Use a start bone, second (tip), envelope radius and part."
			var tip = bind.second
			var count = 1
			while tip != bind.bone and names[tip].get("parent",""):
				tip = names[tip].parent
				count += 1
			if tip!=bind.bone or count<2 or count>16:
				return "Envelope needs a continuous chain of 2–16 bones ending in a descendant."
		elif bind.has("axis") or bind.has("start") or bind.has("end"):
			if not bind.get("axis") in ["x","y","z"] or not K.number(bind.get("start")) or not K.number(bind.get("end")) or is_equal_approx(float(bind.start), float(bind.end)) or not bind.has("second") or bind.has("weight"):
				return "Gradient requires a second bone, axis, distinct start/end and no constant weight."
		elif bind.has("weight") and (not K.number(bind.weight,0,1) or not bind.has("second")):
			return "Use weight 0–1 for the second bone."
	for id in meshes:
		if not bound.has(id) and not names.has(id):
			return "Bind part " + id + " to a bone or use auto rig."
	var tips = {}
	for goal in r.ik:
		if not only(goal, ["tip","target","weight","iterations","links","pole"]) or not names.has(goal.get("tip")) or tips.has(goal.tip) or not names[goal.tip].get("parent","") or not K.vector(goal.get("target")):
			return "Use a unique child bone as IK tip and a model-space XYZ target."
		goal.merge({"weight":1.0, "iterations":10, "links":2})
		if not K.number(goal.weight,0,1) or not K.index(goal.iterations,33) or goal.iterations < 1 or not K.index(goal.links,17) or goal.links < 1:
			return "IK: 1–32 iterations, 1–16 links and 0–1 weight."
		if goal.has("pole") and (not K.vector(goal.pole) or goal.links!=2 or not names[names[goal.tip].parent].get("parent","")):
			return "A model-space bend pole needs a two-link chain with two ancestors."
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
	return response(r, meshes)


static func response(r, meshes):
	if r.has("panel"):
		var p = r.panel
		if not only(p,["part","seed","material","cut","collision","contact_fx","support","count","floor_y","gravity","rebound","dent","flex","radius","toughness","hits"]) or not meshes.has(p.get("part")):
			return "Choose a panel part."
		var mesh = meshes[p.part]
		var b = mesh.get_aabb()
		if b.size.x<0.05 or b.size.y<0.05 or b.size.z<0.001:
			return "Use solid geometry at least .05 x .05 x .001 in model space."
		var indices = 0
		for i in mesh.get_surface_count():
			indices += mesh.surface_get_array_index_len(i)
		if indices < 12 or indices>12288 or mesh.get_surface_count()>16:
			return "Choose a closed Forge part up to 4096 triangles and 16 finishes."
		var static_root = r.bones.any(func(j):return j.name==p.part and j.get("parent","")=="")
		if not static_root or r.bindings.any(func(j):return j.part==p.part or j.bone==p.part or j.get("second","")==p.part) or r.keys.any(func(k):return k.bone==p.part) or r.bones.any(func(j):return j.get("parent","")==p.part):
			return "Make the panel an independent static part; animate other parts."
		p.merge({"material":"wood","support":"bottom","seed":137,"count":48,"radius":0.24,
			"gravity":9.81,"rebound":0.18,"floor_y":b.position.y,"toughness":1.0,"hits":[]})
		if not p.get("cut","shell") in ["shell","volume"] or not p.get("collision","floor") in ["floor","debris"]:
			return "Cut: shell or volume. Collision: floor or debris."
		if not p.get("contact_fx","none") in ["none","dust","spray"]:
			return "Contact effect: none, dust or spray."
		var soft = p.material == "rubber"
		p.merge({"dent":0.0 if soft else 0.045,"flex":0.10 if soft else 0.025})
		if not p.material in ["glass","wood","clay","rubber"] or not p.support in ["bottom","top","sides"]:
			return "Material: wood, glass, clay, rubber; support: bottom, top or sides."
		if not K.index(p.seed,2147483648) or not K.index(p.count,97) or p.count < 8 or not K.number(p.radius,0.02,2) or not K.number(p.toughness,0.02,100) or not K.number(p.gravity,0.1,50) or not K.number(p.floor_y) or p.floor_y>b.position.y+0.001 or not K.number(p.rebound,0,1) or not K.number(p.flex,0,1) or not K.number(p.dent,0,1):
			return "Check floor ≤ panel bottom, cells 8–96, gravity .1–50, rebound / dent / flex 0–1."
		if not p.hits is Array or p.hits.size()>16 or not p.hits.all(func(h):return Effects.valid_hit(h,r.frames)):
			return "Use ≤16 contacts, u/v in 0–1, force .01–8, frame inside take."
		if p.get("cut","shell")=="volume":
			var shell=Effects.Fracture.Section.new(mesh)
			var solid=Effects.Fracture.Volume.new(shell,p.seed)
			if solid.groups(shell.source).size()>p.count:
				return "Increase Cells: every disconnected skin needs at least one piece."
		if p.hits:
			var probe = Effects.Fracture.Section.new(mesh)
			for hit in p.hits:
				if probe.surface(hit) == null:
					return "Contact misses the shell. Pick U / V inside the silhouette."
		p.hits.sort_custom(func(x,y):return x.frame<y.frame)
	if not r.get("flows",[]) is Array or r.get("flows",[]).size()>8:
		return "Use up to eight flow layers."
	var particles = 0
	for f in r.get("flows",[]):
		if not only(f,["kind","count","seed","wind","origin","start","floor_y","life","size","speed","swirl","radius","color","opacity","burst"]) or not f.get("kind") in Effects.Flow.TYPES:
			return "Use dust, leaves, spray or foam."
		var style = Effects.Flow.TYPES.find(f.kind)
		f.merge({"seed":137,"count":96,"wind":[0.18,0,0],"origin":[0,0,0],"radius":0.2,"start":0,
			"floor_y":-100,"life":[2,5,0.8,1.5][style],"size":[0.25,0.1,0.06,0.18][style],
			"speed":[0.45,0.6,2.1,0.2][style],"swirl":0.1,"burst":false,
			"color":["b9a489","91a450","d7eaff","e7fcff"][style],"opacity":[0.25,0.94,0.8,0.45][style]})
		if not K.index(f.seed,2147483648) or not K.index(f.count,2049) or f.count < 1 or not K.vector(f.wind) or not K.vector(f.origin) or not K.number(f.radius,0,100) or not K.number(f.start,0,36000) or not K.number(f.floor_y) or not K.number(f.life,0.05,120) or not K.number(f.size,0.001,100) or not K.number(f.speed,0,100) or not K.number(f.swirl,-20,20) or not f.burst is bool or not f.color is String or not Color.html_is_valid(f.color) or not K.number(f.opacity,0,1):
			return "Invalid flow layer. Check color, timing, shape, opacity and particle count."
		particles += f.count
	return "2048 active particles per take." if particles > 2048 else ""


## An envelope is the union of a named, continuous path through the tree.
## Compute weights from bind-space segments (not animation poses) and keep
## at most four contributions per vertex, normalized into native skin slots.
static func envelope(rig,a,b):
	var path = [b]
	while b != a:
		b = rig.get_bone_parent(b)
		path.push_front(b)
	var spans = []
	for i in path.size():
		var p = rig.get_bone_global_rest(path[i]).origin
		var q = rig.get_bone_global_rest(path[i+1]).origin if i+1<path.size() else p
		spans.append([path[i],p,q])
	return spans


static func influences(spans,p,radius):
	var ranked = []
	for span in spans:
		var nearest = span[1] if span[1]==span[2] else Geometry3D.get_closest_point_to_segment(p,span[1],span[2])
		ranked.append([p.distance_squared_to(nearest),span[0]])
	ranked.sort_custom(func(x,y):return x[0]<y[0])
	var slots = PackedInt32Array([0,0,0,0])
	var weights = PackedFloat32Array([0,0,0,0])
	var total = 0.0
	for i in mini(4,ranked.size()):
		slots[i] = ranked[i][1]
		var w = exp(-(ranked[i][0]-ranked[0][0])/(radius*radius))
		total += w
		weights[i] = w
	for i in 4:
		weights[i] /= total
	return [slots,weights]


static func skin(mesh, rig, bind):
	var a = rig.find_bone(bind.bone)
	var b = rig.find_bone(bind.get("second",bind.bone))
	var axis = ["x","y","z"].find(bind.get("axis",""))
	var spans = envelope(rig,a,b) if bind.has("envelope") else []
	var result = ArrayMesh.new()
	for i in mesh.get_surface_count():
		var arrays = mesh.surface_get_arrays(i)
		var bones = PackedInt32Array()
		var weights = PackedFloat32Array()
		for p in arrays[Mesh.ARRAY_VERTEX]:
			if spans:
				var components = influences(spans,p,bind.envelope)
				bones.append_array(components[0])
				weights.append_array(components[1])
				continue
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
