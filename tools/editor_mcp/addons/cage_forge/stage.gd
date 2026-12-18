@tool
extends Control
## Studio camera only. Authoring takes place on the active scene's mesh.
const K = preload("kernel.gd")
const Look = preload("look.gd")
signal picked(part, face, edge, vertex)
signal dragged(part, delta)
signal shortcut(key)
signal view_changed(view)
const ACCENT = Color("69e2d5")
var look = Look.new()
var pending = {}
var viewport: SubViewport
var camera: Camera3D
var display: MeshInstance3D
var grid: MeshInstance3D
var overlay: Control
var reference: TextureRect
var reference_scale = 0.94
var reference_offset = Vector2.ZERO
var doc = K.empty()
var evaluated = []
var chosen = ""
var mode = "Part"
var face = -1
var edge = []
var vertex = -1
var orbit = Vector2(-0.57, 0.31)
var target = Vector3.ZERO
var span = 4.0
var perspective = true
var vertical_fov = 34.0
var manually_framed = false
var drag = ""
var start = Vector2.ZERO
var previous = Vector2.ZERO
var axis = -1
var snap = 0.05
var show_guides = true
var view_name = "Studio"


func _ready():
	clip_contents = true
	focus_mode = FOCUS_ALL
	mouse_filter = MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(185, 160)
	size_flags_horizontal = SIZE_EXPAND_FILL
	size_flags_vertical = SIZE_EXPAND_FILL
	var holder = SubViewportContainer.new()
	add_child(holder)
	holder.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	holder.mouse_filter = MOUSE_FILTER_IGNORE
	holder.stretch = true
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	viewport.msaa_3d = Viewport.MSAA_4X
	holder.add_child(viewport)
	# Keep GUI events in this Control, never in editor/game viewports.
	holder.mouse_filter = MOUSE_FILTER_IGNORE
	look.create(viewport)
	camera = Camera3D.new()
	camera.environment = look.environment
	camera.current = true
	viewport.add_child(camera)
	display = MeshInstance3D.new()
	viewport.add_child(display)
	grid = MeshInstance3D.new()
	viewport.add_child(grid)
	var lines = ImmediateMesh.new()
	var mat = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	lines.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for i in range(-16, 17):
		lines.surface_set_color(Color("4a5362") if i % 4 == 0 else Color("333a46"))
		lines.surface_add_vertex(Vector3(i, 0, -16))
		lines.surface_add_vertex(Vector3(i, 0, 16))
		lines.surface_add_vertex(Vector3(-16, 0, i))
		lines.surface_add_vertex(Vector3(16, 0, i))
	lines.surface_end()
	grid.mesh = lines
	reference = TextureRect.new()
	reference.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	reference.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	reference.mouse_filter = MOUSE_FILTER_IGNORE
	reference.modulate.a = 0.4
	add_child(reference)
	reference.set_anchors_and_offsets_preset(PRESET_TOP_LEFT)
	overlay = Control.new()
	add_child(overlay)
	overlay.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	overlay.mouse_filter = MOUSE_FILTER_IGNORE
	overlay.draw.connect(_draw_overlay)
	resized.connect(_resize)
	focus_exited.connect(cancel)
	sync()


func bind_model(mesh, data, frame, cache = null):
	display.mesh = mesh
	doc = data
	evaluated = K.evaluate(data, cache).get("shells", [])
	if mesh:
		var b = mesh.get_aabb()
		look.fit(b)
		var unit = pow(10.0, floor(log(maxf(b.size.length(), 0.001)) / log(10.0))) * 0.25
		grid.scale = Vector3.ONE * unit
		grid.position = Vector3(b.get_center().x, b.position.y - unit * 0.02, b.get_center().z)
	if frame:
		fit()
	sync()


