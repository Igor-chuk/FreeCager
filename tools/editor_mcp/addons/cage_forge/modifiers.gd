@tool
extends RefCounted
## Pure, ordered non-destructive duplication of closed shells.
## "Mirror" retains its source, does not weld on the mirror plane.
## "Array" counts the source as instance 1. Both operate in model coordinates.
const MAX_STACK = 6
const ALLOWED = {
	"Mirror": ["kind", "enabled", "axis", "pivot"],
	"Polar": ["kind", "enabled", "count", "axis", "origin"],
	"Array": ["kind", "enabled", "count", "offset"],
}


static func amount(x):
	return (x is int or x is float) and is_finite(x) and abs(x) <= 10000


static func vector(x):
	return x is Array and x.size() == 3 and amount(x[0]) and amount(x[1]) and amount(x[2])


static func vec(x):
	return Vector3(x[0], x[1], x[2])


static func validate(stack):
	if not stack is Array or stack.size() > MAX_STACK:
		return "Choose at most six ordered modifiers."
	for m in stack:
		if (
			not m is Dictionary
			or not m.get("kind") is String
			or not ALLOWED.has(m.kind)
			or not m.get("enabled", true) is bool
		):
			return "Modifier requires Mirror, Array or Polar and an optional boolean enabled."
		for key in m:
			if key not in ALLOWED[m.kind]:
				return "Unsupported modifier field: " + str(key)
		if m.kind == "Mirror":
			if m.get("axis") not in ["x", "y", "z"] or not amount(m.get("pivot", 0)):
				return "Mirror expects axis x/y/z and an optional plane coordinate."
		elif m.kind == "Polar":
			var n = m.get("count")
			if (
				not amount(n)
				or n != int(n)
				or n < 2
				or n > 32
				or m.get("axis") not in ["x", "y", "z"]
				or not vector(m.get("origin"))
			):
				return "Polar expects 2–32 copies, axis x/y/z and an XYZ origin."
		else:
			var n = m.get("count")
			if (
				not amount(n)
				or n != int(n)
				or n < 2
				or n > 12
				or not vector(m.get("offset"))
				or vec(m.offset).is_zero_approx()
			):
				return "Array expects count 2–12 and a nonzero XYZ offset."
	return ""


static func shells(source, limit):
	var list = [source]
	var stack = source.get("mods", [])
	var error = validate(stack)
	if error:
		return {"error": error}
	for m in stack:
		if not m.get("enabled", true):
			continue
		var n = 2 if m.kind == "Mirror" else int(m.count)
		if list.size() * n > limit:
			return {"error": "Modifier stack exceeds the evaluated shell budget."}
		var copies = list.size()
		for i in range(1, n):
			for j in copies:
				var p = list[j].duplicate(true)
				if m.kind == "Mirror":
					var axis = ["x", "y", "z"].find(m.axis)
					for k in p.v.size():
						var v = p.v[k]
						v[axis] = 2.0 * m.get("pivot", 0) - v[axis]
						p.v[k] = v
					for f in p.f:
						f.reverse()
				elif m.kind == "Polar":
					var center = vec(m.origin)
					var axis = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]["xyz".find(m.axis)]
					var turn = Basis(axis, TAU * i / n)
					for k in p.v.size():
						p.v[k] = center + turn * (p.v[k] - center)
				else:
					var d = vec(m.offset) * i
					for k in p.v.size():
						p.v[k] += d
				list.append(p)
	return {"shells": list}

# Called only after shells has validated the stack and the *expanded* budget.
# Composition is in model space. The determinant controls per-draw winding.
static func placements(stack):
	var result: Array[Transform3D] = [Transform3D.IDENTITY]
	for m in stack:
		if not m.get("enabled", true):
			continue
		var count = 2 if m.kind == "Mirror" else int(m.count)
		var copies = result.size()
		for i in range(1, count):
			var tx := Transform3D.IDENTITY
			if m.kind == "Mirror":
				var axis = ["x", "y", "z"].find(m.axis)
				var scale := Vector3.ONE
				scale[axis] = -1
				tx.basis = Basis.from_scale(scale)
				tx.origin[axis] = 2.0 * m.get("pivot", 0)
			elif m.kind == "Polar":
				var center = vec(m.origin)
				var axis = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]["xyz".find(m.axis)]
				tx.basis = Basis(axis, TAU * i / count)
				tx.origin = center - tx.basis * center
			else:
				tx.origin = vec(m.offset) * i
			for j in copies:
				result.append(tx * result[j])
	return result
