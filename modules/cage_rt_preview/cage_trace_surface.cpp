#include "cage_graphics_settings.h"

#include "scene/resources/mesh.h"

// Convert once per distinct vertex before expanding the indexed triangle stream.
// Input arrays remain shared and read-only. No transient Mesh RID or GPU readback.
Dictionary CageGraphicsSettings::pack_trace_surface(const Array &a, const Array &palette) const {
	if (a.size() != Mesh::ARRAY_MAX || a[Mesh::ARRAY_VERTEX].get_type() != Variant::PACKED_VECTOR3_ARRAY) {
		return {};
	}
	PackedVector3Array vertices = a[Mesh::ARRAY_VERTEX];
	PackedVector3Array normals = a[Mesh::ARRAY_NORMAL];
	PackedInt32Array indices = a[Mesh::ARRAY_INDEX];
	PackedVector2Array uv = a[Mesh::ARRAY_TEX_UV];
	PackedColorArray colors = a[Mesh::ARRAY_COLOR];
	const int size = vertices.size();
	const int count = indices.is_empty() ? size : indices.size();
	if (!size || !count || count % 3 || count > 524288 * 3) {
		return {};
	}
	const bool normal = normals.size() == size;
	const bool textured = uv.size() == size;
	const bool painted = colors.size() == size;
	if (!palette.is_empty()) {
		PackedInt32Array bones = a[Mesh::ARRAY_BONES];
		PackedFloat32Array weights = a[Mesh::ARRAY_WEIGHTS];
		const int slots = bones.size() / size;
		if ((slots != 4 && slots != 8) || size * slots != bones.size() || bones.size() != weights.size()) {
			return {};
		}
		Vector<Transform3D> transforms;
		for (int i = 0; i < palette.size(); ++i) {
			if (palette[i].get_type() != Variant::TRANSFORM3D) {
				return {};
			}
			transforms.push_back(palette[i]);
		}
		Vector3 *v = vertices.ptrw();
		Vector3 *n = normal ? normals.ptrw() : nullptr;
		for (int i = 0; i < size; ++i) {
			Vector3 pos, dir;
			for (int j = i * slots; j < (i + 1) * slots; ++j) {
				const float w = weights[j];
				if (w <= 0) {
					continue;
				}
				if (bones[j] < 0 || bones[j] >= transforms.size() || !Math::is_finite(w)) {
					return {};
				}
				const Transform3D &t = transforms[bones[j]];
				pos += t.xform(v[i]) * w;
				if (normal) {
					dir += t.basis.xform(n[i]) * w;
				}
			}
			v[i] = pos;
			if (normal) {
				n[i] = dir.normalized();
			}
		}
	}
	PackedFloat32Array xyz, attr;
	xyz.resize(count * 3);
	attr.resize(count * 8);
	float *x = xyz.ptrw();
	float *y = attr.ptrw();
	int valid = 0;
	AABB bounds;
	for (int i = 0; i < count; i += 3) {
		int ids[3];
		for (int j = 0; j < 3; ++j) {
			ids[j] = indices.is_empty() ? i + j : indices[i + j];
			if (ids[j] < 0 || ids[j] >= size) {
				return {};
			}
		}
		const Vector3 &v = vertices[ids[0]];
		const Vector3 face = (vertices[ids[1]] - v).cross(vertices[ids[2]] - v).normalized();
		if (!face.is_finite() || face.is_zero_approx()) {
			continue;
		}
		if (!valid++) {
			bounds = AABB(v, Vector3());
		}
		*y++ = face.x;
		*y++ = face.y;
		*y++ = face.z;
		*y++ = 0;
		for (int k : ids) {
			const Vector3 &p = vertices[k];
			bounds.expand_to(p);
			*x++ = p.x;
			*x++ = p.y;
			*x++ = p.z;
			Vector3 n = normal ? normals[k] : face;
			if (!n.is_finite() || n.is_zero_approx()) {
				n = face;
			}
			*y++ = n.x;
			*y++ = n.y;
			*y++ = n.z;
			*y++ = painted ? colors[k].to_rgba32() >> 8 : 0xffffff;
		}
		for (int k : ids) {
			*y++ = textured ? uv[k].x : 0;
			*y++ = textured ? uv[k].y : 0;
		}
		*y++ = 0;
		*y++ = 0;
	}
	if (!valid) {
		return {};
	}
	xyz.resize(valid * 9);
	attr.resize(valid * 24);
	Dictionary result;
	result["positions"] = xyz;
	result["attributes"] = attr;
	result["bounds"] = bounds;
	result["textured"] = textured;
	result["painted"] = painted;
	result["count"] = valid;
	result["invalid"] = count / 3 - valid;
	return result;
}
