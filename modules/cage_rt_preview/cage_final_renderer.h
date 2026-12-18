#pragma once
#include "core/io/image.h"
#include "core/object/ref_counted.h"
#include "scene/3d/camera_3d.h"

// Explicit offline job. Capture uses the main thread once. No process callback,
// viewport redirection, project setting, or rendering-device dependency.
class CageFinalRenderer : public RefCounted {
	GDCLASS(CageFinalRenderer, RefCounted);
	struct Job;
	Job *job = nullptr;

protected:
	static void _bind_methods();

public:
	Error begin(Node *root, Camera3D *camera, const Dictionary &options);
	bool step(int tiles);
	Dictionary get_status() const;
	Ref<Image> get_image(const String &pass) const;
	Error save_exr(const String &path, const String &pass) const;
	Error checkpoint(const String &path) const;
	Error resume(const String &path);
	~CageFinalRenderer();
};
