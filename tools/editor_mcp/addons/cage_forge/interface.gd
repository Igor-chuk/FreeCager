@tool
extends RefCounted
## Data-only interface. The optional Editor MCP add-on owns authorization,
## version checks, history registration, image conversion and transport.
const K = preload("kernel.gd")
const D = preload("document.gd")
const Exporter = preload("exporter.gd")


static func inspect_model(ui, root, a):
	var id = a.get("model", "")
	if not id:
		id = ui.active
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
	var page = {"part": part, "offset": start, "vertices": [], "faces": []}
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
	if view != "Keep" and not view in ui.VIEWS:
		return K.fail("Unknown camera view.")
	var m = "Part"
	var f = -1
	var e = []
	var v = -1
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
		ui.stage.set_view(view)
	if a.get("frame_part"):
		ui.stage.call_deferred("fit", part)
	ui.stage.show_guides = a.get("guides", true)
	ui.stage.sync()
	return {"model": ui.active, "part": ui.part, "mode": ui.mode, "view": ui.stage.view_name}


static func request(ui, op, root, a):
	ui.refresh()
	if op == "forge_inspect":
		return inspect_model(ui, root, a)
	if ui.stage.drag:
		return K.fail("Finish the current gesture before changing the model or camera.")
	if op == "forge_view":
		return view_model(ui, root, a)
	if a.get("source_id"):
		var current = D.read(root, a.get("model"))
		if current.has("error") or str(current.node.mesh.get_instance_id()) != a.source_id:
			return {"error": "STALE_MODEL", "hint": "The source mesh changed; inspect it again."}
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
