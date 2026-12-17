#include "cage_water_surface_3d.h"
#include "core/object/class_db.h"
#include "core/config/engine.h"
#include "core/object/callable_mp.h"
#include "scene/resources/shader.h"

static constexpr char WATER_WAVES[] = R"water(
uniform float wave_time=0.0;
uniform float wave_amp=0.015;
uniform float wave_len=3.6;
uniform float strength=0.82;
uniform vec4 tint:source_color=vec4(0.055,0.25,0.29,1.0);
#ifdef CAGE_DIELECTRIC_WAVE_NORMALS
varying vec2 wave_point;
varying vec3 wave_view_x;
varying vec3 wave_view_y;
varying vec3 wave_view_z;
#endif
#ifdef CAGE_WIND_SPECTRUM
uniform vec2 wind_direction = vec2(0.0, 1.0);

vec3 spectral_wave(vec2 p, vec2 direction, float relative_frequency, float amplitude, float phase_offset, float footprint) {
	float k = relative_frequency * 6.28318530718 / wave_len;
	float period = wave_len / relative_frequency;
	// Linear gravity-wave phase speed gives angular frequency proportional
	// to sqrt(k). Move all octaves with the same deterministic author clock.
	float angle = dot(p, direction) * k - wave_time * sqrt(relative_frequency) + phase_offset;
	float fade = 1.0 - smoothstep(.18, .64, footprint / period);
	return amplitude * fade * vec3(sin(angle), cos(angle) * k * direction);
}

vec3 spectral_shape(vec2 local, float footprint, bool fine) {
	vec2 cross_axis = vec2(-wind_direction.y, wind_direction.x);
	vec2 p = vec2(dot(local, wind_direction), dot(local, cross_axis));
	// Large waves move the mesh. The fine bands perturb the normal only,
	// so an existing coarse authored grid cannot alias into geometry.
	vec3 result = spectral_wave(p, vec2(.990268,.139173), 1.00, .560, .31, footprint)
			+ spectral_wave(p, vec2(.920505,-.390731), 1.57, .270, 2.71, footprint)
			+ spectral_wave(p, vec2(.809017,.587785), 2.33, .157, 4.12, footprint);
	if (fine) {
		result += spectral_wave(p, vec2(.961262,-.275637), 4.11, .081, 1.32, footprint)
				+ spectral_wave(p, vec2(.857167,.515038), 6.63, .042, 3.14, footprint)
				+ spectral_wave(p, vec2(.978148,.207912), 10.83, .020, 2.10, footprint)
				+ spectral_wave(p, vec2(.788011,-.615662), 17.31, .009, .96, footprint)
				+ spectral_wave(p, vec2(.951057,.309017), 28.27, .004, 5.37, footprint);
	}
	vec2 gradient = wind_direction * result.y + cross_axis * result.z;
	return wave_amp * vec3(result.x, gradient);
}
#endif

void vertex(){
 vec2 x=VERTEX.xz;float k=6.28318530718/wave_len;
#ifdef CAGE_DIELECTRIC_WAVE_NORMALS
 wave_point=x;
 wave_view_x=MODELVIEW_NORMAL_MATRIX[0];
 wave_view_y=MODELVIEW_NORMAL_MATRIX[1];
 wave_view_z=MODELVIEW_NORMAL_MATRIX[2];
#endif
#ifdef CAGE_WIND_SPECTRUM
 vec3 wind_shape = spectral_shape(x, 0.0, false);
 VERTEX.y += wind_shape.x;
 NORMAL = normalize(vec3(-wind_shape.y, 1.0, -wind_shape.z));
#else
 float a=k*dot(x,vec2(.8192319,.5734623))+wave_time;
 float b=k*1.63*dot(x,vec2(-.3713907,.9284767))-wave_time*1.37;
 VERTEX.y+=wave_amp*(sin(a)+.32*sin(b));
 vec2 g=wave_amp*k*(cos(a)*vec2(.8192319,.5734623)+.5216*cos(b)*vec2(-.3713907,.9284767));
 NORMAL=normalize(vec3(-g.x,1.,-g.y));
#endif
}
)water";

static constexpr char WATER_LEGACY[] = R"water(
void fragment(){ALBEDO=mix(tint.rgb,vec3(.87,.94,.96),strength*.68);METALLIC=strength;ROUGHNESS=mix(.22,.035,strength);SPECULAR=.55;}
)water";