func fit(part = ""):
	manually_framed = false
	var b = display.mesh.get_aabb() if display.mesh else AABB(Vector3(-1, -1, -1), Vector3.ONE * 2)
	if doc.parts.has(part):
		var first = true
		for entry in evaluated:
			if entry.part != part:
				continue
			for v in entry.shell.v:
				b = AABB(v, Vector3.ZERO) if first else b.expand(v)
				first = false
	target = b.get_center()
	var aspect = maxf(size.x / maxf(1, size.y), 0.1)
	var basis = camera.transform.basis
	var extent = b.size.dot(basis.y.abs())
	var width = b.size.dot(basis.x.abs())
	span = maxf(0.01, maxf(extent, width / aspect) * 1.15)
	if perspective and not doc.parts.is_empty():
		# Fit actual geometry to the frustum, including depth, not the
		# corners of an axis-aligned box around a swept / diagonal hull.
		span = 0.01
		var fov = tan(deg_to_rad(camera.fov) * 0.5)
		for entry in evaluated:
			if not part.is_empty() and entry.part != part:
				continue
			for v in entry.shell.v:
				var q = (v - target) * basis
				span = maxf(span, 2.0 * (q.z * fov + maxf(absf(q.x) / aspect, absf(q.y)) * 1.18))
	sync()


func set_view(which, refit = true):
	vertical_fov = 34.0
	view_name = which
	view_changed.emit(view_name)
	perspective = which == "Studio"
	match which:
		"Studio":
			orbit = Vector2(-0.57, 0.31)
		"Front":
			orbit = Vector2(-PI / 2, 0)
		"Rear":
			orbit = Vector2(PI / 2, 0)
		"Side":
			orbit = Vector2.ZERO
		"Other side":
			orbit = Vector2(PI, 0)
		"Top":
			orbit = Vector2(0, PI / 2)
	sync()
	if refit:
		fit()


func _resize():
	if not manually_framed and not drag and is_instance_valid(display):
		fit.call_deferred()
	sync_reference()


func sync_reference():
	if not is_instance_valid(reference):
		return
	reference.size = size * reference_scale
	reference.position = (size - reference.size) * 0.5 + reference_offset


func sync():
	if not is_instance_valid(camera):
		return
	var radius = display.mesh.get_aabb().size.length() if display.mesh else 1.0
	camera.fov = vertical_fov
	camera.projection = (
		Camera3D.PROJECTION_PERSPECTIVE if perspective else Camera3D.PROJECTION_ORTHOGONAL
	)
	camera.size = span
	var distance = (
		span / (2 * tan(deg_to_rad(camera.fov) * 0.5))
		if perspective
		else maxf(span * 2, radius * 2)
	)
	camera.near = maxf(0.0001, span / 1000)
	camera.far = maxf(distance + radius * 8.0, span * 10)
	var basis = Basis(Vector3.UP, orbit.x) * Basis(Vector3.RIGHT, -orbit.y)
	camera.transform = Transform3D(basis, target + basis.z * distance)
	grid.visible = perspective and show_guides and look.settings.mode == "Model"
	sync_reference()
	overlay.queue_redraw()


func camera_state():
	return {
		"view": view_name,
		"projection": "perspective" if perspective else "orthographic",
		"eye": K.xyz(camera.position),
		"target": K.xyz(target),
		"frame_size": span,
		"fov": vertical_fov if perspective else null,
		"azimuth": rad_to_deg(orbit.x),
		"elevation": rad_to_deg(orbit.y),
		"viewport": [viewport.size.x, viewport.size.y]
	}


# Freeze an independent copy of the Forge camera/mesh/lights. Do not
# draw synchronously from the editor tick or change the real viewport.
func begin_render(resolution, revision, draft = {}, info = {}, cache = null):
	if not pending.is_empty():
		return {"error": "RENDER_BUSY", "hint": "A Forge snapshot is in progress."}
	var output = SubViewport.new()
	output.size = resolution
	output.msaa_3d = viewport.msaa_3d
	output.own_world_3d = true
	output.render_target_update_mode = SubViewport.UPDATE_ONCE
	viewport.add_child(output)
	var lens = camera.duplicate(0)
	var report = camera_state()
	if draft.is_empty():
		for node in [display, grid, look.plane] + look.lamps:
			output.add_child(node.duplicate(0))
	else:
		_install_draft(output, lens, report, draft, info, cache)
	output.add_child(lens)
	lens.current = true
	var ticket = Crypto.new().generate_random_bytes(16).hex_encode()
	pending = {
		"ticket": ticket, "output": output, "guard": revision, "camera": report, "draft_info": info
	}
	RenderingServer.frame_post_draw.connect(_rendered.bind(ticket), CONNECT_ONE_SHOT)
	get_tree().create_timer(12.0).timeout.connect(_expire_render.bind(ticket), CONNECT_ONE_SHOT)
	return {"pending_render": ticket}


