@tool
extends RefCounted
## Analytical multi-plane fillet for locally exposed convex edges. Plan all
## cuts on the *original* IDs. At a shared vertex the surviving intersection
## gives a mitre, without reselecting edges after every index change.
const TOL = 0.000001
const MAX_CUT_WORK = 2000000


static func key(i, j):
	return Vector2i(mini(i, j), maxi(i, j))


static func validate_chain(edges):
	var graph = {}
	var seen = {}
	for e in edges:
		if seen.has(e):
			return "Select each bevel edge only once."
		seen[e] = true
		for i in [e.x, e.y]:
			if not graph.has(i):
				graph[i] = []
			graph[i].append(e.y if i == e.x else e.x)
			if graph[i].size() > 2:
				return "Use one unbranched connected bevel chain or loop."
	var visited = {}
	var stack = [edges[0].x]
	while stack:
		var i = stack.pop_back()
		if visited.has(i):
			continue
		visited[i] = true
		stack.append_array(graph[i])
	return (
		""
		if visited.size() == graph.size()
		else "Bevel edges must form one connected chain or loop."
	)


static func plan(p, spec, segments, width, allow_clamp):
	if spec.size() * segments * (p.v.size() + p.f.size()) > MAX_CUT_WORK:
		return {
			"error": "Bevel exceeds the per-operation work budget. Use fewer edges or segments."
		}
	var planes = []
	var limit = INF
	for edge in spec:
		var data = spec[edge]
		var first = data.a
		var second = data.b
		var angle = first.angle_to(second)
		if angle < deg_to_rad(1) or angle > deg_to_rad(175):
			return {"error": "Choose a convex edge with a 1–175 degree turn between faces."}
		var anchor = p.v[edge.x]
		var half = angle * 0.5
		# Width is the established single chord offset along the bisector.
		# Keep its two tangency points when subdividing a circular arc,
		# using equal angular segments. One segment is the old plane.
		for i in segments:
			var t = (i + 0.5) / segments
			var axis = first.slerp(second, t).normalized()
			var coefficient = (
				(cos(angle * (t - 0.5)) - cos(half / segments) * cos(half))
				/ (sin(half) * sin(half))
			)
			for j in p.v.size():
				if j == edge.x or j == edge.y:
					continue
				var clearance = -axis.dot(p.v[j] - anchor)
				if clearance <= TOL * 4:
					return {
						"error":
						(
							"Edge %s is recessed or not isolated. Use exposed convex edges on this part."
							% edge
						)
					}
				limit = minf(limit, (clearance - TOL * 4) / coefficient)
			planes.append(
				{"axis": axis, "anchor": anchor, "factor": coefficient, "finish": data.finish}
			)
	# Do not let an offset consume neighboring corners or let two mitres
	# meet across a narrow profile. Never shrink requested widths silently.
	limit *= 0.49 if spec.size() > 1 else 0.99
	if width > limit and not allow_clamp:
		return {"error": "Width exceeds safe offset %.7f. Reduce it or pass clamp=true." % limit}
	var actual = minf(width, limit)
	if actual < 0.00001:
		return {"error": "Not enough room for a bevel at this scale."}
	for plane in planes:
		var reason = clip(p, plane, actual)
		if reason:
			return {"error": reason}
	return {
		"width": actual,
		"requested_width": width,
		"clamped": actual < width,
		"edges": spec.size(),
		"segments": segments
	}


static func clip(p, plane, amount):
	var d = []
	var remap = []
	var vertices = []
	var cuts = {}
	var hits = {}
	var axis = plane.axis
	var removed = 0
	for j in p.v.size():
		var distance = axis.dot(p.v[j] - plane.anchor) + amount * plane.factor
		if absf(distance) <= TOL:
			distance = 0.0
		d.append(distance)
		if distance > 0:
			removed += 1
			remap.append(-1)
		else:
			if distance == 0:
				cuts[vertices.size()] = true
			remap.append(vertices.size())
			vertices.append(p.v[j])
	if not removed:
		return "Bevel has coincident cuts. Reduce segments or choose a wider profile."
	var faces = []
	var finishes = []
	for fi in p.f.size():
		var f = p.f[fi]
		var row = []
		for i in f.size():
			var a = f[i - 1]
			var b = f[i]
			if d[a] * d[b] < 0.0:
				var k = key(a, b)
				if not hits.has(k):
					hits[k] = vertices.size()
					cuts[vertices.size()] = true
					vertices.append(p.v[a].lerp(p.v[b], d[a] / (d[a] - d[b])))
				row.append(hits[k])
			if d[b] <= 0:
				row.append(remap[b])
		if row.size() >= 3:
			faces.append(row)
			finishes.append(p.m[fi])
	if cuts.size() < 3 or cuts.size() > 128:
		return "Bevel strip collapsed or exceeds face budget. Try fewer edges or segments."
	var cap = cuts.keys()
	var centroid = Vector3.ZERO
	for id in cap:
		centroid += vertices[id]
	centroid /= cap.size()
	var right = (vertices[cap[0]] - centroid).normalized()
	var up = axis.cross(right)
	var direction = func(id):
		var q = vertices[id] - centroid
		return atan2(q.dot(up), q.dot(right))
	cap.sort_custom(func(i, j): return direction.call(i) < direction.call(j))
	faces.append(cap)
	finishes.append(plane.finish)
	p.f = faces
	p.v = vertices
	p.m = finishes
	return ""