// The local specular lobe stays in the renderer's native BRDF. A supplied
// reflected camera feed replaces only indirect radiance, not scene lights,
// shadowing, exposure, or the framebuffer's depth/alpha.
static constexpr char WATER_DIELECTRIC[] = R"water(
uniform float surface_roughness : hint_range(0.02,1.0) = .14;
uniform float ior : hint_range(1.0,2.0) = 1.333;
uniform float water_opacity : hint_range(0.0,1.0) = 1.0;
uniform sampler2D planar : source_color, filter_linear_mipmap, repeat_disable;
uniform bool planar_present = false;
uniform bool flip_planar_y = true;

void fragment() {
	// Keep the signed, animated slope continuous across imported grid
	// triangles. The relatively coarse mesh still displaces as before,
	// but reflection cannot inherit the grid's triangular interpolant.
	float footprint = length(fwidth(wave_point));
#ifdef CAGE_WIND_SPECTRUM
	vec2 gradient = spectral_shape(wave_point, footprint, true).yz;
#else
	float bend = 1.0 - smoothstep(wave_len * .18, wave_len * .75, footprint);
	float k = 6.28318530718 / wave_len;
	vec2 wind = vec2(.8192319, .5734623);
	vec2 crosswind = vec2(-.3713907, .9284767);
	float a = k * dot(wave_point, wind) + wave_time;
	float b = k * 1.63 * dot(wave_point, crosswind) - wave_time * 1.37;
	vec2 gradient = wave_amp * k * bend * (cos(a) * wind + .5216 * cos(b) * crosswind);
	// Sub-mesh capillary normals, faded before the pixel footprint
	// aliases and absent on an author-selected flat surface.
	float detail = (1.0 - smoothstep(.042, .18, footprint)) * clamp(wave_amp / .022, 0.0, 1.0);
	gradient += detail * .015 * vec2(sin(dot(wave_point, vec2(15.1, 21.3)) + wave_time * 1.9),
			cos(dot(wave_point, vec2(11.9, -18.3)) - wave_time * 1.4));
#endif
	vec3 up = normalize(wave_view_y);
	vec3 n = normalize(wave_view_y - wave_view_x * gradient.x - wave_view_z * gradient.y);
	NORMAL = n;
	float cos_theta = clamp(abs(dot(n, normalize(VIEW))), 0.0, 1.0);
	float f0 = (ior - 1.0) / (ior + 1.0);
	f0 *= f0;
	// Godot's dielectric parameter uses F0 = .16 * SPECULAR².
	ALBEDO = tint.rgb;
	METALLIC = 0.0;
	ROUGHNESS = surface_roughness;
	SPECULAR = sqrt(f0 / .16);
	RADIANCE = vec4(0.0);
	if (planar_present && strength > 0.0) {
		// A level plane projects to the unshifted mirrored feed. Wave
		// normals change the reflection direction; reflecting it back
		// through that level plane expresses it in the true camera axes.
		// This is an angular lookup, not depth-aware ray tracing.
		vec3 incoming = -normalize(VIEW);
		vec3 shifted = reflect(reflect(incoming, n), up);
		vec4 straight_clip = PROJECTION_MATRIX * vec4(incoming, 0.0);
		vec4 shifted_clip = PROJECTION_MATRIX * vec4(shifted, 0.0);
		vec2 displacement = (n - up).xy * .09; // Orthographic fallback.
		float direction_valid = 1.0;
		if (straight_clip.w > 0.001) {
			direction_valid = smoothstep(0.01, 0.10, shifted_clip.w);
			vec2 projected = shifted_clip.xy / max(shifted_clip.w, 0.001) - straight_clip.xy / straight_clip.w;
			displacement = clamp(projected * .5, vec2(-.20), vec2(.20));
		}
		vec2 uv = SCREEN_UV + displacement;
		if (flip_planar_y) {
			uv.y = 1.0 - uv.y;
		}
		vec2 edge = min(uv, 1.0 - uv);
		float valid = direction_valid * smoothstep(0.002, 0.055, min(edge.x, edge.y));
		vec2 resolution = vec2(textureSize(planar, 0));
		// Project the rough lobe onto the sampled camera. The lower bound
		// also covers pixel motion/zoom, rather than sharpening beyond
		// the projected footprint. A feed with no mips clamps to LOD0.
		float grazing = inversesqrt(max(cos_theta, .12));
		float lobe = surface_roughness * surface_roughness * min(resolution.x, resolution.y) * .10 * grazing;
		vec2 texels_per_pixel = resolution / VIEWPORT_SIZE;
		float pixel = max(texels_per_pixel.x, texels_per_pixel.y);
		float lod = log2(max(1.0, max(lobe, pixel)));
		vec3 reflected = textureLod(planar, uv, lod).rgb;
		RADIANCE = vec4(reflected, strength * valid);
	}
#ifdef CAGE_WATER_TRANSPARENT
	// Coverage depends on the view-angle Fresnel. This is native
	// straight-alpha composition; it does not pretend to trace refraction.
	float fresnel = f0 + (1.0 - f0) * pow(1.0 - cos_theta, 5.0);
	ALPHA = mix(water_opacity, 1.0, fresnel);
#endif
}
)water";

