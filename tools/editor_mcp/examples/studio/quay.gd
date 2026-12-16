extends Node3D
const G = preload("geometry.gd")
const FX = preload("res://addons/cage_forge/take_builder.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
const facade = """
shader_type spatial;
render_mode cull_disabled;
varying vec3 world;
varying vec3 axis;
float rnd(vec2 p){return fract(sin(dot(mod(p,vec2(512.)),vec2(127.1,311.7)))*4375.5453);}
void vertex(){world=VERTEX;axis=NORMAL;}
void fragment(){
	vec2 p=vec2(abs(axis.x)>.5?world.z:world.x,world.y)*vec2(1.33,.81);
	vec2 id=floor(p);
	vec2 uv=fract(p);
	float glass=smoothstep(.10,.23,min(uv.x,1.-uv.x))*smoothstep(.22,.33,uv.y)*(1.-smoothstep(.71,.81,uv.y));
	float light=step(.69,rnd(id+floor(world.z)));
	vec3 lamp=mix(vec3(.86,.64,.35),vec3(.46,.81,1.),smoothstep(.64,.85,rnd(id+12.)));
	ALBEDO=COLOR.rgb*(.73+.5*glass);
	METALLIC=glass*.36;
	ROUGHNESS=mix(.88,.16,glass);
	EMISSION=lamp*light*glass*(.36+1.86*rnd(id-5.8))*step(abs(axis.y),.1);
}
"""
const water = preload("channel.gdshader")
var rng = RandomNumberGenerator.new()
var sea
var mirror
var lens
var launch
var spray = []
var bright
var speedboat
var buoys = []
var fast


func rand(a,b):
	return rng.randf_range(a,b)


func generate(economy):
	rng.seed = 7732
	fast = economy
	var glass = G.new()
	var frame = G.new()
	var lights = G.new()
	var metal = G.new()
	var skyline = [Color("252137"),Color("39324d"),Color("36304c"),Color("374958"),Color("424956")]
	var accents = [Color("db6ba2"),Color("41f9cd"),Color("ffb289"),Color("7d92ff"),Color("fbe7ad")]
	for row in 3:
		var x = -150.0
		while x<150:
			var width = rand(7,15)
			var depth = rand(7,14)
			var z = -101.0-row*38+rand(-4,4)
			var h = rand(6+row*7,16+row*12)
			if abs(x-22)<5 or abs(x+28)<6:
				h *= 1.42
			var c = Vector3(x,h*.5,z)
			var tint = skyline[rng.randi()%skyline.size()]
			var color = accents[rng.randi()%accents.size()]
			glass.box(c,Vector3(width,h,depth),tint)
			var roof = c+Vector3.UP*h*.5
			var upper = rand(1.2,4.7)
			frame.box(roof+Vector3.UP*upper*.5,Vector3(width*.72,upper,depth*.76),tint)
			if rng.randf() < .72:
				lights.box(roof,Vector3(width+.2,.19,depth+.2),color)
				var rail = roof+Vector3.RIGHT*(width*.5-.24)+Vector3.BACK*depth*.5
				lights.box(rail-Vector3.UP*h*.23,Vector3(.1,h*.46,.15),color)
			for i in 3:
				var p = roof+Vector3(rand(-.3,.3)*width,upper,rand(-.3,.3)*depth)
				frame.tube(p,p+Vector3.UP*2.7,.06,.02,tint)
				lights.box(p+Vector3.UP*2.7,Vector3.ONE*.15,Color("f8443f"))
			x += width+rand(1.5,9.0)
	frame.box(Vector3(0,.3,-47),Vector3(230,1.9,24),Color("262536"))
	frame.box(Vector3(0,4.12,-39),Vector3(205,.53,4),Color("312d45"))
	lights.box(Vector3(0,4.41,-36.96),Vector3(205,.12,.08),Color("f359ab"))
	for i in range(-9,10):
		var base = Vector3(12*i,0,-38)
		frame.box(base+Vector3.UP*2,Vector3(.66,4.1,1.9),Color("6b5675"))
		for j in [-1,1]:
			frame.tube(base+Vector3.UP*2,base+Vector3(j*3.1,4,0),.37,.23,Color("493d52"))
			var led = base+Vector3(j*.41,2.,1.)
			lights.box(led,Vector3(.12,3,.18),Color("ffaa85"))
		var mast = base+Vector3.UP*4.52
		frame.tube(mast,mast+Vector3.UP*2.3,.06,.03,Color("3e3f54"))
		lights.box(mast+Vector3.UP*2.32,Vector3(.36,.14,.24),Color("ffca9e"))
		if abs(i)<5:
			var light = OmniLight3D.new()
			light.light_color = Color("fb4899") if i%2==0 else Color("af6aff")
			light.light_energy = 12
			light.omni_range = 6.2
			light.position = base+Vector3(0,2.7,2.2)
			add_child(light)
	var leaves = G.new()
	for i in 52:
		var base = Vector3(rand(-70,70),1.85,rand(-55,-42))
		var top = base + Vector3(rand(-.82,.82),rand(3,6),0)
		frame.tube(base,top,.16,.1,Color("292230"),6)
		for j in 17:
			var angle = j*2.399
			var radial = Vector3(cos(angle),0,sin(angle))
			var elbow = top + radial*rand(1.,2.)+ Vector3.UP*rand(.2,1.3)
			var end = elbow + radial*.92-Vector3.UP*rand(.5,1.45)
			var axis = radial.cross(Vector3.UP)
			leaves.sprig(top,elbow,axis*.21,Color("162b26"),Color("122922"))
			leaves.sprig(elbow,end,axis*.24,Color("222c2d"),Color("0d211d"))
	glass.mount(self,G.shader(facade),"Towers",false)
	leaves.mount(self,G.standard(),"Palms",false)
	lights.mount(self,G.standard(.33,.22,3.2),"Lanterns",false)
	frame.mount(self,G.standard(.7,.12),"Promenade",false)
	for p in [Vector3(5.9,0,-5.7),Vector3(-10.1,0,-1),Vector3(10,0,-15)]:
		var mast = G.new()
		mast.tube(p+Vector3.DOWN*.3,p+Vector3.UP*2.5,.1,.082,Color("27303b"))
		mast.tube(p+Vector3.UP*2.22,p+Vector3.UP*2.64,.27,.25,Color("243331"))
		mast.mount(self,G.standard(.38,.62),"Beacon"+str(buoys.size()))
		var bulb = G.new()
		bulb.tube(p+Vector3.UP*2.59,p+Vector3.UP*2.93,.18,.13,Color("62ffbb"))
		bulb.mount(self,G.standard(.28,.2,6),"Signal"+str(buoys.size()))
		buoys.append(p)
	boat()
	sea = ShaderMaterial.new()
	sea.shader = water
	var ocean = MeshInstance3D.new()
	ocean.mesh = PlaneMesh.new()
	ocean.mesh.size = Vector2(220,95)
	ocean.mesh.subdivide_width = 170
	ocean.mesh.subdivide_depth = 145
	ocean.mesh.material = sea
	ocean.position = Vector3(0,0,-32)
	ocean.layers=2
	ocean.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ocean)
	mirror = SubViewport.new()
	mirror.size = Vector2i(640,360) if fast else Vector2i(1120,630)
	mirror.world_3d = get_world_3d()
	mirror.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(mirror)
	lens = Camera3D.new()
	lens.cull_mask=1
	lens.current=true
	mirror.add_child(lens)
	sea.set_shader_parameter("planar",mirror.get_texture())


