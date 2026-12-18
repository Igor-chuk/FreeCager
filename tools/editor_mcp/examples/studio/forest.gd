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
varying vec3 normal_world;
uniform bool ground = false;
uniform bool polished = true;
uniform bool granite = false;
void vertex(){
	pos=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	normal_world=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
"""+noise+"""
// Triplanar bark plates: the tree does not turn into stretched strips
// at glancing angles and the same surface works on curved buttress roots.
float plate(vec2 p){
	p+=vec2(.53*n(p*1.51)+.38*n(p*6.65),.74*n(p*1.51+.31)+.17*n(p*6.77));
	vec2 cell=floor(p); vec2 f=fract(p); float a=4.; float b=4.;
	for(int j=-1;j<=1;j++){
		for(int i=-1;i<=1;i++){
			vec2 off=vec2(float(i),float(j));
			vec2 q=off+vec2(hash(cell+off),hash(cell+off+2.12))-f;
			float d=dot(q,q);
			b=min(b,max(a,d)); a=min(a,d);
		}
	}
	return smoothstep(.003,.19,b-a);
}
void fragment(){
	vec3 p=pos*vec3(18.14,5.87,18.14);
	vec3 w=pow(abs(normal_world),vec3(4.));
	w/=max(.001,w.x+w.y+w.z);
	vec2 ground_p=pos.xz*4.8;
	vec2 grit=vec2(pos.x+pos.z*.47+pos.y*.257,pos.z*1.3+pos.y*.841);
	float footprint=length(fwidth(grit));
	float detail=1.-smoothstep(.003,.023,footprint);
	float grain=mix(.5,n(grit*72.),detail);
	float dark=n(grit*3.1)+.46*n(grit*13.)+.23*grain;
	float lichen=smoothstep(.70,1.25,dark+.21*normal_world.y);
	float micro=n((pos.xy+pos.z*.49)*57.)*.59+n((pos.zy+pos.x*.46)*129.)*.41;
	float rough=n(grit*14.)*.48+mix(.5,micro,detail)*.52;
	float plates=0.;
	if(!ground&&!granite && polished && length(VERTEX)<9.){
		plates=plate(p.xy)*w.z+plate(p.zy)*w.x+plate(p.xz)*w.y;
	}else{
		plates=n(grit*8.);
	}
	vec3 col=COLOR.rgb;
	float height=.0;
	if(polished){
		if(ground){
			float litter=n(ground_p*.71)+.24*n(ground_p*1.6);
			float soil=n(pos.xz*1.7);
			float moss=smoothstep(.57,.84,soil+.15*grain);
			col=mix(col,vec3(.221,.244,.092),moss*.42);
			float clay=n(pos.xz*vec2(16.2,10.6)+soil);
			col*=.49+.24*litter+.279*rough+.152*grain+.169*clay;
			height=.0096*litter+.0028*rough+.0011*grain+.0032*clay;
		}else if(granite){
			col=mix(col,vec3(.23,.266,.118),lichen*.78);
			col*=.34+.42*dark+.49*rough;
			height=.013*rough+.008*dark;
		}else{
			col=mix(col,vec3(.34,.417,.218),lichen*.42);
			col*=.249+.407*plates+.47*rough+.193*grain;
			col+=vec3(.143,.086,.049)*smoothstep(.59,.83,rough)*plates;
			float seam=1.-smoothstep(.024,.158,abs(n(grit*vec2(16.,1.95)+.43*rough)-.53));
			col*=1.-.145*seam;
			height=.0021*plates+.0027*rough+.0008*grain-.0017*seam;
		}
		vec3 dx=dFdx(VERTEX); vec3 dy=dFdy(VERTEX);
		vec3 r1=cross(dy,NORMAL); vec3 r2=cross(NORMAL,dx);
		float det=dot(dx,r1);
		NORMAL=normalize(max(abs(det),.0000001)*NORMAL-sign(det)*(dFdx(height)*r1+dFdy(height)*r2));
	}
	ALBEDO=col;
	ROUGHNESS=.88;
}
"""
const wind_shader = """
shader_type spatial;
render_mode cull_disabled,specular_disabled;
uniform float time = 0.;
uniform bool polished = true;
varying float breeze;
varying vec3 absolute;
void vertex(){
	vec3 p=(MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	absolute=p;
	breeze=sin(p.x*.8+p.z*.47+time*1.65)+.32*sin(p.x*3.1+time*2.7);
	VERTEX.xz+=vec2(.039,.015)*breeze*UV.y;
}
void fragment(){
	float edge=abs(UV.x-.5)*2.;
	vec3 c=COLOR.rgb*.83;
	float vein=1.-smoothstep(.012,.061,abs(UV.x-.5));
	float taper=smoothstep(.1,.75,UV.y);
	c=c*(.77+.22*taper-.16*edge+.09*vein);
	// Both windings of a two-sided leaf share its upward canopy normal.
	vec3 up=(VIEW_MATRIX*vec4(0.,1.,0.,0.)).xyz;
	if(dot(NORMAL,up)<0.) NORMAL=-NORMAL;
	float stripe=1.-smoothstep(.01,.055,abs(fract(UV.y*7.7-edge*1.7)-.5));
	c+=vec3(.041,.045,.009)*stripe*taper;
	ALBEDO=c;
	ROUGHNESS=.94;
	SPECULAR=.08;
	if(polished){
		BACKLIGHT=c*vec3(.43,.48,.21);
		EMISSION=c*(.111+.048*taper);
	}
}
"""
var brancher=preload("boughs.gd").new()
var twig_mat
var boughs=G.new()
var shafts
var granite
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
	var flank=smoothstep(.15,2.86,edge(x,z))*.32+smoothstep(1.7,7.5,absf(x))*1.71
	return flank+sin(x*.41-z*.25)*.253+sin(x*.75+z*.44)*.17+cos(z*.24)*.15+maxf(-z-11.,0.)*.057+sin(x*1.771+z*2.206)*.033


func at(x,z):
	return Vector3(x,land(x,z),z)


func generate(fast):
	economy = fast
	rng.seed = 7517
	plant = G.shader(wind_shader)
	twig_mat = G.shader(brancher.Cutout)
	twig_mat.set_shader_parameter("spray_mask",brancher.mask())
	bark_mat = G.shader(bark)
	soil = G.shader(bark)
	soil.set_shader_parameter("ground",true)
	granite=G.shader(bark)
	granite.set_shader_parameter("granite",true)
	# Offline and extended secondary paths use authored PBR proxies.
	# Raster materials, parameters and placements are unchanged.
	for source in [bark_mat,soil,granite,plant]:
		var proxy=G.standard(.94 if source==plant else .88)
		proxy.vertex_color_is_srgb=false
		if source==plant:
			proxy.albedo_color=Color(.73,.73,.73).linear_to_srgb()
			proxy.metallic_specular=.08
		source.set_meta("cage_rt_material",proxy)
	plant.set_meta("cage_final_waves",PackedFloat32Array([
		.8,.47,1.65,.039,0,.015,0,1, 3.1,0,2.7,.039*.32,0,.015*.32,0,1]))
	twig_mat.set_meta("cage_final_waves",PackedFloat32Array([
		.61,.31,1.28,.039,0,.021,0,2, 0,.86,2.7,.039*.28,0,.021*.28,0,2]))
	shafts=preload("res://addons/cage_forge/sun_scatter.gd").new()
	add_child(shafts)
	shafts.point_at_sun(get_parent().sun,.178,8 if fast else 16)
	var wall = G.new()
	for i in range(-48,48):
		var x = i*2.7
		var h = 7.3+sin(x*.08)*3.1+cos(x*.17)*1.2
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
			var c = Color("684b34").lerp(Color("485434"),rand(.42,.91)*smoothstep(.15,.923,edge(x,z)))
			var k = dirt.vertex(p,n,c)
			if i>-48 and j>-103:
				dirt.face(k-128,k-127,k)
				dirt.face(k-128,k,k-1)
	dirt.mount(self,soil,"Soil",not economy)
	# Each species has three differently shaped populations. Near and far
	# silhouettes use different needle density; the hero trees keep individual roots.
	for variant in 3:
		rng.seed=7450+variant
		pines(variant,false)
		rng.seed=7457+variant
		pines(variant,true)
		rng.seed=648+variant
		grasses(variant)
	rng.seed=607
	trees()
	litter()
	rng.seed=739
	for i in 246:
		var x = rand(-12,12)
		var z = rand(-18,6)
		var r = rand(.026,.23) if edge(x,z)>.61 else rand(.027,.081)
		rock(at(x,z),r)
	for p in [Vector3(-1.74,0,2.21),Vector3(-2.31,0,1.8),Vector3(1.57,0,-1.7),Vector3(.93,0,2.17)]:
		rock(at(p.x,p.z),rand(.36,.49))
	for i in (38 if economy else 75):
		var x = rand(-6,6)
		var z = rand(-8,5)
		var p = at(x,z)
		if edge(x,z)>.91:
			fern(p,rand(.3,.83))
	rng.seed=121
	for i in 21:
		var x = rand(-5.4,6.2)
		var z = rand(-8,3)
		if edge(x,z)>1.49:
			fir(at(x,z),rand(.7,2.45))
	fir(at(1.18,1.66),2.56)
	fir(at(-2.6,-1.2),1.2)
	fir(at(-1.984,.194),1.862)
	fir(at(2.392,-.853),1.478)
	for i in (23 if economy else 38):
		var x=rand(-15.,12.)
		var z=rand(-27.,-5.)
		if (z<-8 or edge(x,z)>.71) and not(absf(x+.61)<.9 and z>-19.):
			fir(at(x,z),rand(1.26,4.36))
	rng.seed=395
	for i in 13:
		var b=at(rand(-5.,4.5),rand(-24.,-13.))
		var e=b+Vector3(rand(-.43,.57),rand(6.,11.),rand(-.48,.68))
		wood.tube(b,e,rand(.134,.355),.063,Color("58402c"),8)
		for j in 29:
			var spot=b.lerp(e,rand(.28,.976))
			var tip=spot+dir(j*2.399)*rand(1.,2.8)+Vector3.UP*rand(.12,.67)
			wood.tube(spot,tip,.05,.009,Color("4b372a"),4)
			for k in 6:
				var pos=spot.lerp(tip,rand(.37,.98))
				var side=dir(rand(.0,TAU))
				brancher.card(boughs,pos,pos+side*rand(.52,1.13)+Vector3.UP*rand(-.19,.41),side.cross(Vector3.UP)*rand(.23,.41)+Vector3.UP*.10,Color("334621").lerp(Color("618033"),rng.randf()))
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
		if edge(x,z)<.71:
			continue
		var p = at(x,z)
		var h = rand(.28,.65)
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
	for pt in [Vector3(-1.39,.657,3.266),Vector3(-1.65,.523,3.15),Vector3(-1.769,.89,2.38),Vector3(.988,.659,3.11),Vector3(1.49,.861,2.846),Vector3(1.437,.553,2.831),Vector3(-1.5,.638,.28),Vector3(-1.87,.811,1.97),Vector3(.688,.543,1.39)]:
		bramble(pt.x,pt.z,pt.y,rand(0,TAU))
	for i in (9 if economy else 21):
		var loc=Vector2(rand(-3.,2.),rand(-5.3,1.8))
		if edge(loc.x,loc.y)>.732:
			bramble(loc.x,loc.y,rand(.37,.88),rand(0,TAU))
	for x in [-12.2,-11.8,-10.141,-9.6,-7.33,-6.733,-5.151,-4.891]:
		var start=at(x,rand(-7.,-4.1))
		var top=start+Vector3(rand(-.332,.446),rand(7.5,12.),rand(-.76,.55))
		wood.tube(start,top,rand(.16,.33),.079,Color("765333"),9)
		if rand(0.,1.)<.85:
			fir(start+Vector3.RIGHT*.612,rand(2.4,4.7))
	# Late-summer ground cover in two height bands. Keep clumps out of
	# the path centre, including when switching to the economy profile.
	rng.seed=6144
	for i in (27 if economy else 59):
		var x=rand(-4.3,4.6)
		var z=rand(-7.3,3.8)
		if edge(x,z)>.94 and (absf(x)>.72 or z<.82):
			bramble(x,z,rand(.27,.96),rand(0.,TAU))
	# Drooping seed heads with a warm edge in the low afternoon sun.
	rng.seed=177
	var stems=G.new()
	for i in (27 if economy else 59):
		var x=rand(-1.98,-.84) if i%2 else rand(.62,2.38)
		var z=rand(-.61,4.14)
		if edge(x,z)<.69:continue
		var knee=at(x,z)
		for j in 9:
			var start=knee+dir(j*2.39)*rand(.02,.17)
			var tilt=dir(rand(0.,TAU))*rand(.06,.25)
			var height=rand(.38,.85)
			var tip=start+Vector3.UP*height+tilt
			var across=tilt.cross(Vector3.UP).normalized()
			var color=Color("ad8936").lerp(Color("90923f"),rand(.08,.84))
			stems.tube(start,tip,.004,.0019,color*.74,3)
			for k in 7:
				var p=tip-Vector3.UP*.017*k
				var side=dir(k*2.39)
				var tint=color.lightened(rand(.04,.26))
				needles.sprig(p,p+side*.014+Vector3.UP*.025,across*.0046,color,tint,.127)
	stems.mount(self,G.standard(.92),"Seedheads",false)
	wood.mount(self,bark_mat,"Timber")
	boughs.mount(self,twig_mat,"Brush",not economy)
	flowers.mount(self,G.standard(),"Bloom",false)
	stone.mount(self,granite,"Scree")
	needles.mount(self,plant,"GroundCover",not economy)
	var recipe = {"flows":[{"kind":"leaves","count":44,"origin":[0,4.2,-2],"radius":6.2,"speed":.76,
		"life":5.5,"floor_y":-0.65,"color":"c1b33b","size":.042,"wind":[.26,0,.03]},
		{"kind":"dust","count":260,"origin":[-1,0.65,-2],"radius":6.5,"speed":.3,"life":6,"color":"fff1a1",
		"size":.012,"opacity":.52,"wind":[.22,0,-.02]}]}
	FX.response(recipe,{})
	for layer in recipe.flows:
		flows.append(Flow.new(self,layer))


func pines(variant,far):
	var trunk = G.new()
	var canopy = G.new()
	var h = rand(11,19)
	var r = rand(.16,.33)
	var lean = dir(rand(0,TAU))*rand(.38,2.32)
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
	var limbs = (13 if far else 19) if economy else (17 if far else 26)
	for i in limbs:
		var f = rand(.25 if not far else .37,.98)
		var base = Vector3.UP*f*h+lean*f*f
		var axis = dir(i*2.399+rand(-.4,.4))
		var normal = axis.cross(Vector3.UP)
		var length = rand(.86,1.84)*pow(1.0-f,.63)*1.81
		if f < .34:
			length *= .24
		var tip = base+axis*length+Vector3.UP*rand(.15,.86)
		trunk.tube(base,tip,.06,.008,regular,4)
		if f<.34:
			continue
		var twigs=(2 if far else 4) if economy else (3 if far else 5)
		for j in twigs:
			var start=base.lerp(tip,rand(.24,.96))
			var end=start+normal*rand(-.58,.58)+axis*.62+Vector3.UP*rand(-.28,.29)
			var color=Color("2e3920").lerp(Color("516734"),rand(.05,.81))
			var size=rand(.44,.94)
			for k in (2 if far else 3):
				var s=dir(k*2.39+rand(-.4,.4))
				var spread=s.cross(Vector3.UP)*rand(.21,.41)+Vector3.UP*rand(-.32,.37)
				brancher.card(canopy,start,end+s*size,spread,color)
	rng.seed=(6141 if far else 3701)+variant
	var entries = []
	for i in ((21 if economy else 35) if far else (7 if economy else 9)):
		var x = rand(-28,28) if far else rand(-11,11)
		var z = rand(-48,-14) if far else rand(-14,4)
		if abs(x)<3.3 and z>-5.49:
			continue
		var scale_factor = rand(.537,1.382)
		var basis = Basis(Vector3.UP,rand(0,TAU)).scaled(Vector3.ONE*scale_factor)
		entries.append([Transform3D(basis,at(x,z)),Color.WHITE*rand(.6,1.18)])
	var id = str(variant)+("Far" if far else "Near")
	trunk.scatter(self,bark_mat,"Pines"+id,entries,not far)
	canopy.scatter(self,twig_mat,"Crown"+id,entries,not far)


func grasses(variant):
	var clump = G.new()
	var base = [Color("766b35"),Color("334927"),Color("657037")][variant]
	var top = [Color("d9b752"),Color("73a539"),Color("739338")][variant]
	for i in (17 if economy else 29):
		var bearing = dir(rand(0,TAU))
		var p = bearing*rand(.01,.27)
		var h = rand(.14,.61)
		var t = p+Vector3.UP*h+bearing*h*rand(.12,.79)
		var across = bearing.cross(Vector3.UP)*(rand(.008,.015) if economy else rand(.004,.009))
		clump.sprig(p,t,across,base*.42,top*rand(.63,1.16))
		if i<3 and variant==0:
			var v = p+Vector3.UP*h*1.64+bearing*.12
			clump.sprig(p,v,across*.42,base*.8,top)
			for j in 5:
				var tip = v-Vector3.UP*(.03*j)
				clump.sprig(tip,tip+Vector3.UP*.034+bearing*.012,across*.83,top*.87,Color("ffe8a6"))
	var entries = []
	rng.seed=7265+variant
	for i in (485 if economy else 1107):
		var x = rand(-8.64,8.64)
		var z = rand(-12,6)
		var clumps=sin(x*1.47+.94*z)*sin(z*1.824-x*.27)+.35*sin(x*3.47+z*.84)
		var h = rand(.59,1.22)*clampf(.67+clumps*.77,.27,1.368)
		var margin=edge(x,z)
		if margin<rand(.47,1.13):
			continue
		if x*x+(z-2.6)*(z-2.6)<1.642:
			h*=.34
		if x<-1.95 and z>2.9:
			h*=.41
		var tr = Transform3D(Basis(Vector3.UP,rand(0,TAU)).scaled(Vector3(1,h,1)),at(x,z)-Vector3.UP*.048)
		entries.append([tr,Color.WHITE*rand(.63,1.13)])
	# Wind displaces each blade locally by at most length(.039,.015)*1.32.
	var cell_size=4.0 if "--cage-forest-cells" in OS.get_cmdline_user_args() else 0.0
	clump.scatter(self,plant,"Meadow"+str(variant),entries,not economy,cell_size,.06)


func fir(p,h):
	wood.tube(p,p+Vector3.UP*h,.029,.005,Color("594a35"),6)
	var lean=dir(rand(0.,TAU))
	for i in 37:
		var y=h*(.096+.876*rng.randf())
		var a=p+Vector3.UP*y
		var axis=dir(i*2.39996+rand(-.38,.38))
		var b=a+axis*(h-y)*rand(.156,.44)+Vector3.UP*rand(-.089,.153)
		var side=axis.cross(Vector3.UP)
		wood.tube(a,b,.011,.002,Color("674838"),3)
		var color=Color("243520").lerp(Color("50612e"),rng.randf())
		for j in 8:
			var u=.12+j*.111
			var start=a.lerp(b,u)
			var tip=start+side*rand(-.22,.22)+Vector3.UP*rand(.031,.246)+axis*rand(.14,.297)
			var spread=side*rand(.043,.106)+Vector3.UP*rand(-.068,.068)
			if not economy or j%2==0:
				brancher.card(boughs,start,tip,spread,color)
			if not economy and absf(p.x)<3. and p.z>-.7:
				for k in 6:
					var delta=dir(2.4*k+i*1.35)
					var v=start.lerp(tip,.13*k)
					needles.sprig(v,v+delta*.069+Vector3.UP*.038,delta.cross(Vector3.UP)*.005,color,color.lightened(.139))
	for i in 9:
		var top=p+Vector3.UP*h
		var axis=dir(i*2.4)
		brancher.card(boughs,top-Vector3.UP*.234,top+axis*.129+lean*.07,axis.cross(Vector3.UP)*.104,Color("354720"))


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


func rock(center,r):
	var tint=Color("645b53").lerp(Color("90918a"),rng.randf())
	var half=Vector3(rand(1.11,1.52),rand(.63,.98),rand(.66,1.21))*r
	var sides=15 if r>.2 else 8
	var rows=9 if r>.2 else 5
	var start=stone.points.size()
	var phase=rand(0,TAU)
	var lean=dir(phase)*r*.163
	for i in rows+1:
		var lat=-.46*PI+i*PI*.96/rows
		for j in sides:
			var a=TAU*j/sides
			var n=dir(a)*cos(lat)+Vector3.UP*sin(lat)
			var b=.91+sin(a*3.+phase+lat*.84)*.071+cos(.78*a+lat*3.)*.087
			var size=half*b*rand(.915,1.113)
			var shape=Vector3(n.x,signf(n.y)*pow(absf(n.y),.75),n.z)
			var p=center+shape*size+lean*sin(lat)
			var clr=tint*rand(.76,1.16)
			if n.y>.37 and sin(a*1.7+phase)>.083:
				clr=clr.lerp(Color("576424"),.43)
				if r>.3:
					for k in 5:
						var d=dir(rand(0,TAU))
						var base=p+d*rand(.0,.043)-Vector3.UP*.021
						needles.sprig(base,base+Vector3.UP*.056+d*.043,d.cross(Vector3.UP)*.018,Color("3d4b14"),Color("899536"))
			var k=stone.vertex(p,(n/half).normalized(),clr)
			if i:
				var next=start+i*sides+(j+1)%sides
				stone.face(k-sides,k,next)
				stone.face(k-sides,next,next-sides)


func bramble(x,z,h,turn):
	var base=at(x,z)
	var tip=base+dir(turn)*(.22*h)+Vector3.UP*h
	wood.tube(base,tip,.008,.003,Color("73822b"),5)
	for j in 17:
		var u=.12+j*.049
		var root_pos=base.lerp(tip,u)
		var d=dir(turn+2.399*j)
		var side=d.cross(Vector3.UP)
		var length=h*rand(.21,.435)*(1.12-.45*u)
		var start=root_pos+d*.039
		var a=rand(.07,.37)
		var leaf_color=Color("2d4d18").lerp(Color("788e2f"),rand(.05,.87))
		var prev=start
		var ve=Vector3.ZERO
		for k in 8:
			var t=(k+1)/8.
			var p=start+d*(length*t)+Vector3.UP*length*(sin(PI*t*.84)*.295+t*a)
			var margin=side*pow(maxf(0.,sin(PI*t)),.782)*length*rand(.176,.219)
			var sag=Vector3.DOWN*length*.045
			for s in [-1,1]:
				var c=leaf_color.lightened(.064 if s==1 else 0.)
				var edge0=prev+ve*s+sag
				var edge1=p+margin*s+sag
				var n=(Vector3.UP-d*.28+side*.26*s).normalized()
				var old_t=k/8.
				var tip_uv=.5+.5*s
				var idx=needles.vertex(prev,n,c.lightened(.031),Vector2(.5,old_t))
				needles.vertex(p,n,c.lightened(.047),Vector2(.5,t))
				needles.vertex(edge1,n,c.darkened(.16),Vector2(tip_uv,t))
				needles.vertex(edge0,n,c.darkened(.26),Vector2(tip_uv,old_t))
				needles.face(idx,idx+1,idx+2)
				needles.face(idx,idx+2,idx+3)
			wood.tube(prev,p,.0012,.001,Color("adc34c"),4)
			prev=p
			ve=margin
		wood.tube(root_pos,start,.003,.0019,Color("679224"),4)


func advance(t,camera,offset,after):
	if bright!=after:
		bright = after
		shafts.visible=after
		for surface in [soil,plant,bark_mat,granite,twig_mat]:
			surface.set_shader_parameter("polished",after)
	plant.set_shader_parameter("time",t)
	twig_mat.set_shader_parameter("time",t)
	for layer in flows:
		layer.sample(t,camera)
		layer.cloud.visible = after
	var R = Vector3(-.107+sin(t*.44)*.34,0,5.8-t*.215)+offset
	camera.position = R+Vector3.UP*(.921+sin(t*.63)*.062)
	camera.look_at(Vector3(-.395,1.46,-1.8)+offset)



func track(z):
	return -.4+.708*sin(z*.631+.26)-.239*cos(z*1.418)


func edge(x,z):
	return absf(x-track(z))


func trees():
	var bark_color=Color("805632")
	var anchors=[Vector3(-2.701,.396,2.157),Vector3(1.867,.341,3.386),
		Vector3(3.2,.39,1.1),Vector3(-3.57,.297,-.67),
		Vector3(1.306,.254,-2.433),Vector3(-4.297,.214,-4.272)]
	for pt in anchors:
		var base=at(pt.x,pt.z)
		var r=pt.y
		var rings=24
		var sides=19
		var phase=rand(0,TAU)
		var lean=dir(phase)*rand(.23,1.34)
		var axis=dir(phase+2.79)
		var hi=rand(13.,19.)
		var tint=bark_color.lerp(Color("5b4030"),rand(0.,.77))
		var previous=wood.points.size()
		var flutes=[]
		for j in sides:
			flutes.append(rand(.927,1.061))
		for i in rings+1:
			var ring_start=wood.points.size()
			var u=float(i)/rings
			var h=pow(u,1.53)*hi
			var pos=base+Vector3.UP*(h-.17)+lean*u*u+axis*(sin(u*7.9)*.103)
			for j in sides:
				var theta=j*TAU/sides+u*.36+sin(u*11.7)*.078
				var d=dir(theta)
				var swelling=exp(-h*1.8)*(.44+.42*sin(theta*5.+.3))
				var size=r*flutes[j]*(1.-u*.84+swelling)*rand(.977,1.028)
				var clr=tint*rand(.88,1.16)
				var l=wood.vertex(pos+d*size,(d+Vector3.UP*(.058+swelling*.34)).normalized(),clr)
				if i:
					var z=l+1 if j<sides-1 else l-sides+1
					wood.face(previous+j,l,z)
					wood.face(previous+j,z,previous+(j+1)%sides)
			previous=ring_start
			if i>7:
				var d=dir(i*2.399+phase)
				var b=pos+d*rand(.182,.681)-Vector3.UP*rand(.041,.276)
				wood.tube(pos,b,.049,.021,tint,6)
				if i%2==0:
					wood.tube(b,b+d*rand(.161,.372)+Vector3.UP*.217,.021,.008,tint,5)
				if i>=13:
					var twig=b+d*rand(1.05,2.37)+Vector3.UP*rand(.48,1.66)
					wood.tube(b,twig,.037,.005,tint,5)
					for k in 21:
						var v=b.lerp(twig,rand(.21,1.))
						var across=d.cross(Vector3.UP)
						var tip=v+across*rand(-.49,.49)+d*.34+Vector3.UP*rand(-.26,.41)
						brancher.card(boughs,v,tip,across*.18,Color("335220"))
		for i in 12:
			var a=i*TAU/12.+phase
			var d=dir(a)
			var foot=base+Vector3.UP*rand(.145,.71)
			var length=rand(.77,1.62)
			var offset=dir(a+.5*PI)
			for j in 6:
				var u=(j+1)/6.
				var next=base+d*length*u+offset*sin(PI*u*1.43)*.146
				next.y=land(next.x,next.z)+.151*exp(-u*2.)-.128*pow(u,5.)
				wood.tube(foot,next,r*(.51-.438*(u-.1667)),r*(.51-.438*u),tint,8)
				foot=next
				if j in [1,3]:
					var split=foot+dir(a+rand(-.65,.85))*.71
					split.y=land(split.x,split.z)-.043
					wood.tube(foot,split,r*.17,.012,tint,5)
			for j in 23:
				var spot=base+d*rand(.27,.971)+offset*rand(-.29,.29)
				spot.y=land(spot.x,spot.z)+.048
				needles.sprig(spot,spot+d*.055+Vector3.UP*rand(.053,.184),offset*.022,Color("243219"),Color("6d9919"))


func oval(g,center,radii,color):
	for i in 6:
		var a=(-.5+i/6.)*PI
		var b=(-.5+(i+1)/6.)*PI
		for j in 13:
			var u=dir(TAU*j/13.)
			var v=dir(TAU*(j+1)/13.)
			g.quad(center+(u*cos(a)+Vector3.UP*sin(a))*radii,center+(u*cos(b)+Vector3.UP*sin(b))*radii,
				center+(v*cos(b)+Vector3.UP*sin(b))*radii,center+(v*cos(a)+Vector3.UP*sin(a))*radii,color)


func litter():
	var logs=G.new()
	var fungi=G.new()
	var bark_tint=Color("4d3722")
	for pair in [[Vector2(-3.95,2.63),Vector2(-.88,2.294),.167],
			[Vector2(3.91,-2.),Vector2(.935,-1.7),.192],
			[Vector2(-6.07,-3.3),Vector2(-1.85,-5.),.238]]:
		var radius=pair[2]
		var a=at(pair[0].x,pair[0].y)+Vector3.UP*radius*1.18
		var b=at(pair[1].x,pair[1].y)+Vector3.UP*radius*1.113
		var axis=(b-a).normalized()
		var z=Vector3.UP.cross(axis).normalized()
		var y=axis.cross(z)
		logs.tube(a,b,radius*1.12,radius,bark_tint,17)
		var c=b+axis*.009
		for j in 16:
			var u=TAU*j/16.
			var v=TAU*(j+1)/16.
			var n=(z*cos(u)+y*sin(u))
			var m=(z*cos(v)+y*sin(v))
			for k in 6:
				var r0=radius*k/6.
				var r1=radius*(k+1)/6.
				var tone=Color("b88851").darkened((.12 if k%2 else .02) if k<5 else .46)
				if k:
					fungi.quad(c+n*r0,c+n*r1,c+m*r1,c+m*r0,tone)
				else:
					fungi.tri(c,c+n*r1,c+m*r1,tone)
			if j%3==0:
				logs.tube(a+n*radius*1.14,b+n*radius*.98,.024,.016,bark_tint.lightened(.12),6)
		for j in 12:
			var point=a.lerp(b,rand(.11,.87))
			var tip=point+z*rand(-.35,.35)+Vector3.UP*rand(.12,.43)
			logs.tube(point,tip,.032,.011,bark_tint,6)
		for j in (187 if economy else 482):
			var radial=rand(-1.02,1.02)
			var p=a.lerp(b,rand(.06,.98))+(z*sin(radial)+y*cos(radial))*radius*rand(.99,1.109)
			needles.sprig(p,p+Vector3.UP*rand(.023,.081)+z*.036,axis*.024,Color("2e481d"),Color("77862b"))
	for p in [Vector2(-1.258,2.741),Vector2(.79,2.617),Vector2(.713,1.38),Vector2(1.473,-1.17)]:
		for j in 3:
			var root_pos=at(p.x+rand(-.144,.189),p.y+rand(-.18,.18))
			var r=rand(.022,.058)
			var cap=root_pos+Vector3(rand(-.03,.03),r*rand(1.16,2.13),0)
			fungi.tube(root_pos,cap,r*.31,r*.21,Color("cdc09a"),8)
			oval(fungi,cap,Vector3(1,.572,1)*r,Color("c25b14").lightened(rand(.011,.097)))
	for i in (2063 if economy else 4594):
		var x=rand(-5.4,5.4)
		var z=rand(-9.,5.72)
		var width=rand(.007,.027)
		if edge(x,z)<.52 and rng.randf()<.66:
			continue
		var a=at(x,z)+Vector3.UP*rand(.014,.036)
		var delta=dir(rand(0,TAU))
		var v=delta.cross(Vector3.UP)*width
		var tip=a+delta*width*rand(1.64,4.613)
		tip.y=land(tip.x,tip.z)+.02
		var mid=a.lerp(tip,.54)+Vector3.UP*rand(.004,.024)
		var tint=Color("704e29").lerp(Color("a2773a"),rand(.0,.84))
		for s in [-1,1]:
			var edge_pos=mid+s*v-Vector3.UP*.008
			fungi.tri(a,mid,edge_pos,tint)
			fungi.tri(mid,tip,edge_pos,tint.darkened(.079))
		if i%7==0:
			logs.tube(a,tip+delta*.14,.009,.004,bark_tint,4)
	logs.mount(self,bark_mat,"Windfall")
	fungi.mount(self,G.standard(.73),"Chanterelles",false)
