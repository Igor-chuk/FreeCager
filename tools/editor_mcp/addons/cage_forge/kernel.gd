@tool
extends RefCounted
## Pure, local-space polygon editor. Faces are CCW in document space; only
## the final fan triangulation for RenderingServer reverses winding.
const Fillet = preload("fillet.gd")
const RailCurve = preload("curvature.gd")
const Contracts = preload("contracts.gd")
const Finish = preload("finishing.gd")
const Mods = preload("modifiers.gd")
const Materials = preload("materials.gd")
const KEY = &"_cage_forge_v1"
const MAX_PARTS = 256
const MAX_SHELLS = 768
const TOTAL_VERTICES = 65536
const TOTAL_FACES = 98304
const MAX_VERTICES = 16384
const MAX_FACES = 16384
const EPS = 0.00001
const FINISH = {
	"carbon": ["292b2c", 0.19, 0.46],
	"panel": ["414244", 0.27, 0.46],
	"gunmetal": ["4a4844", 0.61, 0.33],
	"satin": ["77736b", 0.68, 0.39],
	"soot": ["040405", 0.0, 0.94],
	"void": ["0c0c0d", 0.03, 0.86],
	"leather": ["282727", 0.03, 0.79],
	"reflector": ["581312", 0.20, 0.36],
	"whiteled": ["fdf4e7", 0.02, 0.24, 1.65],
	"redled": ["be0903", 0.02, 0.31, 0.42],
	"slate": ["778391", 0.48, 0.42],
	"graphite": ["303640", 0.54, 0.38],
	"steel": ["a9b5b9", 0.82, 0.27],
	"bronze": ["bd885a", 0.65, 0.36],
	"rubber": ["1b2028", 0.05, 0.8],
	"ceramic": ["e5e3d9", 0.04, 0.32],
	"oxide": ["bd482d", 0.32, 0.4],
	"teal": ["2b919a", 0.38, 0.3],
	"ice": ["b7f4ff", 0.0, 0.2, 2.4],
	"signal": ["ff3f2a", 0.0, 0.2, 2.2],
}
const CREATE = ["box", "cylinder", "loft", "profile", "lathe", "tube", "rails"]
const BASE = ["op", "part"]
const OPTIONS = {
	"bridge": ["first","second","segments","waist","rise","drift","weld","finish"],
	"box": ["size", "at", "rotate", "finish", "chamfer"],
	"cylinder": ["length", "radius", "sides", "at", "rotate", "finish"],
	"loft": ["rings", "sides", "chamfer", "at", "rotate", "finish"],
	"profile": ["outline", "depth", "sweep", "at", "rotate", "finish"],
	"lathe": ["radial", "sides", "bands", "at", "rotate", "finish"],
	"rails": ["sections", "strips", "at", "rotate", "finish", "replace", "steps", "linear_spans"],
	"tube": ["path", "steps", "sides", "finish", "replace"],
	"round": ["face", "width", "segments", "distance", "finish"],
	"shade": ["angle", "weighted", "split_material", "uv_scale"],
	"extrude": ["face", "distance", "inset", "finish"],
	"inset": ["face", "inset", "finish"],
	"bevel": ["edge", "edges", "width", "segments", "clamp", "finish"],
	"transform": ["delta", "rotate", "scale", "pivot", "face", "edge", "vertex"],
	"duplicate": ["as", "delta", "rotate", "scale", "pivot", "mirror", "finish"],
	"finish": ["face", "finish"],
	"delete": [],
	"modifiers": ["stack"],
	"material": ["params"],
}


static func empty():
	return {"format": 1, "parts": {}}


static func fail(message: String):
	return {"error": "FORGE_INVALID", "hint": message}


static func number(n, low = -10000.0, high = 10000.0):
	return (n is float or n is int) and is_finite(n) and n >= low and n <= high


static func index(n, count):
	return number(n, 0, count - 1) and int(n) == n


static func vector(a, low = -10000.0):
	return (
		a is Array
		and a.size() == 3
		and number(a[0], low)
		and number(a[1], low)
		and number(a[2], low)
	)


static func vec(a):
	return Vector3(a[0], a[1], a[2])


static func xyz(v):
	return [v.x, v.y, v.z]


static func identifier(name):
	return name is String and name.length() <= 48 and name.is_valid_ascii_identifier()


static func center(p, ids):
	var c = Vector3.ZERO
	for i in ids:
		c += p.v[i]
	return c / ids.size()


static func normal(p, f):
	var n = Vector3.ZERO
	for i in range(1, f.size() - 1):
		n += (p.v[f[i]] - p.v[f[0]]).cross(p.v[f[i + 1]] - p.v[f[0]])
	return n.normalized()


static func add_face(p, f, mat):
	p.f.append(f)
	p.m.append(mat)


static func edge_of(p, ij):
	if (
		not ij is Array
		or ij.size() != 2
		or not index(ij[0], p.v.size())
		or not index(ij[1], p.v.size())
	):
		return []
	var result = []
	for i in p.f.size():
		var f = p.f[i]
		var at = f.find(int(ij[0]))
		if at >= 0 and (f[at - 1] == int(ij[1]) or f[(at + 1) % f.size()] == int(ij[1])):
			result.append(i)
	return result


