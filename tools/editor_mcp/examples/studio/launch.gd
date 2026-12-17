extends Node3D
## LINNET / 24. Sectioned Forge solid, moulded trim, curved windscreen and swept
## radar arch. Local +X is the bow. Waterline y=0. One model for both cameras.
const G = preload("geometry.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
const glazing = """
shader_type spatial;
render_mode cull_disabled, blend_mix, depth_draw_never;
void fragment(){
	float r=pow(1.-abs(dot(NORMAL,VIEW)),2.2);
	ALBEDO=vec3(.086,.145,.226);
	ROUGHNESS=.18;
	METALLIC=.42;
	EMISSION=vec3(.016,.028,.06)+vec3(.258,.304,.483)*r;
	ALPHA=.24+r*.53;
}
"""
var rubber=G.new()
var steel=G.new()
var gelcoat=G.new()
var lamps=G.new()
var glass=G.new()
var fabric=G.new()
var deck=G.new()
var source
const INK=Color("141c2c")
const LINEN=Color("827b71")
const PEARL=Color("a7aeb7")
const CHROME=Color("a4bfd4")
const NIGHT=Color("172334")
const TEAK=Color("9d6747")


func ell(g,center,radius,tint,angle=0.,power=1.,steps=20):
	var rot=Basis(Vector3.BACK,angle)
	var rows=int(steps/2)
	var start=g.points.size()
	for i in rows+1:
		var lat=-PI*.5+PI*i/rows
		for j in steps:
			var a=TAU*j/steps
			var u=Vector3(cos(lat)*cos(a),sin(lat),cos(lat)*sin(a))
			var shape=u.sign()*Vector3(pow(absf(u.x),power),pow(absf(u.y),power),pow(absf(u.z),power))
			var n=(u.sign()*Vector3(pow(absf(u.x),2.-power),pow(absf(u.y),2.-power),pow(absf(u.z),2.-power))/radius).normalized()
			g.vertex(center+rot*(shape*radius),rot*n,tint)
			if i:
				var k=start+i*steps+j
				var m=start+i*steps+((j+1)%steps)
				g.face(k-steps,k,m)
				g.face(k-steps,m,m-steps)


func pipe(g,path,r,tint):
	for i in range(1,path.size()):
		g.tube(path[i-1],path[i],r,r,tint,10)


static func section(u):
	# Deliberate tumblehome, a rounded transom, rising stem and narrow foot.
	var b=clampf((u-.39)/.61,0.,1.)
	var w=(1.23+.117*sin(PI*u)-1.19*pow(b,2.48))*(.91+.09*smoothstep(.0,.11,u))
	var deck_y=.63+.12*u+.141*b*b
	var keel_y=-.618+.05*u+.145*b*b+1.244*pow(b,4.76)
	return Vector3(w,deck_y,keel_y)


static func line(u,s,xtra=0.):
	var p=section(u)
	return Vector3(-3.23+7.13*u,p.y-.03,(p.x+xtra)*s)


func hull():
	var stations=[]
	for i in 18:
		var u=i/17.
		var p=section(u)
		var yz=[]
		for q in [[0.,0.],[.16,-.67],[.29,-.89],[.49,-.957],[.85,-1.],[.93,-.992],[.975,-.951],[1.,0.],[.975,.951],[.93,.992],[.85,1.],[.49,.957],[.29,.89],[.16,.67]]:
			yz.append([lerpf(p.z,p.y,q[0]),q[1]*p.x])
		stations.append({"x":-3.23+7.13*u,"yz":yz})
	var plan=K.plan(K.empty(),[
		{"op":"material","part":"LinnetLacquer","params":{
			"type":"Pearlcoat","color":"fff7ef","metallic":.53,"roughness":.245,"grain":.48,"grain_scale":139.0}},
		{"op":"rails","part":"Linnet","finish":"LinnetLacquer","sections":stations,"steps":3},
		{"op":"shade","part":"Linnet","angle":42.,"weighted":false}])
	if plan.has("error"):
		push_error(str(plan))
		return
	source=plan.doc
	var core=MeshInstance3D.new()
	core.name="PaintedHull"
	core.mesh=K.bake(source)
	add_child(core)
	for s in [-1,1]:
		var edge=[]
		var pad=[]
		var rail=[]
		for i in 61:
			var u=i/60.
			var start=line(u,s)
			var cap=start+Vector3(-.018,.087+.035*sin(u*PI),-.054*s)
			edge.append(start+Vector3(0,-.038,.014*s))
			pad.append(cap)
			if i:
				var prev=line((i-1)/60.,s)
				var h=pad[i-1]
				var inboard=Vector3(0,0,-.123*s)
				gelcoat.quad(prev,start,cap,h,PEARL)
				gelcoat.quad(h,cap,cap+inboard,h+inboard,PEARL)
				var base0=h+inboard+Vector3.DOWN*.18
				var base1=cap+inboard+Vector3.DOWN*.18
				rubber.quad(base0,base1,cap+inboard,h+inboard,NIGHT)
				if u>.607:
					var v0=Vector3(h.x,h.y+.075,0.)
					var v1=Vector3(cap.x,cap.y+.075,0.)
					gelcoat.quad(h,cap,v1,v0,PEARL)
			if i>=36:
				var end=cap+Vector3(.025,.254-.055*u,-.048*s)
				rail.append(end)
				if i%6==0:
					steel.tube(cap,end,.012,.011,CHROME)
					ell(steel,cap,Vector3(.053,.017,.031),CHROME,0,1,10)
		pipe(rubber,edge,.035,INK)
		pipe(steel,pad,.016,CHROME)
		pipe(steel,rail,.0132,CHROME)
		# Chromed portlight surround, aft cooling slots and rope cleats.
		for u in [.744,.401]:
			var v=line(u,s,.001)+Vector3.DOWN*.265
			var yaw=-(section(u+.001).x-section(u-.001).x)/.01426*s
			for i in 2:
				var g=steel if not i else rubber
				var before=g.points.size()
				ell(g,v+Vector3.BACK*.015*s*i,Vector3(.175-i*.019,.071-i*.014,.024),PEARL if not i else INK,.065,.66,16)
				for k in range(before,g.points.size()):
					g.points[k]=v+(g.points[k]-v).rotated(Vector3.UP,atan(yaw))
			for j in [-1,1]:
				ell(steel,line(u,s)+Vector3(0,.15,-.06*s)+Vector3(j*.049,.018,0),Vector3(.014,.037,.014),CHROME,0,1,8)
			ell(steel,line(u,s)+Vector3(0,.21,-.06*s),Vector3(.11,.014,.021),CHROME,.04,.45,10)
		for j in 13:
			var v=line(.05+j*.006,s,.007)+Vector3.DOWN*.19
			rubber.tube(v,v+Vector3(.026,.084,0),.014,.011,INK,7)
		# Swim step, rear seat and dual outboards.
		var drive=Vector3(-3.43,.30,s*.53)
		ell(gelcoat,Vector3(-3.25,.25,s*.66),Vector3(.36,.09,.5),PEARL,0,.4)
		ell(rubber,drive,Vector3(.24,.46,.184),INK,.07,.5)
		ell(rubber,drive+Vector3(-.13,.19,0),Vector3(.298,.335,.216),NIGHT,-.11,.53)
		ell(steel,drive+Vector3(-.13,.06,0),Vector3(.299,.041,.219),CHROME,-.11,.53)
		ell(lamps,drive+Vector3(-.13,.26,0),Vector3(.302,.014,.218),Color("90c6eb"),-.11,.5)
		ell(steel,drive+Vector3(-.11,.362,0),Vector3(.295,.014,.22),PEARL,-.11,.5)
		for j in 3:
			var p=Vector3(-3.22,.72,s*.86)+Vector3(.16*j,0,0)
			steel.tube(p,p+Vector3.UP*.13,.014,.014,CHROME)
		steel.tube(Vector3(-3.22,.85,s*.86),Vector3(-2.89,.85,s*.86),.018,.018,PEARL)
	for j in range(-9,10):
		deck.box(Vector3(-.98,.65,j*.108),Vector3(4.38,.05,.101),TEAK)
	ell(gelcoat,Vector3(-2.79,.766,0),Vector3(.38,.178,.95),PEARL,.0,.35)
	ell(fabric,Vector3(-2.65,.91,0),Vector3(.168,.238,.937),LINEN,.13,.43)
	ell(fabric,Vector3(-2.31,.78,0),Vector3(.31,.1,.91),LINEN,-.03,.39)


func bridge():
	# Two swept mouldings linked by a cambered radar bar.
	for s in [-1,1]:
		var inside=[]
		var outside=[]
		var stripe=[]
		var mould=[]
		for i in 28:
			var t=i/27.
			var x=-1.47-1.74*t+.776*pow(t,5.)
			var y=.79+1.46*t
			var z=s*(1.169-.301*t*t)
			var a=Vector3(x,y,z)
			var b=a+Vector3(-.446+.196*t,.0,-.012*s)
			var c=a+Vector3(0,0,-s*.123)
			var d=b+Vector3(0,0,-s*.123)
			stripe.append(a.lerp(b,.78)+Vector3.BACK*.011*s)
			mould.append(a)
			if i:
				var aa=outside[-1][0]
				var bb=outside[-1][1]
				var cc=inside[-1][0]
				var dd=inside[-1][1]
				gelcoat.quad(a,b,bb,aa,PEARL.darkened(.13))
				gelcoat.quad(b,d,dd,bb,PEARL)
				rubber.quad(c,d,dd,cc,INK)
				gelcoat.quad(a,c,cc,aa,CHROME)
			inside.append([c,d])
			outside.append([a,b])
		pipe(steel,stripe,.009,CHROME)
		pipe(rubber,mould,.014,NIGHT)
		var root=mould[8]+Vector3(-.13,0,.009*s)
		for j in 5:
			var p=root+Vector3(-.037*j,.059*j,0)
			rubber.tube(p,p+Vector3.LEFT*.109,.014,.013,INK)
		ell(lamps,mould[14]+Vector3(-.118,0,.026*s),Vector3(.046,.036,.023),Color("72f8c5") if s>0 else Color("ff6351"))
	ell(gelcoat,Vector3(-2.441,2.24,0),Vector3(.217,.074,.94),PEARL,.04,.51)
	ell(rubber,Vector3(-2.451,2.193,0),Vector3(.156,.051,.77),INK,.04,.42)
	ell(steel,Vector3(-2.447,2.33,0),Vector3(.174,.089,.29),PEARL)
	steel.tube(Vector3(-2.463,2.301,.64),Vector3(-3.19,3.14,.66),.012,.003,CHROME)
	for s in [-1,1]:
		var base=Vector3(-3.39,.762,.815*s)
		for x in [0.,.195]:
			steel.tube(base+Vector3.RIGHT*x,base+Vector3(x,.195,0),.014,.014,PEARL)
		steel.tube(base+Vector3.UP*.195,base+Vector3(.195,.195,0),.015,.015,PEARL)
		steel.tube(base,base+Vector3(0,-.612,0),.019,.019,CHROME)
		for j in 3:
			var start=base+Vector3(0,-.17*(1+j),0)
			steel.tube(start,start+Vector3(0,0,.188*s),.024,.024,CHROME)
		steel.tube(base+Vector3(0,-.612,.188*s),base+Vector3(0,.013,.188*s),.021,.021,CHROME)
	# Slender fin aerial and the starboard navigation fixture.
	for i in [-1,1]:
		var root=line(.844,i)
		ell(steel,root+Vector3(0,.065,.016*i),Vector3(.12,.044,.032),CHROME,0,.76,12)
		ell(lamps,root+Vector3(.015,.068,.035*i),Vector3(.077,.021,.022),Color("a7ffcf") if i>0 else Color("ff5348"),0,.76,12)
	var lower=[]
	var upper=[]
	for i in 41:
		var u=i/20.-1.
		var a=Vector3(1.41-.97*pow(absf(u),4.),.974-.061*u*u,1.098*u)
		var b=Vector3(.91-1.42*pow(absf(u),3.7),1.518-.309*u*u,.96*u)
		if i:
			glass.quad(lower[-1],a,b,upper[-1],PEARL)
		if i%13==1 or i==0:
			rubber.tube(a,b,.017,.017,INK)
		lower.append(a)
		upper.append(b)
	pipe(steel,lower,.026,CHROME)
	pipe(rubber,upper,.025,INK)
	pipe(steel,upper.map(func(p):return p+Vector3.UP*.018),.010,PEARL)
	ell(gelcoat,Vector3(.73,.88,0),Vector3(.53,.272,.94),PEARL,.12,.43)
	ell(rubber,Vector3(.671,1.111,0),Vector3(.365,.13,.92),NIGHT,.09,.51)
	ell(lamps,Vector3(.30,1.113,.42),Vector3(.019,.084,.162),Color("569eff"),.22,.36)
	ell(rubber,Vector3(1.966,1.02,0),Vector3(.324,.04,.467),NIGHT,.064,.39)
	ell(glass,Vector3(1.964,1.045,0),Vector3(.306,.04,.445),CHROME,.064,.39)
	for s in [-1,1]:
		steel.tube(Vector3(-.68,.64,.49*s),Vector3(-.68,.938,.49*s),.079,.083,CHROME)
		ell(fabric,Vector3(-.628,.874,.49*s),Vector3(.32,.107,.301),LINEN,0,.43)
		ell(fabric,Vector3(-.95,1.115,.49*s),Vector3(.103,.367,.3),LINEN,.18,.53)
		for j in range(-2,3):
			ell(fabric,Vector3(-.902,1.14,.49*s+.093*j),Vector3(.083,.32,.052),Color("938273"),.146,.52,10)
		rider(s)
	var wheel=[]
	for i in 27:
		var a=i*TAU/26.
		wheel.append(Vector3(.203-.053*sin(a),1.21+.135*sin(a),.49+.15*cos(a)))
	pipe(rubber,wheel,.012,INK)
	for i in [3,12,20]:
		steel.tube(Vector3(.203,1.21,.49),wheel[i],.01,.01,CHROME)


func rider(s):
	var skin=Color("935940") if s>0 else Color("99644e")
	var shirt=Color("698394") if s>0 else Color("372344")
	var origin=Vector3(-.52,1.022,.49*s)
	if s<0:origin.x-=.139
	ell(fabric,origin+Vector3(.19,-.021,0),Vector3(.36,.108,.178),NIGHT,-.19,.76)
	ell(fabric,origin+Vector3(.00,.276,0),Vector3(.14,.336,.208),shirt,.02,.78)
	ell(fabric,origin+Vector3(.019,.514,0),Vector3(.093,.131,.084),skin)
	var head=origin+Vector3(.065,.665,0)
	ell(fabric,head,Vector3(.106,.133,.091),skin,-.11)
	ell(fabric,head+Vector3(-.027,.073,0),Vector3(.117,.092,.102),Color("302126"),.12,.8)
	if s<0:
		ell(fabric,head+Vector3(-.097,-.02,0),Vector3(.09,.186,.113),Color("2a1b22"),.14)
	ell(fabric,head+Vector3(.11,-.004,0),Vector3(.022,.031,.019),skin,-.17)
	ell(fabric,head+Vector3(.085,-.073,0),Vector3(.027,.043,.058),skin,-.27)
	if s>0:
		ell(fabric,head+Vector3(-.052,.038,0),Vector3(.076,.097,.097),Color("241a1c"),.22)
		for j in 5:
			ell(fabric,head+Vector3(.09-j*.042,.122-.023*absf(j-2),-.013),Vector3(.052,.031,.092),Color("282021"),.23,.84,10)
		for j in 5:
			ell(fabric,origin+Vector3(.137,.24+j*.044,0),Vector3(.01,.01,.012),Color("bbd9e2"),0.,.9,8)
		for j in [-1,1]:
			var clavicle=origin+Vector3(.082,.55,.084*j)
			fabric.tri(clavicle,clavicle+Vector3(.057,-.09,.056*j),clavicle+Vector3(.071,-.056,-.03*j),Color("a7c7da"))
	else:
		for j in [-1,1]:
			ell(fabric,head+Vector3(-.071,-.109,.079*j),Vector3(.068,.175,.055),Color("3c2829"),.35)
	ell(fabric,head+Vector3(.104,-.041,0),Vector3(.008,.003,.035),Color("632c28"))
	for m in [-1,1]:
		ell(fabric,head+Vector3(0.,-.017,.103*m),Vector3(.026,.038,.019),skin)
		ell(rubber,head+Vector3(.086,.016,.063*m),Vector3(.041,.025,.037),INK,-.1)
		var shoulder=origin+Vector3(.022,.423,.172*m)
		var elbow=origin+Vector3(.197,.175,.237*m)
		var hand=origin+Vector3(.73,.206,.143*m) if s>0 else origin+Vector3(.39,.014,.131*m)
		ell(fabric,shoulder,Vector3(.097,.084,.093),shirt)
		fabric.tube(shoulder,elbow,.089,.059,shirt,14)
		if s>0:
			var sleeve=shoulder.lerp(elbow,.69)
			fabric.tube(sleeve,elbow,.067,.059,skin,14)
			fabric.tube(shoulder.lerp(elbow,.64),sleeve,.073,.072,Color("98bace"),14)
		ell(fabric,elbow,Vector3.ONE*.064,skin)
		fabric.tube(elbow,hand,.062,.032,skin,14)
		if s>0 and m==1:
			steel.tube(elbow.lerp(hand,.807),elbow.lerp(hand,.847),.043,.044,CHROME)
		ell(fabric,hand,Vector3(.063,.047,.039),skin)
		if s>0:
			fabric.tube(shoulder+Vector3(.046,.027,.1*m),origin+Vector3(.133,.025,.146*m),.022,.016,NIGHT)


func fittings():
	# Two hatch seams and flush chrome fittings follow the new deck.
	var hatch = G.new()
	var recessed = G.new()
	var pin = G.new()
	for i in 2:
		var center = 2.118+.81*i
		var ypos = 1.012+.124*i
		var span = .366-.104*i
		var outline = []
		for j in 35:
			var a = j*TAU/34.
			outline.append(Vector3(center+cos(a)*(.309-.067*i),ypos-sin(a)*sin(a)*.026,sin(a)*span))
		pipe(recessed,outline,.0125,INK)
		pipe(steel,outline.map(func(p):return p+Vector3.UP*.008),.0064,CHROME)
		ell(hatch,Vector3(center,ypos-.005,0.),Vector3(.302-.071*i,.033,.357-.104*i),
			Color("778899").lightened(.07+.05*i),0.,.56,22)
		for s in [-1,1]:
			var grip = Vector3(center-.135,ypos+.032,s*.085)
			steel.tube(grip+Vector3.FORWARD*.053,grip+Vector3.BACK*.053,.012,.012,PEARL,8)
			for j in [-1,1]:
				ell(recessed,grip+Vector3.BACK*.062*j,Vector3(.019,.01,.024),NIGHT,0.,.8,10)
	for s in [-1,1]:
		var radius = Vector3(.016,.006,.02)
		for u in [.244,.415,.576,.713,.921]:
			var w = line(u,s)
			var point = w+Vector3(-.018,.097,-s*.104)
			ell(pin,point,radius,CHROME,0,1,6)
		var badge = Label3D.new()
		badge.name = "Registration"+str(s+1)
		badge.text = "LN  8421"
		badge.font_size = 34
		badge.pixel_size = .00182
		badge.outline_size = 0
		badge.shaded = true
		badge.modulate = Color("243545")
		badge.no_depth_test = false
		badge.position = line(.505,s,-.009)+Vector3(-.015,-.118,0.)
		badge.rotation.y = 0. if s>0 else PI
		badge.rotation.z = .04*s
		add_child(badge)
		# Teak seam strips and dark friction pads at the stern.
		for j in 6:
			var p = Vector3(-3.39+.05*j,.333,.77*s)
			steel.tube(p+Vector3.FORWARD*.178,p+Vector3.BACK*.183,.0075,.0075,Color("6b7582"),6)
		var catch_ = Vector3(-2.87,.873,.896*s)
		for j in 10:
			var a = j*PI/9.
			var k = catch_+Vector3(cos(a)*.186, sin(a)*.073,0)
			ell(pin,k,Vector3(.024,.022,.027),CHROME,0,.8,8)
	# A grazing low-energy edge from the port helps the hull curve remain
	# readable under the stronger pink waterfront spill.
	var cold=OmniLight3D.new()
	cold.position=Vector3(-.97,.41,2.1)
	cold.light_color=Color("69c1de")
	cold.light_energy=.42
	cold.omni_range=3.82
	cold.light_specular=.13
	add_child(cold)
	hatch.mount(self,G.standard(.256,.24),"Foredeck")
	recessed.mount(self,G.standard(.39,.17),"Gaskets")
	pin.mount(self,G.standard(.236,.53),"Fasteners")


func _init():
	hull()
	bridge()
	fittings()
	rubber.mount(self,G.standard(.23,.39),"Graphite")
	steel.mount(self,G.standard(.136,.71),"Brightwork")
	gelcoat.mount(self,G.standard(.226,.364),"Pearl")
	lamps.mount(self,G.standard(.27,.12,3.8),"RunningLights",false)
	glass.mount(self,G.shader(glazing),"Windscreen",false)
	fabric.mount(self,G.standard(.74),"Upholstery")
	deck.mount(self,G.standard(.74),"Teak")
	for spec in [[Vector3(.45,.99,2.58),Color("86c7ff"),.34,4.4],[Vector3(-2.91,1.1,1.91),Color("ab91fc"),.631,3.7],[Vector3(2.93,1.66,1.81),Color("ff82ce"),.94,4.5]]:
		var light=OmniLight3D.new()
		light.position=spec[0]
		light.light_color=spec[1]
		light.light_energy=spec[2]
		light.omni_range=spec[3]
		light.light_specular=.19
		add_child(light)
