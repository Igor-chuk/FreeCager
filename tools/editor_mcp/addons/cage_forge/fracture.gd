@tool
extends RefCounted
## Model-local shell or volume fracture. Each take derives cells from the first
## contact, not a clip. Broken bonds are monotonic within a recorded pass.
const EPS = 0.00001
var config
var box
var sites = []
var cells = []
var edges = []
var container
var original
var prepared = []
var grain = 1.0
var hits = []
var fps
const Section = preload("shell_cut.gd")
const Volume = preload("volume_cut.gd")
const Debris = preload("debris.gd")
const Flex = preload("flex_mesh.gd")
var solver
var volumetric=false
var contact_points={}
var contacts_enabled=false
var cutter
var core
var rng = RandomNumberGenerator.new()


func _init(parent, recipe):
	config = recipe.panel
	volumetric=config.get("cut","shell")=="volume"
	contacts_enabled=config.get("collision","floor")=="debris"
	fps = recipe.fps
	original = parent.get_node("Rig/"+config.part)
	box = original.mesh.get_aabb()
	cutter = Section.new(original.mesh)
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


func generate_volume(hit):
	var split=Volume.new(cutter,int(config.seed))
	var focus=contact_points[Vector2(hit.u,hit.v)]
	cells=split.split(cutter,focus,int(config.count),grain)
	edges.clear()
	for cell in cells:
		var ext=cell.bounds
		cell.c=Section.xy(cell.origin)
		cell.anchor=false
		cell.links=[]
		cell.detach=-1.
		cell.spin=rng.randf_range(-6.,6.)
		cell.noise=rng.randf_range(.82,1.22)
		match config.support:
			"bottom":cell.anchor=ext.position.y-box.position.y<EPS
			"top":cell.anchor=box.end.y-ext.end.y<EPS
			"sides":cell.anchor=ext.position.x-box.position.x<EPS or box.end.x-ext.end.x<EPS
	for pair in split.neighbours(cells):
		var a=cells[pair.x]
		var b=cells[pair.y]
		a.links.append(edges.size())
		b.links.append(edges.size())
		edges.append({"a":pair.x,"b":pair.y,"middle":(a.origin+b.origin)*.5,"strength":rng.randf_range(.8,1.2)})


func generate(hit):
	rng.seed=int(config.seed)
	if volumetric:
		generate_volume(hit)
	else:
		generate_shell(hit)
	while container.get_child_count()<cells.size():
		container.add_child(MeshInstance3D.new())
	for i in container.get_child_count():
		var node=container.get_child(i)
		node.visible=i<cells.size()
		if node.visible:
			cells[i].node=node
			node.transform=Transform3D(Basis.IDENTITY,cells[i].origin)


func generate_shell(hit):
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
		c /= max(1,poly.size())
		var cell = {"poly":poly,"anchor":anchor,"c":c,"links":[],"detach":-1.0,"spin":rng.randf_range(-6,6),"noise":rng.randf_range(0.82,1.22)}
		if cutter.split(cell):
			cell.c = Section.xy(cell.origin)
			var ext = cell.bounds
			match config.support:
				"bottom":cell.anchor = ext.position.y-lo.y < EPS
				"top":cell.anchor = hi.y-ext.end.y < EPS
				"sides":cell.anchor = ext.position.x-lo.x < EPS or hi.x-ext.end.x < EPS
			cells.append(cell)
	# A shared boundary must also carry real cut material, not empty air.
	for i in cells.size():
		for j in i:
			var common = false
			for p in cells[i].seams:
				for q in cells[j].seams:
					if p.distance_squared_to(q) < w*w*0.00000001:
						common = true
						break
			if common:
				var k = edges.size()
				edges.append({"a":i,"b":j,"middle":(cells[i].c+cells[j].c)*0.5,"strength":rng.randf_range(0.8,1.2)})
				cells[i].links.append(k)
				cells[j].links.append(k)


func stress_position(cell):
	return cell.origin if volumetric else cell.c


func falloff(p, hit):
	var radius = maxf(0.001,config.radius*minf(box.size.x,box.size.y))
	var center=contact_points[Vector2(hit.u,hit.v)] if p is Vector3 else point(hit)
	return hit.force*exp(-p.distance_squared_to(center)/(radius*radius))


func break_bonds(hit):
	var solid = {"glass":0.4,"wood":0.78,"clay":0.63,"rubber":INF}[config.material]
	for edge in edges:
		var stress = maxf(falloff(edge.middle,hit),maxf(falloff(stress_position(cells[edge.a]),hit), falloff(stress_position(cells[edge.b]),hit)))
		edge.strength -= stress/(solid*config.toughness)
	var connected = {}
	var queue = []
	for i in cells.size():
		if cells[i].anchor and cells[i].detach < 0:
			# Retain fixed support unless enough energy reaches the anchor.
			if falloff(stress_position(cells[i]),hit) < solid*config.toughness*1.35:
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
		var speed = 0.5 + falloff(stress_position(cell),hit)*cell.noise
		cell.velocity = Vector3(radial.x*1.3,1.0+radial.y*1.55,-1.7*cell.noise)*speed
		if volumetric:
			var at=contact_points[Vector2(hit.u,hit.v)]
			var normal=at.direction_to(cell.origin)
			cell.velocity=(normal*1.23+Vector3(.0,.617,-.49*cell.noise))*speed


func geometry(cell, events):
	var dent = func(p):
		var depth = 0.0
		for hit in events:
			depth += falloff(Section.xy(p),hit)
		p.z -= clampf(depth*config.dent,0,0.5)*minf(box.size.x,box.size.y)
		return p
	var mesh=cutter.bake(cell,core,dent)
	cell.node.mesh = Flex.attach(mesh,cell,events,box,config) if volumetric else mesh


