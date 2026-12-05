#pragma once
#include "scene/main/node.h"

// Camera-color effect; entirely opt-in. The project's other cameras and viewports are untouched.
class Camera3D;

class CagePathTracer3D : public Node {
	GDCLASS(CagePathTracer3D, Node);
	Node *driver = nullptr;
	int mode = 0;
	int global_scope = 0; bool surface_reflections=true,auto_use_probes=false;
	int max_trace_side = 0;
	int reconstruction_quality = 1;
protected:
	static void _bind_methods();
	void _notification(int p_what);
public:
	void set_mode(int p_mode);
	void set_global_scope(int p_scope);
	void set_surface_reflections(bool enabled,bool fallback);
	int get_mode() const { return mode; }
	void set_max_trace_side(int p_side);
	void set_reconstruction_quality(int p_quality);
	int get_max_trace_side() const { return max_trace_side; }
	Dictionary get_status() const;
	float trace_exposure(Camera3D *p_camera) const;
};
