#pragma once
#include "scene/3d/mesh_instance_3d.h"
#include "scene/resources/3d/primitive_meshes.h"
#include "scene/resources/material.h"

// Finite shore / lake / harbor surface. Raster and traced waves share these parameters.
class CageWaterSurface3D : public MeshInstance3D {
 GDCLASS(CageWaterSurface3D, MeshInstance3D);
 Ref<PlaneMesh> plane; Ref<ShaderMaterial> water;
 Vector2 extent=Vector2(12,12);
 Color tint=Color(.055,.25,.29);
 int wave_preset=0;
 real_t amplitude=.015,wavelength=3.6,speed=1.,strength=.82,phase=0.;
 bool animate=true;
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
};
