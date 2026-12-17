extends SceneTree

const TILE := 128
const FLAG := &"render_target_color_mipmaps"
const MIPS := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D image : FILTER, repeat_disable;
uniform float lod;
void fragment() {
	COLOR = textureLod(image, UV, lod);
}
"""
const PATTERN := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform vec2 dimension;
uniform float phase;
void fragment() {
	vec2 p = floor(UV * dimension);
	float r = mod(p.x + p.y, 2.0);
	float g = mod(floor(p.x / 16.0) + floor(p.y / 16.0), 2.0);
	COLOR = vec4(r, g, phase, 1.0);
}
"""
var source: SubViewport
var pattern: ColorRect
var on_material: ShaderMaterial
var captured := 0
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_probe")


func require(ok: bool, message: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ", message)
	if not ok:
		failures += 1


func sample_tile(level: float, mip_filter: bool, tile_index: int) -> ShaderMaterial:
	var rect := ColorRect.new()
	rect.size = Vector2(TILE, TILE)
	rect.position = Vector2(TILE * tile_index, 0)
	var mat := ShaderMaterial.new()
	mat.shader = Shader.new()
	mat.shader.code = MIPS.replace("FILTER", "filter_linear_mipmap" if mip_filter else "filter_linear")
	mat.set_shader_parameter("image", source.get_texture())
	mat.set_shader_parameter("lod", level)
	rect.material = mat
	root.add_child(rect)
	return mat


func capture() -> Image:
	await RenderingServer.frame_post_draw
	captured += 1
	return root.get_texture().get_image()


func rgb_error(image: Image, a: int, b: int, channel: int) -> float:
	var error := 0.0
	for y in range(8, TILE - 8):
		for x in range(8, TILE - 8):
			error += absf(image.get_pixel(x + a * TILE, y)[channel] - image.get_pixel(x + b * TILE, y)[channel])
	return error / pow(TILE - 16, 2.0)


func read_blue(image: Image, tile: int) -> float:
	return image.get_pixel(tile * TILE + 40, 35).b


func set_dimensions(value: Vector2i) -> void:
	source.size = value
	pattern.size = Vector2(value)
	on_material.set_shader_parameter("dimension", Vector2(value))


func color_levels(expected_blue: float) -> void:
	var result := await capture()
	require(absf(read_blue(result, 0) - expected_blue) < .02, "current resolved base color")
	require(absf(read_blue(result, 2) - expected_blue) < .02, "current resolved coarse mip in same draw")


func coverage(image: Image) -> int:
	var partial := 0
	for y in range(image.get_height()):
		for x in range(image.get_width()):
			var alpha := image.get_pixel(x, y).a
			if alpha > .02 and alpha < .98:
				partial += 1
	return partial


func test_msaa() -> void:
	# Pixel-space sloped coverage provides independent evidence that 4x
	# actually resolves; a diagnostic string or requested property is not enough.
	set_dimensions(Vector2i(16, 16))
	pattern.hide()
	var cutout := Polygon2D.new()
	cutout.polygon = PackedVector2Array([Vector2(1.1, 1.2), Vector2(14.3, 5.4), Vector2(2.6, 14.7)])
	cutout.color = Color(.82, .17, .24, 1)
	source.add_child(cutout)
	source.msaa_2d = Viewport.MSAA_DISABLED
	await capture()
	var no_msaa := source.get_texture().get_image()
	require(coverage(no_msaa) == 0, "MSAA off has binary geometric edge coverage")
	source.msaa_2d = Viewport.MSAA_4X
	await capture()
	var with_msaa := source.get_texture().get_image()
	if OS.get_environment("CAGE_PROOF_REQUIRE_4X") == "1":
		require(coverage(with_msaa) > 5, "4x raster edge has real partial coverage")
	print("RESOLVED 4X partial pixels ", coverage(with_msaa), " baseline ", coverage(no_msaa))
	root.transparent_bg = true
	await capture()
	var culled := await capture()
	var expected := Color(0, 0, 0, 0)
	for y in range(with_msaa.get_height()):
		for x in range(with_msaa.get_width()):
			expected += with_msaa.get_pixel(x, y)
	expected /= float(with_msaa.get_width() * with_msaa.get_height())
	var actual := culled.get_pixel(TILE * 2 + 40, 35)
	print("ALPHA resolved mip ", actual, " vs resolved level0 area average ", expected)
	require(absf(actual.r - expected.r) < .02 and absf(actual.a - expected.a) < .02, "resolved transparent mip keeps RGB and coverage alpha")
	root.transparent_bg = false
	cutout.hide()
	pattern.show()
	on_material.set_shader_parameter("phase", .47)
	await color_levels(.47)
	source.set(FLAG, false)
	await color_levels(.47)
	source.set(FLAG, true)
	await color_levels(.47)
	cutout.show()
	pattern.hide()
	source.msaa_2d = Viewport.MSAA_2X
	await capture()
	var requested_2x := source.get_texture().get_image()
	require(source.msaa_2d == Viewport.MSAA_2X and not requested_2x.is_empty(), "2x request remains serialized and output remains valid")
	if OS.get_environment("CAGE_PROOF_EXPECT_2X_FALLBACK") == "1":
		require(requested_2x.get_data() == no_msaa.get_data(), "unsupported 2x falls back to actual 1x geometry")
	pattern.show()
	cutout.queue_free()
	on_material.set_shader_parameter("phase", .68)
	await color_levels(.68)
	source.msaa_2d = Viewport.MSAA_DISABLED
	await color_levels(.68)


func _probe() -> void:
	source = SubViewport.new()
	if not source.has_method("set_render_target_color_mipmaps") or RenderingServer.get_current_rendering_method() not in ["gl_compatibility", "forward_plus", "mobile"]:
		push_error("Run with a native FreeCager build containing the option, in a real Compatibility, Forward+ or Mobile window.")
		source.free()
		quit(2)
		return
	print("BACKEND ", RenderingServer.get_current_rendering_method(), " | ", RenderingServer.get_video_adapter_name())
	source.name = "LiveFeed"
	source.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(source)
	pattern = ColorRect.new()
	on_material = ShaderMaterial.new()
	on_material.shader = Shader.new()
	on_material.shader.code = PATTERN
	on_material.set_shader_parameter("phase", 0.18)
	pattern.material = on_material
	source.add_child(pattern)
	set_dimensions(Vector2i(TILE, TILE))
	# Keep these materials and the ViewportTexture alive across enable, resize and disable.
	sample_tile(0.0, true, 0)
	sample_tile(1.0, true, 1)
	sample_tile(5.0, true, 2)
	sample_tile(5.0, false, 3)
	await capture()
	var base := await capture()
	require(not source.get(FLAG), "fresh SubViewport defaults off")
	require(rgb_error(base, 0, 2, 0) < .002, "legacy higher LOD clamps to level 0")
	source.set(FLAG, true)
	var enabled := await capture()
	require(source.get(FLAG), "opt-in property reads back true")
	require(not source.get_texture().get_image().has_mipmaps(), "viewport screenshot readback stays level zero")
	require(rgb_error(enabled, 0, 1, 0) > .40, "LOD1 filters the one-pixel checker")
	require(rgb_error(enabled, 1, 2, 1) > .20, "LOD5 additionally filters the 16-pixel checker")
	require(rgb_error(enabled, 0, 3, 0) < .002, "non-mip sampler still uses only base level")
	require(enabled.get_region(Rect2i(0, 0, TILE, TILE)).get_data() == base.get_region(Rect2i(0, 0, TILE, TILE)).get_data(), "base sample unchanged by enabling")
	await process_frame
	on_material.set_shader_parameter("phase", 0.76)
	var changed := await capture()
	require(absf(read_blue(changed, 0) - 0.76) < .03, "level zero is drawn immediately")
	require(absf(read_blue(changed, 2) - 0.76) < .03, "parent samples same-frame mip chain (no one-frame lag)")
	await process_frame
	source.render_target_update_mode = SubViewport.UPDATE_ONCE
	on_material.set_shader_parameter("phase", 0.44)
	var once := await capture()
	await process_frame
	on_material.set_shader_parameter("phase", 0.85)
	var idle := await capture()
	require(absf(read_blue(once, 2) - 0.44) < .03, "UPDATE_ONCE updates higher levels")
	require(absf(read_blue(idle, 2) - 0.44) < .03, "UPDATE_DISABLED keeps its last pyramid")
	source.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await process_frame
	set_dimensions(Vector2i(137, 83))
	source.transparent_bg = true
	var resized := await capture()
	require(source.get_texture().get_size() == Vector2(137, 83), "NPOT resize reached original texture proxy")
	require(rgb_error(resized, 0, 2, 1) > .20, "NPOT transparent target still builds a valid pyramid")
	require(absf(read_blue(resized, 2) - 0.85) < .03, "resized mip reads current texture")
	source.set(FLAG, false)
	var disabled := await capture()
	require(rgb_error(disabled, 0, 2, 1) < .002, "disable returns original texture proxy to legacy clamp")
	source.set(FLAG, true)
	source.use_hdr_2d = true
	var hdr := await capture()
	require(rgb_error(hdr, 0, 2, 1) < .01, "unsupported HDR target retains its legacy clamp")
	source.use_hdr_2d = false
	var ldr := await capture()
	require(rgb_error(ldr, 0, 2, 1) > .20, "same opt-in resumes when the target returns to LDR")
	await test_msaa()
	var packed := PackedScene.new()
	require(packed.pack(source) == OK and ResourceSaver.save(packed, "user://mips.tscn") == OK, "native property scene saved")
	var saved: PackedScene = ResourceLoader.load("user://mips.tscn", "", ResourceLoader.CACHE_MODE_IGNORE)
	if saved:
		var reopened := saved.instantiate()
		require(reopened.get(FLAG), "native property survives actual scene reopen")
		reopened.free()
	else:
		require(false, "native property scene reopens")
	var proof := OS.get_environment("CAGE_PROOF")
	if not proof.is_empty():
		for entry in [[base, "off"], [enabled, "on"], [changed, "same_frame"], [resized, "npot"]]:
			require(entry[0].save_png(proof.path_join(entry[1] + ".png")) == OK, "saved image " + entry[1])
	print("RESULT ", checks - failures, "/", checks, " over ", captured, " rendered frames")
	quit(1 if failures else 0)
