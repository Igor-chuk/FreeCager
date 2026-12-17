extends SceneTree
## Standalone acceptance checks for the same assets used by Field Notes.
## Optional --save-examples writes new editable studies, never replaces files.
const Gait = preload("gait.gd")
const Workshop = preload("bench.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
const Builder = preload("res://addons/cage_forge/take_builder.gd")
const Transaction = preload("res://addons/cage_forge/take_transaction.gd")
var failures = 0


func check(state,label):
	if state:
		print("PASS: ",label)
	else:
		printerr("FAIL: ",label)
		failures += 1


func _initialize():
	call_deferred("run")


func restore(name,source,recipe):
	var model = Node3D.new()
	model.name = "Study"
	var original = MeshInstance3D.new()
	original.name = "Source"
	original.mesh = K.bake(source)
	original.visible = false
	model.add_child(original)
	var take = Builder.build(Builder.split(source),recipe,true)
	take.name = name
	take.playing = true
	take.set_meta("_forge_source","Source")
	model.add_child(take)
	var camera = Camera3D.new()
	camera.position = Vector3(1.7,1.56,6 if name=="Recovery" else 3.8)
	camera.look_at_from_position(camera.position,Vector3(0,1.05,0))
	camera.fov = 40
	model.add_child(camera)
	var key = DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-42,-33,0)
	key.light_energy = 1.5
	model.add_child(key)
	for child in model.find_children("*","",true,false):
		child.owner = model
	var pack = PackedScene.new()
	check(pack.pack(model)==OK,name+" pack")
	model.free()
	var path = "user://"+name+".tscn"
	if "--save-examples" in OS.get_cmdline_user_args() and name != "OverlayWalker":
		path = "res://"+name+".tscn"
		if FileAccess.file_exists(path):
			print("Not replacing existing "+path)
			path = "user://"+name+".tscn"
	check(ResourceSaver.save(pack,path)==OK,name+" save")
	var study = ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_IGNORE).instantiate()
	root.add_child(study)
	check(K.valid(study.get_node("Source").mesh.get_meta(K.KEY)),name+" editable source survived reload")
	study.get_node(name).playing = false
	return study


func gait_case(human):
	var maker = Gait.Figure.new()
	if human:
		maker.hiker()
	else:
		maker.stag()
	var name = "Walker" if human else "Stag"
	var built = maker.build(name)
	if not built:
		check(false,name+" build")
		return
	var spec = built.take.get_meta(Builder.META)
	built.take.free()
	var study = restore(name,built.doc,spec)
	var actor = study.get_node(name)
	var rig = actor.get_node("Rig")
	var strongest = 0
	var mixed = 0
	var bad = 0
	for part in rig.get_children():
		var weights = part.mesh.surface_get_arrays(0)[Mesh.ARRAY_WEIGHTS]
		for i in range(0,weights.size(),4):
			var count = 0
			var total = 0.0
			for j in 4:
				if weights[i+j]>.002:
					count+=1
				total += weights[i+j]
			strongest = maxi(count,strongest)
			if count>1:
				mixed += 1
			if abs(total-1.0)>0.0001:
				bad += 1
	print(name," mixed=",mixed," max_slots=",strongest," joints=",rig.get_bone_count())
	check(mixed>250 and strongest>=3 and bad==0,name+" smooth envelope, normalized weights")
	var peak = 0.0
	var origin
	var changes = 0.0
	for frame in range(0,49,2):
		actor.seek_frame(frame)
		for goal in spec.ik:
			var p = rig.get_bone_global_pose(rig.find_bone(goal.tip))
			var target = actor.get_node("Goals/"+goal.tip).position
			peak = maxf(peak,p.origin.distance_to(target))
		var knee = rig.get_bone_global_pose(rig.find_bone("LeftKnee" if human else "NearFrontKnee"))
		if frame == 0:
			origin = knee
		changes = maxf(changes,knee.origin.distance_to(origin.origin))
	print(name," maximum tip error [m]=",peak," knee travel [m]=",changes)
	check(peak<.015 and changes>.07,name+" goal tracking and joint movement")
	actor.seek_frame(0)
	check(origin.is_equal_approx(rig.get_bone_global_pose(rig.find_bone("LeftKnee" if human else "NearFrontKnee"))),name+" seek identity")
	study.free()