static func verify(p, custom = {}) -> String:
	# Bounded loops, valid indices and finite storage, including on reload.
	if (
		not p is Dictionary
		or not p.get("v") is Array
		or not p.get("f") is Array
		or not p.get("m") is Array
	):
		return "Missing shell data."
	if (
		p.v.size() < 4
		or p.f.size() < 4
		or p.m.size() != p.f.size()
		or p.v.size() > MAX_VERTICES
		or p.f.size() > MAX_FACES
	):
		return "Invalid shell size."
	for v in p.v:
		if (
			not v is Vector3
			or not v.is_finite()
			or v.abs().max_axis_index() < 0
			or v.abs()[v.abs().max_axis_index()] > 10000.0
		):
			return "Position outside the workspace."
	if p.has("shading") and not Finish.valid_shading(p.shading):
		return "Invalid surface controls."
	if p.has("tube") and (not p.tube is Dictionary or not Finish.path_valid(p.tube)):
		return "Invalid tube controls."
	var edges = {}
	var used = {}
	var volume = 0.0
	for k in p.f.size():
		var f = p.f[k]
		if (
			not f is Array
			or f.size() < 3
			or f.size() > 128
			or not p.m[k] is String
			or (not FINISH.has(p.m[k]) and not custom.has(p.m[k]))
		):
			return "Face %d has invalid material or size." % k
		var seen = {}
		for i in f:
			if not i is int or i < 0 or i >= p.v.size() or seen.has(i):
				return "Invalid or repeated vertex on face %d." % k
			seen[i] = true
			used[i] = true
		var n = normal(p, f)
		if n == Vector3.ZERO:
			return "Collapsed face %d." % k
		for j in f.size():
			var a = p.v[f[j - 1]]
			var b = p.v[f[j]]
			var c = p.v[f[(j + 1) % f.size()]]
			var edge = Vector2i(f[j - 1], f[j])
			if edges.has(edge):
				return "Edge has more than one front face."
			edges[edge] = true
			if a.distance_to(b) < EPS or (b - a).cross(c - b).dot(n) < 0.000000001:
				return "Face %d folds over or has coincident corners." % k
			if abs((a - p.v[f[0]]).dot(n)) > EPS * 4:
				return "Face %d is not planar." % k
		var base = p.v[f[0]] - p.v[0]
		for j in range(1, f.size() - 1):
			volume += base.dot((p.v[f[j]] - p.v[0]).cross(p.v[f[j + 1]] - p.v[0]))
	if used.size() != p.v.size() or p.v.size() + p.f.size() - edges.size() / 2 != 2:
		return "Expected a single closed shell without loose vertices."
	for e in edges:
		if not edges.has(Vector2i(e.y, e.x)):
			return "Open boundary at %s." % e
	if volume <= 0.000000001:
		return "Inverted or flat shell."
	return ""


# Owned by one edit or preview. Never placed in model metadata or undo state.
# Compare the complete serialized input, including nested modifiers, materials,
# shading and UV settings. Dictionary identity alone misses in-place edits.
class Evaluation:
	var key := PackedByteArray()
	var result := {}
	var hits := 0
	var builds := 0


static func transaction_cache():
	return null if "--cage-forge-no-cache" in OS.get_cmdline_user_args() else Evaluation.new()


static func evaluate(doc, cache = null):
	if cache == null:
		return _evaluate(doc)
	var key := var_to_bytes(doc)
	if not cache.result.is_empty() and cache.key == key:
		cache.hits += 1
		return cache.result
	cache.builds += 1
	var out = _evaluate(doc.duplicate(true))
	if not out.has("error"):
		cache.result = out
		cache.key = key
	else:
		cache.result = {}
		cache.key = PackedByteArray()
	return out


static func _evaluate(doc):
	var result = []
	var ids = doc.parts.keys()
	ids.sort()
	var total_v = 0
	var total_f = 0
	for id in ids:
		var base = doc.parts[id]
		var available = mini(
			MAX_SHELLS - result.size(),
			mini(
				(TOTAL_VERTICES - total_v) / base.v.size(), (TOTAL_FACES - total_f) / base.f.size()
			)
		)
		if available < 1:
			return fail("Evaluated mesh exceeds budget.")
		var out = Mods.shells(base, available)
		if out.has("error"):
			return fail(out.error)
		for j in out.shells.size():
			var p = out.shells[j]
			if j:
				for v in p.v:
					if v.abs()[v.abs().max_axis_index()] > 10000.0:
						return fail("Modifier moves geometry outside the workspace.")
			result.append({"part": id, "original": j == 0, "shell": p})
			total_v += p.v.size()
			total_f += p.f.size()
	return {"shells": result, "vertices": total_v, "polygons": total_f}


static func valid(doc):
	if not doc is Dictionary or doc.get("format") != 1 or not doc.get("parts") is Dictionary:
		return false
	if doc.parts.size() > MAX_PARTS or doc.parts.is_empty():
		return false
	var custom = doc.get("materials", {})
	if not custom is Dictionary or custom.size() > Materials.LIMIT:
		return false
	for key in custom:
		if not identifier(key) or FINISH.has(key) or Materials.canonical(custom[key]).is_empty():
			return false
	var nv = 0
	var nf = 0
	for id in doc.parts:
		var p = doc.parts[id]
		if not identifier(id) or not verify(p, custom).is_empty():
			return false
		if p.has("rails"):
			var spec = p.rails
			var copy = {"v": [], "f": [], "m": []}
			if (
				not spec is Dictionary
				or spec.size() != 4 + int(spec.has("steps")) + int(spec.has("linear_spans"))
				or not spec.has("sections")
				or not vector(spec.get("at"))
				or not vector(spec.get("rotate"))
				or not spec.get("strips") is Array
				or spec.strips.is_empty()
				or rail_loft(copy, spec, p.m[0], custom) != ""
				or copy.v.size() != p.v.size()
			):
				return false
		nv += p.v.size()
		nf += p.f.size()
		if nv > TOTAL_VERTICES or nf > TOTAL_FACES:
			return false
	return not evaluate(doc).has("error")


static func split_warped(p):
	# A component move can twist a side quad. Keep the first triangle's
	# original face number and assign new IDs only to the extra triangles.
	for i in p.f.size():
		var f = p.f[i]
		if f.size() < 4:
			continue
		var n = normal(p, f)
		for j in f:
			if abs((p.v[j] - p.v[f[0]]).dot(n)) > EPS * 2:
				p.f[i] = [f[0], f[1], f[2]]
				for k in range(2, f.size() - 1):
					add_face(p, [f[0], f[k], f[k + 1]], p.m[i])
				break


static func connect_rings(p, count, mat, bands = []):
	var start = range(count)
	start.reverse()
	add_face(p, start, mat)
	add_face(p, range(p.v.size() - count, p.v.size()), mat)
	for k in range(int(p.v.size() / count) - 1):
		for i in count:
			var j = (i + 1) % count + k * count
			var h = i + k * count
			add_face(p, [h, j, j + count, h + count], bands[k] if bands else mat)


