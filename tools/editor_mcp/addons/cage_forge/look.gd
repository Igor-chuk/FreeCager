@tool
extends RefCounted
## Isolated native render rig. It shares the model's live ArrayMesh but all
## lights, environment, camera attributes and ground belong to this viewport.
const DEFAULT = {
	"mode": "Model",
	"lighting": "Neutral",
	"shadows": true,
	"ground": true,
	"effects": false,
	"exposure": 0.0,
	"light_yaw": -34.0,
	"key": 1.07,
}
const Meter = preload("studio_light.gd")
const PRESETS = ["Neutral", "Warm", "Overcast", "Softbox","Canopy","Quay"]
var spread = 70.0
var outdoor_override = false
var previous_rig = {}
var prior_environment = {}
var default_sky: Sky
var studio_sky: Sky
var settings := DEFAULT.duplicate()
var lamps: Array[DirectionalLight3D] = []
var environment: Environment
var plane: MeshInstance3D


func create(parent):
	environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	var sky = Sky.new()
	var mat = ProceduralSkyMaterial.new()
	mat.sky_top_color = Color("798895")
	mat.sky_horizon_color = Color("eeeeed")
	mat.ground_bottom_color = Color("2f3238")
	mat.ground_horizon_color = Color("8b8c8e")
	sky.sky_material = mat
	default_sky = sky
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	for i in 3:
		var n = DirectionalLight3D.new()
		n.name = ["Key", "Rim", "Fill"][i]
		n.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		n.shadow_blur = 1.4
		n.directional_shadow_max_distance = 70
		lamps.append(n)
		parent.add_child(n)
	plane = MeshInstance3D.new()
	plane.name = "StudioGround"
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mesh = PlaneMesh.new()
	mesh.size = Vector2.ONE * 2.0
	var m = StandardMaterial3D.new()
	m.albedo_color = Color("454850")
	m.roughness = 0.9
	mesh.material = m
	plane.mesh = mesh
	parent.add_child(plane)
	apply()


func fit(box: AABB):
	var length = maxf(0.2, box.size.length())
	plane.position = Vector3(
		box.get_center().x, box.position.y - length * 0.004, box.get_center().z
	)
	plane.scale = Vector3.ONE * length * 40.0
	spread = minf(length * 16.0, 5000)
	lamps[0].directional_shadow_max_distance = spread
	if outdoor_override:
		Meter.sunlight(lamps[0],spread*0.25,settings.lighting == "Quay",false)


static func method():
	return RenderingServer.get_current_rendering_method()


# A local floating-point studio panorama for real rough reflections, including
# Compatibility renderers. No textures are downloaded. The generated Sky is
# a plain resource; saved shots have no plug-in or script dependency.
func softbox():
	if studio_sky:
		return studio_sky
	var image = Image.create(384, 192, false, Image.FORMAT_RGBF)
	for y in 192:
		var lat = (0.5 - (y + .5) / 192.0) * PI
		for x in 384:
			var az = (x + .5) / 384.0 * TAU
			var dir = Vector3(sin(az) * cos(lat), sin(lat), cos(az) * cos(lat))
			var amount = 0.038 + 0.125 * maxf(0.0, dir.y)
			var col = Color(1.0, 0.98, 0.94) * amount
			var key = (
				smoothstep(0.02, 0.18, dir.z)
				* smoothstep(.44, .55, dir.y)
				* (1.0 - smoothstep(.71, .81, dir.y))
			)
			var rim = (
				smoothstep(0.18, 0.3, -dir.z)
				* smoothstep(.10, .18, dir.y)
				* (1.0 - smoothstep(.27, .34, dir.y))
			)
			var edge = smoothstep(.80, .89, dir.x) * (1.0 - smoothstep(.086, .126, absf(dir.z)))
			col += (
				key * Color(1.77, 1.66, 1.50)
				+ rim * Color(1.06, 1.28, 1.64)
				+ edge * Color(1.3, 1.42, 1.54)
			)
			image.set_pixel(x, y, Color(col.r, col.g, col.b))
	image.generate_mipmaps()
	var panorama = PanoramaSkyMaterial.new()
	panorama.panorama = ImageTexture.create_from_image(image)
	studio_sky = Sky.new()
	studio_sky.sky_material = panorama
	return studio_sky


