@tool
extends RefCounted
const Fracture = preload("fracture.gd")
const Flow = preload("flow.gd")
var bodies
var clouds = []
var events = []
var fps
var length_frames
var wind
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


func sample(frame):
	if bodies:
		bodies.sample(frame,events)
	var view = owner.get_viewport().get_camera_3d() if owner.is_inside_tree() else null
	var lod = 1.0
	if view and owner.is_inside_tree():
		var distance = view.global_position.distance_to(owner.global_position)
		lod = clampf(30.0/maxf(30,distance),0.2,1.0)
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
		if not valid_hit(hit,length_frames):
			return false
	events = records.duplicate(true)
	events.sort_custom(func(a,b):return a.frame < b.frame)
	return true