func inspect_parity():
	var maker = Gait.Figure.new()
	maker.hiker()
	var made = maker.build("Walker")
	if not made:
		check(false, "sample rig builds")
		return
	var spec = made.take.get_meta(Builder.META).duplicate(true)
	made.take.free()
	spec.overlay = "Glimpse"
	spec.mix = .4
	for entry in [[0, 0], [24, 40], [48, 0]]:
		spec.keys.append({"clip":spec.overlay,"bone":"Gaze","frame":entry[0],
			"channel":"rotate","curve":"cubic","xyz":[0,entry[1],0]})
	check(Builder.normalize(spec, Builder.split(made.doc)).is_empty(), "overlay and IK combined")
	var study = restore("OverlayWalker",made.doc,spec)
	var actor = study.get_node("OverlayWalker")
	var rig = actor.get_node("Rig")
	var gaze_sweep = []
	var ankles = []
	var peak_position = 0.0
	var peak_angle = 0.0
	for frame in [0.0,24.0,16.0,24.0,7.5]:
		actor.seek_frame(frame)
		var data = Transaction.inspect_take(study,"Source",made.doc,"OverlayWalker",frame)
		if data.has("error"):
			check(false, "detached inspect at "+str(frame)+": "+data.error)
			study.free()
			return
		for i in rig.get_bone_count():
			var live = rig.get_bone_global_pose(i)
			var shot = data.joints[i]
			var from_report = Basis.from_euler(K.vec(shot.orientation_deg) * (PI / 180.0))
			var native = live.basis.orthonormalized()
			peak_position = maxf(peak_position, live.origin.distance_to(K.vec(shot.position)))
			for axis in 3:
				peak_angle = maxf(peak_angle, native[axis].distance_to(from_report[axis]))
		gaze_sweep.append(K.vec(data.joints[rig.find_bone("Gaze")].orientation_deg))
		ankles.append(K.vec(data.joints[rig.find_bone("LeftAnkle")].position))
	print("detached inspect max position error [m]=", peak_position,
		"; basis-vector error=", peak_angle)
	check(peak_position<.00002 and peak_angle<.00002, "detached inspect matches all live joints, IK and cubic overlay")
	check(absf(gaze_sweep[1].y)>10.0 and ankles[1].distance_to(ankles[2])>.03
		and ankles[1].distance_to(ankles[3])<.00002,
		"inspect catches actual gaze swing and moving IK goal across out-of-order seeks")
	study.free()


func volume(mesh):
	var sum = 0.0
	for i in mesh.get_surface_count():
		var a = mesh.surface_get_arrays(i)
		var v = a[Mesh.ARRAY_VERTEX]
		var ids = a[Mesh.ARRAY_INDEX]
		for j in range(0,v.size() if ids == null else ids.size(),3):
			if ids == null:
				sum += v[j].dot(v[j+2].cross(v[j+1]))
			else:
				sum += v[ids[j]].dot(v[ids[j+2]].cross(v[ids[j+1]]))
	return sum/6


