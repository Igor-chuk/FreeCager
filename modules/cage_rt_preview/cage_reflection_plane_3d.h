#pragma once
#include "scene/3d/mesh_instance_3d.h"

class Camera3D;
// Explicit receiver: never inject a camera pass into an unmodified project.
// Opt-in scope is one plane per viewport/camera, in front of opaque solid geometry.
class CageReflectionPlane3D : public MeshInstance3D {
	GDCLASS(CageReflectionPlane3D, MeshInstance3D);
	Node *controller = nullptr;
	ObjectID camera_id;
	String reason = "waiting_for_camera";
	int mode = 0;
	double refresh_elapsed = 0;
	Vector<ObjectID> targets;
	String active_mode;
	bool counters = false;
	float reflectance = 0.88f;
	void ensure_default_mesh();
	void synchronize(bool p_force);
	void detach();
protected:
	static void _bind_methods();
	void _notification(int p_what);
public:

	void set_mode(int p_value);
	int get_mode() const { return mode; }
	void set_reflectance(float p_value);
	float get_reflectance() const { return reflectance; }
	void set_debug_counters(bool p_value);
	bool get_debug_counters() const { return counters; }
	void refresh_targets();
	Dictionary get_status() const;
	float trace_exposure(Camera3D *p_camera) const;
};