## Optional staging: reserve at most two recorded responses before a shot
## starts. A changed input is always recomputed, not forced into this cache.
func prepare(events):
	prepared.clear()
	for i in mini(events.size(),2):
		sample(events[i].frame,events)
		var stage = []
		for cell in cells:
			stage.append({"origin":cell.origin,"detach":cell.detach,"velocity":cell.get("velocity",Vector3.ZERO),
				"spin":cell.spin,"noise":cell.noise,"c":cell.c,"bounds":cell.bounds,"mesh":cell.node.mesh})
		prepared.append({"events":hits.duplicate(true),"stage":stage})
	sample(0,events)


func restore():
	for item in prepared:
		if hits!=item.events:
			continue
		cells.clear()
		edges.clear()
		for i in container.get_child_count():
			var node = container.get_child(i)
			node.visible = i<item.stage.size()
			if node.visible:
				var cell = item.stage[i].duplicate()
				cell.node = node
				node.mesh = cell.mesh
				cells.append(cell)
		return true
	return false


func resolve():
	solver=null
	contact_points.clear()
	for h in hits:
		contact_points[Vector2(h.u,h.v)]=cutter.surface(h)
	if restore():
		return
	generate(hits[0])
	for hit in hits:
		break_bonds(hit)
	for cell in cells:
		geometry(cell,hits.filter(func(h):return cell.detach < 0 or h.frame <= cell.detach*fps+0.001))


func sample(frame, events):
	var active = events.filter(func(h):return h.frame <= frame)
	original.visible = active.is_empty()
	container.visible = not original.visible
	if not active:
		return
	if active != hits:
		hits = active.duplicate(true)
		resolve()
	var seconds = float(frame)/fps
	if contacts_enabled:
		if not solver or seconds<solver.time:
			solver=Debris.new(cells,config)
		solver.sample(seconds)
	for cell in cells:
		if volumetric:
			Flex.animate(cell.node,hits,seconds,fps)
		if cell.detach>=0. and contacts_enabled:
			continue
		var p = cell.origin
		var rot = Vector3.ZERO
		if cell.detach >= 0:
			var t = seconds-cell.detach
			var v = cell.velocity
			var g = config.gravity
			var floor_y = minf(config.floor_y,p.y)+cell.bounds.size.z*0.5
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
		elif not volumetric:
			for h in hits:
				var age = seconds - float(h.frame)/fps
				p.z -= falloff(cell.c,h)*config.flex*exp(-age*5)*sin(age*22)
		cell.node.position = p
		cell.node.rotation = rot

## Project a world-space ray onto the actual visible panel at this frame.
## Records stay in the original XY of the panel so moving/scaled instances,
## dents and new cut edges do not change the replay format. Loose fragments
## occlude the remaining skin, but aren't valid targets for a new bond break.
func pick_uv(origin: Vector3, direction: Vector3) -> Variant:
	if not origin.is_finite() or not direction.is_finite() or direction.is_zero_approx():
		return null
	var axis = direction.normalized()
	if original.is_visible_in_tree():
		var hit = ray_mesh(original, origin, axis)
		return local_to_uv(hit.local) if not hit.is_empty() else null
	if not container.is_visible_in_tree():
		return null
	var best = {}
	for cell in cells:
		var candidate = ray_mesh(cell.node, origin, axis)
		if candidate.is_empty() or (not best.is_empty() and candidate.distance >= best.distance):
			continue
		best = candidate
		best["detached"] = cell.detach >= 0
		# The mesh was centred on cell.origin. Dents alter Z only; the
		# retained surface and cut edges still share the authored XY.
		best["panel_local"] = candidate.local + cell.origin
	if best.is_empty() or best.detached:
		return null
	return local_to_uv(best.panel_local)


func local_to_uv(point_: Vector3) -> Vector2:
	return Section.xy((point_ - box.position) / box.size).clamp(Vector2.ZERO, Vector2.ONE)


static func ray_mesh(node: MeshInstance3D, origin: Vector3, direction: Vector3) -> Dictionary:
	if not node.is_visible_in_tree() or not node.mesh:
		return {}
	var to_world = node.global_transform
	if absf(to_world.basis.determinant()) < 1e-12:
		return {}
	var inverse = to_world.affine_inverse()
	var start = inverse * origin
	var axis = (inverse.basis * direction).normalized()
	var bounds = node.mesh.get_aabb().grow(EPS)
	if not bounds.has_point(start) and bounds.intersects_ray(start, axis) == null:
		return {}
	var faces = node.mesh.get_faces()
	if node.get_blend_shape_count():
		# Flex uses non-indexed triangle surfaces. Mirror the current
		# relative vertex displacements when picking a moving skin.
		var first=0
		for surface in node.mesh.get_surface_count():
			var shapes=node.mesh.surface_get_blend_shape_arrays(surface)
			for i in shapes.size():
				var weight=node.get_blend_shape_value(i)
				if absf(weight)<.000001:continue
				var offsets=shapes[i][Mesh.ARRAY_VERTEX]
				for k in offsets.size():
					faces[first+k]+=offsets[k]*weight
			first+=node.mesh.surface_get_array_len(surface)
	var result = {}
	var nearest = INF
	for i in range(0, faces.size(), 3):
		var hit = Geometry3D.ray_intersects_triangle(start, axis, faces[i], faces[i+1], faces[i+2])
		if hit == null:
			continue
		var distance = origin.distance_squared_to(to_world * hit)
		if distance < nearest:
			nearest = distance
			result = {"local":hit,"distance":distance}
	return result


func detached_count():
	return cells.filter(func(cell):return cell.detach>=0).size() if container.visible else 0
