extends SceneTree
## Regression tests for editor and MCP geometry, including the same
## cross-section counts and corner proportions as the lamp exercise.
const K = preload("res://addons/cage_forge/kernel.gd")
var failures = 0
var checks = 0


func check(passed, title):
	checks += 1
	if not passed:
		printerr("FAIL: ", title)
		failures += 1


func rails():
	var sections = []
	for row in [
		[-0.9, 0.28], [-0.71, 0.31], [-0.27, 0.375], [0.2, 0.354], [0.79, 0.294], [0.92, 0.274]
	]:
		var y = row[1]
		var z = y * 1.1
		var corners = [
			[-y, -z + 0.07],
			[-y + 0.07, -z],
			[y - 0.07, -z],
			[y, -z + 0.07],
			[y, z - 0.07],
			[y - 0.07, z],
			[-y + 0.07, z],
			[-y, z - 0.07]
		]
		sections.append({"x": row[0], "yz": corners})
	var op = {
		"op": "rails",
		"part": "Shell",
		"sections": sections,
		"strips": ["teal", "teal", "teal", "teal", "ice", "teal", "teal", "teal"]
	}
	var base = K.plan(K.empty(), [op]).doc
	var request = {"op": "rails", "part": "Shell", "replace": true, "steps": 4}
	var curved = K.plan(base, [request])
	check(curved.has("doc"), str(curved.get("hint", "curve")))
	if not curved.has("doc"):
		return
	var model = curved.doc.parts.Shell
	check(
		model.rails.sections == sections and model.rails.strips == op.strips,
		"controls and strips remain attached"
	)
	check(model.v.size() == 168 and K.valid(curved.doc), "six stations, twenty spans")
	for i in 6:
		for j in 8:
			check(model.v[i * 32 + j] == base.parts.Shell.v[i * 8 + j], "pinned authored corners")
			if i == 5:
				continue
			for k in range(1, 4):
				var mid = model.v[i * 32 + k * 8 + j]
				var a = base.parts.Shell.v[i * 8 + j]
				var b = base.parts.Shell.v[(i + 1) * 8 + j]
				check(mid.clamp(a.min(b), a.max(b)).is_equal_approx(mid), "no component overshoot")
	var linear = base.parts.Shell.v[8].lerp(base.parts.Shell.v[16], 0.5)
	check(model.v[48].distance_to(linear) > 0.001, "genuine curvature")
	var partial = K.plan(
		curved.doc, [{"op": "rails", "part": "Shell", "replace": true, "linear_spans": [1]}]
	)
	check(
		partial.has("doc") and partial.doc.parts.Shell.v.size() == 144,
		"leave one interval straight"
	)
	check(
		partial.doc.parts.Shell.v[40] == base.parts.Shell.v[16],
		"no extra rings in straight interval"
	)
	var restored = K.plan(
		partial.doc,
		[{"op": "rails", "part": "Shell", "replace": true, "steps": 1, "linear_spans": []}]
	)
	check(restored.doc == base, "roundtrip to unchanged linear form")
	for extra in [
		{"steps": 0},
		{"steps": 9},
		{"steps": 3.2},
		{"linear_spans": [-1]},
		{"linear_spans": [5]},
		{"linear_spans": [1, 1]},
		{"linear_spans": "0"},
		{"sections": [{}, {}]}
	]:
		var bad = request.duplicate(true)
		bad.merge(extra, true)
		var result = K.plan(base, [bad])
		check(
			result.has("error") and not result.has("doc") and base.parts.Shell.v.size() == 48,
			"reject invalid curve atomically"
		)
	var m = curved.doc.duplicate(true)
	m.parts.Shell.rails.steps = 5
	check(not K.valid(m), "invalid control count on reload")


