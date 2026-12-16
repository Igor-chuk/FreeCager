extends Node3D
## Layered marina. Heights in metres. Towers use storey-based glazing,
## stepped lanterns and balconies; bridge lamps drive the water shader.
const G=preload("geometry.gd")
const Facade = """
shader_type spatial;
render_mode cull_disabled;
varying vec3 world;
varying vec3 axis;
float rnd(vec2 p){
	vec3 q=fract(p.xyx*vec3(.1031,.1030,.0973));
	q+=dot(q,q.yzx+33.33);
	return fract((q.x+q.y)*q.z);
}
void vertex(){world=VERTEX;axis=NORMAL;}
void fragment(){
	float id=UV.x*0.+floor(COLOR.r*189.);
	float local=abs(axis.x)>.65?world.z:world.x;
	float step_x=mix(1.04,2.35,rnd(vec2(id,3.8)));
	vec2 p=vec2(local/step_x,world.y/2.54);
	vec2 storey=floor(p);
	vec2 cell=fract(p);
	float wide=step(.51,rnd(vec2(id,2.1)));
	float span=mix(.26,.061,wide);
	vec2 mask=smoothstep(vec2(span,.23),vec2(span+.023,.31),cell)*(1.-smoothstep(vec2(.95-span,.81),vec2(1.-span,.87),cell));
	float pane=mask.x*mask.y*(1.-step(.25,abs(axis.y)));
	float row=rnd(vec2(storey.y,id));
	float occ=rnd(floor(storey*vec2(.5,1.))+id);
	float light=step(.72,occ*.49+row*.36+.4*rnd(storey+id));
	float blind=.41+.59*step(.14+.54*rnd(storey-1.6),cell.y);
	vec3 lamp=mix(vec3(1.,.52,.23),vec3(.55,.78,.97),smoothstep(.42,.82,rnd(vec2(id,4.7))));
	lamp=mix(lamp,vec3(1.,.88,.61),.38*rnd(storey-12.));
	ALBEDO=COLOR.rgb*(.17+.28*pane+.11*row);
	METALLIC=pane*.56;
	ROUGHNESS=mix(.87,.31,pane);
	EMISSION=lamp*light*pane*(.24+2.42*rnd(storey-5.8))*blind;
}
"""
const Halo="""
shader_type spatial;
render_mode cull_disabled, unshaded, blend_add, depth_draw_never, fog_disabled;
void fragment(){
	vec2 p=UV*2.-1.;
	float d=length(p);
	float edge=1.-smoothstep(.45,1.,d);
	float spot=.33*exp(-7.*d)+.041*exp(-2.*d)+.56*exp(-32.*d);
	float streak=exp(-abs(p.y)*118.)*exp(-abs(p.x)*4.);
	ALBEDO=COLOR.rgb;
	ALPHA=(spot+.19*streak)*edge;
}
"""
var rng=RandomNumberGenerator.new()
var glass=G.new()
var stone=G.new()
var bulbs=G.new()
var crowns=G.new()
var halos=G.new()
var foliage=G.new()
var points=PackedVector3Array()
var colors=PackedVector3Array()
const CEMENT=Color("59496a")
const INDIGO=Color("393051")
const IRON=Color("262539")
const SILVER=Color("a7a5b6")
const ROSE=Color("f844b7")
const HONEY=Color("ffc180")
const MOON=Color("82ddff")
const REED=Color("25ecc1")
const PALETTE=[HONEY,MOON,ROSE,REED,Color("ffffd2"),Color("c678ff")]


func rand(a,b):
	return rng.randf_range(a,b)


func halo(p,r,tint):
	var x=Vector3.RIGHT*r
	var y=Vector3.UP*r
	halos.quad(p-x-y,p+x-y,p+x+y,p-x+y,tint)


func gild(p,tint,energy=1.):
	points.append(p)
	var c=tint.srgb_to_linear()
	colors.append(Vector3(c.r,c.g,c.b)*energy)


