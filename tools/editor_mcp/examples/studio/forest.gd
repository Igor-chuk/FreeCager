extends Node3D
const G = preload("geometry.gd")
const Flow = preload("res://addons/cage_forge/flow.gd")
const FX = preload("res://addons/cage_forge/take_builder.gd")
const noise = """
float hash(vec2 p){return fract(sin(dot(mod(p,vec2(512.)),vec2(127.1,311.7)))*4375.5453);}
float n(vec2 p){vec2 i=floor(p); vec2 f=fract(p); f=f*f*(3.-2.*f); return mix(mix(hash(i),hash(i+vec2(1.,0.)),f.x),mix(hash(i+vec2(0.,1.)),hash(i+1.),f.x),f.y);}
"""
const bark = """
shader_type spatial;
render_mode cull_disabled;
varying vec3 pos;
uniform bool ground = false;
uniform bool polished = true;
void vertex(){pos=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;}
"""+noise+"""
void fragment(){
	vec2 p = ground?pos.xz*4.:vec2(pos.x+pos.z*.76,pos.y*.29)*18.;
	float s=n(p);
	float grain=n(p*4.2+vec2(.02,pos.y*.45));
	float cut=n(p*1.9+grain*.42);
	vec3 col=COLOR.rgb;
	float moss=smoothstep(.55,.79,n(pos.xz*2.+pos.y*.8)+grain*.19);
	float grain2=n(p*9.0+cut);
	float ridge=abs(sin(p.x*.9+4.*n(p*.19)+grain*1.35));
	float small=n(p*19.75);
	float shade=polished?(.12+grain*.31+s*.32+smoothstep(.15,.55,cut)*.38+grain2*.32+small*.19)*smoothstep(-.25,.5,ridge+small*.12):1.;
	ALBEDO=mix(col,vec3(.26,.32,.073),moss*(ground?.56:.19))*shade;
	ROUGHNESS=.88;
	EMISSION=col*shade*.035;
	if(polished){
		vec3 dx = dFdx(VERTEX); vec3 dy=dFdy(VERTEX);
		vec3 r1=cross(dy,NORMAL); vec3 r2=cross(NORMAL,dx);
		float det=dot(dx,r1);
		float height=(.002*s+.005*cut+.0025*grain+.0016*ridge+.0009*grain2);
		NORMAL=normalize(max(abs(det),.0000001)*NORMAL-sign(det)*(dFdx(height)*r1+dFdy(height)*r2));
	}
}
"""
const wind_shader = """
shader_type spatial;
render_mode cull_disabled;
uniform float time = 0.;
uniform bool polished = true;
varying float breeze;
void vertex(){
	vec3 p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	breeze=sin(p.x*.8+p.z*.47+time*1.65)+.32*sin(p.x*3.1+time*2.7);
	VERTEX.xz+=vec2(.045,.018)*breeze*UV.y;
}
void fragment(){
	float edge=abs(UV.x-.5)*2.;
	vec3 c=COLOR.rgb*(1.-edge*.15);
	ALBEDO=c;
	ROUGHNESS=.82;
	if(polished){
		BACKLIGHT=c*vec3(.43,.36,.25);
		EMISSION=c*.12;
	}
}
"""
var rng = RandomNumberGenerator.new()
var plant
var bark_mat
var soil
var flows = []
var bright
var economy
var stone = G.new()
var wood = G.new()
var flowers = G.new()
var needles = G.new()


func rand(a,b):
	return rng.randf_range(a,b)


func dir(angle):
	return Vector3(cos(angle),0,sin(angle))


func land(x,z):
	return sin(x*0.41-z*0.25)*0.34+sin(x*.75+z*.44)*0.17+cos(z*.24)*.15+smoothstep(2.5,9,abs(x))*1.65+maxf(-z-16,0)*0.094


func at(x,z):
	return Vector3(x,land(x,z),z)


