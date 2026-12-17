extends Node3D
## Two independent rigs, made out of Forge parts. Both are sampled from
## the same absolute walk cycle. The IK targets are editable native keys.
const G = preload("geometry.gd")
const Builder = preload("res://addons/cage_forge/take_builder.gd")
const K = preload("res://addons/cage_forge/kernel.gd")
var actors = []


class Figure:
	var ops = []
	var r = {"fps":24,"frames":48,"loop":true,"bones":[],"bindings":[],"keys":[],"ik":[]}

	func _init():
		for entry in [["Wax","e6c497"],["Flax","ae7145"],["Twill","274450"],["Ochre","ce5624"],
				["Walnut","714034"],["Night","1d2121"],["Bone","ebd6aa"],["Pine","467f7a"]]:
			ops.append({"op":"material","part":entry[0],"params":{"color":entry[1],"roughness":.68,"metallic":.07}})

	func bone(id,pivot,parent=""):
		r.bones.append({"name":id,"pivot":pivot,"parent":parent})

	func key(joint,t,v,track="rotate"):
		r.keys.append({"bone":joint,"channel":track,"frame":t,"xyz":v,"curve":"cubic"})

	func bind(id,joint,tip="",radius=.12):
		var b = {"part":id,"bone":joint}
		if tip:
			b.merge({"second":tip,"envelope":radius})
		r.bindings.append(b)

	func shape(id,joint,material,origin,rings,angle=0.0,tip=""):
		ops.append({"op":"loft","part":id,"rings":rings,"at":origin,"rotate":[0,0,angle],"sides":16,"finish":material})
		ops.append({"op":"shade","part":id,"angle":68,"weighted":true})
		bind(id,joint,tip,.11)

	func ellipse(id,joint,material,origin,scale,angle=0.0):
		var rings = []
		for i in 11:
			var a = (i-5)*.298
			rings.append([sin(a)*scale[0],0,0,cos(a)*scale[1],cos(a)*scale[2]])
		shape(id,joint,material,origin,rings,angle)

	func limb(id,joint,mat,path,tip="",radius=.12):
		ops.append({"op":"tube","part":id,"path":path,"steps":4,"sides":12,"finish":mat})
		bind(id,joint,tip,radius)

	func leg(id,x,z,phase,deer,rear):
		var y = .96 if deer else .91
		var knee = -.15 if rear else .15
		var base = id+"Hip"
		var middle = id+"Knee"
		var foot = id+"Ankle"
		bone(base,[x,y,z],"Body")
		bone(middle,[x+knee,.49,z],base)
		bone(foot,[x,.096,z],middle)
		var fat = .065 if deer else .089
		limb(id+"Leg",base,"Flax" if deer else "Twill",
			[[x,y,z,fat*1.27],[x+knee*.5,.774,z,fat*1.1],[x+knee,.49,z,fat*.77],
			[x+knee*.54,.29,z,fat*.6],[x,.096,z,fat*(.45 if deer else .75)]],foot,.145)
		ellipse(id+"Shoe",foot,"Night",[x+.025,.067,z],[.074 if deer else .139,.074,.05 if deer else .082])
		r.ik.append({"tip":foot,"links":2,"iterations":28,"target":[x,.096,z],
			"pole":[x+(-1 if rear else 1),.47,z]})
		for k in 9:
			var theta = TAU*k/8+phase
			var stride = -.158*cos(theta)
			var lift = .142*maxf(0,sin(theta))
			key(foot,k*6,[x+stride,.096+lift,z],"target")
			# Start each solve on the desired side of the knee.
			key(foot,k*6,[0,0,-15*cos(theta)+(30 if rear else -30)*maxf(0,sin(theta))])

	func hiker():
		bone("Body",[0,.91,0])
		bone("Spine",[0,1.12,0],"Body")
		bone("Gaze",[.05,1.46,0],"Spine")
		shape("Parka","Body","Ochre",[0,0,0],[[.845,.009,0,.197,.26],[.889,.013,0,.196,.25],
			[.95,.014,0,.166,.223],[1.084,0,0,.132,.18],[1.24,-.018,0,.164,.219],
			[1.34,-.025,0,.148,.221],[1.401,-.035,0,.08,.134]],90,"Gaze")
		ellipse("Hips","Body","Twill",[.006,.867,0],[.143,.136,.214])
		ellipse("Scarf","Spine","Pine",[.043,1.393,0],[.15,.084,.173])
		ellipse("Head","Gaze","Wax",[.063,1.56,0],[.133,.163,.127],-6)
		ellipse("Nose","Gaze","Flax",[.194,1.553,0],[.039,.028,.027],-21)
		ellipse("Hair","Gaze","Walnut",[-.019,1.576,0],[.088,.135,.134])
		ellipse("Hat","Gaze","Twill",[.042,1.661,0],[.169,.106,.157])
		ellipse("Brim","Gaze","Twill",[.103,1.642,0],[.184,.026,.186],-5)
		ellipse("Pack","Spine","Pine",[-.207,1.165,0],[.124,.244,.191],8)
		ellipse("Roll","Spine","Bone",[-.221,1.391,0],[.084,.07,.224])
		for side in [1,-1]:
			var id = "Left" if side==1 else "Right"
			var phase = 0 if side==1 else PI
			leg(id,.0,side*.115,phase,false,false)
			ellipse(id+"Eye","Gaze","Night",[.174,1.585,side*.062],[.013,.018,.014])
			bone(id+"Arm",[.02,1.308,side*.211],"Spine")
			bone(id+"Elbow",[.01,1.023,side*.245],id+"Arm")
			bone(id+"Wrist",[.168,.836,side*.255],id+"Elbow")
			limb(id+"Sleeve",id+"Arm","Ochre",[[.02,1.325,side*.186,.094],
				[-.01,1.183,side*.232,.087],[.01,1.023,side*.245,.075],[.146,.85,side*.255,.052]],
				id+"Wrist",.088)
			ellipse(id+"Glove",id+"Wrist","Walnut",[.175,.829,side*.255],[.057,.072,.054],21)
			for k in 9:
				key(id+"Arm",k*6,[0,0,-18-27*cos(phase+TAU*k/8)])
				key(id+"Elbow",k*6,[0,0,10*cos(phase+TAU*k/8)])
		for k in 9:
			key("Spine",k*6,[0,8*sin(TAU*k/8),-5])
			key("Gaze",k*6,[0,-6*sin(TAU*k/8),3*cos(TAU*k/4)])

	func stag():
		bone("Body",[0,.96,0])
		bone("Neck",[.39,1.12,0],"Body")
		bone("Head",[.681,1.622,0],"Neck")
		shape("Coat","Body","Flax",[0,.99,0],[[-.68,.04,0,.092,.08],[-.59,.015,0,.21,.169],
			[-.41,0,0,.257,.197],[-.19,.01,0,.214,.173],[.1,0,0,.258,.204],[.33,.012,0,.278,.209],
			[.47,.068,0,.201,.135],[.55,.105,0,.103,.071]],0,"Neck")
		limb("Throat","Body","Flax",[[.323,1.031,0,.211],[.491,1.29,0,.155],
			[.592,1.489,0,.109],[.69,1.614,0,.1]],"Head",.135)
		ellipse("Face","Head","Flax",[.747,1.644,0],[.204,.144,.124],-19)
		ellipse("Muzzle","Head","Bone",[.89,1.574,0],[.14,.081,.082],-19)
		ellipse("Nose","Head","Night",[1.003,1.548,0],[.048,.05,.077],-19)
		ellipse("Tail","Body","Bone",[-.679,1.072,0],[.108,.066,.059],-32)
		for s in [-1,1]:
			var id="Near" if s==1 else "Far"
			leg(id+"Front",.352,s*.13,0 if s==1 else PI,true,false)
			leg(id+"Back",-.44,s*.13,PI if s==1 else 0,true,true)
			ellipse(id+"Ear","Head","Walnut",[.58,1.78,s*.12],[.147,.052,.065],-31)
			ellipse(id+"Eye","Head","Night",[.823,1.674,s*.108],[.024,.028,.016])
			ellipse(id+"Glint","Head","Bone",[.834,1.682,s*.121],[.007,.008,.006])
			limb(id+"Antler","Head","Walnut",[[.687,1.745,s*.052,.035],[.624,1.878,s*.155,.033],
				[.46,2.032,s*.22,.027],[.392,2.21,s*.243,.006]])
			limb(id+"Tine","Head","Walnut",[[.62,1.878,s*.155,.021],[.717,2.001,s*.18,.015],
				[.751,2.123,s*.181,.005]])
			limb(id+"Prong","Head","Walnut",[[.468,2.028,s*.22,.019],[.523,2.116,s*.237,.012],
				[.528,2.22,s*.254,.004]])
			for k in 5:
				ellipse(id+"Spot"+str(k),"Body","Bone",[-.416+.121*k,1.11+.018*sin(k*2),s*(.169-.018*sin(k*.74))],[.028,.018,.022])
		for k in 9:
			key("Neck",k*6,[0,0,-4+4*cos(TAU*k/4)])
			key("Head",k*6,[0,6*sin(TAU*k/8),3*cos(TAU*k/4)])

	func build(label):
		var result = K.plan(K.empty(),ops)
		if result.has("error"):
			push_error(str(result))
			return
		var meshes = Builder.split(result.doc)
		var error = Builder.normalize(r,meshes)
		if error:
			push_error(error)
			return
		var take = Builder.build(meshes,r,true)
		take.name = label
		take.playing = false
		return {"take":take,"doc":result.doc}


func generate(_fast):
	for biped in [true,false]:
		var f = Figure.new()
		if biped:
			f.hiker()
		else:
			f.stag()
		var result = f.build("Walker" if biped else "Stag")
		if result == null:
			continue
		var take = result.take
		take.position = Vector3(-1.22,0,.023) if biped else Vector3(.69,0,-.07)
		actors.append(take)
		add_child(take)
	var floor_mesh = G.new()
	floor_mesh.box(Vector3(0,-.098,0),Vector3(24,.18,12),Color("304350"))
	for i in range(-10,11):
		floor_mesh.box(Vector3(.5*i,-.005,0),Vector3(.003,.004,3),Color("95664b"))
	for z in [-1.52,1.52]:
		floor_mesh.box(Vector3(0,-.005,z),Vector3(24,.005,.015),Color("ce9359"))
	floor_mesh.mount(self,G.standard(.68,.24),"Stage")


func advance(t,camera,offset,after):
	camera.position = Vector3(1.74+.68*sin(t*.71),1.558,4.2)+offset
	camera.look_at(Vector3(.092,1.081,0)+offset)
	for actor in actors:
		actor.seek_frame(fposmod(t*24,48))
