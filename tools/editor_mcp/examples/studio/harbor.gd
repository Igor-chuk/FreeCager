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
	float step_x=mix(.99,2.87,rnd(vec2(id,3.8)));
	float storey_h=mix(2.5,3.94,rnd(vec2(id,8.6)));
	vec2 p=vec2(local/step_x,world.y/storey_h);
	vec2 storey=floor(p);
	vec2 cell=fract(p);
	float wide=step(.51,rnd(vec2(id,2.1)));
	float panellines=abs(fract(p.x*.5)-.5);
	float span=mix(.29,.089,wide);
	vec2 mask=smoothstep(vec2(span,.23),vec2(span+.023,.31),cell)*(1.-smoothstep(vec2(.95-span,.81),vec2(1.-span,.87),cell));
	float pane=mask.x*mask.y*(1.-step(.25,abs(axis.y)));
	float row=rnd(vec2(storey.y,id));
	float occ=rnd(floor(storey*vec2(.5,1.))+id);
	float tenancy=smoothstep(.29,.68,rnd(floor(storey*.374)+vec2(id,-id)));
	float light=step(.637,occ*.469+row*.225+.41*rnd(storey+id))*smoothstep(.16,.71,tenancy);
	float reflection=pow(.5+.5*sin(local*1.1+world.y*.08+id),4.);
	float hotel=step(.78,rnd(vec2(id,3.8)));
	float zone=step(.85,rnd(vec2(floor(storey.y*.33),id)));
	light=max(light,hotel*zone*.62);
	pane*=.65+.35*smoothstep(.06,.172,abs(cell.x-.5));
	float blind=.41+.59*step(.14+.54*rnd(storey-1.6),cell.y);
	vec3 lamp=mix(vec3(1.,.52,.23),vec3(.65,.82,.86),smoothstep(.65,.96,rnd(vec2(id,4.7))));
	lamp=mix(lamp,vec3(1.,.88,.61),.38*rnd(storey-12.));
	ALBEDO=COLOR.rgb*(.216+.34*pane+.137*row+.221*reflection)+vec3(.017,.021,.036)*step(.487,panellines);
	METALLIC=pane*.56;
	ROUGHNESS=mix(.87,.31,pane);
	EMISSION=lamp*light*pane*(.41+5.33*pow(rnd(storey-5.8),1.4))*blind+vec3(.084,.062,.105)*reflection*pane;
}
"""
const Halo="""
shader_type spatial;
render_mode cull_disabled, unshaded, blend_add, depth_draw_never, fog_disabled;
void fragment(){
	vec2 p=UV*2.-1.;
	float d=length(p);
	float edge=1.-smoothstep(.45,1.,d);
	float spot=.43*exp(-9.*d)+.043*exp(-5.*d)+.71*exp(-32.*d);
	float streak=exp(-abs(p.y)*118.)*exp(-abs(p.x)*4.);
	ALBEDO=COLOR.rgb;
	ALPHA=(spot+.19*streak)*edge;
}
"""
var economy = false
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
const HONEY=Color("ffe2aa")
const MOON=Color("91cfff")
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
	if style==5:
		# Vertical glazed hotel with a stepped lantern and narrow pilasters.
		glass.box(c+Vector3.UP*h*.5,Vector3(w,h,d),tint)
		var top=c+Vector3.UP*h
		var frost=Color("82ffca")
		for i in range(-4,5):
			var rib=Vector3(i*w*.113,0,d*.505)
			var upsweep=h*(.12+.163*absf(i)/4.)
			stone.box(c+rib+Vector3.UP*h*.5,Vector3(.28,h,.47),SILVER)
			crowns.box(top+rib+Vector3(0,-upsweep*.5,.34),Vector3(.487,upsweep,.22),frost if i%2==0 else HONEY)
		for i in 3:
			var size=1.-i*.12
			stone.box(top+Vector3.UP*(i*.95+.51),Vector3(w*size,.96,d*size),SILVER)
			crowns.box(top+Vector3.UP*(i*.95+.9),Vector3(w*size+.2,.27,d*size+.2),frost)
		for i in 5:
			var pt=top+Vector3(i*w*.22-w*.46,-.26,d*.54)
			halo(pt,7.52,frost)
		return
	if style==6:
		# Distinctive offset pair with a sky lobby and set-back plant.
		for i in [-1,1]:
			var r=h*(.93+.07*i)
			var node=c+Vector3(i*w*.279,0,i*d*.09)
			glass.box(node+Vector3.UP*r*.5,Vector3(w*.531,r,d*.82),tint)
			crowns.box(node+Vector3.UP*r,Vector3(w*.547,.29,d*.844),lamp)
			stone.box(node+Vector3.UP*(r+1.23),Vector3(w*.433,2.18,d*.73),INDIGO)
			halo(node+Vector3(0,r,d*.42),w*.42,lamp)
		for y in [.48,.63,.79]:
			stone.box(c+Vector3.UP*(h*y),Vector3(w*1.08,.56,d*.61),CEMENT)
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
	# Three irregular depth bands plus a readable skyline at working scale;
	# the channel and bank can still be inspected from either end of the run.
	for row in 3:
		var x=-130.
		while x<418:
			var width=rand(8.,23.)
			var depth=rand(8.,19.)
			var z=-116.-row*62.+rand(-19.,19.)
			var h=rand(8.+row*9,13.+row*9)
			tower(x,z,width,depth,h,rng.randi()%5)
			x+=width+rand(4.,15.)
	# [east, north, width, depth, roof height, facade family]
	for lot in [[14,265,14,13,35,3],[35,321,17,15,51,6],[59,282,13,14,49,4],
			[49,192,11,11,26,2],[77,234,16,15,39,0],[77,204,9,10,32,2],
			[98,236,13,12,59,4],[114,240,10,12,43,3],[124,205,13,11,47,2],
			[170,270,14,15,37,4],[113,161,19,12,23,3],[151,190,12,12,36,0],
			[192,218,14,12,34,2],[161,182,13,12,44,6],[178,188,11,12,39,4],
			[201,150,13,12,59,5],[278,176,15,16,39,3],[273,154,12,13,48,4],
			[297,132,15,14,82,0],[341,109,14,17,52,1],[362,110,15,12,41,5]]:
		tower(lot[0],-lot[1],lot[2],lot[3],lot[4],lot[5])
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
	for i in 55:
		var b=Vector3(rand(-56.,110.),1.13,rand(-60.,-47.))
		if b.x>10 and rng.randf()<.54:
			continue
		palm(b,rand(2.95,6.42))
	for i in range(-12,1):
		var p=Vector3(i*2.9,.61,-30.8)
		if p.x<-14.4:
			stone.box(p,Vector3(3.,1.64,4.),IRON)
			palm(p+Vector3(0,.8,-1.),rand(4.5,6.6))
			bulbs.box(p+Vector3(0,.74,2.04),Vector3(.18,.18,.18),HONEY)
			halo(p+Vector3(0,.74,2.09),1.6,HONEY)


func palm(base,h):
	var top=base+Vector3(rand(-.93,.93),h,0)
	var bend=base.lerp(top,.56)+Vector3(rand(-.27,.27),0,rand(-.16,.16))
	var scale_factor=clampf(h/4.,.42,1.22)
	stone.tube(base,bend,.129*scale_factor,.089*scale_factor,Color("372b32"),6)
	stone.tube(bend,top,.09*scale_factor,.068*scale_factor,Color("372b32"),6)
	for j in 12:
		var angle=j*2.399
		var radial=Vector3(cos(angle),0,sin(angle))
		var span=rand(1.37,2.38)*scale_factor
		var pitch=rand(-.41,1.01)*scale_factor
		var arc=rand(.43,1.23)*scale_factor
		var prev=top
		var side=radial.cross(Vector3.UP)
		var color=Color("14251e").lerp(Color("264136"),rand(.0,.83))
		var segments = 5 if economy and base.z < -43.0 else 8
		for k in segments:
			var u=float(k+1)/segments
			var tip=top+radial*u*span+Vector3.UP*(u*pitch+sin(u*PI*.92)*arc)
			var leaf=side*(.033*sin(PI*u)+.014)*scale_factor
			foliage.quad(prev-leaf,tip-leaf*.82,tip+leaf*.82,prev+leaf,color)
			for s in [-1,1]:
				var vane=(.141+.266*sin(u*PI))*scale_factor
				var end=tip+(side*s-Vector3.UP*.481+radial*.39)*vane
				foliage.sprig(prev.lerp(tip,.64),end,(tip-prev)*.42,color,IRON)
			prev=tip


func path(i):
	return Vector3(i*8.6+7.5,1.13+smoothstep(-2.,5.9,i)*3.54,-42.+i*2.345)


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
		var lampshade=[Color("f250ae"),Color("fa7bcc"),Color("ffeacf"),Color("ffb476"),Color("ea9dff")]
		var color=lampshade[absi(i)%lampshade.size()]
		if i in [-2,1,2,7]:color=color.darkened(.54)
		if i%3!=1:
			crowns.tube(al.lerp(bl,.04),bl.lerp(al,.147),.031,.031,color)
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
		var strip=a+Vector3(.0,-.17,.109)
		for k in 6:
			var dock=a.lerp(b,k/6.)
			dock.y=.32+.23*sin(i*7.+k*3.2)
			dock.z-=.63
			if i in [-2,1,7] or k in [0,1] or rand(0.,1.)<.47:
				continue
			bulbs.box(dock,Vector3(.128,.452,.128),color)
			halo(dock,1.97,color)
		bulbs.box(strip,Vector3(.941,.196,.181),color)
		halo(strip,4.15,color)
		if i>=-2 and i<=8:
			gild(strip,color, .35 if i%2 else .21)
			var light=OmniLight3D.new()
			light.light_color=color
			light.light_energy=2.86+3.49*pow(absf(sin(i*1.43+.64)),2.)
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
	var collar=p+Vector3.UP*3.22
	stone.tube(p+Vector3.DOWN*.41,collar,.092,.067,IRON)
	for i in 4:
		stone.tube(p+Vector3.UP*(.2+i*.43),p+Vector3.UP*(.239+i*.43),.089,.091,SILVER)
	stone.tube(collar-Vector3.UP*.36,collar,.202,.191,IRON)
	stone.tube(collar-Vector3.UP*.37,collar-Vector3.UP*.33,.209,.204,tint)
	bulbs.tube(collar,collar+Vector3.UP*.151,.122,.114,tint)
	stone.tube(collar+Vector3.UP*.151,collar+Vector3.UP*.193,.163,.16,IRON)
	halo(collar+Vector3(0,.072,.149),1.037,tint)
	gild(collar,tint,.87)


func build(sea,fast=false):
	economy = fast
	rng.seed=19223
	avenue()
	viaduct()
	# A spit with a retaining edge overlaps only the western causeway.
	for i in range(-10,6):
		var place=Vector3(-3.+i*2.9,.126,-29.4+sin(i*.79))
		stone.box(place,Vector3(3.1,1.23,6.),IRON)
		for k in range(6):
			var block=place+Vector3(-1.3+.53*k,.44,3.015)
			stone.box(block,Vector3(.51,rand(.19,.62),.16),Color("181524"))
			stone.tube(block-Vector3.UP*.62,block+Vector3.UP*.38,.053,.058,IRON,5)
		var foot=place+Vector3(0,.67,0)
		palm(foot,rand(2.5,4.7))
		for j in 3:
			palm(foot+Vector3(rand(-1.6,1.6),.0,rand(-1.,1.)),rand(.74,1.63))
		if i%2:
			var dot_light=place+Vector3(-.92,1.18,3.2)
			bulbs.box(dot_light,Vector3(.128,.212,.12),HONEY)
			halo(dot_light,1.76,HONEY)
	motion()
	beacon(Vector3(11.45,0,-4.32),Color("e1ffa0"))
	beacon(Vector3(-12.4,0,-11.),HONEY)
	beacon(Vector3(32.4,0,-4),Color("47e7fa"))
	gild(Vector3(0,2.,-30.),MOON,.091)
	gild(Vector3(28.,3.,-59.),REED,.129)
	sea.set_shader_parameter("glint",points)
	sea.set_shader_parameter("dye",colors)
	var facade=G.shader(Facade)
	var proxy=G.standard(.59,.28)
	proxy.vertex_color_is_srgb=false
	proxy.albedo_color=Color(.52,.52,.52).linear_to_srgb()
	facade.set_meta("cage_rt_material",proxy)
	glass.mount(self,facade,"Waterfront",false)
	stone.mount(self,G.standard(.67,.14),"Causeway",false)
	bulbs.mount(self,G.standard(.29,.2,6.8),"Beacons",false)
	crowns.mount(self,G.standard(.43,.11,2.1),"Retail",false)
	var glow = halos.mount(self,G.shader(Halo),"Sidelight",false)
	if economy:
		glow.layers = 4
	foliage.mount(self,G.standard(.71),"Palms",false)

var flock=[]
var traffic=[]


func motion():
	var gull=G.new()
	for s in [-1,1]:
		var inner=Vector3(s*.23,.094,0)
		var tip=Vector3(s*.59,.19,-.126)
		var edge=Vector3(0,.083,-.361)
		gull.quad(Vector3.ZERO,inner,inner+edge,edge,IRON)
		gull.tri(inner,tip,inner+edge,IRON)
		gull.tri(Vector3(0,0,.097),inner*.42,inner*.42*Vector3(-1,1,1),IRON)
	var mesh=gull.bake(G.standard())
	for p in [Vector3(5.5,12.8,-20.),Vector3(17.3,13.47,-20.),Vector3(22.7,12.92,-19.),Vector3(24.1,12.32,-19.)]:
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
		var flight = t*.34+i*.31
		bird.position=pair[1]+Vector3(sin(flight)*6.,.49*sin(t*.71+i*4.),(cos(flight)-1.)*3.)
		bird.rotation=Vector3(.17,atan2(sin(flight)*3.,cos(flight)*6.),.34*sin(t*1.03+i*1.71))
		bird.scale.y=.97+.86*sin(t*5.7+i)
	for j in traffic.size():
		var i=fposmod(j*1.6+t*(1.16 if j%2==0 else -.734),19.)-6.
		var a=path(floor(i))
		var b=path(floor(i)+1)
		var body=traffic[j]
		body.position=a.lerp(b,fposmod(i,1.))+Vector3(0,.49,-.71 if j%2 else -2.29)
		body.rotation=Vector3(0,-.265+(PI if j%2 else 0.),atan2(b.y-a.y,8.6)*(1. if j%2==0 else -1.))