func workshop_case():
	var bench = Workshop.new()
	root.add_child(bench)
	bench.generate(false)
	if bench.take == null:
		check(false,"workshop build")
		bench.free()
		return
	var study = restore("Recovery",bench.source.mesh.get_meta(K.KEY),bench.take.recipe)
	bench.free()
	var actor = study.get_node("Recovery")
	var lab = actor.effects.bodies
	var events = actor.recording()
	actor.seek_frame(30)
	var impact = lab.cutter.surface(events[0])
	check(impact.is_equal_approx(actor.effects.pulses.front().source),"dust starts on curved outer surface")
	var count = lab.detached_count()
	var first = lab.cells[0].node.transform
	var shape = lab.cells[0].node.mesh.get_aabb()
	print("cells=",lab.cells.size()," detached=",count," surfaces=",lab.original.mesh.get_surface_count())
	check(lab.original.mesh.get_surface_count()>=4 and count>0 and count<lab.cells.size(),"curved layered part, multiple materials and partial release")
	actor.seek_frame(75)
	check(lab.detached_count()>count,"second contact releases more cells")
	check(not actor.contact(Vector2(.01,.975)),"reject contact outside silhouette")
	actor.seek_frame(0)
	check(lab.detached_count()==0,"rewind intact")
	check(actor.replay([]) and actor.contact(Vector2(.31,.59),1.7),"accept different live contact")
	actor.seek_frame(30)
	check(not shape.is_equal_approx(lab.cells[0].node.mesh.get_aabb()) and lab.cells[0].node.position.x<first.origin.x,"new topology for new position")
	actor.replay(events)
	check(first.is_equal_approx(lab.cells[0].node.transform),"replay recovered identical piece transform")
	actor.prepare_contacts()
	actor.seek_frame(76)
	actor.seek_frame(30)
	check(first.is_equal_approx(lab.cells[0].node.transform),"prewarmed sample equals runtime cut")
	# Test cuts with the dent term disabled: total volume should match the
	# two disjoint moulded layers, not a filled-in box or convex hull.
	lab.config.dent = 0
	actor.replay([])
	actor.contact(Vector2(.46,.51),1.7)
	var base_volume = volume(lab.original.mesh)
	var pieces = 0.0
	for cell in lab.cells:
		pieces += volume(cell.node.mesh)
	print("input volume=",base_volume," chipped volume=",pieces)
	check(base_volume>0 and abs(pieces/base_volume-1.0)<.0005,"cut conservation within 0.05% on two layers")
	study.free()


func live_workshop_pick():
	var bench = Workshop.new()
	root.add_child(bench)
	bench.generate(false)
	var camera = Camera3D.new()
	root.add_child(camera)
	camera.current = true
	camera.fov = 38
	var take = bench.take
	var shell = take.effects.bodies
	bench.advance(4.0,camera,Vector3.ZERO,true)
	var hole = shell.cutter.surface({"u":.68,"v":.55})
	var pixel = camera.unproject_position(hole)
	var p = camera.project_ray_origin(pixel)
	var d = camera.project_ray_normal(pixel)
	var bodies = Builder.Effects.Fracture
	check(shell.cutter.ray(p, d) != null and shell.cells.all(
		func(cell): return bodies.ray_mesh(cell.node,p,d).is_empty()), "original baked ray hits, but all live fragments miss the through-hole")
	var records = take.recording()
	var releases = shell.detached_count()
	var pulses = take.effects.pulses.duplicate()
	var origins = take.effects.origin_cache.duplicate()
	var visibility = pulses.map(func(layer): return layer.cloud.visible)
	bench.press(camera,pixel)
	check(take.recording()==records and shell.detached_count()==releases
		and take.effects.pulses==pulses and take.effects.origin_cache==origins
		and pulses.map(func(layer): return layer.cloud.visible)==visibility,
		"click through actual opening neither records nor creates particles")
	var texel = null
	for uv in [Vector2(.48,.62),Vector2(.51,.76),Vector2(.81,.8),Vector2(.43,.64)]:
		var surface = shell.cutter.surface({"u":uv.x,"v":uv.y})
		if surface == null:
			continue
		var candidate = camera.unproject_position(surface)
		var selected = shell.pick_uv(camera.project_ray_origin(candidate), camera.project_ray_normal(candidate))
		if selected != null and selected.distance_to(uv)<.07:
			texel = candidate
			break
	check(texel!=null,"retained curved skin still selectable")
	if texel!=null:
		bench.press(camera,texel)
		check(take.recording().size()==records.size()+1 and take.effects.pulses.size()>pulses.size(),
			"neighbouring solid hit adds exactly one record and a particle emitter")
	take.replay(records)
	take.seek_frame(96.0)
	var hits = []
	# Sample the first visible face of the material added by the slice
	# (not its outward surface), including the frame's elastic transform.
	for cell in shell.cells:
		if cell.detach >= 0:
			continue
		var node = cell.node
		for surf in node.mesh.get_surface_count():
			if node.mesh.surface_get_material(surf) != shell.core:
				continue
			var a = node.mesh.surface_get_arrays(surf)
			var v = a[Mesh.ARRAY_VERTEX]
			for i in range(0,v.size(),3):
				var center = node.to_global((v[i]+v[i+1]+v[i+2])/3.)
				var towards = camera.global_position.direction_to(center)
				var target = bodies.ray_mesh(node,camera.global_position,towards)
				if target.is_empty() or node.to_global(target.local).distance_to(center)>.0005:
					continue
				var address = shell.pick_uv(camera.global_position,towards)
				if address!=null and address.is_equal_approx(shell.local_to_uv(target.local+cell.origin)):
					hits.append(camera.unproject_position(center))
					break
			if not hits.is_empty():
				break
		if not hits.is_empty():
			break
	check(not hits.is_empty(),"exposed cut material maps back to the original panel coordinates")
	if not hits.is_empty():
		bench.press(camera,hits[0])
		check(take.recording().size()==records.size()+1,"visible cut edge accepted by record replay")
		take.replay(records)
		take.seek_frame(96.0)
	bench.transform = Transform3D(Basis.from_euler(Vector3(.23,.41,-.09)).scaled(Vector3(.8,1.3,1.15)),Vector3(-2,1.3,.7))
	p = bench.to_global(p)
	d = (bench.global_basis*d).normalized()
	check(shell.pick_uv(p,d)==null,"rotated, translated and nonuniformly scaled opening still misses")
	take.seek_frame(0.0)
	var full = shell.pick_uv(p,d)
	check(full!=null and full.distance_to(Vector2(.68,.55))<.002,"rewind uses intact transformed shell, not cached pieces")
	var floor_bounds = bench.get_node("Surface").mesh.get_aabb()
	check(absf(floor_bounds.position.z+3.0)<.00001 and absf(floor_bounds.end.z-3.0)<.00001,
		"all workshop grid lines stay on the slab")
	bench.free()
	camera.free()


