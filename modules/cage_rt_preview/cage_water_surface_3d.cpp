#include "cage_water_surface_3d.h"
#include "core/object/class_db.h"
#include "core/config/engine.h"
#include "scene/resources/shader.h"

static constexpr char WATER_SHADER[] = R"water(shader_type spatial;
render_mode cull_disabled;
uniform float wave_time=0.0;
uniform float wave_amp=0.015;
uniform float wave_len=3.6;
uniform float strength=0.82;
uniform vec4 tint:source_color=vec4(0.055,0.25,0.29,1.0);
void vertex(){
 vec2 x=VERTEX.xz;float k=6.28318530718/wave_len;
 float a=k*dot(x,vec2(.8192319,.5734623))+wave_time;
 float b=k*1.63*dot(x,vec2(-.3713907,.9284767))-wave_time*1.37;
 VERTEX.y+=wave_amp*(sin(a)+.32*sin(b));
 vec2 g=wave_amp*k*(cos(a)*vec2(.8192319,.5734623)+.5216*cos(b)*vec2(-.3713907,.9284767));
 NORMAL=normalize(vec3(-g.x,1.,-g.y));
}
void fragment(){ALBEDO=mix(tint.rgb,vec3(.87,.94,.96),strength*.68);METALLIC=strength;ROUGHNESS=mix(.22,.035,strength);SPECULAR=.55;}
)water";
void CageWaterSurface3D::_bind_methods(){
#define W_BIND(prop,vt,hint,hstr) ClassDB::bind_method(D_METHOD("set_" #prop,"value"),&CageWaterSurface3D::set_##prop);ClassDB::bind_method(D_METHOD("get_" #prop),&CageWaterSurface3D::get_##prop);ADD_PROPERTY(PropertyInfo(vt,#prop,hint,hstr),"set_" #prop,"get_" #prop)
 W_BIND(wave_preset,Variant::INT,PROPERTY_HINT_ENUM,"Calm cove,Harbor ripple,Choppy water,Custom");W_BIND(surface_size,Variant::VECTOR2,PROPERTY_HINT_NONE,""); W_BIND(water_color,Variant::COLOR,PROPERTY_HINT_NONE,"");
 W_BIND(reflection_strength,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,1,0.01");
 W_BIND(wave_amplitude,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,1,0.005,suffix:m");W_BIND(wave_length,Variant::FLOAT,PROPERTY_HINT_RANGE,"0.4,32,0.05,suffix:m");
 W_BIND(wave_speed,Variant::FLOAT,PROPERTY_HINT_RANGE,"0,5,0.05");W_BIND(animate,Variant::BOOL,PROPERTY_HINT_NONE,"");
 ClassDB::bind_method(D_METHOD("set_wave_time","radians"),&CageWaterSurface3D::set_wave_time);ClassDB::bind_method(D_METHOD("get_wave_time"),&CageWaterSurface3D::get_wave_time);
#undef W_BIND
}
void CageWaterSurface3D::_validate_property(PropertyInfo &p) const {
 if(p.name=="mesh"||p.name=="material_override"||p.name.begins_with("surface_material_override/")){p.usage=PROPERTY_USAGE_NONE;}
}
CageWaterSurface3D::CageWaterSurface3D(){
 plane.instantiate();water.instantiate();Ref<Shader> shader;shader.instantiate();shader->set_code(WATER_SHADER);water->set_shader(shader);plane->set_material(water);set_mesh(plane);set_cast_shadows_setting(SHADOW_CASTING_SETTING_OFF);_shape();_sync();
}
void CageWaterSurface3D::_shape(){
 if(!plane.is_valid()){return;}plane->set_size(extent);
 plane->set_subdivide_width(CLAMP(int(Math::ceil(extent.x*10./wavelength)),4,128));plane->set_subdivide_depth(CLAMP(int(Math::ceil(extent.y*10./wavelength)),4,128));
 set_custom_aabb(AABB(Vector3(-extent.x*.5,-amplitude*1.33-.01,-extent.y*.5),Vector3(extent.x,amplitude*2.66+.02,extent.y)));
}
void CageWaterSurface3D::_sync(){if(water.is_valid()){water->set_shader_parameter("wave_amp",amplitude);water->set_shader_parameter("wave_len",wavelength);water->set_shader_parameter("strength",strength);water->set_shader_parameter("tint",tint);water->set_shader_parameter("wave_time",phase);}}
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
