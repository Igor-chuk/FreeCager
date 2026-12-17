extends Node
## A controlled native mono XR color lease. Does not require a physical headset.

class OverrideMonoXR extends XRInterfaceExtension:
	var external: RID
	var returning_external := true
	var extent := Vector2i(16, 16)

	func _get_name() -> StringName:
		return &"Mipmap mono target contract"

	func _get_capabilities() -> int:
		return XRInterface.XR_MONO

	func _is_initialized() -> bool:
		return true

	func _get_render_target_size() -> Vector2:
		return Vector2(extent)

	func _get_view_count() -> int:
		return 1

	func _pre_draw_viewport(_target: RID) -> bool:
		return true

	func _get_color_texture() -> RID:
		return external if returning_external else RID()

	func _post_draw_viewport(_target: RID, _screen_rect: Rect2) -> void:
		pass


const FLAG := &"render_target_color_mipmaps"
var rd: RenderingDevice
var xr: OverrideMonoXR
var vp: SubViewport
var chip: ColorRect
var texture: ViewportTexture
const SAMPLE := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D source : filter_nearest_mipmap, repeat_disable;
uniform float level = 0.0;
void fragment() {
	COLOR = textureLod(source, vec2(0.5), level);
}
"""
var checks := 0
var failures := 0


func _ready() -> void:
	call_deferred("_probe")


func check(ok: bool, label: String) -> void:
	checks += 1
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func frame(n := 2) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func levels() -> int:
	var rid := RenderingServer.texture_get_rd_texture(texture.get_rid())
	return rd.texture_get_format(rid).mipmaps if rid.is_valid() else -1


func external_bytes() -> PackedByteArray:
	return rd.texture_get_data(xr.external, 0) if rd.texture_is_valid(xr.external) else PackedByteArray()


func samples() -> Array[Color]:
	var image := get_viewport().get_texture().get_image()
	return [image.get_pixel(30, 30), image.get_pixel(90, 30)]


func add_sample(index: int, level: float) -> void:
	var tile := ColorRect.new()
	tile.position.x = 60.0 * index
	tile.size = Vector2(60.0, 60.0)
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = SAMPLE
	material.set_shader_parameter("source", texture)
	material.set_shader_parameter("level", level)
	tile.material = material
	add_child(tile)


func is_backing_hdr() -> bool:
	var rid := RenderingServer.texture_get_rd_texture(texture.get_rid())
	return rid.is_valid() and rd.texture_get_format(rid).format == RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT


func test_hdr_override() -> void:
	vp.size = Vector2i(16, 16)
	vp.use_hdr_2d = false
	vp.set(FLAG, true)
	xr.returning_external = true
	vp.use_xr = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await frame()
	var witness := external_bytes()
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.use_hdr_2d = true
	await frame(1)
	check(vp.use_hdr_2d and not is_backing_hdr() and levels() == 5, "HDR request does not reinterpret or reallocate an active borrowed target")
	vp.use_xr = false
	await frame(1)
	check(is_backing_hdr() and levels() == 1, "same-size paused release activates requested HDR backing and removes LDR mips")
	check(external_bytes() == witness, "HDR release keeps original external color data and RID")
	var bright := ShaderMaterial.new()
	bright.shader = Shader.new()
	bright.shader.code = "shader_type canvas_item; render_mode unshaded, blend_disabled; void fragment(){ COLOR = vec4(.25,.5,2.,1.); }"
	chip.material = bright
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await frame(3)
	var picture := texture.get_image()
	check(picture.get_format() in [Image.FORMAT_RGBAH, Image.FORMAT_RGBH] and picture.get_pixel(7, 7).b > 1.95, "HDR readback preserves more than one from the newly owned target")
	check(external_bytes() == witness, "HDR draw resumed on owned target only")

	xr.returning_external = true
	vp.use_xr = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	await frame()
	witness = external_bytes()
	vp.use_hdr_2d = false
	chip.material = null
	chip.color = Color(.13, .74, .28)
	xr.returning_external = false
	await frame(1)
	picture = texture.get_image()
	check(not is_backing_hdr() and levels() == 5, "same-size live release returns to LDR and restores requested mips")
	check(picture.get_format() in [Image.FORMAT_RGBA8, Image.FORMAT_RGB8] and picture.get_pixel(7, 7).g > .68, "LDR result immediately uses current pixels")
	check(samples()[1].g > .68, "LDR result publishes a current coarse mip in the release frame")
	check(external_bytes() == witness, "return to LDR leaves from-external pixels and handle intact")
	vp.use_xr = false
	await frame(1)


func _probe() -> void:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		push_error("A windowed RenderingDevice backend is required.")
		get_tree().quit(2)
		return
	var format := RDTextureFormat.new()
	format.format = RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM
	format.width = 16
	format.height = 16
	format.usage_bits = RenderingDevice.TEXTURE_USAGE_COLOR_ATTACHMENT_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	var target := rd.texture_create(format, RDTextureView.new())
	if not target.is_valid():
		get_tree().quit(3)
		return
	xr = OverrideMonoXR.new()
	xr.external = target
	XRServer.add_interface(xr)
	XRServer.primary_interface = xr
	vp = SubViewport.new()
	vp.disable_3d = true
	vp.size = Vector2i(16, 16)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	texture = vp.get_texture()
	chip = ColorRect.new()
	chip.size = Vector2(17, 17)
	chip.color = Color(.9, .22, .11)
	vp.add_child(chip)
	add_sample(0, 0.0)
	add_sample(1, 4.0)
	await frame()
	check(levels() == 1, "initial internal target is one level")
	vp.use_xr = true
	await frame()
	var input := external_bytes()
	check(not input.is_empty() and input[0] > 200, "native XR callback writes the borrowed image")
	vp.set(FLAG, true)
	await frame()
	check(levels() == 1, "enable does not replace internal allocation while override is active")
	check(external_bytes() == input, "enable leaves live borrowed texture and content unchanged")
	chip.color = Color(.39, .17, .85)
	xr.returning_external = false
	await frame(1)
	check(vp.get(FLAG) and levels() == 5, "dropping override restores requested chain before any resize")
	var viewed := samples()
	check(viewed[0].b > .77 and viewed[1].b > .77, "native release publishes fresh LOD0 and LOD4 to parent in the same frame")
	check(external_bytes() == input, "override release does not write or free the borrowed image")
	vp.use_xr = false
	await frame()
	check(levels() == 5, "leaving XR restores the same enabled setting")
	viewed = samples()
	check(viewed[0].b > .77 and viewed[1].b > .77 and viewed[1].g < .29, "monoscopic draw returns new internal LOD0 and LOD4 color")

	chip.color = Color(.9, .22, .11)
	xr.returning_external = true
	vp.use_xr = true
	await frame()
	vp.set(FLAG, false)
	await frame()
	check(levels() == 5, "disable defers allocation while borrowed color is live")
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.use_xr = false
	await frame()
	check(not vp.get(FLAG) and levels() == 1, "direct XR release while paused restores one level")
	check(external_bytes() == input, "direct release leaves borrowed bytes untouched")
	chip.color = Color(.04, .77, .24)
	await frame()
	check(external_bytes() == input, "paused target never writes external texture")
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await frame(3)
	viewed = samples()
	check(viewed[0].g > .69 and viewed[1].g > .69 and viewed[1].r < .10 and levels() == 1, "resumed internal draw clamps LOD4 to new green level zero (no stale red)")
	check(external_bytes() == input and rd.texture_get_format(target).mipmaps == 1, "external pixels and allocation survive resume")

	vp.set(FLAG, true)
	vp.size = Vector2i(17, 13)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await frame(3)
	check(texture.get_size() == Vector2(17, 13) and levels() == 5, "original texture proxy survives later NPOT resize")
	vp.set(FLAG, false)
	await frame()
	check(levels() == 1 and external_bytes() == input, "plain disable after later resize leaves borrowed texture intact")
	await test_hdr_override()
	XRServer.primary_interface = null
	XRServer.remove_interface(xr)
	rd.free_rid(target)
	print("RESULT ", checks - failures, "/", checks)
	get_tree().quit(1 if failures else 0)