func launch_case():
	# Keep the real Forge hull document on the baked mesh. Freeze procedural
	# accessories as individual MeshInstance3Ds rather than re-running _init.
	var model=Node3D.new()
	model.name="Linnet"
	var launch=preload("launch.gd").new()
	for child in launch.get_children():
		launch.remove_child(child)
		model.add_child(child,true)
	launch.free()
	var lens=Camera3D.new()
	lens.look_at_from_position(Vector3(-5.3,3.8,9.3),Vector3(0,1.03,0))
	lens.fov=35
	lens.environment=Environment.new()
	lens.environment.background_mode=Environment.BG_SKY
	lens.environment.sky=preload("sky.gd").make(true)
	model.add_child(lens)
	var sun=DirectionalLight3D.new()
	sun.rotation_degrees=Vector3(-36,-44,0)
	sun.light_energy=.78
	sun.shadow_enabled=true
	model.add_child(sun)
	for node in model.get_children():
		node.owner=model
	var pack=PackedScene.new()
	check(pack.pack(model)==OK,"Linnet pack")
	model.free()
	var path="user://Linnet.tscn"
	if "--save-examples" in OS.get_cmdline_user_args() and not FileAccess.file_exists("res://Linnet.tscn"):
		path="res://Linnet.tscn"
	check(ResourceSaver.save(pack,path)==OK,"Linnet save")
	var reopen=ResourceLoader.load(path,"",ResourceLoader.CACHE_MODE_IGNORE).instantiate()
	var hull=reopen.get_node("PaintedHull")
	var doc=hull.mesh.get_meta(K.KEY)
	check(K.valid(doc) and doc.parts.Linnet.rails.sections.size()==18 and hull.material_override == null
		and hull.mesh.surface_get_material(0) is ShaderMaterial
		and preload("res://addons/cage_forge/document.gd").consistent(hull,doc),"Linnet editable hull and finish survive reopen")
	check(reopen.has_node("Upholstery") and reopen.has_node("Windscreen"),"Linnet fittings preserved")
	reopen.free()