func boat():
	launch = Node3D.new()
	launch.name = "Linnet"
	add_child(launch)
	var ops = [{"op":"loft","part":"Hull","finish":"ceramic","chamfer":.36,
		"rings":[[-3.1,.19,0,.49,.95],[-2.65,.18,0,.52,1.12],[-.4,.22,0,.55,1.18],[1.35,.33,0,.55,.95],[2.65,.57,0,.46,.44],[3.25,.78,0,.31,.06]]},
		{"op":"loft","part":"Deck","finish":"graphite","chamfer":.48,
		"rings":[[-3.12,.66,0,.07,1.04],[-2.74,.7,0,.07,1.16],[0,.78,0,.07,1.18],[1.6,.88,0,.066,.95],[2.66,1.01,0,.06,.46],[3.22,1.08,0,.035,.06]]},
		{"op":"loft","part":"Awning","finish":"teal","chamfer":.47,
		"rings":[[-1.95,2.1,0,.05,.79],[-1.4,2.16,0,.09,.94],[.27,2.13,0,.07,.86],[.53,2.08,0,.04,.68]]},
		{"op":"box","part":"Cabin","finish":"panel","at":[-.34,1.07,0],"size":[1.99,.64,1.65],"chamfer":.4},
		{"op":"box","part":"Console","finish":"carbon","at":[-.36,1.52,0],"size":[1.67,.24,1.58],"chamfer":.38},
		{"op":"box","part":"Seat","finish":"leather","at":[-2.1,.91,0],"size":[.74,.41,1.64],"chamfer":.26}]
	for sign_x in [-1,1]:
		var suffix = "S" if sign_x==1 else "P"
		var z = .87*sign_x
		ops.append({"op":"tube","part":"Rail"+suffix,"finish":"steel","sides":8,"steps":4,
			"path":[[-2.4,.71,z,.04],[-1.56,2.09,z,.048],[.16,2.05,z,.038],[.92,.94,z,.037]]})
		ops.append({"op":"tube","part":"Bow"+suffix,"finish":"steel","sides":8,"steps":4,
			"path":[[.71,.89,z,.022],[1.05,1.2,z,.023],[2.6,1.36,z*.52,.018],[3.14,1.31,0,.02]]})
		ops.append({"op":"tube","part":"Line"+suffix,"finish":"teal","sides":8,"steps":4,
			"path":[[-3.05,.47,z*1.12,.062],[-2.6,.46,z*1.3,.064],[-.3,.52,z*1.35,.064],[1.32,.62,z*1.095,.055],[2.49,.77,z*.63,.04]]})
		ops.append({"op":"box","part":"Drive"+suffix,"finish":"graphite","at":[-3.18,.44,z*.54],"size":[.49,.94,.46],"chamfer":.38})
	var plan = K.plan(K.empty(),ops)
	if plan.has("error"):
		push_error(str(plan))
		return
	var model = MeshInstance3D.new()
	model.name = "Launch"
	model.mesh = K.bake(plan.doc)
	launch.add_child(model)
	var cabin = G.new()
	for sign_z in [-1,1]:
		var z = .835*sign_z
		cabin.quad(Vector3(-1.33,1.39,z),Vector3(.86,1.02,z),Vector3(.18,2.08,z),Vector3(-1.5,2.08,z),Color("2a364c"))
		cabin.tube(Vector3(-.63,1.25,z),Vector3(-.56,2.1,z),.023,.022,Color("d4d7da"),6)
		for j in 3:
			var port = Vector3(-2.36+j*.67,.54,1.193*sign_z)
			cabin.tube(port+Vector3.LEFT*.15,port+Vector3.RIGHT*.15,.06,.06,Color("131b27"),8)
	cabin.quad(Vector3(.92,.9,-.85),Vector3(.92,.9,.85),Vector3(.21,2.03,.85),Vector3(.21,2.03,-.85),Color("3a495c"))
	cabin.mount(launch,G.standard(.22,.42),"Glazing")
	var trim = G.new()
	var lamps = G.new()
	var struts = G.new()
	for s in [-1,1]:
		for i in 9:
			var x = -2.44+i*.39
			trim.box(Vector3(x,.79,1.13*s),Vector3(.032,.15,.035),Color("aab4bd"))
		lamps.tube(Vector3(-1.59,2.08,s*.89),Vector3(.13,2.08,s*.89),.021,.021,Color("5ebaff"))
		lamps.box(Vector3(.5,1.28,s*.82),Vector3(.24,.044,.048),Color("fed277"))
		struts.tube(Vector3(-1,2.11,s*.49),Vector3(-1.52,2.97,s*.49),.021,.009,Color("aeb7c2"))
		var lamp = OmniLight3D.new()
		lamp.light_color = Color("27bbff") if s==-1 else Color("e959a5")
		lamp.light_energy = 1.36
		lamp.omni_range = 2.85
		lamp.position = Vector3(0,1.5,s*1.97)
		launch.add_child(lamp)
	trim.mount(launch,G.standard(.23,.66),"Fittings")
	struts.mount(launch,G.standard(.26,.73),"Antennas")
	lamps.mount(launch,G.standard(.24,.04,4.7),"CabinLight")
	var recipe={"flows":[]}
	for s in [-1,1]:
		recipe.flows.append({"kind":"spray","origin":[1.63,.085,s*.88],"wind":[-5.5,0,s*1.18],"speed":1.98,
			"radius":.31,"count":520,"life":.58,"floor_y":0,"size":.078,"opacity":.78,"seed":51+s})
		recipe.flows.append({"kind":"foam","origin":[-1.42,.09,s*1.24],"wind":[-3.15,0,s*.7],"speed":.24,
			"radius":.43,"count":150,"life":1.68,"floor_y":0,"size":.33,"opacity":.62,"seed":30+s})
	FX.response(recipe,{})
	for layer in recipe.flows:
		var f = FX.Effects.Flow.new(launch,layer)
		f.cloud.layers = 2
		spray.append(f)


func advance(t,camera,offset,after):
	if bright!=after:
		bright = after
		sea.set_shader_parameter("polished",after)
		mirror.render_target_update_mode = SubViewport.UPDATE_ALWAYS if after else SubViewport.UPDATE_DISABLED
	sea.set_shader_parameter("time",t)
	launch.position = Vector3(-2.0+t*.32,.014+.047*sin(t*2.1),-.12*t)
	launch.rotation_degrees = Vector3(sin(t*2.7)*1.5,9.0,2.9+cos(t*1.61)*1.6)
	sea.set_shader_parameter("vessel",Vector2(launch.position.x,launch.position.z))
	camera.position = Vector3(3.2+t*.16,2.12+.32*sin(t*.4),11.35-t*.13)+offset
	camera.look_at(Vector3(-1.1+t*.32,2.56,-1.7)+offset)
	for f in spray:
		f.sample(t,camera)
		f.cloud.visible = after
	lens.environment = camera.environment
	lens.fov = camera.fov
	lens.position = camera.position*Vector3(1,-1,1)
	lens.look_at(lens.position-camera.basis.z*Vector3(1,-1,1))