# Render a proposed edit without selecting its model, changing the studio
# camera/lighting, or committing to the mesh and undo history.
func _install_draft(output, lens, report, draft, info, cache = null):
	var local = draft
	if info.preview == "part":
		local = K.empty()
		local["materials"] = draft.get("materials", {})
		local.parts[info.part] = draft.parts[info.part]
	var expanded = K.evaluate(local, cache)
	var linked = []
	var use_links = "--cage-forge-linked-preview" in OS.get_cmdline_user_args()
	if Engine.is_editor_hint():
		var prefs = EditorInterface.get_editor_settings()
		if prefs.has_setting("forge/preview/linked_drafts"):
			use_links = use_links or prefs.get_setting("forge/preview/linked_drafts")
	if use_links:
		linked = K.linked_preview(local, expanded)
	var bounds := AABB()
	if linked.is_empty():
		var prop = MeshInstance3D.new()
		prop.mesh = K.bake(local, false, true, cache)
		output.add_child(prop)
		bounds = prop.mesh.get_aabb()
	else:
		for entry in linked:
			var prop = MeshInstance3D.new()
			prop.mesh = entry.mesh
			prop.transform = entry.transform
			output.add_child(prop)
		# Match the full bake framing using the actual expanded vertices.
		bounds = AABB(expanded.shells[0].shell.v[0], Vector3.ZERO)
		for entry in expanded.shells:
			for vertex in entry.shell.v:
				bounds = bounds.expand(vertex)
	report["linked_shells"] = linked.size()
	report["evaluation_hits"] = cache.hits if cache != null else 0
	var rig = Look.new()
	rig.create(output)
	rig.configure(look.settings)
	rig.fit(bounds)
	lens.environment = rig.environment
	report.viewport = [output.size.x, output.size.y]
	if info.preview == "camera":
		return
	var focus = bounds.get_center()
	var axes = lens.transform.basis
	var aspect = float(output.size.x) / output.size.y
	var tangent = tan(deg_to_rad(lens.fov) * 0.5)
	var scale = 0.01
	for item in expanded.shells:
		for v in item.shell.v:
			var q = (v - focus) * axes
			var projected = maxf(absf(q.x) / aspect, absf(q.y)) * 1.16
			scale = maxf(scale, 2.0 * (projected + (q.z * tangent if perspective else 0.0)))
	var distance = (
		scale / (2.0 * tangent) if perspective else maxf(scale * 2.0, bounds.size.length() * 2.0)
	)
	var eye = focus + axes.z * distance
	lens.transform = Transform3D(axes, eye)
	lens.size = scale
	lens.near = maxf(0.0001, scale / 1000)
	lens.far = maxf(distance + bounds.size.length() * 8.0, scale * 10)
	report.eye = K.xyz(eye)
	report.target = K.xyz(focus)
	report.frame_size = scale


func _expire_render(ticket):
	if pending.get("ticket") == ticket:
		if pending.has("output"):
			pending.output.queue_free()
		pending.clear()


func _rendered(ticket):
	if pending.get("ticket") != ticket:
		return
	pending["image"] = pending.output.get_texture().get_image()
	pending.output.queue_free()
	pending.erase("output")


func take_render(ticket):
	if not ticket is String or pending.get("ticket") != ticket:
		return {"error": "NO_RENDER", "hint": "Snapshot expired. Request a new one."}
	if not pending.has("image"):
		return {"pending_render": ticket}
	var result = pending
	pending = {}
	result.erase("ticket")
	return result


func select(part, m, f = -1, e = [], v = -1):
	chosen = part
	mode = m
	face = f
	edge = e
	vertex = v
	overlay.queue_redraw()