func art_case(fast):
	var field=preload("main.gd").new()
	root.add_child(field)
	if field.fast!=fast or field.page!=0:
		field.fast=fast
		field.switch(0)
	var grove=field.chapter
	var batches=0
	var density=0
	var geometry_valid=true
	for n in grove.get_children():
		if n is MultiMeshInstance3D and n.name.begins_with("Meadow"):
			batches+=1
			density+=n.multimesh.instance_count
			geometry_valid=geometry_valid and n.multimesh.mesh.get_surface_count()==1
		if n is MultiMeshInstance3D and n.name.begins_with("Crown"):
			geometry_valid=geometry_valid and n.multimesh.mesh.get_surface_count()==1
		if n is MeshInstance3D and n.name=="Timber":
			var bounds=n.mesh.get_aabb()
			geometry_valid=geometry_valid and bounds.position.is_finite() and bounds.size.is_finite() and bounds.size.y<80.
	check(batches==3 and density>300 and geometry_valid,"nonempty canopy batches; fast="+str(fast))
	var pose=field.camera.global_transform
	grove.advance(0.,field.camera,Vector3.ZERO,false)
	check(not grove.shafts.visible and pose.is_equal_approx(field.camera.global_transform),"Canopy baseline camera")
	grove.advance(0.,field.camera,Vector3.ZERO,true)
	check(grove.shafts.visible and pose.is_equal_approx(field.camera.global_transform),"Canopy scatter camera")
	field.switch(1)
	var harbor=field.chapter
	var p=harbor.launch.transform
	pose=field.camera.global_transform
	check(K.valid(harbor.launch.source) and harbor.launch.source.parts.Linnet.rails.sections.size()==18,"18 editable hull stations")
	check(harbor.city.points.size()==16 and harbor.spray.size()==6 and harbor.crest and harbor.mirror,"marina FX layers")
	harbor.advance(3.0,field.camera,Vector3.ZERO,true)
	check(p.origin.distance_to(harbor.launch.position)>8. and harbor.crest.position.x==harbor.launch.position.x,"wake follows moving boat")
	harbor.advance(11.98,field.camera,Vector3.ZERO,true)
	var before_route=harbor.launch.global_transform
	var was_frozen=field.freeze
	field.clock=11.98
	field.freeze=false
	field._process(.04)
	field.freeze=was_frozen
	check(is_equal_approx(field.clock,12.02) and before_route.origin.distance_to(harbor.launch.position)<.24 and
		before_route.basis.x.dot(harbor.launch.basis.x)>.995, "Quay does not reset at the former 12-second seam")
	harbor.advance(32.98,field.camera,Vector3.ZERO,true)
	before_route=harbor.launch.global_transform
	harbor.advance(33.02,field.camera,Vector3.ZERO,true)
	check(before_route.origin.distance_to(harbor.launch.position)<.24 and
		before_route.basis.x.dot(harbor.launch.basis.x)>.995, "Quay position and heading close the full circuit")
	harbor.toggle_close()
	harbor.advance(0.,field.camera,Vector3.ZERO,true)
	check(not pose.is_equal_approx(field.camera.global_transform) and p.is_equal_approx(harbor.launch.transform),
		"Close camera preserves the time and boat state")
	harbor.toggle_close()
	harbor.advance(0.,field.camera,Vector3.ZERO,false)
	check(not harbor.crest.visible and pose.is_equal_approx(field.camera.global_transform) and p.is_equal_approx(harbor.launch.transform),"Quay baseline camera and hull")
	harbor.advance(0.,field.camera,Vector3.ZERO,true)
	check(harbor.crest.visible and pose.is_equal_approx(field.camera.global_transform) and p.is_equal_approx(harbor.launch.transform),"Quay reflection camera and hull")
	field.free()


