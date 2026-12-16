@tool
extends RefCounted
## Cut closed Forge solids with a 2.5D Voronoi diagram. Each region is a
## prism, NOT a flat replacement of the mesh. Keep source UVs and finishes.
## A cap is swept from pairs of depth crossings along a cut. A ray through
## the front and back of a curved hollow object may give multiple intervals.
var bounds: AABB
var source = []
var finishes = []
var epsilon = 0.00001


static func xy(p):
	return Vector2(p.x,p.y)


func _init(mesh):
	bounds = mesh.get_aabb()
	epsilon = maxf(0.000001, minf(bounds.size.x,bounds.size.y)*0.000001)
	for id in mesh.get_surface_count():
		finishes.append(mesh.surface_get_material(id))
		var a = mesh.surface_get_arrays(id)
		var vertices = a[Mesh.ARRAY_VERTEX]
		var uv = a[Mesh.ARRAY_TEX_UV]
		var normals = a[Mesh.ARRAY_NORMAL]
		var indices = a[Mesh.ARRAY_INDEX]
		for i in range(0,indices.size(),3):
			var polygon = []
			for j in [i,i+2,i+1]:
				var k = indices[j]
				polygon.append([vertices[k],uv[k],normals[k]])
			var rect = Rect2(xy(polygon[0][0]),Vector2.ZERO)
			for j in [1,2]:
				rect = rect.expand(xy(polygon[j][0]))
			source.append([id,polygon,rect.grow(epsilon)])


func ray(origin, direction):
	var best = null
	var distance = INF
	for triangle in source:
		var t = triangle[1]
		var p = Geometry3D.ray_intersects_triangle(origin,direction,t[0][0],t[1][0],t[2][0])
		if p != null and origin.distance_squared_to(p)<distance:
			distance = origin.distance_squared_to(p)
			best = p
	return best


func surface(hit):
	var p = bounds.position + bounds.size*Vector3(hit.u,hit.v,1)
	return ray(p+Vector3.BACK,Vector3.FORWARD)


static func trim(poly, base, tangent):
	var next = []
	var a = poly[-1]
	var da = tangent.cross(xy(a[0])-base)
	for b in poly:
		var db = tangent.cross(xy(b[0])-base)
		if (da<0) != (db<0):
			var t = clampf(da/(da-db),0,1)
			next.append([a[0].lerp(b[0],t),a[1].lerp(b[1],t),a[2].lerp(b[2],t).normalized()])
		if db >= 0:
			next.append(b)
		a=b
		da=db
	return next


static func depth(edge,u):
	return lerpf(edge.z,edge.w,clampf(inverse_lerp(edge.x,edge.y,u),0,1))


func cap(pieces,lines,base,tangent):
	if lines.is_empty():
		return false
	var stops = []
	for line in lines:
		stops.append(line.x)
		stops.append(line.y)
	stops.sort()
	var outward = Vector3(tangent.y,-tangent.x,0)
	var material = false
	for i in range(1,stops.size()):
		var low = stops[i-1]
		var high = stops[i]
		if high-low <= epsilon:
			continue
		var m = (high+low)*0.5
		var crossings = []
		for edge in lines:
			if edge.x<m and edge.y>m:
				crossings.append(edge)
		crossings.sort_custom(func(a,b):return depth(a,m)<depth(b,m))
		for pair in range(0,crossings.size()-1,2):
			var front = crossings[pair]
			var back = crossings[pair+1]
			if depth(back,m)-depth(front,m)<epsilon:
				continue
			material = true
			var quad=[]
			for uv in [Vector2(low,depth(front,low)),Vector2(high,depth(front,high)),
					Vector2(high,depth(back,high)),Vector2(low,depth(back,low))]:
				var p = base+tangent*uv.x
				quad.append([Vector3(p.x,p.y,uv.y),uv,outward])
			pieces.append([-1,quad])
	return material


func split(cell):
	var rim = cell.poly
	var clips = []
	var rect = Rect2(rim[0],Vector2.ZERO)
	for i in rim.size():
		var a = rim[i-1]
		var b = rim[i]
		rect = rect.expand(b)
		if a.distance_to(b)>epsilon:
			clips.append([a,a.direction_to(b),[],b])
	var pieces = []
	var extent = null
	for triangle in source:
		if not rect.intersects(triangle[2],true):
			continue
		var poly = triangle[1]
		for half in clips:
			poly = trim(poly,half[0],half[1])
			if poly.size()<3:
				break
		if poly.size()<3:
			continue
		pieces.append([triangle[0],poly])
		for i in poly.size():
			var a = poly[i-1][0]
			var b = poly[i][0]
			extent = AABB(a,Vector3.ZERO) if extent==null else extent.expand(a)
			for h in clips:
				var p = xy(a)-h[0]
				var q = xy(b)-h[0]
				if absf(h[1].cross(p))>epsilon or absf(h[1].cross(q))>epsilon:
					continue
				var u = p.dot(h[1])
				var v = q.dot(h[1])
				if absf(u-v)>epsilon:
					h[2].append(Vector4(u,v,a.z,b.z) if u<v else Vector4(v,u,b.z,a.z))
	if extent == null or pieces.is_empty():
		return false
	cell.seams = []
	for h in clips:
		if cap(pieces,h[2],h[0],h[1]):
			cell.seams.append((h[0]+h[3])*0.5)
	cell.pieces = pieces
	cell.origin = extent.get_center()
	cell.bounds = extent
	return true


func bake(cell,inner,deform):
	var mesh = ArrayMesh.new()
	var groups = {}
	for piece in cell.pieces:
		var mat = piece[0]
		var poly = piece[1]
		var vertices = poly.map(func(v):return deform.call(v[0])-cell.origin)
		for i in range(2,poly.size()):
			var n = (vertices[i-1]-vertices[0]).cross(vertices[i]-vertices[0])
			if n.length_squared()<1e-16:
				continue
			var n0 = (poly[i-1][0]-poly[0][0]).cross(poly[i][0]-poly[0][0]).normalized()
			var change = Quaternion(n0,n.normalized()) if n0.length_squared()>0.99 else Quaternion.IDENTITY
			if not groups.has(mat):
				var s = SurfaceTool.new()
				s.begin(Mesh.PRIMITIVE_TRIANGLES)
				s.set_material(inner if mat<0 else finishes[mat])
				groups[mat]=s
			var builder = groups[mat]
			for j in [0,i,i-1]:
				builder.set_normal((change*poly[j][2]).normalized())
				builder.set_uv(poly[j][1])
				builder.add_vertex(vertices[j])
	for id in groups:
		groups[id].generate_tangents()
		groups[id].commit(mesh)
	return mesh