func apply():
	if outdoor_override:
		for key in previous_rig:
			lamps[0].set(key,previous_rig[key])
		lamps[0].directional_shadow_max_distance = spread
		outdoor_override = false
		for key in prior_environment:
			environment.set(key,prior_environment[key])
	var ready = settings.mode == "Render"
	var neutral = settings.lighting == "Neutral"
	var warm = settings.lighting == "Warm"
	var exposure = pow(2.0, settings.exposure) if ready else 1.0
	var tone = Color("ffedda") if warm else Color("faf8f5")
	var color = Color("b4c2d3") if warm else Color("e7e9ec")
	environment.background_color = Color("484d57") if ready else Color("22262e")
	environment.ambient_light_color = color if ready else Color("f1f1f2")
	environment.ambient_light_energy = (
		(0.58 if settings.lighting == "Overcast" else 0.32) * exposure if ready else 0.45
	)
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.ssao_enabled = ready and settings.effects and method() == "forward_plus"
	environment.ssr_enabled = environment.ssao_enabled
	environment.glow_enabled = environment.ssao_enabled
	lamps[0].rotation_degrees = Vector3(-39.0, settings.light_yaw if ready else -34.0, 0.0)
	lamps[0].light_color = tone if ready else Color("faf8f5")
	lamps[0].light_energy = settings.key * exposure if ready else 1.10
	lamps[0].shadow_enabled = ready and settings.shadows
	lamps[1].rotation_degrees = Vector3(-23.0, 129.0, 0.0)
	lamps[1].light_color = (Color("c3d5ef") if warm else Color.WHITE) if ready else Color("dee4ec")
	lamps[1].light_energy = (1.04 if neutral else 0.82) * exposure if ready else 1.05
	lamps[2].rotation_degrees = Vector3(16.0, 37.0, 0.0)
	lamps[2].light_color = Color("dedfdf")
	lamps[2].light_energy = 0.33 * exposure if ready else 0.38
	var soft = ready and settings.lighting == "Softbox"
	environment.sky = softbox() if soft else default_sky
	plane.mesh.material.albedo_color = Color("858b91") if soft else Color("454850")
	if soft:
		environment.background_color = Color("eaeaea")
		environment.ambient_light_color = Color("ebecf1")
		environment.ambient_light_energy = 0.27 * exposure
		lamps[0].rotation_degrees = Vector3(-53, settings.light_yaw, 0)
		lamps[0].light_color = Color("fff3e5")
		lamps[0].light_energy = 0.85 * settings.key * exposure
		lamps[1].rotation_degrees = Vector3(-30, 132.0, 0)
		lamps[1].light_color = Color("cddcf8")
		lamps[1].light_energy = .74 * exposure
		lamps[2].light_energy = .13 * exposure
	if ready and settings.lighting in Meter.PRESETS:
		outdoor_override = true
		var dusk = settings.lighting == "Quay"
		for k in ["shadow_bias","shadow_normal_bias","shadow_blur","light_angular_distance","directional_shadow_split_1","directional_shadow_split_2","directional_shadow_split_3","directional_shadow_blend_splits","directional_shadow_fade_start"]:
			previous_rig[k] = lamps[0].get(k)
		for k in ["tonemap_exposure","tonemap_white","ssao_radius","ssao_intensity","glow_intensity","glow_hdr_threshold"]:
			prior_environment[k] = environment.get(k)
		Meter.sunlight(lamps[0],spread*0.25,dusk,false)
		Meter.meter(environment,dusk,settings.exposure,settings.effects)
		environment.background_color = Color("372c55") if dusk else Color("788484")
		lamps[0].light_energy = (0.95 if dusk else 2.3)*settings.key
		lamps[1].light_color = Color("9782ff") if dusk else Color("bfd3e4")
		lamps[1].light_energy = 0.72 if dusk else 0.28
		lamps[2].light_energy = 0.08
	plane.visible = ready and settings.ground


func configure(changes):
	var next = settings.duplicate()
	for k in changes:
		match k:
			"mode":
				if changes[k] not in ["Model", "Render"]:
					return "Choose Model or Render."
			"lighting":
				if changes[k] not in PRESETS:
					return "Unknown lighting preset."
			"shadows", "ground", "effects":
				if not changes[k] is bool:
					return "Expected true or false."
			"exposure", "light_yaw", "key":
				var bounds = {
					"exposure": [-2.0, 2.0], "light_yaw": [-180.0, 180.0], "key": [0.1, 4.0]
				}[k]
				if (
					not (changes[k] is float or changes[k] is int)
					or not is_finite(changes[k])
					or changes[k] < bounds[0]
					or changes[k] > bounds[1]
				):
					return "Out of range: " + k
			_:
				return "Unknown look control: " + str(k)
		next[k] = changes[k]
	settings = next
	apply()
	return ""


func report():
	var rd = RenderingServer.get_rendering_device()
	var cage = {}
	if Engine.has_singleton("CageGraphicsSettings"):
		cage = Engine.get_singleton("CageGraphicsSettings").call("get_status")
	return {
		"look": settings.duplicate(),
		"renderer": method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"device": RenderingServer.get_video_adapter_name(),
		"screen_effects_active": environment.ssao_enabled,
		"shadow_active": lamps[0].shadow_enabled,
		"ground_active": plane.visible,
		"rd_present": rd != null,
		"trace_in_editor": false,
		"runtime_trace_available": ClassDB.class_exists("CagePathTracer3D"),
		"runtime_native_rt_capable": cage.get("native_vulkan_rt_capable", false),
	}