func volume_case():
	var kiln=preload("kiln.gd").new()
	root.add_child(kiln)
	kiln.generate(false)
	var study=restore("Kiln",kiln.source.mesh.get_meta(K.KEY),kiln.take.recipe)
	var take=study.get_node("Kiln")
	var lab=take.effects.bodies
	take.seek_frame(29)
	var captures=lab.cells.map(func(c):return c.node.transform)
	var moving=lab.cells.filter(func(c):return c.detach>=.0)
	check(moving.size()>0 and moving.size()<lab.cells.size(),"partial release from a 3D ceramic shape")
	var flexed=false
	for cell in lab.cells:
		if cell.node.get_blend_shape_count()==0:continue
		if absf(cell.node.get_blend_shape_value(0))<.01:continue
		var mesh=cell.node.mesh
		for surface in mesh.get_surface_count():
			var targets=mesh.surface_get_blend_shape_arrays(surface)
			if targets and Array(targets[0][Mesh.ARRAY_VERTEX]).any(func(v):return absf(v.z)>.001):
				flexed=true
				break
	check(flexed,"continuous flex has sampled nonzero vertex deltas")
	var accepted=false
	for u in [.21,.27,.39,.45,.65,.71,.79]:
		var origin=lab.box.position+Vector3(u,.53,1.)*lab.box.size+Vector3.BACK
		if lab.pick_uv(origin,Vector3.FORWARD)!=null:accepted=true
	check(accepted,"visible moving solid still picks through its current mesh")
	take.seek_frame(114)
	check(lab.solver.collisions>0,"debris records pairwise closing impulses")
	var floor_ok=true
	for body in lab.solver.bodies:
		if body.active and body.support_y()<lab.config.floor_y-.001:
			floor_ok=false
	check(floor_ok,"rotated base meshes rest above the floor")
	take.seek_frame(29)
	var exact=true
	for i in captures.size():
		exact=exact and captures[i].is_equal_approx(lab.cells[i].node.transform)
	check(exact,"backward seek restores every fragment")
	take.prepare_contacts()
	take.seek_frame(87)
	take.seek_frame(29)
	for i in captures.size():
		exact=exact and captures[i].is_equal_approx(lab.cells[i].node.transform)
	check(exact,"preheated volume matches a cold seek")
	take.seek_frame(24)
	check(lab.cells.all(func(c):return c.node.transform.is_equal_approx(Transform3D(Basis.IDENTITY,c.origin))),"exact detach frame restores rest transforms")
	study.free()
	var concave=[{"op":"profile","part":"Panel","outline":[[-1,0],[1,0],[1,2],[.44,2],[.44,.9],[-.32,.9],[-.32,2],[-1,2]],"depth":.742,"sweep":[.1,.04]}]
	var shapes=[kiln.ceramic(),concave,Workshop.body()]
	for index in shapes.size():
		var doc=K.plan(K.empty(),shapes[index]).doc
		var meshes=Builder.split(doc)
		var panel={"part":"Panel","material":"clay","contact_fx":"none","support":"bottom"}
		kiln.configure(panel)
		panel.erase("floor_y")
		panel.dent=0.
		panel.hits[0].u=.842
		panel.hits[0].v=.426
		panel.hits[1].v=.27
		var spec={"fps":24,"frames":288,"panel":panel}
		var err=Builder.normalize(spec,meshes)
		check(not err,"accept 3D response for study "+str(index))
		var actor=Builder.build(meshes,spec,true)
		root.add_child(actor)
		actor.playing=false
		var body=actor.effects.bodies
		actor.seek_frame(70)
		var original=volume(body.original.mesh)
		var shards=0.
		var oblique=false
		for cell in body.cells:
			shards+=volume(cell.node.mesh)
			for piece in cell.pieces:
				if piece[0]<0 and absf(piece[1][0][2].z)>.09:
					oblique=true
		var drift=absf(shards/original-1.)
		print("solid ",index," cells=",body.cells.size()," contacts=",body.solver.collisions," volume error=",drift)
		check(oblique and body.cells.size()==31 and drift<.0005,"3D oblique cut conserves signed volume within 0.05% for study "+str(index))
		check(body.solver.collisions>0,"fragment collisions on study "+str(index))
		actor.free()
	kiln.free()


