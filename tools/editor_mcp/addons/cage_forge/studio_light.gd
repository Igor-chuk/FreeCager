@tool
extends RefCounted
## Opt-in outdoor lighting. Both Forge and the runtime call this module.
## Keep radiance fixed when changing exposure. Bias / cascade splits are
## scoped to the passed sun only; never modify a user's global defaults.
const PRESETS = ["Canopy","Quay"]


static func sunlight(light, extent, dusk, outdoors = true):
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if outdoors else DirectionalLight3D.SHADOW_ORTHOGONAL
	light.directional_shadow_max_distance = clampf(extent,1.0,4000.0)
	light.directional_shadow_split_1 = 0.075
	light.directional_shadow_split_2 = 0.21
	light.directional_shadow_split_3 = 0.49
	light.directional_shadow_blend_splits = outdoors
	light.directional_shadow_fade_start = 0.83
	light.shadow_bias = 0.028
	light.shadow_normal_bias = 0.65
	light.shadow_blur = 1.1 if not dusk else 1.65
	light.light_angular_distance = 0.53 if not dusk else 0.84
	light.light_color = Color("ffc5a0") if dusk else Color("ffedce")


static func meter(env, dusk, stops, effects):
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = pow(2.0,stops)
	env.tonemap_white = 6.5
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("aec1fe") if dusk else Color("c6daed")
	env.ambient_light_energy = 0.42 if dusk else 0.46
	var plus = RenderingServer.get_current_rendering_method() == "forward_plus"
	env.ssao_enabled = plus and effects
	env.ssr_enabled = plus and effects and dusk
	env.glow_enabled = effects and dusk
	if env.ssao_enabled:
		env.ssao_radius = 0.55
		env.ssao_intensity = 1.3
	if env.glow_enabled:
		env.glow_intensity = 0.48
		env.glow_hdr_threshold = 1.25


static func outdoor(env, sun, preset, distance, stops = 0.0, effects = true):
	var dusk = preset == "Quay"
	meter(env,dusk,stops,effects)
	sunlight(sun,distance,dusk)
	sun.shadow_enabled = true
	sun.light_energy = 0.68 if dusk else 2.4
	sun.rotation_degrees = Vector3(-12,-34,0) if dusk else Vector3(-26,-156,0)
	env.fog_enabled = true
	env.fog_density = 0.007 if dusk else 0.018
	env.fog_light_color = Color("9472aa") if dusk else Color("cdd7de")
	env.fog_light_energy = 0.75
	env.fog_sun_scatter = 0.13
	env.fog_sky_affect = 0.07

