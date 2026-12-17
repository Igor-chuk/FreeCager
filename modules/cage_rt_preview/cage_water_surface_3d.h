#pragma once
#include "scene/3d/mesh_instance_3d.h"
#include "scene/resources/3d/primitive_meshes.h"
#include "scene/resources/material.h"
#include "scene/resources/texture.h"

// Finite shore / lake / harbor surface. Raster and traced waves share these parameters.
class CageWaterSurface3D : public MeshInstance3D {
 GDCLASS(CageWaterSurface3D, MeshInstance3D);
 Ref<PlaneMesh> plane; Ref<ShaderMaterial> water;
	Ref<PlaneMesh> surface_mesh;
	Ref<Texture2D> reflection_texture;
	Vector2 extent = Vector2(12, 12);
 Color tint=Color(.055,.25,.29);
 int wave_preset=0;
 real_t amplitude=.015,wavelength=3.6,speed=1.,strength=.82,phase=0.;
 bool animate=true;
	int optics = 0;
	real_t surface_roughness = 0.14;
	real_t index_of_refraction = 1.333;
	real_t surface_opacity = 1.0;
	bool reflection_flip_y = true;
	int wave_spectrum = 0;
	real_t wind_direction_degrees = 90.0;


	bool _supports_authored_plane() const;
	void _surface_mesh_changed();
	void _update_optics_shader();
	void _sync(); void _shape();
protected:
 static void _bind_methods();void _notification(int p_what);void _validate_property(PropertyInfo &p_property) const;
public:
 CageWaterSurface3D();
 void set_wave_preset(int p);int get_wave_preset() const {return wave_preset;}
 void set_surface_size(Vector2 v);Vector2 get_surface_size() const {return extent;}
 void set_wave_amplitude(real_t v);real_t get_wave_amplitude() const {return amplitude;}
 void set_wave_length(real_t v);real_t get_wave_length() const {return wavelength;}
 void set_wave_speed(real_t v);real_t get_wave_speed() const {return speed;}
 void set_wave_time(real_t v);real_t get_wave_time() const {return phase;}
 void set_reflection_strength(real_t v);real_t get_reflection_strength() const {return strength;}
 void set_water_color(Color v);Color get_water_color() const {return tint;}
 void set_animate(bool v);bool get_animate() const {return animate;}
	void set_wave_spectrum(int p_spectrum);
	int get_wave_spectrum() const { return wave_spectrum; }
	void set_wind_direction_degrees(real_t p_angle);
	real_t get_wind_direction_degrees() const { return wind_direction_degrees; }
	void set_surface_mesh(const Ref<PlaneMesh> &p_mesh);
	Ref<PlaneMesh> get_surface_mesh() const { return surface_mesh; }
	Vector2 get_active_surface_size() const;
	bool supports_analytic_trace() const;
	PackedStringArray get_configuration_warnings() const override;
	void set_optics(int p_mode);
	int get_optics() const { return optics; }
	void set_surface_roughness(real_t p_roughness);
	real_t get_surface_roughness() const { return surface_roughness; }
	void set_index_of_refraction(real_t p_ior);
	real_t get_index_of_refraction() const { return index_of_refraction; }
	void set_surface_opacity(real_t p_opacity);
	real_t get_surface_opacity() const { return surface_opacity; }
	void set_reflection_texture(const Ref<Texture2D> &p_texture);
	Ref<Texture2D> get_reflection_texture() const { return reflection_texture; }
	void set_reflection_flip_y(bool p_flip);
	bool is_reflection_flip_y() const { return reflection_flip_y; }
};
