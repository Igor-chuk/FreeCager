@tool
extends RefCounted
## Data-only interface. The optional Editor MCP add-on owns authorization,
## version checks, history registration, image conversion and transport.
const K = preload("kernel.gd")
const D = preload("document.gd")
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
		"workspace_visible": ui.panel.is_visible_in_tree(),
		"finishes": K.FINISH.keys()
	}
	var s = ui.stage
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
	var manual_span = a.get("frame_size")
	var manual_target = a.get("target")
	if manual_span != null or manual_target != null:
		if (
			not K.vector(manual_target)
			or not K.number(manual_span, 0.01, 40000.0)
			or view not in ["Front", "Side", "Other side", "Rear", "Top"]
			or a.get("frame_part")
		):
			return K.fail(
				"Exact framing needs an orthographic view, positive frame_size and XYZ target."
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
	if view != "Keep":
		ui.stage.set_view(view, manual_span == null)
	if manual_span != null:
		ui.stage.target = K.vec(manual_target)
		ui.stage.span = manual_span
		ui.stage.manually_framed = true
	if a.get("frame_part"):
		ui.stage.call_deferred("fit", part)
	ui.stage.show_guides = a.get("guides", true)
	ui.stage.sync()
	return {
		"model": ui.active,
		"part": ui.part,
		"mode": ui.mode,
		"view": ui.stage.view_name,
		"frame_size": ui.stage.span,
		"target": K.xyz(ui.stage.target),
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
	if op == "forge_shot":
		return save_shot(ui, root, a.get("model"), a.get("path"), a.get("trace", false))
	if op == "forge_export":
		return Exporter.save(root, a.get("model"), a.get("path"))
	if op == "forge_edit":
		var tx = D.new()
		var result = tx.prepare(
			root,
			a.get("model"),
			a.get("create", false),
			a.get("operations"),
			a.get("dry_run", true)
		)
		if result.has("error") or a.get("dry_run", true):
			return result
		result["transaction"] = tx
		return result
	return K.fail("Unknown request.")
