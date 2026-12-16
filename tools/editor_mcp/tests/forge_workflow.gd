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


func _init():
	rails()
	print("WORKFLOW ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
