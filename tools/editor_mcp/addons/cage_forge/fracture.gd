@tool
extends RefCounted
## Model-local fracture of an XY panel. Each take derives cells from the first
## contact, not a clip. Broken bonds are monotonic within a recorded pass.
const EPS = 0.00001
var config
var box
var sites = []
var cells = []
var edges = []
var container
var original
var split_at = -1
var grain = 1.0
var hits = []
var fps
var mat
var core
var rng = RandomNumberGenerator.new()


func _init(parent, recipe):
	config = recipe.panel
	fps = recipe.fps
	original = parent.get_node("Rig/"+config.part)
	box = original.mesh.get_aabb()
	mat = original.mesh.surface_get_material(0)
	core = StandardMaterial3D.new()
	core.roughness = 0.86
	core.albedo_color = {"glass": Color("a9c1cb"),"wood":Color("c18c54"),"clay":Color("99543d"),"rubber":Color("202024")}[config.material]
	grain = 2.8 if config.material == "wood" else 1.0
	container = Node3D.new()
	parent.add_child(container)
	container.name = "PanelResponse"


func point(contact):
	return Vector2(box.position.x + box.size.x*contact.u,box.position.y + box.size.y*contact.v)


func clip(poly, midpoint, normal):
	var next = PackedVector2Array()
	for i in poly.size():
		var a = poly[i-1]
		var b = poly[i]
		var da = (a-midpoint).dot(normal)
		var db = (b-midpoint).dot(normal)
		if (da <= 0) != (db <= 0):
			next.append(a.lerp(b,clampf(da/(da-db),0,1)))
		if db <= 0:
			next.append(b)
	return next


func generate(hit):
	rng.seed = int(config.seed)
	var lo = Vector2(box.position.x,box.position.y)
	var hi = Vector2(box.end.x,box.end.y)
	var outer = PackedVector2Array([lo,Vector2(hi.x,lo.y),hi,Vector2(lo.x,hi.y)])
	sites.clear()
	sites.append(point(hit).clamp(lo+(hi-lo)*0.001,hi-(hi-lo)*0.001))
	var w = minf(box.size.x,box.size.y)
	for i in range(1,int(config.count)):
		var p = lo+(hi-lo)*Vector2(rng.randf(),rng.randf())
		if i % 3 == 0:
			var local = Vector2.from_angle(i*2.39996323)*rng.randf_range(0.06,0.28)*w
			if (sites[0]+local).clamp(lo,hi).is_equal_approx(sites[0]+local):
				p = sites[0]+local
		if not sites.any(func(q): return q.distance_squared_to(p)<w*w*0.000001):
			sites.append(p)
	cells.clear()
	edges.clear()
	var grain_axis = Vector2(1.0/(grain*grain),1)
	for i in sites.size():
		var poly = outer.duplicate()
		for j in sites.size():
			if i != j:
				poly = clip(poly,(sites[i]+sites[j])*0.5,(sites[j]-sites[i])*grain_axis)
		var c = Vector2.ZERO
		var anchor = false
		for p in poly:
			c += p
			if config.support == "bottom":
				anchor = anchor or abs(p.y-lo.y) < EPS
			elif config.support == "sides":
				anchor = anchor or abs(p.x-lo.x) < EPS or abs(p.x-hi.x) < EPS
			elif config.support == "top":
				anchor = anchor or abs(p.y-hi.y) < EPS
		c /= max(1,poly.size())
		cells.append({"poly":poly,"anchor":anchor,"c":c,"links":[],"detach":-1.0,"spin":rng.randf_range(-6,6),"noise":rng.randf_range(0.82,1.22)})
	# A shared edge needs two coincident vertices, not merely a corner.
	for i in cells.size():
		for j in i:
			var count = 0
			for p in cells[i].poly:
				for q in cells[j].poly:
					if p.distance_squared_to(q) < w*w*0.00000001:
						count += 1
						break
			if count >= 2:
				var k = edges.size()
				edges.append({"a":i,"b":j,"middle":(cells[i].c+cells[j].c)*0.5,"strength":rng.randf_range(0.8,1.2)})
				cells[i].links.append(k)
				cells[j].links.append(k)
	while container.get_child_count() < cells.size():
		container.add_child(MeshInstance3D.new())
	for i in container.get_child_count():
		container.get_child(i).visible = i < cells.size()
		if i < cells.size():
			cells[i].node = container.get_child(i)


func falloff(p, hit):
	var radius = maxf(0.001,config.radius*minf(box.size.x,box.size.y))
	return hit.force*exp(-p.distance_squared_to(point(hit))/(radius*radius))


