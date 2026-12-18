@tool
extends RefCounted
## Data-only interface. The optional Editor MCP add-on owns authorization,
## version checks, history registration, image conversion and transport.
const K = preload("kernel.gd")
const D = preload("document.gd")
const Take = preload("take_transaction.gd")
const Exporter = preload("exporter.gd")


static func source(ui, root, id):
	if not K.identifier(id):
		return ""
	var n = root.get_node_or_null(NodePath(id))
	return str(n.mesh.get_instance_id()) if D.eligible(root, n) else ""


static func inspect_model(ui, root, a):
	var id = a.get("model", "")
	if not id:
		id = ui.active
	if a.get("take","") and (not id or a.get("guard_only",false)):
		return K.fail("Inspecting a take needs a source model and a full response.")
	if a.get("at_frame",0)!=0 and not a.get("take",""):
		return K.fail("Inspect a named take to sample a frame.")
	var pair = a.get("measure")
	if pair != null and (a.get("guard_only", false) or not id):
		return K.fail("Measuring needs a model and cannot be combined with guard_only.")
	if a.get("tolerance") != null and pair == null:
		return K.fail("Specify a pair of faces to measure.")
	if a.get("guard_only", false):
		if not id:
			return {"models": D.list(root), "model": ""}
		var current = source(ui, root, id)
		if not current:
			return K.fail("Unknown Forge model: " + id)
		return {"model": id, "source_id": current}
	var status = {
		"models": D.list(root),
		"model": id,
		"takes": Take.identify(root,id) if root and id else [],
		"workspace_visible": ui.panel.is_visible_in_tree(),
		"finishes": K.FINISH.keys()
	}
	var s = ui.stage
	status["camera"] = s.camera_state()
	status["selection"] = {
		"model": ui.active,
		"part": ui.part,
		"mode": ui.mode,
		"view": s.view_name,
		"view_label": ui.camera_menu.get_item_text(ui.camera_menu.selected),
		"guides": s.show_guides
	}
	if ui.mode == "Face":
		status.selection["face"] = ui.face
	if ui.mode == "Edge":
		status.selection["edge"] = ui.edge
	if ui.mode == "Vertex":
		status.selection["vertex"] = ui.vertex
	if not id:
		return status
	var r = D.read(root, id)
	if r.has("error"):
		return r
	status["source_id"] = str(r.node.mesh.get_instance_id())
	if a.get("take",""):
		var take = Take.inspect_take(root,id,r.doc,a.take,a.get("at_frame",0))
		if take.has("error"):
			return take
		status["motion"] = take
	if pair != null:
		var measurement = measure(
			r.doc, pair, a.get("tolerance") if a.get("tolerance") != null else 0.0001
		)
		if measurement.has("error"):
			return measurement
		status["measurement"] = measurement
	status.merge(K.summary(r.doc))
	status["materials"] = r.doc.get("materials", {})
	status["finishes"] = K.palette(r.doc).keys()
	var part = a.get("part", "")
	if not part:
		return status
	if not r.doc.parts.has(part):
		return K.fail("Part not found. Use forge_inspect without part to list them.")
	var p = r.doc.parts[part]
	var start = int(a.get("offset", 0))
	var limit = int(a.get("limit", 48))
	if start < 0 or limit < 1 or limit > 128:
		return K.fail("Page requires offset >= 0 and limit 1–128.")
	var page = {
		"part": part, "offset": start, "vertices": [], "faces": [], "modifiers": p.get("mods", [])
	}
	page["shading"] = p.get("shading", K.Finish.SHADING)
	if p.has("tube"):
		page["tube"] = p.tube
	if p.has("rails"):
		page["rails"] = p.rails
	for i in range(start, mini(p.v.size(), start + limit)):
		page.vertices.append({"id": i, "position": K.xyz(p.v[i])})
	for i in range(start, mini(p.f.size(), start + limit)):
		page.faces.append(
			{
				"id": i,
				"indices": p.f[i],
				"normal": K.xyz(K.normal(p, p.f[i])),
				"center": K.xyz(K.center(p, p.f[i])),
				"finish": p.m[i]
			}
		)
	if start + limit < maxi(p.v.size(), p.f.size()):
		page["next_offset"] = start + limit
	status["geometry"] = page
	return status


