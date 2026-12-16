@tool
extends RefCounted
## Pure local-space finishing tools. Geometry edits produce regular Forge
## polygons, not special renderer-only geometry. Flat is always the default.
const SHADING = {"angle": 0.0, "weighted": false, "split_material": false, "uv_scale": 1.0}


static func valid_shading(s):
	if not s is Dictionary or s.size() != SHADING.size():
		return false
	for k in SHADING:
		if not s.has(k):
			return false
		if SHADING[k] is bool:
			if not s[k] is bool:
				return false
		elif not (s[k] is int or s[k] is float) or not is_finite(s[k]):
			return false
	return s.angle >= 0 and s.angle <= 89 and s.uv_scale >= 0.01 and s.uv_scale <= 100


static func shade(p, a):
	var s = p.get("shading", SHADING).duplicate()
	for k in SHADING:
		s[k] = a.get(k, s[k])
	if not valid_shading(s):
		return "Choose crease angle in 0–89°, UV tiles in 0.01–100 per unit and boolean weights/seams."
	if s == SHADING:
		p.erase("shading")
	else:
		p["shading"] = s
	return ""


static func find_root(parents, a):
	while parents[a] != a:
		parents[a] = parents[parents[a]]
		a = parents[a]
	return a


static func join(parents, a, b):
	parents[find_root(parents, a)] = find_root(parents, b)


static func corner_normals(p, normals):
	# A face corner belongs to a single fan around its vertex. Only union
	# fans across a shared edge that passes the crease and material tests.
	# Coincident positions on disconnected shells must never be smoothed.
	var s = p.get("shading", SHADING)
	if s.angle == 0:
		return []
	var cutoff = cos(deg_to_rad(s.angle))
	var edges = {}
	var parents = []
	var values = []
	for i in p.f.size():
		var f = p.f[i]
		var first = parents.size()
		var weight = 1.0
		if s.weighted:
			var area = Vector3.ZERO
			for j in range(1, f.size() - 1):
				area += (p.v[f[j]] - p.v[f[0]]).cross(p.v[f[j + 1]] - p.v[f[0]])
			weight = sqrt(area.length())
		for j in f.size():
			var a = f[j]
			var b = f[(j + 1) % f.size()]
			var v = p.v[a]
			var corner = (p.v[f[j - 1]] - v).angle_to(p.v[b] - v)
			values.append(normals[i] * (weight * corner))
			parents.append(first + j)
		for j in f.size():
			var a = f[j]
			var b = f[(j + 1) % f.size()]
			var neighbor = edges.get(Vector2i(b, a))
			var next = first + (j + 1) % f.size()
			if neighbor == null:
				edges[Vector2i(a, b)] = Vector3i(i, first + j, next)
			elif (
				normals[i].dot(normals[neighbor.x]) >= cutoff
				and (not s.split_material or p.m[i] == p.m[neighbor.x])
			):
				join(parents, first + j, neighbor.z)
				join(parents, next, neighbor.y)
	var sums = {}
	for i in values.size():
		var id = find_root(parents, i)
		sums[id] = sums.get(id, Vector3.ZERO) + values[i]
	for i in sums:
		sums[i] = sums[i].normalized()
	for i in values.size():
		values[i] = sums[find_root(parents, i)]
	return values


static func round_cap(p, face, width, distance, segments, finish, n):
	# Offset each adjacent pair of edge lines by the same world distance.
	# The intersection's displacement is the sum of their inward normals
	# divided by 1+dot. This preserves edge directions even on long panels.
	var f = p.f[face]
	var inset = []
	for i in f.size():
		var prev = (p.v[f[i]] - p.v[f[i - 1]]).normalized()
		var next = (p.v[f[(i + 1) % f.size()]] - p.v[f[i]]).normalized()
		var denom = 1.0 + prev.dot(next)
		if denom <= 0.00001:
			return "Cap contains an acute spike."
		inset.append(n.cross(prev + next) * (width / denom))
	for i in f.size():
		var edge = p.v[f[i]] - p.v[f[i - 1]]
		if (edge + inset[i] - inset[i - 1]).dot(edge.normalized()) < 0.00001:
			return "Round width collapses an edge. Use a smaller radius."
	var old = f
	for j in range(1, segments + 1):
		var theta = PI * j / (2 * segments)
		var cap = []
		for i in f.size():
			cap.append(p.v.size())
			p.v.append(p.v[f[i]] + n * (distance * sin(theta)) + inset[i] * (1.0 - cos(theta)))
		for i in f.size():
			p.f.append([old[i - 1], old[i], cap[i], cap[i - 1]])
			p.m.append(finish)
		old = cap
	p.f[face] = old
	return ""


