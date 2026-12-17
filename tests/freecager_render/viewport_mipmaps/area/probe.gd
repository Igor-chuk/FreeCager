extends Node

const on := &"render_target_color_mipmaps"
const filter := &"render_target_color_mipmap_filter"
const legacy := 0
const data := 1
const linear_color := 2
const SAMPLE := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D source : HINT filter_nearest_mipmap, repeat_disable;
uniform vec2 point = vec2(0.5);
uniform float level = 0.0;
void fragment() {
	COLOR = textureLod(source, point, level);
}
"""
const PATTERN := """
shader_type canvas_item;
render_mode unshaded;
uniform vec2 extent;
uniform int shape;
void fragment() {
	vec2 pixel = floor(UV * extent);
	if (shape == 0) {
		COLOR = vec4(vec3(mod(pixel.x + pixel.y, 2.0)), 1.0);
	} else if (shape == 1) {
		COLOR = mod(pixel.x, 2.0) < .5 ? vec4(1.,0.,0.,1.) : vec4(0.,1.,0.,0.);
	} else if (shape == 2) {
		COLOR = pixel.x == 1.0 ? vec4(0.,1.,0.,1.) : vec4(1.,0.,0.,1.);
	} else if (shape == 3) {
		COLOR = pixel.y == 1.0 ? vec4(0.,1.,0.,1.) : vec4(1.,0.,0.,1.);
	} else {
		COLOR = vec4(vec3(all(equal(pixel, extent - vec2(1.0))) ? 1.0 : 0.0), 1.0);
	}
}
"""
var source: SubViewport
var chip: ColorRect
var texture: ViewportTexture
var source_shader: ShaderMaterial
var checks := 0
var failures := 0


func _ready() -> void:
	call_deferred("_start")


func near(a: float, b: float, epsilon := .013) -> bool:
	return absf(a - b) <= epsilon


func check(ok: bool, label: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func sample(index: int, level: float, typed: bool) -> void:
	var tile := ColorRect.new()
	tile.position.x = 64.0 * index
	tile.size = Vector2(64.0, 64.0)
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = SAMPLE.replace("HINT", "source_color," if typed else "")
	material.set_shader_parameter("source", texture)
	material.set_shader_parameter("level", level)
	if level == 0.0:
		material.set_shader_parameter("point", Vector2(0.015, 0.015))
	tile.material = material
	add_child(tile)


func shape(size: Vector2i, kind: int) -> void:
	source.size = size
	chip.size = Vector2(size)
	source_shader.set_shader_parameter("extent", Vector2(size))
	source_shader.set_shader_parameter("shape", kind)


func colors() -> Array[Color]:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	var result: Array[Color] = []
	for i in 5:
		result.append(image.get_pixel(i * 64 + 31, 31))
	return result


func _start() -> void:
	var root := get_tree().root
	root.use_hdr_2d = true
	root.transparent_bg = true
	source = SubViewport.new()
	if not source.has_method("set_render_target_color_mipmap_filter"):
		push_error("A native candidate with the explicit mipmap filter option is required.")
		source.free()
		get_tree().quit(2)
		return
	source.transparent_bg = true
	source.disable_3d = true
	source.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	source.set(on, true)
	add_child(source)
	texture = source.get_texture()
	chip = ColorRect.new()
	source_shader = ShaderMaterial.new()
	source_shader.shader = Shader.new()
	source_shader.shader.code = PATTERN
	chip.material = source_shader
	source.add_child(chip)
	shape(Vector2i(16, 16), 0)
	sample(0, 0.0, false)
	sample(1, 1.0, false)
	sample(2, 1.0, true)
	sample(3, 10.0, false)
	sample(4, 10.0, true)
	var is_rd := RenderingServer.get_rendering_device() != null
	await colors()
	var standard := await colors()
	var base := texture.get_image()
	check(source.get(filter) == legacy and near(standard[1].r, .502), "default Legacy retains existing raw average")
	check(near(standard[2].r, .2166 if is_rd else .502), "default tagged sampler retains its old transfer")
	source.set(filter, data)
	var numeric := await colors()
	check(near(numeric[1].r, .502), "data mode still averages raw values")
	check(near(numeric[2].r, .2166 if is_rd else .502), "data mode declares that conversion is a consumer choice")
	source.set(filter, linear_color)
	var optical := await colors()
	check(near(optical[1].r, .735 if is_rd else .502) and near(optical[2].r, .5 if is_rd else .502), "raw view is encoded; linear source_color receives average radiance")
	check(near(optical[4].r, .5 if is_rd else .502), "linear energy survives the full cascade")
	check(base.get_data() == texture.get_image().get_data() and not texture.get_image().has_mipmaps(), "get_image level zero is exactly preserved")
	check(standard[0].is_equal_approx(optical[0]), "raw level-zero sample invariant between filters")

	shape(Vector2i(16, 16), 1)
	await colors()
	var coverage := await colors()
	check(near(coverage[2].r, .5 if is_rd else .502) and near(coverage[2].a, .5) and near(coverage[2].g, 0.0), "linear premultiplied red coverage is half; no transparent green leakage")
	check(near(coverage[1].r, .735 if is_rd else .502) and near(coverage[1].a, .5), "encoded red changes but linear alpha never receives a gamma curve")
	source.set(filter, data)
	var raw_coverage := await colors()
	check(near(raw_coverage[1].r, .5) and near(raw_coverage[1].a, .5), "data coverage retains raw red and alpha")

	shape(Vector2i(3, 2), 2)
	await colors()
	var odd := await colors()
	check(near(odd[3].r, 2.0 / 3.0 if is_rd else 0.0) and near(odd[3].g, 1.0 / 3.0 if is_rd else 1.0), "3x2 odd edge weights in data mode")
	source.set(filter, linear_color)
	odd = await colors()
	check(near(odd[4].r, 2.0 / 3.0 if is_rd else 0.0) and near(odd[4].g, 1.0 / 3.0 if is_rd else 1.0), "3x2 odd edge weights in linear color mode")
	shape(Vector2i(2, 3), 3)
	await colors()
	var tall := await colors()
	check(near(tall[4].r, 2.0 / 3.0 if is_rd else 0.0) and near(tall[4].g, 1.0 / 3.0 if is_rd else 1.0), "transposed odd edge weights")
	shape(Vector2i(7, 5), 4)
	await colors()
	var point := await colors()
	if is_rd:
		check(near(point[4].r, 1.0 / 35.0, .009), "last corner survives 7x5 -> 3x2 -> 1x1 with area weight")

	source.render_target_update_mode = SubViewport.UPDATE_DISABLED
	source.set(filter, legacy)
	var held := await colors()
	check(point[3].is_equal_approx(held[3]), "mode changes do not reallocate or rewrite a paused image")
	source.render_target_update_mode = SubViewport.UPDATE_ONCE
	shape(Vector2i(16, 16), 0)
	var resumed := await colors()
	check(near(resumed[2].r, .2166 if is_rd else .502), "first resumed draw uses the requested filter")
	source.set(filter, linear_color)
	source.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	source.use_hdr_2d = true
	await colors()
	var rd := RenderingServer.get_rendering_device()
	if rd:
		var render_texture := RenderingServer.texture_get_rd_texture(texture.get_rid())
		check(rd.texture_get_format(render_texture).mipmaps == 1, "HDR target stays at native level zero")
	source.use_hdr_2d = false
	source.msaa_2d = Viewport.MSAA_4X
	await colors()
	var resolved := await colors()
	check(near(resolved[2].r, .5 if is_rd else .502), "color filter works from resolved MSAA level zero")
	source.set(on, false)
	await colors()
	if rd:
		var render_texture := RenderingServer.texture_get_rd_texture(texture.get_rid())
		check(rd.texture_get_format(render_texture).mipmaps == 1, "filter selection alone does not allocate mipmaps")
	source.set(on, true)
	var packed := PackedScene.new()
	var path := "user://viewport_mip_area.tscn"
	check(packed.pack(source) == OK and ResourceSaver.save(packed, path) == OK, "explicit filter can be saved")
	var reopened: PackedScene = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if reopened:
		var node := reopened.instantiate()
		check(node.get(on) and node.get(filter) == linear_color, "reopen round-trips both enable and filter")
		node.free()
	else:
		check(false, "explicit filter can be reopened")
	print("WITNESS legacy/data/linear ", standard[2], " / ", numeric[1], " / ", optical[2], " odd ", odd[4], " weighted corner ", point[4])
	print("RESULT ", checks - failures, "/", checks)
	get_tree().quit(1 if failures else 0)
