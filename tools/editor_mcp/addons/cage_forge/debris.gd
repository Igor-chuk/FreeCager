@tool
extends RefCounted
## Deterministic local solver for a single detached set. Broad phase: sweep
## along X. Narrow phase: volume-equivalent proxy spheres with a size cap.
## Rest on the lowest transformed base-mesh vertex, not the initial pivot.
## Kept separate from PhysicsServer so Movie Maker and backwards seeks match.
const DT=1./72.
const SLEEP_TICKS=37
# Editorial takes can be 36,000 s long. Bound each disturbance; after 15 s
# settle still moving bodies on the floor, then jump to the next release.
const TAIL_SECONDS=15.
var collisions=0
var steps=0
var bodies=[]
var order=[]
var time=0.
var start_time=0.
var clock_tick=0
var last_release=0.
var bounce
var gravity
var floor_y


class Piece:
	var cell
	var center:Vector3
	var previous:Vector3
	var velocity:Vector3
	var spin:Vector3
	var basis:Basis
	var old_basis:Basis
	var radius:float
	var inverse_mass:float
	var extent:float
	var index:int
	var active=false
	var quiet=0
	var points=PackedVector3Array()

	func _init(fragment,i):
		index=i
		cell=fragment
		center=fragment.origin
		cell.node.transform=Transform3D(Basis.IDENTITY,center)
		previous=center
		velocity=fragment.velocity
		spin=Vector3(fragment.spin,fragment.noise,fragment.spin*.7)
		basis=Basis.IDENTITY
		old_basis=basis
		var faces=cell.node.mesh.get_faces()
		var volume=0.
		var unique={}
		extent=.0
		for j in range(0,faces.size(),3):
			volume+=faces[j].dot(faces[j+2].cross(faces[j+1]))
			for k in 3:
				var p=faces[j+k]
				if not unique.has(p):
					unique[p]=true
					points.append(p)
					extent=maxf(extent,p.length())
		volume=maxf(.000000001,absf(volume)/6.)
		radius=minf(pow(volume*.2387324146,1./3.)*.84,extent*.72)
		inverse_mass=1./volume

	func support_y():
		var axis=basis.transposed().y
		var bottom=INF
		for p in points:
			bottom=minf(bottom,axis.dot(p))
		return center.y+bottom


func _init(cells,config):
	bounce=config.rebound
	gravity=config.gravity
	floor_y=config.floor_y
	start_time=INF
	for i in cells.size():
		if cells[i].detach>=0:
			var body=Piece.new(cells[i],i)
			bodies.append(body)
			start_time=minf(start_time,body.cell.detach)
	if not bodies:start_time=0.
	time=start_time


func pair(a:Piece,b:Piece):
	var gap=b.center-a.center
	var sum=a.radius+b.radius
	var d2=gap.length_squared()
	if d2>=sum*sum:return
	var distance=sqrt(d2)
	var axis=gap/distance if distance>.0000001 else Vector3.RIGHT
	var ratio=a.inverse_mass/(a.inverse_mass+b.inverse_mass)
	var correction=axis*maxf(0.,sum-distance-.00013)
	a.center-=correction*ratio
	b.center+=correction*(1.-ratio)
	var relative=b.velocity-a.velocity
	var normal=relative.dot(axis)
	if normal>=0:return
	var tangent=relative-axis*normal
	var impulse=-axis*normal*(1.+bounce)-tangent.limit_length(-normal*.27)
	a.velocity-=impulse*ratio
	b.velocity+=impulse*(1.-ratio)
	if normal<-.015:
		collisions+=1
		a.quiet=0
		b.quiet=0
		var drag=axis.cross(tangent)*.27
		a.spin+=drag*ratio/maxf(.05,a.radius)
		b.spin+=drag*(1.-ratio)/maxf(.05,b.radius)


func step(seconds):
	order.clear()
	steps+=1
	for body in bodies:
		if body.cell.detach>=seconds:continue
		body.active=true
		last_release=maxf(last_release,body.cell.detach)
		var dt=minf(DT,seconds-body.cell.detach)
		body.previous=body.center
		body.old_basis=body.basis
		order.append(body)
		if body.quiet>=SLEEP_TICKS:continue
		body.velocity.y-=gravity*dt
		body.center+=body.velocity*dt
		if body.spin.length_squared()>.00001:
			body.basis=(Basis(body.spin.normalized(),body.spin.length()*dt)*body.basis).orthonormalized()
	order.sort_custom(func(a,b):
		var left=a.center.x-a.radius
		var right=b.center.x-b.radius
		return left<right or (left==right and a.index<b.index))
	for i in order.size():
		var a=order[i]
		var bound=a.center.x+a.radius
		for j in range(i+1,order.size()):
			var b=order[j]
			if b.center.x-b.radius>bound:break
			if a.quiet<SLEEP_TICKS or b.quiet<SLEEP_TICKS:pair(a,b)
	for body in order:
		if seconds-last_release>TAIL_SECONDS:
			body.center.y+=floor_y-body.support_y()
			body.velocity=Vector3.ZERO
			body.spin=Vector3.ZERO
			body.quiet=SLEEP_TICKS
			continue
		if body.center.y-body.extent>floor_y:continue
		var y=body.support_y()
		if y>floor_y:continue
		body.center.y+=floor_y-y
		if body.velocity.y<0.:
			body.velocity.y=-body.velocity.y*bounce if body.velocity.y<-.32 else 0.
		body.velocity*=Vector3(.87,1.,.87)
		body.spin*=.84
		if body.velocity.length_squared()<.001 and body.spin.length_squared()<.01:
			body.quiet+=1
			if body.quiet>=SLEEP_TICKS:
				body.velocity=Vector3.ZERO
				body.spin=Vector3.ZERO


func sample(seconds):
	# A fresh solver is installed by the caller when seeking backwards.
	# Skip the intervals between contacts when everything is asleep.
	var target=ceili(maxf(0.,seconds-start_time)/DT)
	while clock_tick<target:
		var next=INF
		for body in bodies:
			if not body.active:
				next=minf(next,body.cell.detach)
			elif body.quiet<SLEEP_TICKS:
				next=0.
				break
		if next==INF:
			clock_tick=target
			break
		if next>start_time+clock_tick*DT:
			clock_tick=mini(target,floori((next-start_time)/DT))
			if clock_tick==target:break
		clock_tick+=1
		step(start_time+clock_tick*DT)
	time=seconds
	for body in bodies:
		if not body.active or seconds<body.cell.detach:continue
		var tick_end=start_time+clock_tick*DT
		var a=clampf(1.-(tick_end-seconds)/maxf(.0000001,minf(DT,tick_end-body.cell.detach)),0.,1.)
		var p=body.previous.lerp(body.center,a)
		var rot=body.old_basis.slerp(body.basis,a)
		body.cell.node.transform=Transform3D(rot,p)
