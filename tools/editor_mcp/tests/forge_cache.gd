extends SceneTree
# Transaction-local evaluation, expanded budget and linked preview invariants.
const K = preload("res://addons/cage_forge/kernel.gd")
const D = preload("res://addons/cage_forge/document.gd")


func operations():
	return [
		{"op": "box", "part": "Fin", "size": [.45,.33,.16], "at": [1.4,0,.4], "finish": "bronze"},
		{"op": "modifiers", "part": "Fin", "stack": [
			{"kind": "Array", "count": 6, "offset": [0,.6,0]},
			{"kind": "Mirror", "axis": "x", "pivot": .1},
			{"kind": "Polar", "axis": "y", "origin": [.2,0,.3], "count": 8},
			{"kind": "Array", "count": 12, "offset": [1,0,0], "enabled": false},
		]}
	]


func run_batch(cached, linked):
	var cache = K.Evaluation.new() if cached else null
	var start = Time.get_ticks_usec()
	var result = K.plan(K.empty(), operations(), cache)
	assert(result.has("doc"))
	var info = K.summary(result.doc, cache)
	var evaluated = K.evaluate(result.doc, cache)
	var resources = K.linked_preview(result.doc, evaluated) if linked else []
	if resources.is_empty():
		var mesh = K.bake(result.doc, false, true, cache)
		assert(mesh.get_surface_count() == 1)
	var elapsed = Time.get_ticks_usec()-start
	assert(evaluated.shells.size()==96)
	assert(info.vertices==768 and info.evaluated_shells==96)
	if linked:
		assert(resources.size()==96)
	if cached:
		assert(cache.builds==1 and cache.hits==(2 if linked else 3))
	return elapsed


func _initialize():
	var cache = K.Evaluation.new()
	var result = K.plan(K.empty(), operations(), cache)
	assert(result.has("doc"))
	var doc = result.doc
	var before = var_to_bytes(doc)
	var full = K.bake(doc, true, true, cache)
	var plain = K.bake(doc, true)
	assert(full.get_meta(K.KEY)==doc and full.get_meta_list()==plain.get_meta_list())
	assert(full.get_surface_count()==plain.get_surface_count())
	for i in full.get_surface_count():
		assert(full.surface_get_name(i)==plain.surface_get_name(i))
		assert(full.surface_get_arrays(i)==plain.surface_get_arrays(i))
	var info = K.summary(doc,cache)
	assert(info==K.summary(doc))
	var impact = K.impact(K.empty(),doc,info)
	assert(impact.affected_parts==["Fin"] and impact.expanded_budget.shells==[96,768])
	var expanded = K.evaluate(doc,cache)
	var links = K.linked_preview(doc,expanded)
	assert(links.size()==96 and cache.builds==1 and cache.hits==3)
	for j in links.size():
		var entry = links[j]
		assert(entry.mesh==links[0].mesh)
		var shell = expanded.shells[j].shell
		for i in shell.v.size():
			var actual = entry.transform*doc.parts.Fin.v[i]
			assert(actual.distance_to(shell.v[i])<.00001)
		for f in shell.f.size():
			var expected = doc.parts.Fin.f[f].duplicate()
			if entry.transform.basis.determinant()<0:
				expected.reverse()
			assert(shell.f[f]==expected)
	assert(var_to_bytes(doc)==before)
	var old = doc.duplicate(true)
	doc.parts.Fin.mods[0].count=5
	assert(K.evaluate(doc,cache).shells.size()==80 and cache.builds==2)
	doc.parts.Fin.v[0].x+=.01
	assert(K.evaluate(doc,cache).shells[0].shell.v[0]==doc.parts.Fin.v[0] and cache.builds==3)
	doc.parts.Fin.shading=K.Finish.SHADING.duplicate()
	doc.parts.Fin.shading.uv_scale=2.
	assert(K.evaluate(doc,cache).shells.size()==80 and cache.builds==4)
	doc.parts.Fin.shading.angle=40.
	assert(K.linked_preview(doc,K.evaluate(doc,cache)).is_empty() and cache.builds==5)
	doc.parts.Fin.shading.angle=0.
	doc.materials={"Brush":K.Materials.DEFAULT.duplicate()}
	doc.materials.Brush.type="Brushed"
	doc.parts.Fin.m[0]="Brush"
	assert(K.linked_preview(doc,K.evaluate(doc,cache)).is_empty() and cache.builds==6)
	assert(K.impact(old,doc,K.summary(doc,cache)).rt_material_limits.has("Brush"))
	doc.materials.Brush.roughness=.15
	assert(K.evaluate(doc,cache).shells.size()==80 and cache.builds==7)
	doc.parts.Fin.mods[3].enabled=true
	assert(K.evaluate(doc,cache).has("error") and cache.result.is_empty())
	assert(K.evaluate(old,cache).shells.size()==96 and cache.builds==9)
	# Timings for investigation only. Run interleaved after warming all paths.
	var times = {"expanded":[],"cached":[],"linked":[]}
	for i in 12:
		var order = times.keys()
		if i%2:order.reverse()
		for path in order:
			var elapsed = run_batch(path!="expanded",path=="linked")
			if i>=2:times[path].append(elapsed)
	print("FORGE_PREVIEW_US ", JSON.stringify(times))
	print("FORGE CACHE PASS")
	quit()