void CageWaterSurface3D::_bind_methods(){
#define W_BIND(prop,vt,hint,hstr) ClassDB::bind_method(D_METHOD("set_" #prop,"value"),&CageWaterSurface3D::set_##prop);ClassDB::bind_method(D_METHOD("get_" #prop),&CageWaterSurface3D::get_##prop);ADD_PROPERTY(PropertyInfo(vt,#prop,hint,hstr),"set_" #prop,"get_" #prop)
 W_BIND(wave_preset,Variant::INT,PROPERTY_HINT_ENUM,"Calm cove,Harbor ripple,Choppy water,Custom");W_BIND(surface_size,Variant::VECTOR2,PROPERTY_HINT_NONE,""); W_BIND(water_color,Variant::COLOR,PROPERTY_HINT_NONE,"");
 W_BIND(reflection_strength,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,1,0.01");
 W_BIND(wave_amplitude,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,1,0.005,suffix:m");W_BIND(wave_length,Variant::FLOAT,PROPERTY_HINT_RANGE,"0.4,32,0.05,suffix:m");
 W_BIND(wave_speed,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,5,0.05");W_BIND(animate,Variant::BOOL,PROPERTY_HINT_NONE,"");
	W_BIND(surface_mesh, Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE, "PlaneMesh");
	W_BIND(optics, Variant::INT, PROPERTY_HINT_ENUM, "Legacy,Dielectric");
	W_BIND(wave_spectrum, Variant::INT, PROPERTY_HINT_ENUM, "Two Waves,Wind Spectrum");
	W_BIND(wind_direction_degrees, Variant::FLOAT, PROPERTY_HINT_RANGE, "-180,180,0.1,suffix:°");

	W_BIND(surface_roughness, Variant::FLOAT, PROPERTY_HINT_RANGE, "0.02,1,0.01");
	W_BIND(index_of_refraction, Variant::FLOAT, PROPERTY_HINT_RANGE, "1,2,0.001");
	W_BIND(surface_opacity, Variant::FLOAT, PROPERTY_HINT_RANGE, "0,1,0.001");
	W_BIND(reflection_texture, Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE, "Texture2D");
	ClassDB::bind_method(D_METHOD("set_reflection_flip_y", "flip"), &CageWaterSurface3D::set_reflection_flip_y);
	ClassDB::bind_method(D_METHOD("is_reflection_flip_y"), &CageWaterSurface3D::is_reflection_flip_y);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "reflection_flip_y"), "set_reflection_flip_y", "is_reflection_flip_y");
	ClassDB::bind_method(D_METHOD("get_active_surface_size"), &CageWaterSurface3D::get_active_surface_size);
	ClassDB::bind_method(D_METHOD("supports_analytic_trace"), &CageWaterSurface3D::supports_analytic_trace);
 ClassDB::bind_method(D_METHOD("set_wave_time","radians"),&CageWaterSurface3D::set_wave_time);ClassDB::bind_method(D_METHOD("get_wave_time"),&CageWaterSurface3D::get_wave_time);
#undef W_BIND
}
void CageWaterSurface3D::_validate_property(PropertyInfo &p) const {
	if (p.name == "mesh" || p.name == "material_override" || p.name.begins_with("surface_material_override/")) {
		p.usage = PROPERTY_USAGE_NONE;
	} else if (optics == 0 && (p.name == "surface_roughness" || p.name == "index_of_refraction" || p.name == "surface_opacity" || p.name == "reflection_texture" || p.name == "reflection_flip_y" || p.name == "wave_spectrum" || p.name == "wind_direction_degrees")) {
		p.usage &= ~PROPERTY_USAGE_EDITOR;
	} else if (p.name == "wind_direction_degrees" && wave_spectrum == 0) {
		p.usage &= ~PROPERTY_USAGE_EDITOR;
	}
}
CageWaterSurface3D::CageWaterSurface3D() {
	plane.instantiate();
	water.instantiate();
	_update_optics_shader();
	plane->set_material(water);
	set_mesh(plane);
	set_cast_shadows_setting(SHADOW_CASTING_SETTING_OFF);
	_shape();
	_sync();
}
void CageWaterSurface3D::_update_optics_shader() {
	Ref<Shader> shader;
	shader.instantiate();
	const bool transparent = optics == 1 && surface_opacity < 1.0;
	String source = "shader_type spatial;\n";
	source += transparent ? "render_mode cull_disabled,blend_mix,depth_draw_never;\n#define CAGE_WATER_TRANSPARENT\n" : "render_mode cull_disabled;\n";
	if (optics == 1) {
		source += "#define CAGE_DIELECTRIC_WAVE_NORMALS\n";
		if (wave_spectrum == 1) {
			source += "#define CAGE_WIND_SPECTRUM\n";
		}
	}
	source += WATER_WAVES;
	source += optics == 1 ? WATER_DIELECTRIC : WATER_LEGACY;
	shader->set_code(source);
	water->set_shader(shader);
}
bool CageWaterSurface3D::_supports_authored_plane() const {
	return surface_mesh.is_valid() && surface_mesh->get_orientation() == PlaneMesh::FACE_Y &&
			surface_mesh->get_center_offset().is_zero_approx() && surface_mesh->get_size().is_finite() &&
			surface_mesh->get_size().x > 0.0 && surface_mesh->get_size().y > 0.0;
}
void CageWaterSurface3D::_surface_mesh_changed() {
	const bool authored = _supports_authored_plane();
	set_mesh(authored ? Ref<Mesh>(surface_mesh) : Ref<Mesh>(plane));
	set_material_override(authored ? Ref<Material>(water) : Ref<Material>());
	_shape();
	update_configuration_warnings();
}
void CageWaterSurface3D::_shape() {
	if (plane.is_null()) {
		return;
	}
	plane->set_size(extent);
	plane->set_subdivide_width(CLAMP(int(Math::ceil(extent.x * 10.0 / wavelength)), 4, 128));
	plane->set_subdivide_depth(CLAMP(int(Math::ceil(extent.y * 10.0 / wavelength)), 4, 128));
	const Vector2 active_extent = get_active_surface_size();
	set_custom_aabb(AABB(Vector3(-active_extent.x * .5, -amplitude * 1.33 - .01, -active_extent.y * .5),
			Vector3(active_extent.x, amplitude * 2.66 + .02, active_extent.y)));
}
Vector2 CageWaterSurface3D::get_active_surface_size() const {
	return _supports_authored_plane() ? surface_mesh->get_size() : extent;
}
PackedStringArray CageWaterSurface3D::get_configuration_warnings() const {
	PackedStringArray result = MeshInstance3D::get_configuration_warnings();
	if (surface_mesh.is_valid() && !_supports_authored_plane()) {
		result.push_back(RTR("The selected water mesh is no longer a centered Y-facing plane. The generated grid is used instead."));
	}
	return result;
}
bool CageWaterSurface3D::supports_analytic_trace() const {
	// The opt-in dielectric reflects the actual authored probe/feed and may
	// be translucent. A depth-only analytic overlay would replace that
	// composition and cannot correctly see the background through the water.
	return optics == 0;
}
void CageWaterSurface3D::set_surface_mesh(const Ref<PlaneMesh> &p_mesh) {
	if (surface_mesh == p_mesh) {
		return;
	}
	ERR_FAIL_COND_MSG(p_mesh.is_valid() && (p_mesh->get_orientation() != PlaneMesh::FACE_Y ||
			!p_mesh->get_center_offset().is_zero_approx() || !p_mesh->get_size().is_finite() ||
			p_mesh->get_size().x <= 0.0 || p_mesh->get_size().y <= 0.0),
			"The optical surface requires a centered, positive-sized Y-facing PlaneMesh.");
	const Callable callback = callable_mp(this, &CageWaterSurface3D::_surface_mesh_changed);
	if (surface_mesh.is_valid()) {
		surface_mesh->disconnect_changed(callback);
	}
	surface_mesh = p_mesh;
	if (surface_mesh.is_valid()) {
		surface_mesh->connect_changed(callback);
	}
	_surface_mesh_changed();
}
void CageWaterSurface3D::_sync() {
	if (water.is_null()) {
		return;
	}
	water->set_shader_parameter("wave_amp", amplitude);
	water->set_shader_parameter("wave_len", wavelength);
	water->set_shader_parameter("strength", strength);
	water->set_shader_parameter("tint", tint);
	water->set_shader_parameter("wave_time", phase);
	if (optics == 1) {
		water->set_shader_parameter("surface_roughness", surface_roughness);
		water->set_shader_parameter("ior", index_of_refraction);
		water->set_shader_parameter("water_opacity", surface_opacity);
		water->set_shader_parameter("planar", reflection_texture);
		water->set_shader_parameter("planar_present", reflection_texture.is_valid());
		water->set_shader_parameter("flip_planar_y", reflection_flip_y);
		if (wave_spectrum == 1) {
			const real_t radians = Math::deg_to_rad(wind_direction_degrees);
			water->set_shader_parameter("wind_direction", Vector2(Math::cos(radians), Math::sin(radians)));
		}
	}
}
void CageWaterSurface3D::set_optics(int p_mode) {
	ERR_FAIL_INDEX(p_mode, 2);
	if (optics != p_mode) {
		optics = p_mode;
		_update_optics_shader();
		_sync();
		notify_property_list_changed();
	}
}
void CageWaterSurface3D::set_wave_spectrum(int p_spectrum) {
	ERR_FAIL_INDEX(p_spectrum, 2);
	if (wave_spectrum != p_spectrum) {
		wave_spectrum = p_spectrum;
		if (optics == 1) {
			_update_optics_shader();
			_sync();
		}
		notify_property_list_changed();
	}
}
void CageWaterSurface3D::set_wind_direction_degrees(real_t p_angle) {
	ERR_FAIL_COND(!Math::is_finite(p_angle));
	wind_direction_degrees = Math::fposmod(p_angle + 180.0, 360.0) - 180.0;
	_sync();
}
void CageWaterSurface3D::set_surface_roughness(real_t p_roughness) {
	ERR_FAIL_COND(!Math::is_finite(p_roughness));
	surface_roughness = CLAMP(p_roughness, .02, 1.0);
	_sync();
}
void CageWaterSurface3D::set_index_of_refraction(real_t p_ior) {
	ERR_FAIL_COND(!Math::is_finite(p_ior));
	index_of_refraction = CLAMP(p_ior, 1.0, 2.0);
	_sync();
}
void CageWaterSurface3D::set_surface_opacity(real_t p_opacity) {
	ERR_FAIL_COND(!Math::is_finite(p_opacity));
	const bool was_opaque = surface_opacity == 1.0;
	surface_opacity = CLAMP(p_opacity, 0.0, 1.0);
	if (optics == 1 && was_opaque != (surface_opacity == 1.0)) {
		_update_optics_shader();
	}
	_sync();
}
void CageWaterSurface3D::set_reflection_texture(const Ref<Texture2D> &p_texture) {
	reflection_texture = p_texture;
	_sync();
}
void CageWaterSurface3D::set_reflection_flip_y(bool p_flip) {
	reflection_flip_y = p_flip;
	_sync();
}
void CageWaterSurface3D::set_wave_preset(int v){
	if(v<0||v>3){return;}wave_preset=v;
	if(v<3){const real_t heights[]={.015,.032,.10},lengths[]={3.6,3.2,2.5};amplitude=heights[v];wavelength=lengths[v];_shape();_sync();notify_property_list_changed();}
}
void CageWaterSurface3D::set_surface_size(Vector2 v){if(v.is_finite()){extent=v.clamp(Vector2(.25,.25),Vector2(256,256));_shape();}}
void CageWaterSurface3D::set_wave_amplitude(real_t v){if(Math::is_finite(v)){if(!Math::is_equal_approx(amplitude,v)){wave_preset=3;}amplitude=CLAMP(v,0.,1.);_shape();_sync();}}
void CageWaterSurface3D::set_wave_length(real_t v){if(Math::is_finite(v)){if(!Math::is_equal_approx(wavelength,v)){wave_preset=3;}wavelength=CLAMP(v,.4,32.);_shape();_sync();}}
void CageWaterSurface3D::set_wave_speed(real_t v){if(Math::is_finite(v)){speed=CLAMP(v,0.,5.);}}
void CageWaterSurface3D::set_wave_time(real_t v){if(Math::is_finite(v)){phase=v;if(water.is_valid()){water->set_shader_parameter("wave_time",phase);}}}
void CageWaterSurface3D::set_reflection_strength(real_t v){if(Math::is_finite(v)){strength=CLAMP(v,0.,1.);_sync();}}
void CageWaterSurface3D::set_water_color(Color v){tint=v;_sync();}
void CageWaterSurface3D::set_animate(bool v){animate=v;if(is_inside_tree()){set_process_internal(animate&&!Engine::get_singleton()->is_editor_hint());}}
void CageWaterSurface3D::_notification(int p){
 if(p==NOTIFICATION_ENTER_TREE){set_process_internal(animate&&!Engine::get_singleton()->is_editor_hint());}
 if(p==NOTIFICATION_INTERNAL_PROCESS){set_wave_time(phase+get_process_delta_time()*speed);}
}