func fillets():
	var base = K.plan(K.empty(), [{"op": "box", "part": "Panel"}]).doc
	var single = {"op": "bevel", "part": "Panel", "edge": [0, 1], "width": 0.05}
	var multi = {
		"op": "bevel",
		"part": "Panel",
		"edges": [[0, 1], [1, 2]],
		"width": 0.06,
		"segments": 3,
		"finish": "steel"
	}
	var legacy = K.plan(base, [single])
	check(legacy.has("doc") and legacy.doc.parts.Panel.v.size() == 10, "one strip as before")
	for n in range(1, 9):
		var arc = single.duplicate()
		arc["segments"] = n
		var one = K.plan(base, [arc])
		check(one.has("doc"), "arc %d: %s" % [n, one.get("hint", "")])
		if one.has("doc"):
			check(one.doc.parts.Panel.f.size() == 6 + n and K.valid(one.doc), "inward arc strips")
			var tangent = legacy.doc.parts.Panel.v.slice(6)
			for v in tangent:
				check(
					one.doc.parts.Panel.v.any(func(x): return x.distance_to(v) < 0.00001),
					"arc endpoints fixed"
				)
		for path in [[[0, 1], [1, 2]], [[0, 1], [1, 2], [2, 3], [3, 0]], [[1, 2], [0, 1], [3, 2]]]:
			var op = multi.duplicate()
			op.edges = path
			op.segments = n
			var result = K.plan(base, [op])
			check(result.has("doc"), "arc strips %d: %s %s" % [n, path, result.get("hint", "")])
			if result.has("doc"):
				var p = result.doc.parts.Panel
				check(
					p.m.count("steel") == path.size() * n and K.valid(result.doc),
					"mitre and finish count"
				)
				check(
					p.v.all(func(v): return v.abs()[v.abs().max_axis_index()] <= 0.50001),
					"inward only"
				)
	var lamp = (
		K
		. plan(
			K.empty(),
			[
				{
					"op": "profile",
					"part": "Panel",
					"outline":
					[
						[-0.55, 0.410],
						[0.36, 0.410],
						[0.53, 0.47],
						[0.53, 0.62],
						[0.41, 0.671],
						[-0.45, 0.671],
						[-0.55, 0.611]
					],
					"depth": 0.055,
					"at": [0, 0, 0.405]
				},
				{"op": "modifiers", "part": "Panel", "stack": [{"kind": "Mirror", "axis": "z"}]}
			]
		)
		. doc
	)
	for path in [[[11, 12]], [[10, 11], [11, 12]], [[11, 12], [12, 13]]]:
		var op = multi.duplicate()
		op.width = 0.012
		op.edges = path
		var result = K.plan(lamp, [op])
		check(
			result.has("doc") and K.valid(result.doc),
			"mirrored lamp %s %s" % [path, result.get("hint", "")]
		)
		if result.has("doc"):
			check(K.summary(result.doc).max == K.summary(lamp).max, "mounted lamp extents")
	var snapshot = base.duplicate(true)
	for extras in [
		{"edges": []},
		{"edges": [[0, 1], [1, 0]]},
		{"edges": [[0, 1], [2, 3]]},
		{"edges": [[0, 1], [1, 2], [1, 5]]},
		{"edges": [[0, 1], [1, 3]]},
		{"edges": [[0, 1.3]]},
		{"edges": [[0, 999]]},
		{"edges": null},
		{"edge": [0, 1]},
		{"width": 0},
		{"width": 5.0},
		{"clamp": 1},
		{"segments": 1.5},
		{"segments": 9}
	]:
		var bad = multi.duplicate(true)
		bad.merge(extras, true)
		var result = K.plan(base, [{"op": "finish", "part": "Panel", "finish": "oxide"}, bad])
		check(
			(
				result.has("error")
				and result.failed_index == 1
				and not result.has("doc")
				and base == snapshot
			),
			"reject and roll back invalid bevel " + str(extras)
		)
	multi.width = 2.0
	multi["clamp"] = true
	var limited = K.plan(base, [multi])
	check(
		limited.has("doc") and limited.bevels[0].clamped and limited.bevels[0].width < 2.0,
		"opt-in clamp and actual width"
	)


func _init():
	rails()
	fillets()
	print("WORKFLOW ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
