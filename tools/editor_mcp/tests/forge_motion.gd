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
	quit(1 if failures else 0)

