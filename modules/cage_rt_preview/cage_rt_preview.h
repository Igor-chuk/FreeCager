#pragma once

#include "core/object/ref_counted.h"
#include "core/variant/typed_array.h"

class Image;
class CageTraceService;

// An explicit offline render job. Only copies of mesh triangles/materials/camera
// cross the worker boundary. Dropping the last handle cancels and joins its worker.
class CageOfflinePathJob : public RefCounted {
	GDCLASS(CageOfflinePathJob, RefCounted);
	friend class CageTraceService;
	struct State;
	State *state = nullptr;
protected:
	static void _bind_methods();
public:
	CageOfflinePathJob();
	~CageOfflinePathJob();
	void cancel();
	Dictionary get_status() const;
	Ref<Image> get_image() const;
};
class Camera3D;
class MeshInstance3D;

// A synchronous development tool; not a Viewport effect or a game setting.
class BrutoRTPreview : public RefCounted {
	GDCLASS(BrutoRTPreview, RefCounted);

protected:
	static void _bind_methods();

public:
	Dictionary capabilities() const;
	Dictionary capture(Camera3D *p_camera, const TypedArray<MeshInstance3D> &p_meshes, MeshInstance3D *p_mirror, Vector2i p_resolution, const String &p_backend = "auto", bool p_allow_software_lab = false) const;
};

// Public CAGE API. The old class name remains registered for existing resources.
class CageTraceService : public BrutoRTPreview {
	GDCLASS(CageTraceService, BrutoRTPreview);
protected:
	static void _bind_methods();
public:
	Ref<CageOfflinePathJob> begin_cpu_path_capture(Camera3D *p_camera, const TypedArray<MeshInstance3D> &p_meshes, MeshInstance3D *p_mirror, Vector2i p_resolution) const;
};