func hit(pos):
	if not display.mesh:
		return {}
	var origin = camera.project_ray_origin(pos)
	var ray = camera.project_ray_normal(pos)
	var best = INF
	var found = {}
	for entry in evaluated:
		if not entry.original and mode != "Part":
			continue
		var id = entry.part
		var p = entry.shell
		for i in p.f.size():
			var f = p.f[i]
			for k in range(1, f.size() - 1):
				var point = Geometry3D.ray_intersects_triangle(
					origin, ray, p.v[f[0]], p.v[f[k]], p.v[f[k + 1]]
				)
				if point != null and point.distance_squared_to(origin) < best:
					best = point.distance_squared_to(origin)
					found = {"part": id, "face": i, "instance": not entry.original}
	if not found:
		return {}
	if found.instance:
		return {"part": found.part, "face": -1, "edge": [], "vertex": -1}
	var p = doc.parts[found.part]
	var f = p.f[found.face]
	var d = INF
	var de = INF
	for i in f.size():
		var a = camera.unproject_position(p.v[f[i]])
		var b = camera.unproject_position(p.v[f[i - 1]])
		if pos.distance_to(a) < d:
			d = pos.distance_to(a)
			found["vertex"] = f[i]
		var point = Geometry2D.get_closest_point_to_segment(pos, a, b)
		if pos.distance_to(point) < de:
			de = pos.distance_to(point)
			found["edge"] = [f[i - 1], f[i]]
	return found


func _movement(dx, fine):
	var delta = (camera.basis.x * dx.x - camera.basis.y * dx.y) * span / maxf(size.y, 1)
	if axis >= 0:
		var along = Vector3.ZERO
		along[axis] = delta[axis]
		delta = along
	if snap > 0 and not fine:
		delta = delta.snapped(Vector3.ONE * snap)
	return delta


func _draw_overlay():
	if not is_instance_valid(camera) or not show_guides or look.settings.mode == "Render":
		return
	if doc.parts.has(chosen) and (mode == "Part" or drag == "move"):
		var p = doc.parts[chosen]
		var moving = drag == "move" and start.distance_to(previous) > 4
		var delta = (
			_movement(previous - start, Input.is_key_pressed(KEY_SHIFT)) if moving else Vector3.ZERO
		)
		var rect = Rect2(camera.unproject_position(p.v[0] + delta), Vector2.ZERO)
		for point in p.v:
			rect = rect.expand(camera.unproject_position(point + delta))
		rect = rect.grow(6.0)
		if mode == "Part":
			for x in [-1, 1]:
				for y in [-1, 1]:
					var corner = rect.get_center() + Vector2(x, y) * rect.size * 0.5
					overlay.draw_line(corner, corner - Vector2(9 * x, 0), ACCENT, 1.5)
					overlay.draw_line(corner, corner - Vector2(0, 9 * y), ACCENT, 1.5)
		if moving:
			var ids = range(p.v.size())
			if mode == "Face" and face >= 0:
				ids = p.f[face]
			if mode == "Edge":
				ids = edge
			if mode == "Vertex":
				ids = [vertex]
			for i in ids:
				overlay.draw_circle(camera.unproject_position(p.v[i] + delta), 2.5, ACCENT)
			overlay.draw_string(
				get_theme_default_font(),
				Vector2(14, size.y - 16),
				"Δ  %.3f   %.3f   %.3f" % K.xyz(delta),
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				13,
				ACCENT
			)
	if doc.parts.has(chosen) and mode != "Part":
		var p = doc.parts[chosen]
		for i in p.f.size():
			var f = p.f[i]
			var toward = camera.position - p.v[f[0]] if perspective else camera.basis.z
			if K.normal(p, f).dot(toward) <= 0:
				continue
			var points = PackedVector2Array()
			for j in f:
				if not camera.is_position_behind(p.v[j]):
					points.append(camera.unproject_position(p.v[j]))
			if points.size() != f.size():
				continue
			if face == i and mode == "Face":
				overlay.draw_colored_polygon(points, Color(ACCENT, 0.28))
			points.append(points[0])
			overlay.draw_polyline(
				points,
				ACCENT if face == i and mode == "Face" else Color("93b3ca85"),
				1.8 if face == i else 1.0,
				true
			)
			if mode == "Vertex":
				for point in points:
					overlay.draw_circle(point, 3, Color("d8e6ff"))
		if mode == "Vertex" and vertex >= 0 and vertex < p.v.size():
			overlay.draw_circle(camera.unproject_position(p.v[vertex]), 6, ACCENT)
		if mode == "Edge" and edge.size() == 2 and edge.max() < p.v.size():
			overlay.draw_line(
				camera.unproject_position(p.v[edge[0]]),
				camera.unproject_position(p.v[edge[1]]),
				ACCENT,
				4,
				true
			)
	var font = get_theme_default_font()
	overlay.draw_string(
		font,
		Vector2(14, 24),
		view_name.to_upper() + "  /  " + ("PERSPECTIVE" if perspective else "ORTHO"),
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		12,
		Color("b1c1d9")
	)
	var o = Vector2(size.x - 48, 48)
	for i in 3:
		var tint = [Color("f89189"), Color("92d593"), Color("8abafa")][i]
		var dir = Vector2(camera.basis.x[i], -camera.basis.y[i])
		if dir.length() > 0.08:
			overlay.draw_line(o, o + dir * 22, tint, 2, true)
			overlay.draw_string(
				font,
				o + dir * 31 + Vector2(-4, 4),
				"XYZ"[i],
				HORIZONTAL_ALIGNMENT_LEFT,
				-1,
				11,
				tint
			)
	if drag == "move" and start.distance_to(previous) > 4:
		overlay.draw_line(start, previous, ACCENT, 2, true)