# Pairwise source-face diagnostic, not a whole-model collision solver.
# Kernel polygons are convex. Use their actual edge axes, not matching
# AABBs (which report even diagonal corners that don't overlap).
static func overlaps(a, b, normal):
	for polygon in [a, b]:
		for i in polygon.size():
			var axis = normal.cross(polygon[i] - polygon[i - 1]).normalized()
			if axis.is_zero_approx():
				continue
			var low_a = INF
			var high_a = -INF
			var low_b = INF
			var high_b = -INF
			for v in a:
				var d = axis.dot(v - a[0])
				low_a = minf(low_a, d)
				high_a = maxf(high_a, d)
			for v in b:
				var d = axis.dot(v - a[0])
				low_b = minf(low_b, d)
				high_b = maxf(high_b, d)
			if minf(high_a, high_b) - maxf(low_a, low_b) <= 0.000001:
				return false
	return true


static func measure(doc, pair, tolerance):
	if not pair is Array or pair.size() != 2 or not K.number(tolerance, 0, 1.0):
		return K.fail("Choose two source faces and tolerance 0..1 in local units.")
	var normals = []
	var polygons = []
	var centers = []
	for ref in pair:
		if (
			not ref is Dictionary
			or not K.identifier(ref.get("part"))
			or not doc.parts.has(ref.part)
		):
			return K.fail("Use two existing source part names.")
		var p = doc.parts[ref.part]
		if not K.index(ref.get("face"), p.f.size()):
			return K.fail("Invalid source face. Reinspect the part after a topology edit.")
		var f = p.f[int(ref.face)]
		normals.append(K.normal(p, f))
		centers.append(K.center(p, f))
		polygons.append(f.map(func(id): return p.v[id]))
	if pair[0].part == pair[1].part and pair[0].face == pair[1].face:
		return K.fail("Select different source faces.")
	var n = normals[0]
	var angle = rad_to_deg(n.angle_to(normals[1]))
	var parallel = minf(angle, 180.0 - angle) <= 0.1
	var delta = centers[1] - centers[0]
	var maximum = 0.0
	for v in polygons[1]:
		maximum = maxf(maximum, absf(n.dot(v - polygons[0][0])))
	var overlap = overlaps(polygons[0], polygons[1], n) if parallel else null
	var near = parallel and overlap and maximum <= tolerance
	var warning = ""
	if near:
		warning = (
			"Overlapping, co-facing surfaces: inspect for flicker."
			if angle < 90
			else "Opposed faces in contact or nearly coincident."
		)
	return {
		"faces": pair,
		"space": "local_source",
		"center_distance": delta.length(),
		"normal_angle": angle,
		"signed_gap": n.dot(delta),
		"max_abs_gap": maximum,
		"projected_overlap": overlap,
		"tolerance": tolerance,
		"near_coplanar_overlap": near,
		"warning": warning
	}


