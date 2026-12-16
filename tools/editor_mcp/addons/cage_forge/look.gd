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
const PRESETS = ["Neutral", "Warm", "Overcast"]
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
	lamps[0].directional_shadow_max_distance = minf(length * 16.0, 5000)


static func method():
	return RenderingServer.get_current_rendering_method()


func apply():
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