func cancel():
	drag = ""
	if is_instance_valid(overlay):
		overlay.queue_redraw()


func _gui_input(event):
	if (
		event is InputEventKey
		and event.pressed
		and not event.echo
		and not event.ctrl_pressed
		and not event.meta_pressed
		and not event.alt_pressed
	):
		if event.keycode == KEY_ESCAPE:
			cancel()
		elif (
			event.keycode
			in [
				KEY_1,
				KEY_2,
				KEY_3,
				KEY_4,
				KEY_E,
				KEY_I,
				KEY_B,
				KEY_F,
				KEY_D,
				KEY_X,
				KEY_Y,
				KEY_Z,
				KEY_H
			]
		):
			shortcut.emit(event.keycode)
		else:
			return
		accept_event()
	if event is InputEventMouseButton:
		if event.pressed:
			grab_focus()
			start = event.position
			previous = start
			match event.button_index:
				MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
					span = clampf(
						(
							span
							* (0.86 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.86)
						),
						0.01,
						40000
					)
					sync()
				MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
					drag = "pan" if event.shift_pressed else "orbit"
				MOUSE_BUTTON_LEFT:
					if event.alt_pressed and reference.visible and reference.texture:
						drag = "reference"
						accept_event()
						return
					var pick = hit(start)
					if pick and look.settings.mode == "Model":
						picked.emit(pick.part, pick.face, pick.edge, pick.vertex)
						drag = "move"
					else:
						drag = "pan"
		else:
			if (
				drag == "move"
				and event.button_index == MOUSE_BUTTON_LEFT
				and event.position.distance_to(start) > 5
			):
				var dx = event.position - start
				var delta = _movement(dx, event.shift_pressed)
				if not delta.is_zero_approx():
					dragged.emit(chosen, delta)
			cancel()
		accept_event()
	if event is InputEventMouseMotion and drag:
		var dx = event.position - previous
		previous = event.position
		if drag == "orbit":
			if view_name != "Free":
				view_name = "Free"
				view_changed.emit(view_name)
			orbit.x -= dx.x * 0.008
			orbit.y = clampf(orbit.y + dx.y * 0.008, -1.57, 1.57)
		if drag == "reference":
			reference_offset += dx
		if drag == "pan":
			target -= (camera.basis.x * dx.x - camera.basis.y * dx.y) * span / maxf(size.y, 1)
		sync()