static func outline_points(rows, l, h, radial = false):
	if not rows is Array or rows.size() < l or rows.size() > h:
		return []
	var out = []
	for row in rows:
		if (
			not row is Array
			or row.size() != 2
			or not number(row[0])
			or not number(row[1], EPS if radial else -10000.0)
		):
			return []
		out.append(Vector2(row[0], row[1]))
	return out


static func profile(p, a, mat):
	var points = outline_points(a.get("outline"), 3, 64)
	var depth = a.get("depth")
	var sweep = outline_points([a.get("sweep", [0, 0])], 1, 1)
	if not points or not number(depth, EPS) or not sweep:
		return "Profile requires 3–64 CCW [x,y] corners and positive depth; sweep is [x,y]."
	for sign_ in [-1, 1]:
		for q in points:
			var r = q + sweep[0] * (sign_ * 0.5)
			p.v.append(Vector3(r.x, r.y, sign_ * depth / 2))
	var convex = true
	var area = 0.0
	for i in points.size():
		var x = points[i - 1]
		var y = points[i]
		area += x.cross(y)
		if (y - x).cross(points[(i + 1) % points.size()] - y) < EPS:
			convex = false
		for j in range(i + 2, points.size()):
			if i == 0 and j == points.size() - 1:
				continue
			if (
				Geometry2D.segment_intersects_segment(
					y, points[(i + 1) % points.size()], points[j], points[(j + 1) % points.size()]
				)
				!= null
			):
				return "Profile crosses itself."
	if area < EPS:
		return "Profile must be counter-clockwise."
	if convex:
		connect_rings(p, points.size(), mat)
	else:
		var tris = Geometry2D.triangulate_polygon(PackedVector2Array(points))
		if tris.size() != (points.size() - 2) * 3:
			return "Outline is not a simple polygon."
		for i in range(0, tris.size(), 3):
			var u = tris[i]
			var v = tris[i + 1]
			var w = tris[i + 2]
			add_face(p, [w, v, u], mat)
			add_face(p, [u + points.size(), v + points.size(), w + points.size()], mat)
		for i in points.size():
			var j = (i + 1) % points.size()
			add_face(p, [i, j, j + points.size(), i + points.size()], mat)
	return ""


static func lathe(p, a, mat, custom):
	var radial = outline_points(a.get("radial"), 2, 64, true)
	var sides = a.get("sides", 32)
	if not radial or not index(sides, 65) or sides < 3:
		return "Lathe needs 2–64 [x,radius] stations and 3–64 sides."
	if radial[-1].x <= radial[0].x + EPS:
		return "Last cap must be right of the first cap. Rotate the finished shell to face left."
	var bands = a.get("bands", [])
	if not bands is Array or (bands.size() != 0 and bands.size() != radial.size() - 1):
		return "Lathe bands should have one finish per adjacent station pair."
	for key in bands:
		if not key is String or not (FINISH.has(key) or custom.has(key)):
			return "Bad lathe finish."
	var section = radial + [Vector2(radial[-1].x, 0), Vector2(radial[0].x, 0)]
	for i in section.size():
		var r = section[i]
		var q = section[(i + 1) % section.size()]
		if r.distance_to(q) < EPS:
			return "Repeated lathe station."
		for j in range(i + 2, section.size()):
			if i == 0 and j == section.size() - 1:
				continue
			if (
				Geometry2D.segment_intersects_segment(
					r, q, section[j], section[(j + 1) % section.size()]
				)
				!= null
			):
				return "Self-intersecting radial profile."
	for q in radial:
		for i in int(sides):
			p.v.append(Vector3(q.x, q.y * cos(TAU * i / sides), q.y * sin(TAU * i / sides)))
	connect_rings(p, int(sides), mat, bands)
	return ""


static func rail_loft(p, a, mat, custom):
	# A station is [X, [Y,Z]... ] geometrically, kept as [x+outline]
	# records for typed clients. The same ordered corners run like rails
	# through all sections. Side strips may twist and will be triangulated.
	var sections = a.get("sections")
	if not sections is Array or sections.size() < 2 or sections.size() > 64:
		return "Rail loft needs 2–64 sections along X."
	var steps = a.get("steps", 1)
	var spans = a.get("linear_spans", [])
	if not index(steps, 9) or steps < 1:
		return "Rail steps must be an integer from 1 to 8. 1 uses the authored polyline."
	if not spans is Array or spans.size() >= sections.size():
		return "Use distinct linear span indices starting at 0."
	var fixed = {}
	for span in spans:
		if not index(span, sections.size() - 1) or fixed.has(int(span)):
			return "Use distinct linear span indices starting at 0."
		fixed[int(span)] = true
	var count = 0
	var last = -INF
	for r in sections:
		if not r is Dictionary or r.size() != 2 or not number(r.get("x")) or r.x <= last + EPS:
			return "Rail loft: order stations by increasing X."
		var points = outline_points(r.get("yz"), 3, 32)
		if not points or (count and points.size() != count):
			return "Rail loft: give every station the same 3–32 YZ pairs."
		count = points.size()
		last = r.x
	# Validate authored controls before expanding; generated sections must
	# obey the same convexity and spacing constraints as authored sections.
	var rings = RailCurve.expand(sections, int(steps), fixed)
	last = -INF
	for r in rings:
		if r.x <= last + EPS:
			return "Rail samples are too close. Reduce steps or spread stations."
		last = r.x
		var points = outline_points(r.yz, count, count)
		if not points:
			return "Rail interpolation left the workspace."
		for i in count:
			# Require every other corner strictly inside each half-plane,
			# not just consecutive triplets; star-shaped caps are invalid.
			var edge = points[i] - points[i - 1]
			for j in count:
				if (
					j != i
					and j != (i + count - 1) % count
					and edge.cross(points[j] - points[i]) <= 0.000000001
				):
					return "Rail loft cross-sections must be strictly convex and CCW in YZ."
			p.v.append(Vector3(r.x, points[i].x, points[i].y))
	var strips = a.get("strips", [])
	if not strips is Array or (not strips.is_empty() and strips.size() != count):
		return "Use one finish per longitudinal strip."
	for key in strips:
		if not key is String or (not FINISH.has(key) and not custom.has(key)):
			return "Unknown strip finish."
	p["rails"] = {
		"sections": sections.duplicate(true),
		"at": a.get("at", [0, 0, 0]),
		"rotate": a.get("rotate", [0, 0, 0]),
		"strips": strips.duplicate() if strips else Array(),
	}
	if steps > 1:
		p.rails["steps"] = int(steps)
	if not fixed.is_empty():
		p.rails["linear_spans"] = fixed.keys()
		p.rails.linear_spans.sort()
	if not p.rails.strips:
		p.rails.strips.resize(count)
		p.rails.strips.fill(mat)
	connect_rings(p, count, mat)
	if strips:
		for i in range(2, p.f.size()):
			p.m[i] = strips[(i - 2) % count]
	return ""