func generate(fast):
	economy = fast
	rng.seed = 7517
	plant = G.shader(wind_shader)
	bark_mat = G.shader(bark)
	soil = G.shader(bark)
	soil.set_shader_parameter("ground",true)
	var wall = G.new()
	for i in range(-48,48):
		var x = i*2.7
		var h = 16.2+sin(x*.08)*3.1+cos(x*.17)*1.2
		wall.quad(Vector3(x,-4,-57),Vector3(x+2.7,-4,-57),Vector3(x+2.7,h,-57),Vector3(x,h,-57),Color("354638"))
		for j in 3:
			var start = Vector3(x+j*.9,h-2,-57)
			wall.sprig(start,start+Vector3.UP*rand(2,5.1),Vector3.RIGHT*rand(1,2),Color("293b31"),Color("536046"))
	wall.mount(self,G.standard(),"Ridge",false)
	var dirt = G.new()
	for i in range(-48,49):
		for j in range(-103,24):
			var x = i*.5
			var z = j*.5
			var p = at(x,z)
			var n = Vector3(land(x-.05,z)-land(x+.05,z),.1,land(x,z-.05)-land(x,z+.05)).normalized()
			var c = Color("59422c").lerp(Color("526326"),rand(0,.68))
			var k = dirt.vertex(p,n,c)
			if i>-48 and j>-103:
				dirt.face(k-128,k-127,k)
				dirt.face(k-128,k,k-1)
	dirt.mount(self,soil,"Soil",not economy)
	# Each species has three differently shaped populations. Near and far
	# silhouettes use different needle density; the hero trees keep individual roots.
	for variant in 3:
		pines(variant,false)
		pines(variant,true)
		grasses(variant)
	for i in 115:
		var x = rand(-12,12)
		var z = rand(-18,6)
		var r = rand(.08,.38)
		rock(at(x,z),r)
	for p in [Vector3(-1.85,0,2.1),Vector3(-2.31,0,1.8),Vector3(1.7,0,-1.7)]:
		rock(at(p.x,p.z),rand(.38,.69))
	for i in (38 if economy else 75):
		var x = rand(-6,6)
		var z = rand(-8,5)
		var p = at(x,z)
		if abs(x) > 0.9 or z < 1:
			fern(p,rand(.3,.83))
	for i in 12:
		var x = rand(-5.4,6.2)
		var z = rand(-8,3)
		if abs(x)>1.2 or z < -1:
			fir(at(x,z),rand(.7,2.45))
	fir(at(1.6,1.9),2.08)
	fir(at(-2.6,-1.2),1.2)
	for i in 135:
		var x = rand(-6,6)
		var z = rand(-9,6)
		var p = at(x,z)
		var c = dir(rand(0,TAU))
		var top = p + Vector3.UP*rand(.27,.64)+c*.11
		wood.tube(p,top,.003,.0015,Color("858b35"),3)
		for j in 6:
			var a = dir(j*PI/3.0)*.023
			flowers.tri(top,top+a+a.cross(Vector3.UP)*.29,top+a-a.cross(Vector3.UP)*.29+Vector3.UP*.009,Color("f7ecc2"))
	for k in 27:
		var x = rand(-2.75,2.1)
		var z = rand(-2,4.4)
		if abs(x)<.41:
			continue
		var p = at(x,z)
		var h = rand(.42,1.08)
		var side = dir(rand(0,TAU))
		var top = p+Vector3.UP*h+side*.18
		wood.tube(p,top,.005,.002,Color("5a7a26"),4)
		for j in 11:
			var a = p.lerp(top,.18+.07*j)
			var radial = dir(2.399*j+k)
			var v = radial.cross(Vector3.UP)
			var b = a+radial*(.25-.008*j)*h+Vector3.UP*.068
			var m = (a+b)*.5+Vector3.UP*.04
			var color = Color("7ea328").lerp(Color("386024"),rand(.05,.75))
			for sign_y in [-1,1]:
				var c = m+v*h*.065*sign_y-Vector3.UP*.02
				needles.tri(a,c,m,color)
				needles.tri(b,m,c,color.lightened(.08))
	var fallen = at(-3.9,-2.5)
	wood.tube(fallen,at(-.68,-3.18)+Vector3.UP*.24,.18,.13,Color("785238"),12)
	wood.mount(self,bark_mat,"Timber")
	flowers.mount(self,G.standard(),"Bloom",false)
	stone.mount(self,bark_mat,"Scree")
	needles.mount(self,plant,"GroundCover",not economy)
	var recipe = {"flows":[{"kind":"leaves","count":44,"origin":[0,4.2,-2],"radius":6.2,"speed":.76,
		"life":5.5,"floor_y":-0.65,"color":"c1b33b","size":.083,"wind":[.26,0,.03]},
		{"kind":"dust","count":260,"origin":[-1,0.65,-2],"radius":6.5,"speed":.3,"life":6,"color":"fff1a1",
		"size":.022,"opacity":.78,"wind":[.22,0,-.02]}]}
	FX.response(recipe,{})
	for layer in recipe.flows:
		flows.append(Flow.new(self,layer))


