extends Node3D
## Runtime component. No editor, MCP, files, network or global input hooks.
const Motion = preload("motion.gd")
signal frame_changed(frame: float)
signal finished
@export var playing := true
@export var speed := 1.0
var frame := 0.0
var primary = ""
var overlay = ""
var mix := -1.0
var targets := {}
var effects
var recipe: Dictionary


func _ready():
	recipe = get_meta("_forge_take")
	effects = preload("effects.gd").new(self,recipe)
	seek_frame(0.0)


func select_clip(clip: String, layer := "", blend := 0.0) -> bool:
	if not $AnimationPlayer.has_animation(clip) or (layer and not $AnimationPlayer.has_animation(layer)):
		return false
	primary = clip
	overlay = layer
	mix = clampf(blend, 0, 1) if layer else 0.0
	seek_frame(frame)
	return true


func set_goal(tip: String, point: Vector3) -> bool:
	if not point.is_finite() or not $Goals.get_children().any(func(g): return g.name == tip):
		return false
	targets[tip] = point
	seek_frame(frame)
	return true


func seek_frame(value: float):
	if not is_finite(value):
		return
	frame = clampf(value, 0, recipe.frames)
	Motion.pose(self, recipe, frame, primary, overlay, mix, targets)
	effects.sample(frame)
	frame_changed.emit(frame)


## Scripted controls are local to the take; the host game chooses its own input.
func contact(uv: Vector2, strength := 1.6) -> bool:
	var events = recording()
	events.append({"frame":frame,"u":uv.x,"v":uv.y,"force":strength})
	return replay(events)


## Stage the first two scheduled contact responses at load time. Geometry
## and motion still come from the source mesh and the recorded event list.
func prepare_contacts():
	if effects.bodies:
		effects.bodies.prepare(effects.events)
		seek_frame(frame)


func recording() -> Array:
	return effects.events.duplicate(true)


func replay(events: Array) -> bool:
	if not effects.replay(events):
		return false
	effects.sample(frame)
	return true


func _process(delta):
	if not playing or not is_visible_in_tree():
		return
	var next = frame + delta * speed * recipe.fps
	if next >= recipe.frames or next < 0:
		if recipe.loop:
			next = fposmod(next, float(recipe.frames))
		else:
			playing = false
			seek_frame(next)
			finished.emit()
			return
	seek_frame(next)

