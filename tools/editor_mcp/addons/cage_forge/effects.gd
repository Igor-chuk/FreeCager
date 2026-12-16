@tool
extends RefCounted
const Fracture = preload("fracture.gd")
const Flow = preload("flow.gd")
var bodies
var clouds = []
var events = []
var fps
var length_frames
var pulses = []
var origin_cache = {}
var owner


func _init(parent, recipe):
	owner = parent
	fps = recipe.fps
	length_frames = recipe.frames
	if recipe.get("panel"):
		bodies = Fracture.new(parent,recipe)
		events = recipe.panel.hits.duplicate(true)
	for flow in recipe.get("flows",[]):
		clouds.append(Flow.new(parent,flow))


func react(frame, view, lod):
	var kind = bodies.config.get("contact_fx","none")
	if kind == "none":
		return
	var dust = kind == "dust"
	var scale = minf(bodies.box.size.x,bodies.box.size.y)
	for slot in pulses:
		slot.cloud.hide()
	for i in events.size():
		var hit = events[i]
		var age = float(frame-hit.frame)/fps
		if age<0 or age>1.3:
			continue
		while i>=pulses.size():
			var layer = Flow.new(owner,{"kind":kind,"origin":[0,0,0],"seed":int(bodies.config.seed)+pulses.size(),
				"count":72,"wind":[0.15,0,0.12],"life":1.3,"speed":scale*(0.24 if dust else .82),
				"size":scale*(.093 if dust else .025),"radius":scale*.03,"swirl":.26,"opacity":.34 if dust else .88,
				"color":"d5b499" if dust else "beeaff","burst":true,"floor_y":bodies.config.floor_y,"start":0})
			pulses.append(layer)
		var pulse = pulses[i]
		var uv = Vector2(hit.u,hit.v)
		if not origin_cache.has(uv):
			origin_cache[uv] = bodies.cutter.surface(hit)
		var p = origin_cache[uv]
		if p==null:
			continue
		pulse.source = p
		pulse.sample(age,view,lod)


func sample(frame):
	if bodies:
		bodies.sample(frame,events)
	var view = owner.get_viewport().get_camera_3d() if owner.is_inside_tree() else null
	var lod = 1.0
	if view and owner.is_inside_tree():
		var distance = view.global_position.distance_to(owner.global_position)
		lod = clampf(30.0/maxf(30,distance),0.2,1.0)
	if bodies:
		react(frame,view,lod)
	for cloud in clouds:
		cloud.sample(float(frame)/fps,view,lod)


static func valid_hit(h, duration):
	return h is Dictionary and h.size()==4 and number(h.get("u"),0,1) and number(h.get("v"),0,1) and number(h.get("force"),0.01,8) and number(h.get("frame"),0,duration)


static func number(x, low, high):
	return (x is int or x is float) and is_finite(x) and x >= low and x <= high


func replay(records):
	if not bodies or not records is Array or records.size()>16:
		return false
	for hit in records:
		if not valid_hit(hit,length_frames) or bodies.cutter.surface(hit) == null:
			return false
	origin_cache.clear()
	events = records.duplicate(true)
	events.sort_custom(func(a,b):return a.frame < b.frame)
	return true