static func build(p, a, mat, custom):
	if a.op == "rails":
		return rail_loft(p, a, mat, custom)
	if a.op == "tube":
		var err = Finish.path_vertices(p, a)
		if err:
			return err
		connect_rings(p, p.tube.sides, mat)
		p["shading"] = Finish.SHADING.duplicate()
		p.shading.angle = 62.0
		return ""
	if a.op == "profile":
		return profile(p, a, mat)
	if a.op == "lathe":
		return lathe(p, a, mat, custom)
	var rings = []
	var chamfer = a.get("chamfer", 0.0)
	var sides = a.get("sides", 24 if a.op == "cylinder" else 0)
	if (
		not number(chamfer, 0, 0.98)
		or not index(sides, 65)
		or (sides != 0 and (sides < 3 or chamfer != 0))
	):
		return "Use 3–64 sides OR a corner fraction 0–0.98."
	sides = int(sides)
	if a.op == "loft":
		rings = a.get("rings")
		if not rings is Array or rings.size() < 2 or rings.size() > 64:
			return "Loft expects 2–64 sections [x, y, z, halfHeight, halfDepth]."
	elif a.op == "cylinder":
		if not number(a.get("length"), EPS) or not number(a.get("radius"), EPS) or sides < 3:
			return "Cylinder needs positive length, radius and 3–64 sides."
		for sign_ in [-1, 1]:
			rings.append([sign_ * a.length / 2.0, 0, 0, a.radius, a.radius])
	else:
		var size = a.get("size", [1, 1, 1])
		if not vector(size, EPS):
			return "Positive box size [x, y, z] required."
		for sign_ in [-1, 1]:
			rings.append([sign_ * size[0] / 2.0, 0, 0, size[1] / 2.0, size[2] / 2.0])
	var profile = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
	if sides:
		profile = []
		for i in sides:
			profile.append([cos(TAU * i / sides), sin(TAU * i / sides)])
	elif chamfer:
		var t = 1.0 - chamfer
		profile = [[-1, -t], [-t, -1], [t, -1], [1, -t], [1, t], [t, 1], [-t, 1], [-1, t]]
	var count = profile.size()
	var x = -INF
	for r in rings:
		if (
			not r is Array
			or r.size() != 5
			or not number(r[0])
			or not number(r[1])
			or not number(r[2])
			or not number(r[3], EPS)
			or not number(r[4], EPS)
			or r[0] <= x + EPS
		):
			return "Ordered stations along +X and positive half extents required."
		x = r[0]
		for q in profile:
			p.v.append(Vector3(x, r[1] + q[0] * r[3], r[2] + q[1] * r[4]))
	connect_rings(p, count, mat)
	return ""


static func change(p, a, ids):
	var delta = a.get("at", a.get("delta", [0, 0, 0]))
	var rotate = a.get("rotate", [0, 0, 0])
	var scale = a.get("scale", [1, 1, 1])
	if (
		not vector(delta)
		or not vector(rotate)
		or not vector(scale, EPS)
		or (a.has("pivot") and not vector(a.pivot))
	):
		return "Invalid XYZ transform or non-positive scale."
	var pivot = Vector3.ZERO if a.op in CREATE else center(p, ids)
	if a.has("pivot"):
		pivot = vec(a.pivot)
	var basis = Basis.from_euler(vec(rotate) * PI / 180.0)
	var factor = vec(scale)
	if a.has("mirror"):
		var axis = ["x", "y", "z"].find(a.mirror)
		if axis < 0:
			return "Mirror axis must be x/y/z."
		if not a.has("pivot"):
			pivot = Vector3.ZERO
		factor[axis] *= -1
		for f in p.f:
			f.reverse()
	for id in ids:
		p.v[id] = pivot + basis * ((p.v[id] - pivot) * factor) + vec(delta)
	return ""


static func extrude(p, a):
	var distance = a.get("distance", 0.0)
	var amount = a.get("inset", 0.0)
	if (
		not number(distance, 0.0)
		or not number(amount, 0.0, 0.98)
		or (a.op == "extrude" and distance < EPS)
		or (a.op == "inset" and amount < EPS)
	):
		return "Use positive extrusion or fractional inset 0–0.98."
	var n = int(a.face)
	var f = p.f[n]
	var c = center(p, f)
	var off = normal(p, f) * distance
	var cap = []
	for j in f:
		cap.append(p.v.size())
		p.v.append(p.v[j].lerp(c, amount) + off)
	p.f[n] = cap
	for i in f.size():
		add_face(p, [f[i - 1], f[i], cap[i], cap[i - 1]], a.get("finish", p.m[n]))
	return ""