func break_bonds(hit):
	var solid = {"glass":0.4,"wood":0.78,"clay":0.63,"rubber":INF}[config.material]
	for edge in edges:
		var stress = maxf(falloff(edge.middle,hit),maxf(falloff(cells[edge.a].c,hit), falloff(cells[edge.b].c,hit)))
		edge.strength -= stress/(solid*config.toughness)
	var connected = {}
	var queue = []
	for i in cells.size():
		if cells[i].anchor and cells[i].detach < 0:
			# Retain fixed support unless enough energy reaches the anchor.
			if falloff(cells[i].c,hit) < solid*config.toughness*1.35:
				queue.append(i)
				connected[i] = true
	while queue:
		var id = queue.pop_back()
		for k in cells[id].links:
			var edge = edges[k]
			if edge.strength <= 0:
				continue
			var other = edge.a if id == edge.b else edge.b
			if cells[other].detach < 0 and not connected.has(other):
				queue.append(other)
				connected[other] = true
	for i in cells.size():
		var cell = cells[i]
		if connected.has(i) or cell.detach >= 0:
			continue
		cell.detach = float(hit.frame)/fps
		var radial = point(hit).direction_to(cell.c)
		var speed = 0.5 + falloff(cell.c,hit)*cell.noise
		cell.velocity = Vector3(radial.x*1.3,1.0+radial.y*1.55,-1.7*cell.noise)*speed


func corner(p, z, center, events):
	var depth = 0.0
	for hit in events:
		depth += falloff(p,hit)
	var amount = clampf(depth*config.dent,0,0.5)*minf(box.size.x,box.size.y)
	return Vector3(p.x-center.x,p.y-center.y,z-amount)


static func tri(st, a,b,c):
	var normal = (b-a).cross(c-a)
	if normal.length_squared()<1e-16:
		return
	st.set_normal(normal.normalized())
	for v in [a,c,b]:
		st.set_uv(Vector2(v.x,v.y))
		st.add_vertex(v)


func geometry(cell, events):
	var mesh = ArrayMesh.new()
	var poly = cell.poly
	var depth = box.size.z*0.5
	for cap in [true,false]:
		var surface = SurfaceTool.new()
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_material(mat if cap else core)
		var front = corner(cell.c,depth,cell.c,events)
		var back = corner(cell.c,-depth,cell.c,events)
		for j in poly.size():
			var a = corner(poly[j-1],depth,cell.c,events)
			var b = corner(poly[j],depth,cell.c,events)
			var c = b-Vector3.BACK*box.size.z
			var d = a-Vector3.BACK*box.size.z
			if cap:
				tri(surface,front,a,b)
				tri(surface,back,c,d)
			else:
				tri(surface,a,d,c)
				tri(surface,a,c,b)
		surface.commit(mesh)
	cell.node.mesh = mesh


func sample(frame, events):
	var active = events.filter(func(h):return h.frame <= frame)
	original.visible = active.is_empty()
	container.visible = not original.visible
	if not active:
		return
	if active != hits:
		hits = active.duplicate(true)
		generate(hits[0])
		for hit in hits:
			break_bonds(hit)
		for cell in cells:
			geometry(cell,hits.filter(func(h):return cell.detach < 0 or h.frame <= cell.detach*fps+0.001))
	var seconds = float(frame)/fps
	for cell in cells:
		var p = Vector3(cell.c.x,cell.c.y,box.get_center().z)
		var rot = Vector3.ZERO
		if cell.detach >= 0:
			var t = seconds-cell.detach
			var v = cell.velocity
			var g = config.gravity
			var floor_y = minf(config.floor_y,p.y)+box.size.z*0.5
			var land = (v.y+sqrt(v.y*v.y+2*g*maxf(0,p.y-floor_y)))/g
			var bounce = maxf(0,(g*land-v.y)*config.rebound)
			var airborne = minf(t,land+2*bounce/g)
			p += Vector3(v.x,0,v.z)*(minf(t,land)+maxf(0.0,airborne-land)*0.25)
			if t < land:
				p.y += v.y*t-g*t*t*0.5
			else:
				var flight = airborne-land
				p.y = floor_y+maxf(0.0,bounce*flight-g*flight*flight*0.5)
			rot = Vector3(cell.spin,cell.noise,cell.spin*0.7)*airborne
			rot.x = lerp_angle(rot.x,PI*0.5,smoothstep(land,land+0.25,t))
			rot.z = lerp_angle(rot.z,0,smoothstep(land,land+0.25,t))
		else:
			for h in hits:
				var age = seconds - float(h.frame)/fps
				p.z -= falloff(cell.c,h)*config.flex*exp(-age*5)*sin(age*22)
		cell.node.position = p
		cell.node.rotation = rot


func detached_count():
	return cells.filter(func(cell):return cell.detach>=0).size() if container.visible else 0