func rig_case():
	var transfer = preload("res://addons/cage_forge/clip_transfer.gd")
	var r = {"bones":[{"name":"Base","pivot":[0,0,0]},{"name":"Arm","parent":"Base","pivot":[0,1,0]},
		{"name":"Wrist","parent":"Arm","pivot":[0,2,0]}],
		"ik":[{"tip":"Wrist","target":[0,1,0],"pole":[1,.5,0]}],
		"keys":[{"bone":"Wrist","channel":"target","xyz":[0,1,0],"frame":0},
			{"bone":"Wrist","channel":"target","xyz":[0,1.3,0],"frame":24},
			{"bone":"Base","channel":"translate","xyz":[0,.1,0],"frame":24}]}
	check(Builder.normalize(r,{}).is_empty(),"straight robotic arm recipe with bend guide")
	for side in [1,-1]:
		r.ik[0].pole[0] = side
		var robot = Builder.build({},r)
		var rig = robot.get_node("Rig")
		Builder.Motion.pose(robot,r,0.)
		var elbow = Builder.Motion.model_pose(rig,1).origin
		var wrist = Builder.Motion.model_pose(rig,2).origin
		check(elbow.x*side>.8 and absf(elbow.y-.55)<.0001 and wrist.distance_to(Vector3.UP)<.0001,
			"straight two-link chain follows mirrored pole "+str(side))
		root.add_child(robot)
		Builder.Motion.pose(robot,r,36.)
		Builder.Motion.pose(robot,r,0.)
		check(elbow.distance_to(rig.get_bone_global_pose(1).origin)<.00001,"bend is seek-stable and matches live skeleton")
		robot.free()
	var bad = r.duplicate(true)
	bad.ik[0].links = 1
	check(not Builder.normalize(bad,{}).is_empty(),"one-link pole refused")
	var dst = {"frames":96,"bones":[{"name":"Root","pivot":[1,0,0]},
		{"name":"Elbow","parent":"Root","pivot":[1,2,0]},{"name":"Hand","parent":"Elbow","pivot":[1,4,0]}],
		"ik":[{"tip":"Hand","target":[1,2,0],"pole":[3,.5,0]}]}
	var pairs = {"Base":"Root","Arm":"Elbow","Wrist":"Hand"}
	check(Builder.normalize(dst,{}).is_empty(),"renamed, translated double-length robot")
	var wrong = transfer.bake(r,dst,"Main","Carry",{"Base":"Hand","Arm":"Elbow","Wrist":"Root"})
	check(wrong.has("error") and not dst.keys,"invalid remapping leaves destination untouched")
	var short_take = dst.duplicate(true)
	short_take.frames = 1
	short_take.keys = []
	var crowded = r.duplicate(true)
	crowded.keys[1].frame = 1
	check(transfer.bake(crowded,short_take,"Main","Carry",pairs).has("error"),"frame quantization collision rejected")
	var copy = transfer.bake(r,dst,"Main","Carry",pairs)
	if copy.has("error"):
		check(false,copy.hint)
		return
	dst.merge(copy,true)
	check(Builder.normalize(dst,{}).is_empty() and dst.keys[1].frame==48 and dst.keys[1].bone=="Hand"
		and K.vec(dst.keys[1].xyz).distance_to(Vector3(1,2.6,0))<.00001
		and absf(dst.keys[2].xyz[1]-.2)<.00001 and dst.ik[0].pole[0]==3,
		"retarget rescales time, goal, stride and preserves destination pole")
	var take = Builder.build({},dst)
	Builder.Motion.pose(take,dst,48.)
	check(Builder.Motion.model_pose(take.get_node("Rig"),2).origin.distance_to(Vector3(1,2.6,0))<.0001,
		"transferred robot reaches the new world-space goal")
	take.free()


func run():
	rig_case()
	gait_case(true)
	gait_case(false)
	workshop_case()
	live_workshop_pick()
	inspect_parity()
	launch_case()
	volume_case()
	if "--environments" in OS.get_cmdline_user_args():
		art_case(false)
		art_case(true)
	quit(1 if failures else 0)