static func bevel(p, a):
	var adj = edge_of(p, a.edge)
	if adj.size() != 2 or not number(a.get("width"), EPS):
		return "Bevel needs an existing edge pair and positive plane offset."
	var direction = (normal(p, p.f[adj[0]]) + normal(p, p.f[adj[1]])).normalized()
	var origin = p.v[int(a.edge[0])]
	if direction.is_zero_approx():
		return "Opposed normals."
	var outside = {}
	for i in p.v.size():
		var d = direction.dot(p.v[i] - origin) + a.width
		if d > EPS:
			outside[i] = true
		elif d >= -EPS:
			return "Bevel reaches another corner; decrease width."
	if outside.size() != 2 or not outside.has(int(a.edge[0])) or not outside.has(int(a.edge[1])):
		return "Use an isolated convex edge or a smaller bevel."
	var links = {}
	var cut = []
	var verts = []
	var map = {}
	for i in p.v.size():
		if not outside.has(i):
			map[i] = verts.size()
			verts.append(p.v[i])
	for j in p.f.size():
		var f = p.f[j]
		var next = []
		for h in f.size():
			var u = f[h - 1]
			var v = f[h]
			if outside.has(u) != outside.has(v):
				var key = Vector2i(mini(u, v), maxi(u, v))
				if not links.has(key):
					var t = (
						-(direction.dot(p.v[u] - origin) + a.width) / direction.dot(p.v[v] - p.v[u])
					)
					links[key] = verts.size()
					cut.append(verts.size())
					verts.append(p.v[u].lerp(p.v[v], t))
				next.append(links[key])
			if not outside.has(v):
				next.append(map[v])
		p.f[j] = next
	p.v = verts
	var c = center(p, cut)
	var right = (p.v[cut[0]] - c).normalized()
	var up = direction.cross(right)
	var theta = func(i): return atan2((p.v[i] - c).dot(up), (p.v[i] - c).dot(right))
	cut.sort_custom(func(i, j): return theta.call(i) < theta.call(j))
	add_face(p, cut, a.get("finish", p.m[adj[0]]))
	return ""


static func capabilities(kind = ""):
	if not kind is String or (kind and not OPTIONS.has(kind)):
		return fail("Unknown operation. Choose one of: " + ", ".join(OPTIONS.keys()))
	var operations = {}
	for name_ in OPTIONS:
		if not kind or name_ == kind:
			operations[name_] = Contracts.contract(name_, OPTIONS[name_])
	return {
		"operations": operations,
		"finishes": FINISH.keys(),
		"limits":
		{
			"batch": 128,
			"parts": MAX_PARTS,
			"part_vertices": MAX_VERTICES,
			"part_faces": MAX_FACES,
			"evaluated_vertices": TOTAL_VERTICES,
			"evaluated_faces": TOTAL_FACES,
			"shells": MAX_SHELLS
		},
		"coordinates":
		"Model local, XYZ ±10000, degrees YXZ. IDs start at 0; faces CCW. Part: ASCII identifier up to 48 chars.",
		"transaction":
		"Use forge_inspect scene_id/version (source_id for edits); preview via forge_edit dry_run=true. Repeat with dry_run=false and confirm=true for one Undo step. No scene save.",
		"controls":
		"Direct mesh edits, painting one face and duplication detach parametric controls on changed parts. Shade, modifiers and whole-part finish keep them."
	}


static func fillet(p, a, feedback):
	if a.has("edge") == a.has("edges"):
		return "Choose exactly one: edge or edges."
	var segments = a.get("segments", 1)
	var allow_clamp = a.get("clamp", false)
	if (
		not number(a.get("width"), EPS)
		or not index(segments, 9)
		or segments < 1
		or not allow_clamp is bool
	):
		return "Use positive width, 1–8 integer segments and optional boolean clamp."
	var edges = [a.edge] if a.has("edge") else a.edges
	if not edges is Array or edges.size() < 1 or edges.size() > 32:
		return "Choose 1–32 connected edges."
	var result
	if a.has("edge") and segments == 1 and not allow_clamp:
		# Preserve the legacy B command's exact face order and vertex IDs.
		var err = bevel(p, a)
		if err:
			return err
		result = {
			"width": a.width,
			"requested_width": a.width,
			"clamped": false,
			"edges": 1,
			"segments": 1
		}
	else:
		var spec = {}
		var keys = []
		for pair in edges:
			var adj = edge_of(p, pair)
			if adj.size() != 2:
				return "Use existing vertex pairs on two neighboring faces. Reinspect IDs after edits."
			var edge = Fillet.key(int(pair[0]), int(pair[1]))
			keys.append(edge)
			spec[edge] = {
				"a": normal(p, p.f[adj[0]]),
				"b": normal(p, p.f[adj[1]]),
				"finish": a.get("finish", p.m[adj[0]])
			}
		var reason = Fillet.validate_chain(keys)
		if reason:
			return reason
		result = Fillet.plan(p, spec, int(segments), a.width, allow_clamp)
		if result.has("error"):
			return result.error
	result["part"] = a.part
	feedback.append(result)
	return ""


## Mouths keep their original boundary vertices. The intermediate profiles
## sample both closed perimeters; the end seams are advanced as a zipper.
static func rim(end):
	end.arc = [0.0]
	var perimeter = 0.0
	for i in end.ids.size():
		var a = end.shell.v[end.ids[i]]
		var b = end.shell.v[end.ids[(i+1)%end.ids.size()]]
		perimeter += a.distance_to(b)
		end.arc.append(perimeter)
	for i in end.arc.size():
		end.arc[i] /= perimeter


static func rim_at(end, fraction):
	var i = clampi(end.arc.bsearch(fraction,false)-1,0,end.ids.size()-1)
	var weight = inverse_lerp(end.arc[i],end.arc[i+1],fraction)
	return end.shell.v[end.ids[i]].lerp(end.shell.v[end.ids[(i+1)%end.ids.size()]],weight)


static func zipper(out, a, b, u, v, mat):
	var i = 0
	var j = 0
	while i<a.size() or j<b.size():
		var lo = a[i%a.size()]
		var hi = b[j%b.size()]
		var d0 = (u[i]+u[i+1])*0.5 if i<a.size() else INF
		var d1 = (v[j]+v[j+1])*0.5 if j<b.size() else INF
		if d0<=d1:
			i += 1
			add_face(out,[lo,a[i%a.size()],hi],mat)
		else:
			j += 1
			add_face(out,[lo,b[j%b.size()],hi],mat)