static func view_model(ui, root, a):
	var result = D.read(root, a.get("model"))
	if result.has("error"):
		return result
	var part = a.get("part", "")
	var view = a.get("view", "Keep")
	if view != "Keep" and not view in ui.VIEWS + ["Other side"]:
		return K.fail("Unknown camera view.")
	var m = "Part"
	var f = -1
	var e = []
	var v = -1
	if a.get("source_id") and a.source_id != str(result.node.mesh.get_instance_id()):
		return {"error": "STALE_MODEL", "hint": "The source mesh changed; inspect it again."}
	var manual_span = a.get("frame_size")
	var manual_target = a.get("target")
	var eye = a.get("eye")
	var azimuth = a.get("azimuth")
	var elevation = a.get("elevation")
	var angles = azimuth != null or elevation != null
	var zoom = a.get("zoom", 1.0)
	var fov = a.get("fov")
	var perspective = view in ["Keep", "Studio"]
	if not K.number(zoom, 0.1, 20.0):
		return K.fail("Zoom must be 0.1–20.")
	if fov != null and (not perspective or not K.number(fov, 10.0, 100.0)):
		return K.fail("Choose a perspective camera with vertical fov 10–100 degrees.")
	if (
		angles
		and (
			not perspective or not K.number(azimuth, -360, 360) or not K.number(elevation, -90, 90)
		)
	):
		return K.fail(
			"Supply both azimuth (-360..360) and elevation (-90..90) with Keep or Studio."
		)
	if eye != null:
		if (
			not perspective
			or not K.vector(eye)
			or not K.vector(manual_target)
			or a.get("frame_part")
			or manual_span != null
			or angles
			or zoom != 1.0
		):
			return K.fail(
				"Use eye + target with Keep or Studio and optional fov, no other framing."
			)
		var direction = K.vec(eye) - K.vec(manual_target)
		manual_span = direction.length() * 2.0 * tan(deg_to_rad(fov if fov != null else 34.0) * 0.5)
		if not K.number(manual_span, 0.01, 40000.0):
			return K.fail("Eye and target need a nonzero separation giving frame_size 0.01–40000.")
	elif manual_span != null or manual_target != null:
		if (
			not K.vector(manual_target)
			or not K.number(manual_span, 0.01, 40000.0)
			or a.get("frame_part")
			or zoom != 1.0
		):
			return K.fail(
				"Use frame_size (0.01–40000) and target together, without frame_part or zoom."
			)
	var selectors = 0
	if a.get("face") != null:
		f = a.face
		m = "Face"
		selectors += 1
	if a.get("edge") != null:
		e = a.edge
		m = "Edge"
		selectors += 1
	if a.get("vertex") != null:
		v = a.vertex
		m = "Vertex"
		selectors += 1
	if selectors > 1 or (not part and (selectors or a.get("frame_part"))):
		return K.fail("Choose a part and at most one component.")
	if part:
		if not result.doc.parts.has(part):
			return K.fail("Unknown part.")
		var p = result.doc.parts[part]
		if (
			m == "Face" and not K.index(f, p.f.size())
			or m == "Edge" and K.edge_of(p, e).size() != 2
			or m == "Vertex" and not K.index(v, p.v.size())
		):
			return K.fail("Invalid component.")
	EditorInterface.set_main_screen_editor("Forge")
	if ui.active != a.model:
		ui.active = a.model
		ui.refresh(true)
	if part:
		ui.pick_exact(part, m, f, e, v)
	var stage = ui.stage
	if view != "Keep":
		stage.set_view(view, false)
	if eye != null or angles or fov != null:
		stage.perspective = true
		stage.vertical_fov = 34.0 if fov == null else fov
		stage.view_name = "Free"
		stage.view_changed.emit("Free")
		if eye != null:
			var dir = K.vec(eye) - K.vec(manual_target)
			stage.orbit = Vector2(atan2(dir.x, dir.z), atan2(dir.y, Vector2(dir.x, dir.z).length()))
		elif angles:
			stage.orbit = Vector2(deg_to_rad(azimuth), deg_to_rad(elevation))
		stage.sync()
	if manual_span != null:
		stage.target = K.vec(manual_target)
		stage.span = manual_span
		stage.manually_framed = true
	elif a.get("frame_part") or view != "Keep" or angles or fov != null:
		stage.fit(part if a.get("frame_part") else "")
		stage.manually_framed = a.get("frame_part", false) or angles
	if zoom != 1.0:
		stage.span = clampf(stage.span / zoom, 0.01, 40000.0)
		stage.manually_framed = true
	stage.show_guides = a.get("guides", true)
	stage.sync()
	return {
		"model": ui.active,
		"part": ui.part,
		"mode": ui.mode,
		"view": stage.view_name,
		"frame_size": stage.span,
		"target": K.xyz(stage.target),
		"camera": stage.camera_state()
	}