func tower(x,z,w,d,h,style):
	var c=Vector3(x,0,z)
	var tint=Color.from_hsv(rand(.61,.76),rand(.12,.58),rand(.185,.39))
	var lamp=PALETTE[rng.randi()%PALETTE.size()]
	if style==0:
		# Rounded hotel with projecting coloured crown and private balconies.
		glass.tube(c,c+Vector3.UP*h,w*.516,w*.516,tint,30)
		for j in range(1,int(h/3.1)):
			var v=c+Vector3.UP*j*3.1
			stone.tube(v,v+Vector3.UP*.326,w*.559,w*.559,CEMENT,26)
		var top=c+Vector3.UP*h
		crowns.tube(top-Vector3.UP*.43,top+Vector3.UP*.31,w*.54,w*.54,lamp,28)
		stone.tube(top,top+Vector3.UP*2.7,w*.48,w*.405,INDIGO,24)
		halo(top+Vector3.BACK*w*.54,w*.79,lamp)
		return
	var rise=h
	for j in (3 if style==1 else 1):
		var mid=c+Vector3.UP*rise*.5
		glass.box(mid,Vector3(w,rise,d),tint)
		var top=c+Vector3.UP*rise
		var fin=Vector3(w+.24,.265,d+.24)
		if style==1 or (style==2 and j==0):
			crowns.box(top,fin,lamp)
			halo(top+Vector3.BACK*d*.54,w*.42,lamp)
			if not j:
				for side in [-1,1]:
					var stripe=mid+Vector3((w*.5-.34)*side,rise*.336,d*.5+.1)
					stone.box(stripe,Vector3(.59,rise*.322,.6),SILVER)
					crowns.box(stripe+Vector3.BACK*.34,Vector3(.24,rise*.322,.11),lamp)
		elif style==3:
			for k in range(0,int(h/3.1),2):
				stone.box(c+Vector3.UP*(k*3.1),Vector3(w+.53,.59,d+.52),CEMENT)
			for k in [-1,0,1]:
				stone.box(mid+Vector3(w*.45*k,0,d*.5),Vector3(.48,rise,.6),CEMENT)
		c=top
		rise*=.235
		w*=.745
		d*=.725
	stone.box(c+Vector3.UP*1.6,Vector3(w*.81,3.2,d*.83),INDIGO)
	for j in rng.randi_range(1,4):
		var base=c+Vector3(rand(-.3,.3)*w,1.2,rand(-.27,.27)*d)
		var tip=base+Vector3.UP*rand(2.6,8.7)
		stone.tube(base,tip,.11,.061,IRON,6)
		bulbs.box(tip,Vector3.ONE*.237,Color("ff321c"))
		halo(tip,1.63,Color("ff4937"))


func avenue():
	for row in 3:
		var x=-170.
		while x<280:
			var width=rand(11,24)
			var depth=rand(9.,19.)
			var z=-113.-row*58.+rand(-9.,9.)
			var h=rand(5.+row*13,14.+row*23)
			if row==1 and absf(x-34)<10 or row==2 and absf(x-97)<12:
				h*=1.33
			tower(x,z,width,depth,h,rng.randi()%5)
			x+=width+rand(4.,14.)
	stone.box(Vector3(0,.01,-73),Vector3(310,2.54,28),INDIGO)
	for j in range(-10,22):
		var h=rand(1.9,4.3)
		var p=Vector3(j*7.,1.27,-62.)
		var c=PALETTE[rng.randi()%6].darkened(.85 if j in [-1,0,1,2,6,9,10,11,15,19] else .06)
		stone.box(p+Vector3.UP*h*.5,Vector3(6.6,h,5.1),IRON)
		bulbs.box(p+Vector3(0,h,2.63),Vector3(6.6,.096,.073),c)
		for k in 6:
			if rng.randf()<.83:
				var entry=p+Vector3(-2.87+k,1.31,2.59)
				crowns.box(entry,Vector3(.73,1.387,.114),c.darkened(rand(.234,.531)))
		var point=p+Vector3(1.7,.175,3.17)
		bulbs.box(point,Vector3(.216,.2,.125),HONEY)
		halo(point,1.96,HONEY)
	# Slatted piers and sills break the solid band underneath the bridge.
		for k in 9:
			var upright=p+Vector3(-3.2+k*.8,1.47,2.837)
			stone.box(upright,Vector3(.071,2.997,.22),IRON)
		stone.box(p+Vector3(0,2.363,2.746),Vector3(6.54,.133,.82),IRON)
		stone.box(p+Vector3(0,.4,2.933),Vector3(6.59,.204,.54),CEMENT)
		for k in range(3):
			var post=p+Vector3(k*2.3-3.17,-.28,3.538)
			stone.tube(post+Vector3.UP*.94,post+Vector3.DOWN*1.4,.083,.129,IRON)
			bulbs.box(post+Vector3.UP*.92,Vector3.ONE*.138,c)
	# Dusk foreground understorey along the marina; shade a few stretches.
	for j in range(63):
		var p=Vector3(rand(-28.,67.),1.,rand(-58.,-53.))
		if p.x<11. or (p.x>31. and p.x<46.):
			palm(p,rand(1.63,3.54))
	for i in 67:
		var b=Vector3(rand(-56.,110.),1.13,rand(-60.,-47.))
		if b.x>10 and rng.randf()<.54:
			continue
		palm(b,rand(6.1,10.8))
	for i in range(-12,1):
		var p=Vector3(i*2.9,.61,-30.8)
		if p.x<-14.4:
			stone.box(p,Vector3(3.,1.64,4.),IRON)
			palm(p+Vector3(0,.8,-1.),rand(4.5,6.6))
			bulbs.box(p+Vector3(0,.74,2.04),Vector3(.18,.18,.18),HONEY)
			halo(p+Vector3(0,.74,2.09),1.6,HONEY)