## Two distinct modes: a separate fitted collar or one contiguous manifold.
## Restrict the joint to convex, opposed supporting planes. The untouched
## endpoint solids then lie entirely outside the connector's open slab.
static func bridge(parts, a, mat):
	if parts.has(a.part):
		return "Choose a new connector name."
	var ends = []
	for ref in [a.first,a.second]:
		if not ref is Dictionary or ref.size()!=2 or not identifier(ref.get("part")) or not parts.has(ref.part):
			return "Reference two existing parts and their cap face IDs."
		var p = parts[ref.part]
		if not index(ref.get("face"),p.f.size()):
			return "Invalid face on "+ref.part
		var ids = p.f[int(ref.face)]
		var axis = normal(p,ids)
		var c = center(p,ids)
		for point in p.v:
			if (point-c).dot(axis) > EPS*4:
				return "Use an outer supporting cap, not a recessed surface."
		ends.append({"shell":p,"face":int(ref.face),"ids":ids.duplicate(),"axis":axis,"center":c})
	var left = ends[0]
	var right = ends[1]
	var n = maxi(left.ids.size(),right.ids.size())
	var spans = a.get("segments",4)
	var waist = a.get("waist",1.0)
	var weld = a.get("weld",false)
	var rise = a.get("rise",0.0)
	var drift = a.get("drift",0.0)
	if not index(spans,9) or spans < 1 or not number(waist,0.1,3) or not weld is bool:
		return "Use 1–8 spans, waist 0.1–3 and a boolean weld."
	if not number(rise,-1,1) or not number(drift,-1,1) or ((rise!=0 or drift!=0) and spans<3):
		return "An arched collar needs 3–8 spans and a rise / drift within ±1 gap."
	if a.first.part == a.second.part:
		return "Use distinct parts."
	if left.axis.dot(right.axis) > -0.866025:
		return "Choose opposed caps within 30 degrees of parallel."
	for end in ends:
		var other = right if end == left else left
		for point in other.shell.v:
			if (point-end.center).dot(end.axis) < EPS*10:
				return "The complete shells must be separated by both cap planes."
		rim(end)
	if weld and (left.shell.get("mods",[]) or right.shell.get("mods",[])):
		return "Weld requires unmodified shells. Make a separate collar instead."
	right.ids.reverse()
	# Match corresponding vertices by minimum squared stretch, without twisting either ring.
	var shortest = INF
	var turn = 0
	rim(right)
	for offset in right.ids.size():
		var distance = 0.0
		for i in n:
			var u = float(i)/n
			distance += rim_at(left,u).distance_squared_to(rim_at(right,fposmod(u+right.arc[offset],1.0)))
		if distance < shortest:
			shortest = distance
			turn = offset
	right.ids = right.ids.slice(turn)+right.ids.slice(0,turn)
	rim(right)
	var out = {"v":[],"f":[],"m":[]}
	var rings = []
	for end in ends:
		if weld:
			var start = out.v.size()
			out.v.append_array(end.shell.v)
			rings.append(end.ids.map(func(i): return i+start))
			for j in end.shell.f.size():
				if j != end.face:
					add_face(out,end.shell.f[j].map(func(i): return i+start),end.shell.m[j])
		else:
			var ids = range(out.v.size(),out.v.size()+end.ids.size())
			rings.append(ids)
			for i in end.ids:
				out.v.append(end.shell.v[i])
			var cap = ids.duplicate()
			if end == left:
				cap.reverse()
			add_face(out,cap,mat)
	# Quartic centreline leaves both supporting caps in the original
	# direction. Project offsets perpendicular to the centre chord so
	# ring stations never reverse, even for a vertical connection.
	var chord = right.center-left.center
	var axis = chord.normalized()
	var up = (Vector3.UP if absf(axis.y)<.98 else Vector3.FORWARD).slide(axis).normalized()
	var bend = chord.length()*(up*rise+axis.cross(up)*drift)
	var prev = rings[0]
	var arc = left.arc
	var regular = range(n+1).map(func(i):return float(i)/n)
	for k in range(1,int(spans)+1):
		var next = rings[1]
		if k < spans:
			var t = float(k)/spans
			var c = left.center.lerp(right.center,t)+bend*pow(4.*t*(1.-t),2)
			var ease = smoothstep(0,1,t)
			var scale = 1.0 + (waist-1.0)*pow(sin(PI*t),2)
			next = range(out.v.size(),out.v.size()+n)
			for i in n:
				var p = rim_at(left,regular[i])-left.center
				var q = rim_at(right,regular[i])-right.center
				var vertex = c+p.lerp(q,ease)*scale
				for end in ends:
					if (vertex-end.center).dot(end.axis) <= EPS:
						return "Collar would cut into a cap. Increase the gap or reduce the waist."
				out.v.append(vertex)
		var upper = right.arc if k == int(spans) else regular
		zipper(out,prev,next,arc,upper,mat)
		arc = upper
		prev = next
	if weld:
		parts.erase(a.first.part)
		parts.erase(a.second.part)
	parts[a.part] = out
	return ""