static func save_shot(ui, root, model, path, trace):
	if (
		EditorInterface.is_playing_scene()
		or ui.active != model
		or ui.stage.look.settings.mode != "Render"
	):
		return K.fail("Stop play and open the selected model in Render mode.")
	if not Exporter.path_valid(path, "tscn"):
		return K.fail("Choose a new project-local .tscn. No overwrites.")
	var data = D.read(root, model)
	if data.has("error"):
		return data
	if not D.consistent(data.node, data.doc):
		return K.fail("Source mesh changed outside Forge.")
	if trace and not ClassDB.class_exists("CagePathTracer3D"):
		return K.fail("This build has no FreeCager runtime trace node.")
	var stage = ui.stage
	var shot = Node3D.new()
	shot.name = model + "Shot"
	var mesh = MeshInstance3D.new()
	mesh.name = model
	mesh.mesh = K.bake(data.doc, false)
	var camera = stage.camera.duplicate(0)
	camera.name = "ForgeCamera"
	camera.current = true
	var nodes = [mesh, camera]
	for lamp in stage.look.lamps:
		nodes.append(lamp.duplicate(0))
	if stage.look.plane.visible:
		nodes.append(stage.look.plane.duplicate(0))
	if trace:
		var tracer = ClassDB.instantiate("CagePathTracer3D")
		tracer.name = "OptionalRuntimeTrace"
		tracer.call("set_mode", 2)
		tracer.call("set_max_trace_side", 720)
		nodes.append(tracer)
		# A huge infinite-looking plane is useful for raster framing but
		# too expensive for runtime tracing; bound the authored ground.
		if stage.look.plane.visible:
			nodes[-2].scale *= 0.15
	for n in nodes:
		shot.add_child(n)
		n.owner = shot
	var scene = PackedScene.new()
	var err = scene.pack(shot)
	if err == OK and Exporter.path_valid(path, "tscn"):
		err = ResourceSaver.save(scene, path)
	else:
		err = ERR_CANT_CREATE
	shot.free()
	if err != OK:
		return K.fail("Save render scene: " + error_string(err))
	EditorInterface.get_resource_filesystem().scan()
	return {"path": path, "runtime_trace_requested": trace, "editor_renderer": stage.look.method()}


static func request(ui, op, root, a):
	if op == "forge_capabilities":
		return K.capabilities(a.get("operation", ""))
	ui.refresh()
	if op == "forge_inspect":
		return inspect_model(ui, root, a)
	if op == "forge_render" and a.get("settings") == null:
		return ui.stage.look.report()
	if ui.stage.drag:
		return K.fail("Finish the current gesture before changing the model or camera.")
	if op == "forge_view":
		return view_model(ui, root, a)
	if op == "forge_render":
		if not a.settings is Dictionary:
			return K.fail("Expected look settings.")
		var err = ui.set_look(a.settings)
		if err:
			return K.fail(err)
		EditorInterface.set_main_screen_editor("Forge")
		return ui.stage.look.report()
	if a.get("source_id"):
		var current = D.read(root, a.get("model"))
		if current.has("error") or str(current.node.mesh.get_instance_id()) != a.source_id:
			return {"error": "STALE_MODEL", "hint": "The source mesh changed; inspect it again."}
	if op == "forge_take":
		return Take.new().prepare(root,a)
	if op == "forge_shot":
		return save_shot(ui, root, a.get("model"), a.get("path"), a.get("trace", false))
	if op == "forge_export":
		return Exporter.save(root, a.get("model"), a.get("path"))
	if op == "forge_edit":
		var preview = a.get("preview")
		if preview != null:
			if not a.get("dry_run", true) or not preview in ["model", "part", "camera"]:
				return K.fail("preview is for dry runs only. Choose model, part or camera.")
			if DisplayServer.get_name() == "headless":
				return {
					"error": "NO_DISPLAY", "hint": "Preview needs a graphical FreeCager editor."
				}
			if preview == "camera" and ui.active != a.get("model"):
				return K.fail("For camera preview, frame this model first with forge_view.")
		var tx = D.new()
		var focus = a.get("select_part", "")
		if focus == "@keep":
			if ui.active != a.get("model") or not ui.part:
				return K.fail("No part selected on this model. Specify select_part by name.")
			focus = ui.part
		var result = tx.prepare(
			root,
			a.get("model"),
			a.get("create", false),
			a.get("operations"),
			a.get("dry_run", true),
			false,
			focus
		)
		if result.has("error"):
			return result
		if a.get("dry_run", true):
			if preview != null:
				result["preview"] = preview
				result["_draft"] = tx.draft
				result["_evaluation"] = tx.draft_cache
			return result
		result["transaction"] = tx
		return result
	return K.fail("Unknown request.")