func palm(base,h):
	var top=base+Vector3(rand(-1.11,1.11),h,0)
	stone.tube(base,top,.157,.082,Color("372b32"),7)
	for j in 17:
		var angle=j*2.399
		var radial=Vector3(cos(angle),0,sin(angle))
		var span=rand(1.98,3.37)
		var arc=rand(.31,1.48)
		var droop=rand(.81,1.82)
		var prev=top
		var side=radial.cross(Vector3.UP)
		for k in 6:
			var t=(k+1)/6.
			var tip=top+radial*t*span+Vector3.UP*(sin(t*PI*.81)*arc-t*t*droop)
			var leaf=side*(.136*sin(PI*t)+.07)
			var color=Color("162632").lightened(.061*rng.randf())
			foliage.quad(prev-leaf,tip-leaf*.82,tip+leaf*.82,prev+leaf,color)
			for s in [-1,1]:
				foliage.sprig(prev+leaf*s*.89,tip+leaf*s*1.7-Vector3.UP*.19,radial*.112,color,IRON)
			prev=tip


func path(i):
	return Vector3(i*8.6+7.5,3.21+smoothstep(-2.,8.,i)*3.97,-42.+i*2.345)


func viaduct():
	for i in range(-9,13):
		var a=path(i)
		var b=path(i+1)
		var n=Vector3(0,0,-3.6)
		var rise=Vector3.UP*.53
		stone.quad(a,b,b+rise,a+rise,IRON)
		stone.quad(a,b,b+n,a+n,INDIGO)
		stone.quad(a+rise,b+rise,b+n+rise,a+n+rise,CEMENT)
		var al=a+Vector3(0,.585,.035)
		var bl=b+Vector3(0,.585,.035)
		var color=Color("f57eb9") if i<=3 else Color("ffc47a")
		if i in [-2,1,2,7]:color=color.darkened(.54)
		crowns.tube(al,bl,.058,.058,color)
		for j in 9:
			var p=al.lerp(bl,j/9.)
			stone.tube(p,p+Vector3.UP*.41,.029,.026,SILVER)
		stone.tube(al+Vector3.UP*.41,bl+Vector3.UP*.41,.039,.039,SILVER)
		var base=a*Vector3(1,0,1)+Vector3.FORWARD*.52
		stone.tube(base-Vector3.UP*.3,base+Vector3.UP*.26,.72,.68,IRON)
		stone.tube(base,a+Vector3.FORWARD*.52,.31,.54,CEMENT,12)
		for x in [-1,1]:
			var anchor=a+Vector3(-.2,-1.53,-.42)
			var flare=a+Vector3(1.44*x,-.39,-.42)
			var beam=a+Vector3(x*3.9,.03,-.42)
			stone.tube(anchor,flare,.54,.32,CEMENT)
			stone.tube(flare,beam,.32,.128,CEMENT)
		var strip=a+Vector3(.0,-.17,.094)
		bulbs.box(strip,Vector3(.941,.196,.181),color)
		halo(strip,2.67,color)
		if i>=-2 and i<=8:
			gild(strip,color,.6)
			var light=OmniLight3D.new()
			light.light_color=color
			light.light_energy=1.1+1.86*pow(absf(sin(i*1.43+.64)),2.)
			light.omni_range=4.8
			light.position=a+Vector3(0,-.9,.85)
			add_child(light)
		if i%2==0:
			var bend=al+Vector3.UP*2.22
			var tip=bend+Vector3(.48,.16,0.)
			stone.tube(al,bend,.046,.023,IRON)
			stone.tube(bend,tip,.029,.023,IRON)
			bulbs.box(tip,Vector3(.33,.145,.16),HONEY)
			halo(tip,1.69,HONEY)