static func step(doc, a, feedback = []):
	if (
		not a is Dictionary
		or not a.get("op") is String
		or not OPTIONS.has(a.op)
		or not identifier(a.get("part"))
	):
		return "Expected a Forge operation and an ASCII identifier for part."
	var options = BASE + OPTIONS[a.op]
	for k in a:
		if not k in options:
			return "Unexpected field '%s' for %s. Allowed: %s." % [k, a.op, ", ".join(options)]
	for key in Contracts.REQUIRED.get(a.op, []):
		if not a.has(key):
			return "%s requires '%s'. %s" % [a.op, key, Contracts.RULES[a.op]]
	var custom = doc.get("materials", {})
	if a.op == "material":
		var params = Materials.canonical(a.get("params"))
		if FINISH.has(a.part):
			return "Choose a new name. Built-in finishes are read-only."
		if not params or (not custom.has(a.part) and custom.size() >= Materials.LIMIT):
			return "Invalid PBR or shader parameters, or palette limit reached."
		custom[a.part] = params
		doc["materials"] = custom
		return ""
	var mat = a.get("finish", "slate")
	if not mat is String or not (FINISH.has(mat) or custom.has(mat)):
		return "Unknown finish."
	var id = a.part
	var parts = doc.parts
	var err = ""
	if a.op == "bridge":
		err = bridge(parts,a,mat)
	elif a.op in CREATE:
		var replace = a.get("replace", false)
		if not replace is bool:
			return "Replace must be true or false."
		if replace and (not parts.has(id) or not parts[id].has(a.op)):
			return "Only an attached path or rail loft of the same kind can be rebuilt."
		if replace and a.op == "rails":
			if not a.has("sections") and not a.has("steps") and not a.has("linear_spans"):
				return "Rail replacement requires sections or revised curve settings."
			a = a.duplicate()
			a.merge(parts[id].rails)
		if parts.has(id) and not replace:
			return "Part '%s' already exists." % id
		var new = {"v": [], "f": [], "m": []}
		if replace and not a.has("finish"):
			mat = parts[id].m[0]
		err = build(new, a, mat, custom)
		if not err:
			err = change(new, a, range(new.v.size()))
		if err:
			return err
		if replace:
			for key in ["mods", "shading"]:
				if parts[id].has(key):
					new[key] = parts[id][key].duplicate(true)
		parts[id] = new
	elif not parts.has(id):
		return "Unknown part '%s'." % id
	else:
		var p = parts[id]
		if (
			(a.has("face") or a.op in ["inset", "extrude", "round"])
			and not index(a.get("face"), p.f.size())
		):
			return "Select a valid face."
		if a.has("edge") and edge_of(p, a.get("edge")).size() != 2:
			return "Select a valid edge."
		if a.has("vertex") and not index(a.vertex, p.v.size()):
			return "Select a valid vertex."
		if int(a.has("vertex")) + int(a.has("edge")) + int(a.has("face")) > 1:
			return "Use one component selector."
		match a.op:
			"shade":
				err = Finish.shade(p, a)
			"round":
				var width = a.get("width")
				var distance = a.get("distance", width)
				var segments = a.get("segments", 3)
				if (
					not number(width, EPS)
					or not number(distance, EPS)
					or not index(segments, 9)
					or segments < 1
				):
					return "Round needs positive width and height, 1–8 segments."
				var face = int(a.face)
				if p.v.size() + p.f[face].size() * segments > MAX_VERTICES:
					return "Round exceeds shell budget."
				err = Finish.round_cap(
					p,
					face,
					width,
					distance,
					int(segments),
					a.get("finish", p.m[face]),
					normal(p, p.f[face])
				)
			"modifiers":
				err = Mods.validate(a.get("stack"))
				if not err:
					p["mods"] = a.stack.duplicate(true)
			"delete":
				parts.erase(id)
				return "" if not parts.is_empty() else "Keep one part or delete the model node."
			"duplicate":
				if not identifier(a.get("as")) or parts.has(a["as"]):
					return "Duplicate requires a new identifier in 'as'."
				id = a["as"]
				p = p.duplicate(true)
				parts[id] = p
				if a.has("finish"):
					p.m.fill(mat)
				err = change(p, a, range(p.v.size()))
			"transform":
				if not a.has("delta") and not a.has("rotate") and not a.has("scale"):
					return "Transform requires delta, rotate, or scale."
				var ids = range(p.v.size())
				if a.has("face"):
					ids = p.f[int(a.face)]
				elif a.has("edge"):
					ids = [int(a.edge[0]), int(a.edge[1])]
				elif a.has("vertex"):
					ids = [int(a.vertex)]
				err = change(p, a, ids)
			"finish":
				if not a.has("finish"):
					return "Choose a finish."
				if a.has("face"):
					p.m[int(a.face)] = mat
				else:
					p.m.fill(mat)
			"extrude", "inset":
				err = extrude(p, a)
			"bevel":
				err = fillet(p, a, feedback)
		# Direct mesh edits intentionally detach the parametric path. Rebuilding
		# later must never silently discard geometry or painted face slots.
		if a.op not in ["modifiers", "shade"] and not (a.op == "finish" and not a.has("face")):
			p.erase("tube")
			p.erase("rails")
		elif a.op == "finish" and p.has("rails"):
			p.rails.strips.fill(mat)
	if err:
		return err
	split_warped(parts[id])
	err = verify(parts[id], custom)
	if err:
		return err
	var nv = 0
	var nf = 0
	for p in parts.values():
		nv += p.v.size()
		nf += p.f.size()
	if parts.size() > MAX_PARTS or nv > TOTAL_VERTICES or nf > TOTAL_FACES:
		return "Document budget exceeded."
	return ""


static func plan(doc, ops, cache = null):
	if not ops is Array or ops.size() < 1 or ops.size() > 128:
		return fail("Use 1–128 operations.")
	var next = doc.duplicate(true)
	var last = ""
	var feedback = []
	for i in ops.size():
		var why = step(next, ops[i], feedback)
		if why:
			var result = fail(why)
			result["failed_index"] = i
			var op = ops[i].get("op") if ops[i] is Dictionary else null
			if op is String and OPTIONS.has(op):
				result["operation"] = op
				result["contract"] = Contracts.contract(op, OPTIONS[op])
			return result
		if ops[i].op != "material":
			last = ops[i].get("as", ops[i].part)
	if next.parts.is_empty():
		return fail("A document needs one part.")
	if not next.parts.has(last):
		last = next.parts.keys()[-1]
	var out = evaluate(next, cache)
	if out.has("error"):
		return out
	return {"doc": next, "part": last, "bevels": feedback}


static func palette(doc):
	var result = {}
	for key in FINISH:
		result[key] = Materials.built_in(FINISH[key])
	result.merge(doc.get("materials", {}))
	return result


static func recipe(doc, payload, cache = null):
	# GUI recipes may bundle multiple bounded MCP batches as one undoable edit.
	if not payload is Dictionary:
		return plan(doc, payload, cache)
	var batches = payload.get("batches")
	if payload.size() != 1 or not batches is Array or batches.is_empty() or batches.size() > 6:
		return fail("A recipe contains 1–6 operation batches.")
	var result = {"doc": doc}
	for i in batches.size():
		result = plan(result.doc, batches[i], cache)
		if result.has("error"):
			result["batch"] = i
			result.hint = "Batch %d: %s" % [i + 1, result.hint]
			return result
	return result


