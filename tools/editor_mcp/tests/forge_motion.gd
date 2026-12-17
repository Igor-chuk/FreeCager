extends SceneTree
## Run copied inside a project with addons/cage_forge installed.
const K = preload("res://addons/cage_forge/kernel.gd")
const B = preload("res://addons/cage_forge/take_builder.gd")
var failures = 0


func check(state, label):
	if not state:
		failures += 1
		printerr("FAIL: ",label)
	else:
		print("PASS: ",label)


func _initialize():
	call_deferred("run")


func run():
	var ops = [{"op":"box","part":"Hub","at":[-1,0,0],"finish":"bronze"},
		{"op":"box","part":"Collar","at":[1,0,0],"size":[1,0.5,0.6],"finish":"teal"}]
	var joint = {"op":"bridge","part":"Neck","first":{"part":"Hub","face":1},
		"second":{"part":"Collar","face":0},"waist":0.72,"segments":6,"finish":"steel"}
	var independent = K.plan(K.empty(),ops+[joint])
	check(independent.has("doc") and independent.doc.parts.size()==3 and K.valid(independent.doc),"non-destructive bridge")
	joint.weld = true
	var welded = K.plan(K.empty(),ops+[joint])
	check(welded.has("doc") and welded.doc.parts.size()==1 and K.valid(welded.doc),"watertight cap weld")
	if welded.has("doc"):
		check(K.bake(welded.doc).get_surface_count()==3,"all three finish slots retained")
	joint.second.face=1
	check(K.plan(K.empty(),ops+[joint]).has("error"),"reject mismatched normal")
	joint.second.face = 0
	var mixed = [{"op":"cylinder","part":"Hub","sides":9,"at":[-1,0,0],"finish":"teal","length":.68,"radius":.63},
		{"op":"loft","part":"Collar","rings":[[-.38,0,0,.29,.41],[.38,0,0,.37,.45]],"sides":16,"at":[1.1,.2,0],"rotate":[0,0,18],"finish":"graphite"}]
	var bent = K.plan(K.empty(),mixed+[joint])
	check(bent.has("doc") and K.valid(bent.doc) and K.bake(bent.doc).get_surface_count()==3,"9 to 16 corners, tilted 18°, sealed and painted: "+bent.get("error",""))
	var arch = joint.duplicate(true)
	arch.rise = .31
	arch.drift = -.179
	var backed = K.plan(K.empty(),mixed+[arch])
	check(backed.has("doc") and K.valid(backed.doc) and K.bake(backed.doc).get_surface_count()==3,
		"bowed weld retains curved 9- and 16-sided caps and finishes")
	var curved = K.plan(K.empty(),ops+[arch])
	if curved.has("doc"):
		var points = curved.doc.parts.Neck.v
		var central = points.filter(func(p):return absf(p.x)<.00001)
		var center = Vector3.ZERO
		for p in central:
			center+=p/central.size()
		check(central.size()==4 and center.distance_to(Vector3(0,.31,-.179))<1e-5,
			"arch midspan follows both signed axes")
	else:
		check(false,curved.hint)
	arch.segments=2
	check(K.plan(K.empty(),ops+[arch]).has("error"),"curved two-span fold refused")
	arch.segments=6
	arch.rise=1.5
	check(K.plan(K.empty(),ops+[arch]).has("error"),"out-of-range arch rejected before edit")
	mixed[1].rotate[2] = 45
	check(K.plan(K.empty(),mixed+[joint]).has("error"),"reject excessive cap tilt")
	var lights = preload("res://addons/cage_forge/look.gd").new()
	var stage = Node3D.new()
	root.add_child(stage)
	lights.create(stage)
	var initial_bias = lights.lamps[0].shadow_bias
	lights.configure({"mode":"Render","lighting":"Canopy","exposure":0.0})
	var energy = lights.lamps[0].light_energy
	lights.configure({"exposure":1.0})
	check(lights.environment.tonemap_exposure==2.0 and energy==lights.lamps[0].light_energy,"one stop doubles exposure without changing radiance")
	lights.configure({"lighting":"Neutral","exposure":0.0})
	check(lights.environment.tonemap_exposure==1.0 and lights.lamps[0].shadow_bias==initial_bias,"restore previous studio settings")
	stage.free()
	var source = K.plan(K.empty(),[{"op":"box","part":"Link","size":[2,0.2,0.3],"at":[1,0,0]}])
	var meshes = B.split(source.doc)
	var recipe = {"bones":[{"name":"Base","pivot":[0,0,0]},
		{"name":"Joint","parent":"Base","pivot":[1,0,0],"min_deg":[-90,-90,-130],"max_deg":[90,90,130]},
		{"name":"Tip","parent":"Joint","pivot":[2,0,0]}],
		"ik":[{"tip":"Tip","target":[1,1,0]}],
		"bindings":[{"part":"Link","bone":"Base","second":"Joint","axis":"x","start":0,"end":2}],
		"keys":[{"bone":"Base","xyz":[0,0,0],"frame":0,"curve":"cubic"},
			{"bone":"Base","xyz":[0,0,45],"frame":24,"curve":"cubic"},
			{"bone":"Base","xyz":[0,0,0],"frame":48,"curve":"cubic"},
			{"bone":"Base","channel":"translate","xyz":[0,1,0],"frame":0,"clip":"Lift"},
			{"bone":"Base","channel":"translate","xyz":[0,0,0],"frame":0}]}
	var err = B.normalize(recipe,meshes)
	check(err == "", "valid array mesh recipe "+err)
	if err:
		quit(1)
		return
	var candidate = B.build(meshes,recipe,true)
	candidate.name = "TestTake"
	var pack = PackedScene.new()
	for child in candidate.find_children("*","",true,false):
		child.owner = candidate
	check(pack.pack(candidate) == OK,"pack")
	candidate.free()
	var path = "user://motion-test.tscn"
	check(ResourceSaver.save(pack,path) == OK,"save")
	var take = ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_IGNORE).instantiate()
	root.add_child(take)
	take.playing = false
	var rig = take.get_node("Rig")
	check(take.get_node("AnimationPlayer").get_animation_list().size()==2,"reopened independent native clips")
	var arrays = rig.get_node("Link").mesh.surface_get_arrays(0)
	var weights = arrays[Mesh.ARRAY_WEIGHTS]
	check(weights.size()==arrays[Mesh.ARRAY_VERTEX].size()*4,"four-slot native skin")
	var normalized = true
	for i in arrays[Mesh.ARRAY_VERTEX].size():
		normalized = normalized and is_equal_approx(weights[i*4]+weights[i*4+1],1.0) and is_equal_approx(weights[i*4+1],arrays[Mesh.ARRAY_VERTEX][i].x/2)
	check(normalized,"position-based weight gradient")
	print("reached ",rig.get_bone_global_pose(2).origin)
	check(rig.get_bone_global_pose(2).origin.distance_to(Vector3(1,1,0)) < 0.01,"two-link inverse kinematics")
	take.seek_frame(12.0)
	var first = rig.get_bone_global_pose(2)
	take.seek_frame(43.0)
	take.seek_frame(12.0)
	check(first.is_equal_approx(rig.get_bone_global_pose(2)), "random access frame parity")
	check(take.select_clip("Main","Lift",0.6) and is_equal_approx(rig.get_bone_pose_position(0).y,0.6),"partial overlay")
	check(take.set_goal("Tip",Vector3(10,0,0)) and rig.get_bone_global_pose(2).origin.is_finite(),"unreachable goal remains finite")
	check(not take.set_goal("Missing",Vector3.ZERO),"reject missing joints")
	check(B.normalize({"bones":[{"name":"Root","pivot":[0,0,0],"parent":"Root"}]},meshes)!="","cycle rejected")
	check(B.normalize({"keys":[{"bone":"Link","frame":0,"xyz":[0,1,1],"channel":"scale"}]},meshes)!="","invalid scale rejected")
	take.free()
	var response = {"loop":false,"panel":{"part":"Link","count":40,"material":"clay",
		"hits":[{"u":0.24,"v":0.6,"frame":5,"force":1.8}],"radius":1},
		"flows":[{"kind":"dust","count":60},{"kind":"leaves"},{"kind":"spray"},{"kind":"foam"}]}
	check(B.normalize(response,meshes)=="","panel and four particle presets")
	var lab = B.build(meshes,response,true)
	root.add_child(lab)
	lab.seek_frame(12)
	var effect = lab.effects.bodies
	var fragments = effect.detached_count()
	print("fragments ",fragments,"/",effect.cells.size()," links ",effect.edges.size())
	check(fragments>0 and fragments<40,"partial break and anchored pieces")
	var old = effect.cells[0].node.transform
	var contacts = lab.recording()
	lab.seek_frame(0)
	check(effect.detached_count()==0 and effect.original.visible,"rewind to intact state")
	check(lab.replay([]) and lab.contact(Vector2(0.84,0.5),2),"live event")
	lab.seek_frame(12)
	check(effect.cells[0].node.position.x>old.origin.x,"different contact changes geometry")
	check(lab.replay(contacts) and old.is_equal_approx(effect.cells[0].node.transform),"record and replay")
	check(lab.effects.clouds[0].batch.visible_instance_count > 0,"pooled particles")
	check(not lab.contact(Vector2(-1,0.1)),"invalid hit rejected")
	lab.free()

	quit(1 if failures else 0)