static func path_valid(a):
	var sides = a.get("sides", 12)
	var steps = a.get("steps", 3)
	var path = a.get("path")
	for v in [sides, steps]:
		if not (v is int or v is float) or not is_finite(v) or v < 1 or v > 32 or int(v) != v:
			return false
	if sides < 4 or steps > 8 or not path is Array or path.size() < 2 or path.size() > 32:
		return false
	var last
	for pt in path:
		if not pt is Array or pt.size() != 4:
			return false
		for c in pt:
			if not (c is int or c is float) or not is_finite(c) or abs(c) > 10000:
				return false
		if pt[3] < 0.0001:
			return false
		var point = Vector3(pt[0], pt[1], pt[2])
		if last != null and point.distance_to(last) < 0.0001:
			return false
		last = point
	return true


static func path_vertices(p, a):
	if not path_valid(a):
		return "Tube: use 2–32 distinct [X,Y,Z,radius] controls, 4–32 sides and 1–8 steps."
	var sides = int(a.get("sides", 12))
	var steps = int(a.get("steps", 3))
	var controls = []
	var tangents = []
	for r in a.path:
		controls.append(Vector3(r[0], r[1], r[2]))
	for i in controls.size():
		var before = (controls[i] - controls[i - 1]).normalized() if i else Vector3.ZERO
		var after = (
			(controls[i + 1] - controls[i]).normalized()
			if i < controls.size() - 1
			else Vector3.ZERO
		)
		if before.dot(after) < -0.98:
			return "Tube reverses into itself at control %d." % i
		tangents.append((before + after).normalized())
	var points = [controls[0]]
	var radii = [a.path[0][3]]
	for i in range(1, controls.size()):
		# Piecewise cubic Hermite interpolation with chord-scaled tangents.
		var arm = controls[i - 1].distance_to(controls[i]) / 3.0
		for j in range(1, steps + 1):
			var t = float(j) / steps
			points.append(
				controls[i - 1].bezier_interpolate(
					controls[i - 1] + tangents[i - 1] * arm,
					controls[i] - tangents[i] * arm,
					controls[i],
					t
				)
			)
			radii.append(lerpf(a.path[i - 1][3], a.path[i][3], t))
	var last = Vector3.ZERO
	var axis = Vector3.ZERO
	for i in points.size():
		var forward = (
			(points[i + 1] - points[i]).normalized() if i + 1 < points.size() else Vector3.ZERO
		)
		var back = (points[i] - points[i - 1]).normalized() if i else Vector3.ZERO
		var direction = (forward + back).normalized()
		if direction.is_zero_approx() or last.dot(direction) < -0.98:
			return "Tube folds onto itself."
		if i == 0:
			axis = (
				direction
				. cross(Vector3.UP if abs(direction.y) < 0.90 else Vector3.RIGHT)
				. normalized()
			)
		else:
			# Minimal rotation (parallel transport), not a flip at the world pole.
			axis = Quaternion(last, direction) * axis
			axis = (axis - direction * direction.dot(axis)).normalized()
		var other = direction.cross(axis)
		for j in sides:
			var t = TAU * j / sides
			var v = points[i] + (axis * cos(t) + other * sin(t)) * radii[i]
			if i and (v - p.v[(i - 1) * sides + j]).dot(back) < 0.00001:
				return "Tube too thick for bend; reduce radius or move controls apart."
			p.v.append(v)
		last = direction
	p["tube"] = {"path": a.path.duplicate(true), "sides": sides, "steps": steps}
	return ""