static func bake(doc, editable = true, native_shader = true, cache = null):
	var mesh = ArrayMesh.new()
	var groups = {}
	var styles = palette(doc)
	# TSCN sorts Dictionary keys. Evaluation owns the stable order.
	for entry in evaluate(doc, cache).shells:
		var p = entry.shell
		var normals = p.f.map(func(f): return normal(p, f))
		var smoothed = Finish.corner_normals(p, normals)
		var corner = 0
		var tiles = p.get("shading", Finish.SHADING).uv_scale
		for i in p.f.size():
			var f = p.f[i]
			var mat = p.m[i]
			if not groups.has(mat):
				groups[mat] = [[], [], [], [], []]
			var g = groups[mat]
			var n = normals[i]
			var mapped = styles[mat].type in Materials.Maps.TYPES
			var u = (Vector3.RIGHT if abs(n.y) > 0.9 else Vector3.UP.cross(n)).normalized()
			u = (u - n * u.dot(n)).normalized()
			var v = n.cross(u)
			var repeat = tiles
			if mapped:
				# Box projection: neighboring triangles use a common chart.
				# No import-specific UV transform is required by GLB clients.
				var axis = n.abs().max_axis_index()
				var projection = [Vector3.RIGHT, Vector3.UP, Vector3.BACK][axis] * signf(n[axis])
				u = Vector3.RIGHT if axis == 1 else Vector3.UP.cross(projection)
				v = projection.cross(u)
				repeat *= styles[mat].grain_scale / 64.0
			var offset = g[0].size()
			for id in f:
				var cn = smoothed[corner] if smoothed else n
				# Very high-valence fans can wrap past a hemisphere. Never
				# emit inverted normals, even if each intermediate edge passed.
				if cn.dot(n) < 0.05:
					cn = n
				g[0].append(p.v[id])
				g[1].append(cn)
				g[2].append(Vector2(p.v[id].dot(u), p.v[id].dot(v)) * repeat)
				if mapped:
					var t = v.cross(n).normalized()
					t = (t - cn * t.dot(cn)).normalized()
					g[4].append_array([t.x, t.y, t.z, 1.0])
				corner += 1
			for k in range(1, f.size() - 1):
				g[3].append_array([offset, offset + k + 1, offset + k])
	for mat in groups:
		var g = groups[mat]
		var arrays = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(g[0])
		arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array(g[1])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array(g[2])
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(g[3])
		if g[4]:
			arrays[Mesh.ARRAY_TANGENT] = PackedFloat32Array(g[4])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		var surface = mesh.get_surface_count() - 1
		mesh.surface_set_material(surface, Materials.make(mat, styles[mat], native_shader))
		mesh.surface_set_name(surface, mat)
	if editable:
		mesh.set_meta(KEY, doc)
	return mesh


static func summary(doc, cache = null):
	var out = evaluate(doc, cache)
	var result = {
		"vertices": out.vertices,
		"polygons": out.polygons,
		"triangles": 0,
		"parts": [],
		"evaluated_shells": out.shells.size()
	}
	var bounds = {}
	var whole = AABB()
	for entry in out.shells:
		var id = entry.part
		var p = entry.shell
		var box = AABB(p.v[0], Vector3.ZERO)
		for v in p.v:
			box = box.expand(v)
		whole = box if bounds.is_empty() else whole.merge(box)
		for f in p.f:
			result.triangles += f.size() - 2
		bounds[id] = bounds[id].merge(box) if bounds.has(id) else box
	for id in doc.parts:
		var p = doc.parts[id]
		var box = bounds[id]
		result.parts.append(
			{
				"part": id,
				"vertices": p.v.size(),
				"polygons": p.f.size(),
				"min": xyz(box.position),
				"max": xyz(box.end)
			}
		)
	result["min"] = xyz(whole.position)
	result["max"] = xyz(whole.end)
	return result

# Only for validated documents. No changes to the revision guard, model or
# saved mesh. These limits are charged on expanded geometry even in previews.
static func impact(before, after, info):
	var palette_before = palette(before)
	var palette_after = palette(after)
	var touched = []
	var limits = {}
	for id in after.parts:
		var part = after.parts[id]
		var dirty = not before.parts.has(id) or before.parts[id] != part
		var used = {}
		for key in part.m:
			if used.has(key):
				continue
			used[key] = true
			if palette_before.get(key) != palette_after[key]:
				dirty = true
			var kind = palette_after[key].type
			if kind == "Brushed":
				limits[key] = "V2 approximate grain"
			elif kind in Materials.Maps.TYPES:
				limits[key] = "mapped material requires raster"
			elif kind != "PBR":
				limits[key] = "shader requires raster"
		if dirty:
			touched.append(id)
	for id in before.parts:
		if not after.parts.has(id):
			touched.append(id)
	touched.sort()
	return {
		"affected_parts": touched,
		"expanded_budget": {
			"vertices": [info.vertices, TOTAL_VERTICES],
			"polygons": [info.polygons, TOTAL_FACES],
			"shells": [info.evaluated_shells, MAX_SHELLS]
		},
		"rt_material_limits": limits
	}


# Disposable offscreen snapshots only. UV projections and procedural local
# coordinates can change under modifiers, so keep those on the full bake.
static func linked_preview(doc, evaluated):
	if evaluated.has("error") or evaluated.shells.size() <= doc.parts.size():
		return []
	var styles = palette(doc)
	for part in doc.parts.values():
		if part.get("shading", Finish.SHADING).angle != 0:
			return []
		for key in part.m:
			if styles[key].type != "PBR":
				return []
	var ids = doc.parts.keys()
	ids.sort()
	var result = []
	for id in ids:
		var part = doc.parts[id].duplicate(true)
		var transforms = Mods.placements(part.get("mods", []))
		part.erase("mods")
		var base = empty()
		base.parts[id] = part
		base["materials"] = doc.get("materials", {})
		var mesh = bake(base, false)
		for tx in transforms:
			result.append({"mesh": mesh, "transform": tx, "part": id})
	if result.size() != evaluated.shells.size():
		return []
	return result
