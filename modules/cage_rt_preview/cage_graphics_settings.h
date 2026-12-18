#pragma once
#include "core/object/object.h"
#include "core/variant/variant.h"
#include "core/object/class_db.h"
class CageScenePolicy;
class Node;
class MultiMesh;
class CageGraphicsSettings : public Object {
 GDCLASS(CageGraphicsSettings,Object);
 int rt=-1, pt=-1, quality=-1; bool attempted_load=false;
 ObjectID menu;
 double mean_ms=0, headroom=0, overload=0, cooldown=2.0;
 bool auto_rt=false,auto_pt=false;
 uint64_t previous_us=0, previous_frame=UINT64_MAX;
protected:
 static void _bind_methods();
public:
 CageScenePolicy *scene_policy=nullptr;
 bool explicit_path_on() const;
	bool explicit_rt_off() const; bool explicit_pt_off() const; bool is_local_tracing_allowed(Node *p_controller = nullptr) const;
 enum Policy { OFF=0, AUTO=1, ON=2 };
 enum Quality { PERFORMANCE=0, BALANCED=1, HIGH=2, CINEMATIC=3 };
 void set_reflections_policy(int p_value);void set_path_policy(int p_value);void set_quality(int p_value);
 int get_reflections_policy() const;int get_path_policy() const;int get_quality() const;
 int effective_mode() const;int trace_side() const;bool uses_project_quality() const { return quality < 0; } bool mirrors_requested() const;bool is_hardware_capable() const;
 bool use_probe_fallback() const { return get_reflections_policy()==AUTO && !auto_rt; }
 bool save_user_settings();bool load_user_settings();void use_project_defaults();Dictionary get_status() const;
 Dictionary pack_trace_surface(const Array &p_arrays, const Array &p_palette) const;
 PackedByteArray build_compute_bvh(const PackedFloat32Array &p_vertices) const;
 Dictionary partition_static_multimesh(const Ref<MultiMesh> &p_source, double p_cell_size, double p_displacement, int p_max_cells) const;
 void show_menu();void tick();
};
VARIANT_ENUM_CAST(CageGraphicsSettings::Policy);
VARIANT_ENUM_CAST(CageGraphicsSettings::Quality);