func pines(variant,far):
	var trunk = G.new()
	var canopy = G.new()
	var h = rand(12,18)
	var r = rand(.16,.33)
	var lean = dir(rand(0,TAU))*rand(.1,1.4)
	var regular = Color("8a6345").lerp(Color("533f32"),rand(.0,.68))
	var count = 6 if far else 13
	var prev = Vector3.DOWN*0.26
	for j in count:
		var f = (j+1.0)/count
		var b = Vector3.UP*(f*h)+lean*f*f
		trunk.tube(prev,b,r*(1.0-(f-1.0/count)*.94),r*(1.0-f*.94),regular,6 if far else 12)
		prev=b
	if not far:
		for j in 8:
			var side = dir(j*.785)
			trunk.tube(Vector3.UP*.48,side*rand(.55,1.05)+Vector3.DOWN*.16,.16,.03,regular,6)
	var limbs = (13 if far else 21) if economy else (32 if far else 48)
	for i in limbs:
		var f = rand(.22 if not far else .45,.98)
		var base = Vector3.UP*f*h+lean*f*f
		var axis = dir(i*2.399+rand(-.4,.4))
		var normal = axis.cross(Vector3.UP)
		var length = rand(.95,2.15)*pow(1.0-f,.52)*2.2
		if f < .34:
			length *= .24
		var tip = base+axis*length+Vector3.UP*rand(.15,.86)
		trunk.tube(base,tip,.06,.008,regular,4)
		if f<.34:
			continue
		var twigs = (3 if far else 6) if economy else (5 if far else 11)
		for j in twigs:
			var start = base.lerp(tip,rand(.3,1.0))
			var end = start+normal*rand(-.86,.86)+axis*.44+Vector3.UP*rand(-.18,.37)
			var color = Color("263821").lerp(Color("687934"),rand(0,.74))
			var size = rand(.28,.65)
			for k in ((2 if far else 4) if economy else (3 if far else 6)):
				var s = dir(k*2.39+rand(-.4,.4))
				canopy.sprig(start,end+s*size,s.cross(Vector3.UP)*rand(.165,.32) if economy else rand(.085,.18),color*.63,color,rand(.15,.45))
	var entries = []
	if variant==0 and not far:
		for pt in [Vector2(-3.35,2.4),Vector2(3.55,3.8),Vector2(2.0,-5),Vector2(-1.7,-3.4),Vector2(-.2,-9.6)]:
			entries.append([Transform3D(Basis.IDENTITY,at(pt.x,pt.y)),Color.WHITE])
	for i in ((26 if economy else 48) if far else (8 if economy else 14)):
		var x = rand(-24,24) if far else rand(-11,11)
		var z = rand(-48,-14) if far else rand(-14,4)
		if abs(x)<1.9 and z>-8:
			continue
		var scale_factor = rand(.66,1.32)
		var basis = Basis(Vector3.UP,rand(0,TAU)).scaled(Vector3.ONE*scale_factor)
		entries.append([Transform3D(basis,at(x,z)),Color.WHITE*rand(.6,1.18)])
	var id = str(variant)+("Far" if far else "Near")
	trunk.scatter(self,bark_mat,"Pines"+id,entries,not far)
	canopy.scatter(self,plant,"Crown"+id,entries,not far)


