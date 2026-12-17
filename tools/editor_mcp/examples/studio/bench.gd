extends Node3D
const G = preload("geometry.gd")
const Builder = preload("res://addons/cage_forge/take_builder.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
var take
var source



static func body():
	# Two nested moulded skins, recessed at the centre, with a returned lip.
	var stations = []
	for v in [[-1.5,.57,-.25],[-1.28,.92,.17],[-.91,1.05,.27],[-.37,.91,-.06],
			[0,.84,-.23],[.48,.9,-.08],[1.07,1.05,.23],[1.31,.84,.12],[1.5,.49,-.29]]:
		var y = v[1]
		var z = v[2]
		stations.append({"x":v[0],"yz":[[-y+.06,z-.055],[y-.06,z-.055],[y,z-.02],[y,z+.015],
			[y-.085,z+.06],[y*.6,z+.078],[-y*.6,z+.078],[-y+.085,z+.06],[-y,z+.015],[-y,z-.02]]})
	return [{"op":"rails","part":"Panel","sections":stations,"steps":2,"at":[.52,1.15,0],"finish":"steel",
			"strips":["graphite","steel","steel","bronze","bronze","teal","teal","steel","graphite","steel"]},
		{"op":"modifiers","part":"Panel","stack":[{"kind":"Array","count":2,"offset":[0,0,-.235]}]},
		{"op":"shade","part":"Panel","angle":48,"weighted":true}]


func subject():
	return body()


func configure(_panel):
	pass


func generate(_fast):
	# A workbench task, not a pre-rendered sequence: all solids are Forge
	# source operations. A mechanical lamp follows a recorded target.
	var ops = subject()+[
		{"op":"cylinder","part":"Root","at":[-2.03,.22,0],"rotate":[0,0,90],"length":.32,"radius":.265,"sides":9,"finish":"steel"},
		{"op":"cylinder","part":"Socket","at":[-2.03,.54,0],"rotate":[0,0,103],"length":.08,"radius":.18,"sides":16,"finish":"graphite"},
		{"op":"bridge","part":"Base","first":{"part":"Root","face":1},"second":{"part":"Socket","face":0},"waist":.61,"segments":6,"weld":true,"finish":"teal"},
		{"op":"cylinder","part":"Shoulder","at":[-2.03,.6,0],"rotate":[0,90,0],"length":.28,"radius":.145,"finish":"steel"},
		{"op":"box","part":"Lower","size":[.13,1.2,.15],"at":[-2.03,1.2,0],"finish":"teal","chamfer":.36},
		{"op":"cylinder","part":"Elbow","at":[-2.03,1.8,0],"rotate":[0,90,0],"length":.31,"radius":.138,"finish":"bronze"},
		{"op":"box","part":"Upper","size":[1.1,.12,.15],"at":[-1.48,1.8,0],"finish":"teal","chamfer":.41},
		{"op":"cylinder","part":"Hinge","at":[-.93,1.8,0],"rotate":[0,90,0],"length":.23,"radius":.12,"finish":"steel"},
		{"op":"loft","part":"Hood","rings":[[-.22,0,0,.09,.09],[-.08,0,0,.1,.1],[.08,0,0,.19,.19],[.24,0,0,.3,.3]],"sides":24,"at":[-.93,1.8,.22],"rotate":[0,0,-66],"finish":"oxide"},
		{"op":"cylinder","part":"Glow","length":.02,"radius":.27,"sides":24,"rotate":[0,0,-66],"at":[-.823,1.566,.22],"finish":"whiteled"}]
	var plan = K.plan(K.empty(),ops)
	if plan.has("error"):
		push_error(str(plan))
		return
	source = MeshInstance3D.new()
	source.name = "WorkbenchSource"
	source.mesh = K.bake(plan.doc)
	source.hide()
	add_child(source)
	var meshes = Builder.split(plan.doc)
	var recipe = {"fps":24,"frames":288,"loop":true,
		"bones":[{"name":"Panel","pivot":[.52,1.15,0]},
			{"name":"Base","pivot":[-2.03,.22,0]},
			{"name":"Lower","pivot":[-2.03,.6,0],"min_deg":[0,0,-20],"max_deg":[0,0,56]},
			{"name":"Upper","parent":"Lower","pivot":[-2.03,1.8,0],"min_deg":[0,0,-167],"max_deg":[0,0,-5]},
			{"name":"Hinge","parent":"Upper","pivot":[-.93,1.8,0]}],
		"bindings":[{"part":"Shoulder","bone":"Lower"},{"part":"Elbow","bone":"Upper"},
			{"part":"Hood","bone":"Hinge"},{"part":"Glow","bone":"Hinge"}],
		"ik":[{"tip":"Hinge","target":[-1.1,2.2,0],"iterations":20}],
		"keys":[{"bone":"Hinge","channel":"target","xyz":[-1.16,1.72,0],"curve":"cubic","frame":0},
			{"bone":"Hinge","channel":"target","xyz":[-.88,2.35,0],"curve":"cubic","frame":30},
			{"bone":"Hinge","channel":"target","xyz":[-1.41,2.09,0],"curve":"cubic","frame":70},
			{"bone":"Hinge","channel":"target","xyz":[-.99,1.94,0],"curve":"cubic","frame":124},
			{"bone":"Hinge","channel":"target","xyz":[-1.16,1.72,0],"curve":"cubic","frame":288},
			{"bone":"Hinge","channel":"rotate","xyz":[0,0,0],"frame":0,"clip":"Glance"},
			{"bone":"Hinge","channel":"rotate","xyz":[0,0,-18],"frame":32,"clip":"Glance"},
			{"bone":"Hinge","channel":"rotate","xyz":[0,0,0],"frame":96,"clip":"Glance"}],
		"overlay":"Glance","mix":.72,
		"panel":{"part":"Panel","material":"clay","contact_fx":"dust","support":"bottom","seed":538,"count":72,"radius":.226,
			"floor_y":.1,"dent":.05,"toughness":1.24,"hits":[{"u":.68,"v":.55,"frame":24,"force":1.48},
			{"u":.27,"v":.36,"frame":63,"force":1.75}]},"flows":[]}
	configure(recipe.panel)
	var error = Builder.normalize(recipe,meshes)
	if error:
		push_error(error)
		return
	take = Builder.build(meshes,recipe,true)
	take.name = "Recovery"
	add_child(take)
	take.playing = false
	take.prepare_contacts()
	var floor_mesh = G.new()
	var deck_size = Vector3(10,.2,6)
	var inset = .042
	var spacing = .42
	floor_mesh.box(Vector3(0,-.045,0),deck_size,Color("363e42"))
	var divisions_x = floori((deck_size.x*.5 - inset)/spacing)
	var divisions_z = floori((deck_size.z*.5 - inset)/spacing)
	for k in range(-divisions_x, divisions_x+1):
		floor_mesh.box(Vector3(k*spacing,.056,0),Vector3(.007,.005,deck_size.z-2*inset),Color("788388"))
	for k in range(-divisions_z, divisions_z+1):
		floor_mesh.box(Vector3(0,.056,k*spacing),Vector3(deck_size.x-2*inset,.005,.007),Color("788388"))
	for x in [-1.12,2.21]:
		floor_mesh.box(Vector3(x,.24,0),Vector3(.15,.42,.27),Color("252427"))
		for j in 3:
			floor_mesh.box(Vector3(x,.11+.121*j,.136),Vector3(.15,.056,.004),Color("edac46"))
	floor_mesh.mount(self,G.standard(.5,.4),"Surface")
	var lamp = OmniLight3D.new()
	lamp.light_color = Color("ffc47a")
	lamp.position = Vector3(-.8,1.92,1.1)
	lamp.light_energy = 1.1
	lamp.omni_range = 4
	add_child(lamp)


func advance(t,camera,offset,after):
	if not take:
		return
	camera.position = Vector3(.38+sin(t*.42)*.49,2.25,5.4)+offset
	camera.look_at(Vector3(-.11,1.17,0)+offset)
	take.seek_frame(t*24)
	if not after:
		for layer in take.effects.pulses:
			layer.cloud.hide()


func press(camera,pixel):
	if not take:
		return
	var shell = take.effects.bodies
	var uv = shell.pick_uv(camera.project_ray_origin(pixel),camera.project_ray_normal(pixel))
	if uv == null:
		return
	if take.contact(uv,2):
		var hit = {"u":uv.x,"v":uv.y,"frame":take.frame,"force":2}
		print("CONTACT ",hit," detached=",take.effects.bodies.detached_count())