func beacon(p,tint):
	var collar=p+Vector3.UP*1.97
	stone.tube(p+Vector3.DOWN*.41,collar,.092,.067,IRON)
	for i in 4:
		stone.tube(p+Vector3.UP*(.2+i*.43),p+Vector3.UP*(.239+i*.43),.089,.091,SILVER)
	stone.tube(collar-Vector3.UP*.36,collar,.202,.191,IRON)
	stone.tube(collar-Vector3.UP*.37,collar-Vector3.UP*.33,.209,.204,tint)
	bulbs.tube(collar,collar+Vector3.UP*.151,.122,.114,tint)
	stone.tube(collar+Vector3.UP*.151,collar+Vector3.UP*.193,.163,.16,IRON)
	halo(collar+Vector3(0,.072,.149),1.037,tint)
	gild(collar,tint,.58)


func build(sea):
	rng.seed=19223
	avenue()
	tower(139.,-112.,14.81,15.2,48.5,1)
	tower(152.,-83.,15.,12.,32.6,0)
	tower(53.,-131.,11.7,13.,33.65,2)
	tower(71.,-152.,13.1,14.4,49.,1)
	tower(123.,-128.,11.4,15.,37.,3)
	viaduct()
	motion()
	beacon(Vector3(15.68,0,-6.34),Color("adf363"))
	beacon(Vector3(-12.4,0,-11.),HONEY)
	beacon(Vector3(32.4,0,-4),Color("47e7fa"))
	gild(Vector3(0,2.,-30.),MOON,.28)
	gild(Vector3(28.,3.,-59.),REED,.46)
	sea.set_shader_parameter("glint",points)
	sea.set_shader_parameter("dye",colors)
	glass.mount(self,G.shader(Facade),"Waterfront",false)
	stone.mount(self,G.standard(.67,.14),"Causeway",false)
	bulbs.mount(self,G.standard(.29,.2,6.8),"Beacons",false)
	crowns.mount(self,G.standard(.43,.11,2.1),"Retail",false)
	halos.mount(self,G.shader(Halo),"Sidelight",false)
	foliage.mount(self,G.standard(.71),"Palms",false)

var flock=[]
var traffic=[]


func motion():
	var gull=G.new()
	for s in [-1,1]:
		var inner=Vector3(s*.23,.094,0)
		var tip=Vector3(s*.59,.19,-.126)
		var edge=Vector3(0,0,-.139)
		gull.quad(Vector3.ZERO,inner,inner+edge,edge,IRON)
		gull.tri(inner,tip,inner+edge,IRON)
		gull.tri(Vector3(0,0,.097),inner*.42,inner*.42*Vector3(-1,1,1),IRON)
	var mesh=gull.bake(G.standard())
	for p in [Vector3(5.,11.4,-20.),Vector3(9.3,12.74,-20.),Vector3(13.2,12.32,-19.),Vector3(25.3,10.92,-16.)]:
		var bird=MeshInstance3D.new()
		bird.mesh=mesh
		bird.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(bird)
		flock.append([bird,p])
	for i in 12:
		var vehicle=Node3D.new()
		vehicle.name="Cab"+str(i)
		var body=G.new()
		var lights=G.new()
		var tint=Color("2d2839").lightened(rand(0,.21))
		body.box(Vector3(0,.43,0),Vector3(2.46,.494,1.08),tint)
		body.box(Vector3(0,.811,0),Vector3(1.34,.353,1.04),IRON)
		for s in [-1,1]:
			lights.box(Vector3(1.243,.524,s*.442),Vector3(.048,.116,.147),HONEY)
			lights.box(Vector3(-1.243,.533,s*.442),Vector3(.051,.108,.13),Color("ff4125"))
		body.mount(vehicle,G.standard(.27,.4),"Cab")
		lights.mount(vehicle,G.standard(.44,.07,3.8),"Lamps")
		add_child(vehicle)
		traffic.append(vehicle)


func tick(t):
	for i in flock.size():
		var pair=flock[i]
		var bird=pair[0]
		bird.position=pair[1]+Vector3(1.85*t,.49*sin(t*.71+i*4.),-.84*t)
		bird.rotation=Vector3(.17,-.36,.34*sin(t*1.03+i*1.71))
		bird.scale.y=.97+.86*sin(t*5.7+i)
	for j in traffic.size():
		var i=fposmod(j*1.6+t*(1.16 if j%2==0 else -.734),19.)-6.
		var a=path(floor(i))
		var b=path(floor(i)+1)
		var body=traffic[j]
		body.position=a.lerp(b,fposmod(i,1.))+Vector3(0,.49,-.71 if j%2 else -2.29)
		body.rotation=Vector3(0,-.265+(PI if j%2 else 0.),atan2(b.y-a.y,8.6)*(1. if j%2==0 else -1.))