func grasses(variant):
	var clump = G.new()
	var base = [Color("766b35"),Color("334927"),Color("657037")][variant]
	var top = [Color("dbc170"),Color("91a940"),Color("abb952")][variant]
	for i in (24 if economy else 56):
		var bearing = dir(rand(0,TAU))
		var p = bearing*rand(.01,.27)
		var h = rand(.14,.55)
		var t = p+Vector3.UP*h+bearing*h*rand(.12,.79)
		var across = bearing.cross(Vector3.UP)*rand(.011,.022) if economy else rand(.006,.014)
		clump.sprig(p,t,across,base*.42,top*rand(.63,1.16))
		if i<3 and variant==0:
			var v = p+Vector3.UP*h*1.64+bearing*.12
			clump.sprig(p,v,across*.42,base*.8,top)
			for j in 5:
				var tip = v-Vector3.UP*(.03*j)
				clump.sprig(tip,tip+Vector3.UP*.034+bearing*.012,across*.83,top*.87,Color("ffe8a6"))
	var entries = []
	for i in (800 if economy else 2450):
		var x = rand(-7,7) if economy else rand(-10,10)
		var z = rand(-9,6) if economy else rand(-13,6)
		var h = rand(.57,1.38)
		if abs(x+sin(z*.7)*.4)<rand(.18,.95) and z>0:
			h *= .22
		var tr = Transform3D(Basis(Vector3.UP,rand(0,TAU)).scaled(Vector3(1,h,1)),at(x,z)-Vector3.UP*.048)
		entries.append([tr,Color.WHITE*rand(.63,1.13)])
	clump.scatter(self,plant,"Meadow"+str(variant),entries,not economy)


func fir(p,h):
	wood.tube(p,p+Vector3.UP*h,.029,.005,Color("594a35"),6)
	for i in (26 if economy else 55):
		var y = h*(0.1+.9*rng.randf())
		var a = p+Vector3.UP*y
		var axis = dir(i*2.39996)
		var b = a+axis*(h-y)*rand(.19,.42)+Vector3.UP*rand(.05,.18)
		wood.tube(a,b,.011,.002,Color("674838"),3)
		for j in 12:
			var root_pos = a.lerp(b,rand(.1,1.))
			var tip = root_pos+axis.cross(Vector3.UP)*rand(-.12,.12)+Vector3.UP*rand(.02,.17)+axis*.073
			var color = Color("243413").lerp(Color("718134"),rng.randf())
			needles.sprig(root_pos,tip,axis*.028,color*.42,color)
			for k in (2 if economy else 7):
				var offset = dir(rand(0,TAU))
				needles.sprig(root_pos.lerp(tip,rand(0,1)),tip+offset*.075,offset.cross(Vector3.UP)*.009,color*.45,color)


func fern(p,h):
	for j in 9:
		var a = dir(j*2.399)
		var side = a.cross(Vector3.UP)
		var tip = p+(a*rand(.5,1.25)+Vector3.UP*rand(.4,1.1))*h
		var last = p
		for k in 9:
			var t = float(k+1)/9
			var stem = p.lerp(tip,t)+Vector3.UP*sin(t*PI)*h*.21
			wood.tube(last,stem,.003,.002,Color("54722b"),3)
			if k>0:
				for s in [-1,1]:
					var end = stem+(side*s*.21+a*.19)*h*sin(t*PI*.91)
					end.y += .035
					var color = Color("87a838").lerp(Color("588231"),rng.randf())
					needles.sprig(stem,end,a*.035*h,color*.55,color*1.18,.32)
			last = stem


func rock(p,r):
	var tint = Color("686756").lerp(Color("93938a"),rng.randf())
	var a = []
	var b = []
	for j in 8:
		var u = dir(TAU*j/8)
		a.append(p+u*r*rand(.85,1.23)-Vector3.UP*r*.34)
		b.append(p+u*r*rand(.44,.67)+Vector3.UP*r*rand(.28,.67))
	for j in 8:
		stone.tri(a[j],a[j-1],b[j],tint)
		stone.tri(b[j],a[j-1],b[j-1],tint)
		stone.tri(b[j],b[j-1],p+Vector3.UP*r*.83,tint)


func advance(t,camera,offset,after):
	if bright!=after:
		bright = after
		for surface in [soil,plant,bark_mat]:
			surface.set_shader_parameter("polished",after)
	plant.set_shader_parameter("time",t)
	for layer in flows:
		layer.sample(t,camera)
		layer.cloud.visible = after
	var R = Vector3(-.4+sin(t*.19)*.68,0,5.75-t*.27)+offset
	camera.position = R+Vector3.UP*(land(R.x,R.z)+1.08+sin(t*.72)*.04)
	camera.look_at(Vector3(-.4,1.2,-1.8)+offset)


