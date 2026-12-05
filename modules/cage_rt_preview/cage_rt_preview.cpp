#include "cage_rt_preview.h"
#include "mirror_shaders.h"
#include "cage_path_shader.h"

#include "core/io/image.h"
#include "core/object/class_db.h"
#include "core/os/thread.h"
#include "scene/3d/camera_3d.h"
#include "servers/display/display_server.h"
#include "scene/3d/mesh_instance_3d.h"
#include "scene/resources/material.h"
#include "scene/resources/mesh.h"
#include "servers/rendering/rendering_device.h"
#include "servers/rendering/rendering_server.h"

#include <algorithm>
#include <atomic>
#include <cstring>
#include <vector>

namespace {
constexpr int MAX_MESHES = 256;
constexpr int MAX_TRIANGLES = 65536;
constexpr int MAX_PIXELS = 128 * 128;
constexpr float EPS = 0.0005;
using RD = RenderingDevice;

struct Vertex {
	float x, y, z;
};
struct Surface {
	float x, y, z, mirror;
};
struct TraceResult {
	int32_t first, reflected, wrote, reserved;
};
static_assert(sizeof(Vertex) == 12 && sizeof(Surface) == 16 && sizeof(TraceResult) == 16);

struct Snapshot {
	Vector<Vertex> vertices;
	Vector<Surface> surfaces;
	Vector<Color> colors;
	float camera[16];
	int mirrors = 0;
	int skipped_surfaces = 0;
	bool limited = false;
};

struct LocalDevice {
	RD *rd;
	Vector<RID> owned;
	explicit LocalDevice(RD *p_rd) : rd(p_rd) {}
	RID own(const RID &p_rid) {
		if (p_rid.is_valid()) {
			owned.push_back(p_rid);
		}
		return p_rid;
	}
	~LocalDevice() {
		if (rd != nullptr) {
			for (int i = owned.size() - 1; i >= 0; --i) {
				rd->free_rid(owned[i]);
			}
			memdelete(rd);
		}
	}
};

const Color BACKGROUND(0.055, 0.095, 0.16);
const Color MIRROR_BASE(0.22, 0.30, 0.33);

Vertex _pack(Vector3 p) {
	return { float(p.x), float(p.y), float(p.z) };
}

void _snapshot_mesh(MeshInstance3D &p_instance, const Vector3 &p_offset, bool p_mirror, Snapshot &r_scene) {
	const Ref<Mesh> mesh = p_instance.get_mesh();
	if (mesh.is_null()) {
		return;
	}
	if (mesh->get_blend_shape_count() != 0 || p_instance.get_skin().is_valid() || p_instance.get_skin_reference().is_valid() || p_instance.get_transparency() != 0 || p_instance.get_material_overlay().is_valid()) {
		r_scene.skipped_surfaces += mesh->get_surface_count();
		return;
	}
	Transform3D world = p_instance.get_global_transform();
	world.origin -= p_offset;
	for (int surface = 0; surface < mesh->get_surface_count(); ++surface) {
		if (mesh->surface_get_primitive_type(surface) != Mesh::PRIMITIVE_TRIANGLES) {
			++r_scene.skipped_surfaces;
			continue;
		}
		Ref<Material> material = p_instance.get_active_material(surface);
		Ref<BaseMaterial3D> base = material;
		if (material.is_valid() && (base.is_null() || base->get_transparency() != BaseMaterial3D::TRANSPARENCY_DISABLED || material->get_next_pass().is_valid())) {
			++r_scene.skipped_surfaces;
			continue;
		}
		const Array arr = mesh->surface_get_arrays(surface);
		if (arr.size() != Mesh::ARRAY_MAX || Variant::PACKED_VECTOR3_ARRAY != arr[Mesh::ARRAY_VERTEX].get_type()) {
			++r_scene.skipped_surfaces;
			continue;
		}
		const PackedVector3Array vertices = arr[Mesh::ARRAY_VERTEX];
		const PackedInt32Array indices = arr[Mesh::ARRAY_INDEX];
		const bool indexed = !indices.is_empty();
		const int faces = (indexed ? indices.size() : vertices.size()) / 3;
		if (faces > MAX_TRIANGLES - r_scene.surfaces.size()) {
			r_scene.limited = true;
			return;
		}
		const Color c = base.is_valid() ? base->get_albedo() : Color(0.62, 0.64, 0.68);
		for (int j = 0; j < faces * 3; j += 3) {
			const int ia = indexed ? indices[j] : j;
			const int ib = indexed ? indices[j + 1] : j + 1;
			const int ic = indexed ? indices[j + 2] : j + 2;
			if (ia < 0 || ib < 0 || ic < 0 || ia >= vertices.size() || ib >= vertices.size() || ic >= vertices.size()) {
				continue;
			}
			const Vector3 a = world.xform(vertices[ia]);
			const Vector3 b = world.xform(vertices[ib]);
			const Vector3 cpos = world.xform(vertices[ic]);
			if (!a.is_finite() || !b.is_finite() || !cpos.is_finite()) {
				continue;
			}
			const Vector3 n = (b - a).cross(cpos - a).normalized();
			if (!n.is_finite() || n.is_zero_approx()) {
				continue;
			}
			r_scene.vertices.push_back(_pack(a));
			r_scene.vertices.push_back(_pack(b));
			r_scene.vertices.push_back(_pack(cpos));
			r_scene.surfaces.push_back({float(n.x), float(n.y), float(n.z), p_mirror ? 1.f : 0.f});
			r_scene.colors.push_back(c);
			if (p_mirror) {
				++r_scene.mirrors;
			}
		}
	}
}

void _frame(Camera3D *p_camera, const Vector2i &p_size, Snapshot &r_scene) {
	const float aspect = float(p_size.x) / float(p_size.y);
	const bool perspective = p_camera->get_projection() == Camera3D::PROJECTION_PERSPECTIVE;
	const bool vertical = p_camera->get_keep_aspect_mode() == Camera3D::KEEP_HEIGHT;
	const float near_z = p_camera->get_near();
	const float half_extent = perspective ? near_z * Math::tan(Math::deg_to_rad(p_camera->get_fov()) * 0.5) : p_camera->get_size() * 0.5;
	const Basis b = p_camera->get_camera_transform().basis.orthonormalized();
	const Vector3 x = b.get_column(0), y = b.get_column(1), z = -b.get_column(2);
	const float c[16] = {
		float(x.x), float(x.y), float(x.z), vertical ? half_extent * aspect : half_extent,
		float(y.x), float(y.y), float(y.z), vertical ? half_extent : half_extent / aspect,
		float(z.x), float(z.y), float(z.z), float(p_camera->get_far()),
		near_z, perspective ? 1.f : 0.f, EPS, 0.f
	};
	std::memcpy(r_scene.camera, c, sizeof(c));
}

String _trace(RD *p_device, const Snapshot &p_scene, const Vector2i &p_size, Vector<uint8_t> &r_payload, bool p_path) {
	LocalDevice alloc(p_device);
	RD &rd = *alloc.rd;
	const RD::ShaderStage stages[] = { RD::SHADER_STAGE_RAYGEN, RD::SHADER_STAGE_CLOSEST_HIT, RD::SHADER_STAGE_MISS };
	const char *const source[] = { p_path ? CagePathShaders::GEN : BrutoRTShaders::GEN, BrutoRTShaders::HIT, BrutoRTShaders::MISS };
	Vector<RD::ShaderStageSPIRVData> spirv;
	for (int i = 0; i < 3; ++i) {
		String error;
		const Vector<uint8_t> compiled = rd.shader_compile_spirv_from_source(stages[i], String(BrutoRTShaders::PREFIX) + source[i], RD::SHADER_LANGUAGE_GLSL, &error);
		if (compiled.is_empty()) {
			return "shader_compile_failed: " + error;
		}
		RD::ShaderStageSPIRVData data;
		data.shader_stage = stages[i];
		data.spirv = compiled;
		spirv.push_back(data);
	}
	const RID shader = alloc.own(rd.shader_create_from_spirv(spirv, p_path ? "CAGE PT snapshot" : "CAGE RT snapshot"));
	if (shader.is_null()) {
		return "shader_create_failed";
	}
	RD::PipelineShader stage;
	stage.shader = shader;
	RD::HitGroup group;
	group.closest_hit_shader = stage;
	const RID pipeline = alloc.own(rd.raytracing_pipeline_create({ &stage, 1 }, { &stage, 1 }, { &group, 1 }, 1));
	if (pipeline.is_null()) {
		return "pipeline_create_failed";
	}
	const uint32_t vbytes = p_scene.vertices.size() * sizeof(Vertex);
	const RID vertices = alloc.own(rd.vertex_buffer_create(vbytes, { reinterpret_cast<const uint8_t *>(p_scene.vertices.ptr()), vbytes }, RD::BUFFER_CREATION_ACCELERATION_STRUCTURE_BUILD_INPUT_READ_ONLY_BIT));
	const uint32_t sbytes = p_scene.surfaces.size() * sizeof(Surface);
	const RID metadata = alloc.own(rd.storage_buffer_create(sbytes, { reinterpret_cast<const uint8_t *>(p_scene.surfaces.ptr()), sbytes }));
	const RID camera = alloc.own(rd.uniform_buffer_create(sizeof(p_scene.camera), { reinterpret_cast<const uint8_t *>(p_scene.camera), sizeof(p_scene.camera) }));
	const uint32_t rbytes = p_size.x * p_size.y * sizeof(TraceResult);
	Vector<uint8_t> zeros;
	zeros.resize_initialized(rbytes);
	const RID output = alloc.own(rd.storage_buffer_create(rbytes, zeros));
	if (vertices.is_null() || metadata.is_null() || camera.is_null() || output.is_null()) {
		return "buffer_create_failed";
	}
	RD::AccelerationStructureGeometry geometry;
	geometry.flags = RD::ACCELERATION_STRUCTURE_GEOMETRY_OPAQUE_BIT;
	geometry.vertex_buffer = vertices;
	geometry.vertex_count = p_scene.vertices.size();
	geometry.vertex_stride = sizeof(Vertex);
	geometry.vertex_format = RD::DATA_FORMAT_R32G32B32_SFLOAT;
	const RID blas = alloc.own(rd.blas_create({ &geometry, 1 }, 0));
	if (blas.is_null() || rd.blas_build(blas) != OK) {
		return "blas_failed";
	}
	const RID sbt = alloc.own(rd.hit_sbt_create(pipeline, 1));
	if (sbt.is_null()) {
		return "sbt_create_failed";
	}
	const auto range = rd.hit_sbt_range_alloc(sbt, 1);
	const uint32_t group_id[] = { 0 };
	if (!range || rd.hit_sbt_range_update(sbt, range, 0, group_id) != OK) {
		return "sbt_range_failed";
	}
	const RID tlas = alloc.own(rd.tlas_create(1, 0));
	RD::AccelerationStructureInstance instance;
	instance.blas = blas;
	instance.hit_sbt_range = range;
	if (tlas.is_null() || rd.tlas_build(tlas, { &instance, 1 }) != OK) {
		return "tlas_failed";
	}
	Vector<RD::Uniform> uniforms;
	uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_ACCELERATION_STRUCTURE, 0, tlas));
	uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 1, output));
	uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 2, metadata));
	uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_UNIFORM_BUFFER, 3, camera));
	if (p_path) {
		Vector<Color> linear;
		linear.resize(p_scene.colors.size());
		for (int i = 0; i < linear.size(); ++i) {
			linear.write[i] = p_scene.colors[i].clamp().srgb_to_linear();
		}
		static_assert(sizeof(Color) == 4 * sizeof(float));
		const uint32_t len = uint32_t(linear.size()) * sizeof(Color);
		const RID colors = alloc.own(rd.storage_buffer_create(len, { reinterpret_cast<const uint8_t *>(linear.ptr()), len }));
		if (colors.is_null()) {
			return "path_material_buffer_failed";
		}
		uniforms.push_back(RD::Uniform(RD::UNIFORM_TYPE_STORAGE_BUFFER, 4, colors));
	}
	const RID set = alloc.own(rd.uniform_set_create(uniforms, shader, 0));
	if (set.is_null()) {
		return "bindings_failed";
	}
	const auto list = rd.raytracing_list_begin();
	if (list < 0) {
		return "list_failed";
	}
	rd.raytracing_list_bind_raytracing_pipeline(list, pipeline);
	rd.raytracing_list_bind_uniform_set(list, set, 0);
	rd.raytracing_list_trace_rays(list, 0, sbt, p_size.x, p_size.y, 1);
	rd.raytracing_list_end();
	rd.submit();
	rd.sync();
	r_payload = rd.buffer_get_data(output);
	if (r_payload.size() != rbytes) {
		return "readback_failed";
	}
	return String();
}
} // namespace

namespace {
struct CpuRay {
	Vector3 o, d;
	float min_t, max_t;
};

Vector3 _vector(const Vertex &p) {
	return {p.x, p.y, p.z};
}

Vector3 _vector(const float *p) {
	return {p[0], p[1], p[2]};
}

// Acceleration is scoped to one explicit snapshot, so edited meshes, camera and
// transforms never reuse stale geometry. The sample sequence and shading do not change.
struct CpuBounds {
	Vector3 lo, hi;
};
struct CpuTriangle {
	Vector3 a, ab, ac;
	CpuBounds bounds;
	Vector3 center;
};
struct CpuNode {
	CpuBounds bounds;
	int first, count, left, right;
};

class CpuAccel {
	static constexpr int LEAF_SIZE = 6;
	const std::atomic<bool> *stop = nullptr;
	bool stopping() const { return stop && stop->load(std::memory_order_relaxed); }
	std::vector<CpuTriangle> tris;
	std::vector<int> order;
	std::vector<CpuNode> nodes;

	int _build(int p_begin, int p_end) {
		if (stopping()) { return -1; }
		const int index = int(nodes.size());
		const CpuTriangle &first = tris[order[p_begin]];
		CpuBounds box = first.bounds;
		Vector3 c_lo = first.center;
		Vector3 c_hi = c_lo;
		for (int k = p_begin + 1; k < p_end; k++) {
			if ((k & 255) == 0 && stopping()) { return -1; }
			const CpuTriangle &tri = tris[order[k]];
			box.lo = box.lo.min(tri.bounds.lo);
			box.hi = box.hi.max(tri.bounds.hi);
			c_lo = c_lo.min(tri.center);
			c_hi = c_hi.max(tri.center);
		}
		nodes.push_back({ box, p_begin, p_end - p_begin, -1, -1 });
		if (p_end - p_begin > LEAF_SIZE) {
			const int axis = (c_hi - c_lo).max_axis_index();
			const int mid = p_begin + (p_end - p_begin) / 2;
			std::nth_element(order.begin() + p_begin, order.begin() + mid, order.begin() + p_end, [&](int a, int b) {
				const real_t ac = tris[a].center[axis];
				const real_t bc = tris[b].center[axis];
				return ac < bc || (ac == bc && a < b);
			});
			const int left = _build(p_begin, mid);
			const int right = _build(mid, p_end);
			if (left < 0 || right < 0) { return -1; }
			nodes[index].left = left;
			nodes[index].right = right;
			nodes[index].count = 0;
		}
		return index;
	}

	struct SlabRay {
		double inv[3];
		bool parallel[3];
		explicit SlabRay(const CpuRay &p_ray) {
			for (int j = 0; j < 3; j++) {
				parallel[j] = p_ray.d[j] == 0;
				inv[j] = parallel[j] ? 0.0 : 1.0 / double(p_ray.d[j]);
			}
		}
	};

	bool _box_hit(const CpuBounds &p_box, const CpuRay &p_ray, const SlabRay &p_slab, float p_limit, double &r_enter) {
		box_tests++;
		r_enter = p_ray.min_t;
		double t_stop = p_limit;
		for (int axis = 0; axis < 3; axis++) {
			if (p_slab.parallel[axis]) {
				if (p_ray.o[axis] < p_box.lo[axis] || p_ray.o[axis] > p_box.hi[axis]) {
					return false;
				}
				continue;
			}
			double lo = (double(p_box.lo[axis]) - p_ray.o[axis]) * p_slab.inv[axis];
			double hi = (double(p_box.hi[axis]) - p_ray.o[axis]) * p_slab.inv[axis];
			if (lo > hi) {
				std::swap(lo, hi);
			}
			r_enter = std::max(r_enter, lo);
			t_stop = std::min(t_stop, hi);
			if (r_enter > t_stop) {
				return false;
			}
		}
		return true;
	}

	void _test(int p_id, const CpuRay &p_ray, int &r_id, float &r_t) {
		triangle_tests++;
		const CpuTriangle &tri = tris[p_id];
		const Vector3 cross = p_ray.d.cross(tri.ac);
		const float det = tri.ab.dot(cross);
		if (Math::abs(det) < 1e-8f) {
			return;
		}
		const float inv_det = 1.f / det;
		const Vector3 delta = p_ray.o - tri.a;
		const float u = delta.dot(cross) * inv_det;
		if (u < 0.f || u > 1.f) {
			return;
		}
		const Vector3 q = delta.cross(tri.ab);
		const float v = p_ray.d.dot(q) * inv_det;
		if (v < 0.f || u + v > 1.f) {
			return;
		}
		const float t = tri.ac.dot(q) * inv_det;
		// Coplanar or shared-edge ties used to pick the first snapshot triangle.
		// The far limit remains exclusive even when there is an exact tie with it.
		if (t >= p_ray.min_t && (t < r_t || (r_id >= 0 && t == r_t && p_id < r_id))) {
			r_id = p_id;
			r_t = t;
		}
	}

public:
	uint64_t rays = 0, triangle_tests = 0, box_tests = 0;

	explicit CpuAccel(const Snapshot &p_scene, const std::atomic<bool> *p_stop = nullptr) : stop(p_stop) {
		const int n = p_scene.surfaces.size();
		const Vertex *vertices = p_scene.vertices.ptr();
		tris.reserve(n);
		for (int i = 0; i < n; i++) {
			if ((i & 255) == 0 && stopping()) { return; }
			const Vector3 a = _vector(vertices[3 * i]);
			const Vector3 b = _vector(vertices[3 * i + 1]);
			const Vector3 c = _vector(vertices[3 * i + 2]);
			const Vector3 lo = a.min(b).min(c);
			const Vector3 hi = a.max(b).max(c);
			// Conservative scale-aware padding keeps a rounded grazing hit in its leaf.
			const Vector3 pad = (lo.abs().max(hi.abs()) + Vector3(1, 1, 1)) * real_t(0.000004);
			tris.push_back({ a, b - a, c - a, { lo - pad, hi + pad }, a / 3 + b / 3 + c / 3 });
		}
		if (n > 12) {
			order.resize(n);
			for (int i = 0; i < n; i++) {
				order[i] = i;
			}
			nodes.reserve(n / 2 + 1);
			_build(0, n);
		}
	}

	bool uses_bvh() const { return !nodes.empty(); }

	int first_hit(const CpuRay &p_ray, float &r_t) {
		rays++;
		r_t = p_ray.max_t;
		int closest = -1;
		if (nodes.empty()) {
			for (int i = 0; i < int(tris.size()); i++) {
				_test(i, p_ray, closest, r_t);
			}
			return closest;
		}
		const SlabRay slab(p_ray);
		double near_t;
		if (!_box_hit(nodes[0].bounds, p_ray, slab, r_t, near_t)) {
			return -1;
		}
		struct Pending {
			int node;
			double enter;
		};
		// Median splits bound the depth for MAX_TRIANGLES, independent of how
		// many centroids coincide. Keep the traversal allocation-free per ray.
		static_assert(MAX_TRIANGLES <= (1 << 24));
		Pending stack[32];
		int top = 0;
		stack[top++] = { 0, near_t };
		int visits = 0;
		while (top > 0) {
			if (stop && ((visits++ & 63) == 0) && stopping()) { return -1; }
			const Pending item = stack[--top];
			if (item.enter > r_t) {
				continue;
			}
			const CpuNode &node = nodes[item.node];
			if (node.count > 0) {
				for (int k = node.first; k < node.first + node.count; k++) {
					_test(order[k], p_ray, closest, r_t);
				}
				continue;
			}
			double a, b;
			const bool left = _box_hit(nodes[node.left].bounds, p_ray, slab, r_t, a);
			const bool right = _box_hit(nodes[node.right].bounds, p_ray, slab, r_t, b);
			if (left && right) {
				if (a <= b) {
					stack[top++] = { node.right, b };
					stack[top++] = { node.left, a };
				} else {
					stack[top++] = { node.left, a };
					stack[top++] = { node.right, b };
				}
			} else if (left) {
				stack[top++] = { node.left, a };
			} else if (right) {
				stack[top++] = { node.right, b };
			}
		}
		return closest;
	}
};

uint32_t _hash(uint32_t p) {
	p ^= p >> 16;
	p *= 0x7feb352du;
	p ^= p >> 15;
	p *= 0x846ca68bu;
	return p ^ (p >> 16);
}

float _uniform(uint32_t &r_state) {
	r_state = _hash(r_state + 0x9e3779b9u);
	return float(r_state >> 8) * (1.f / 16777216.f);
}

Vector3 _cosine_direction(Vector3 p_normal, float p_radius, float p_turn) {
	const Vector3 tangent = (Math::abs(p_normal.z) < 0.9f ? Vector3(0, 0, 1) : Vector3(1, 0, 0)).cross(p_normal).normalized();
	const float radius = Math::sqrt(p_radius);
	const float angle = p_turn * Math::TAU;
	return tangent * (radius * Math::cos(angle)) + p_normal.cross(tangent) * (radius * Math::sin(angle)) + p_normal * Math::sqrt(1.f - p_radius);
}

bool _cpu_offline_pixels(const Snapshot &p_scene, const Vector2i &p_size, CpuAccel &r_accel, uint8_t *r_pixels, const std::atomic<bool> *p_stop, std::atomic<int> *r_rows) {
	const int samples = 4;
	const Vector3 right = _vector(p_scene.camera), up = _vector(p_scene.camera + 4), front = _vector(p_scene.camera + 8);
	const bool perspective = p_scene.camera[13] == 1.f;
	const float near_z = p_scene.camera[12], far_z = p_scene.camera[11];
	for (int y = 0; y < p_size.y; ++y) {
		for (int x = 0; x < p_size.x; ++x) {
			if (p_stop && p_stop->load(std::memory_order_relaxed)) {
				return false;
			}
			Vector3 sum;
			uint32_t rng = _hash(2593u + x + y * p_size.x);
			for (int i = 0; i < samples; ++i) {
				const float sx = 2.f * (x + _uniform(rng)) / p_size.x - 1.f;
				const float sy = 1.f - 2.f * (y + _uniform(rng)) / p_size.y;
				const Vector3 screen = right * (sx * p_scene.camera[3]) + up * (sy * p_scene.camera[7]);
				const Vector3 d = perspective ? (screen + front * near_z).normalized() : front;
				const float div = d.dot(front);
				CpuRay ray = { perspective ? Vector3() : screen, d, near_z / div, far_z / div };
				Vector3 throughput(1, 1, 1);
				for (int bounce = 0; bounce < 3; ++bounce) {
					float t = 0;
					const int id = r_accel.first_hit(ray, t);
					if (id < 0) {
						const float sky = CLAMP(0.5f + float(ray.d.y) * 0.5f, 0.f, 1.f);
						const Vector3 light = Vector3(0.13, 0.13, 0.15).lerp(Vector3(0.42, 0.62, 0.92), sky);
						sum += light * throughput;
						break;
					}
					const Surface &surface = p_scene.surfaces[id];
					Vector3 n(surface.x, surface.y, surface.z);
					if (n.dot(ray.d) > 0) {
						n = -n;
					}
					const Vector3 at = ray.o + ray.d * t;
					if (surface.mirror > 0.5f) {
						ray.d = ray.d - n * (2 * ray.d.dot(n));
					} else {
						const Color c = p_scene.colors[id].clamp().srgb_to_linear();
						throughput *= Vector3(c.r, c.g, c.b);
						const float a = _uniform(rng), b = _uniform(rng);
						ray.d = _cosine_direction(n, a, b);
					}
					ray.o = at + n * EPS;
					ray.min_t = EPS;
					ray.max_t = far_z;
				}
			}
			const Color c(sum.x / samples, sum.y / samples, sum.z / samples);
			const Color srgb = c.linear_to_srgb().clamp();
			const int off = 3 * (y * p_size.x + x);
			r_pixels[off] = uint8_t(srgb.r * 255.0);
			r_pixels[off + 1] = uint8_t(srgb.g * 255.0);
			r_pixels[off + 2] = uint8_t(srgb.b * 255.0);
		}
		if (r_rows) {
			r_rows->store(y + 1, std::memory_order_relaxed);
		}
	}
	return true;
}

Ref<Image> _cpu_offline(const Snapshot &p_scene, const Vector2i &p_size, CpuAccel &r_accel) {
	Ref<Image> output = Image::create_empty(p_size.x, p_size.y, false, Image::FORMAT_RGB8);
	_cpu_offline_pixels(p_scene, p_size, r_accel, output->ptrw(), nullptr, nullptr);
	return output;
}

String _freeze_scene(Camera3D *p_camera, const TypedArray<MeshInstance3D> &p_meshes, MeshInstance3D *p_mirror, Vector2i p_resolution, bool p_need_mirror, Snapshot &snapshot) {
	if (!p_camera || !p_camera->is_inside_tree() || p_camera->get_projection() == Camera3D::PROJECTION_FRUSTUM || !p_camera->get_camera_transform().origin.is_finite() || p_camera->get_far() <= p_camera->get_near() || p_camera->get_near() <= 0) {
		return "invalid_or_unsupported_camera";
	}
	if ((!p_mirror && p_need_mirror) || (p_mirror && (!p_mirror->is_inside_tree() || !p_mirror->is_visible_in_tree() || p_mirror->get_world_3d() != p_camera->get_world_3d() || !(p_mirror->get_layer_mask() & p_camera->get_cull_mask())))) {
		return "mirror_not_visible_in_camera_world";
	}
	_frame(p_camera, p_resolution, snapshot);
	for (float value : snapshot.camera) {
		if (!Math::is_finite(value)) {
			return "nonfinite_camera";
		}
	}
	const Vector3 offset = p_camera->get_camera_transform().origin;
	if (p_mirror) {
		_snapshot_mesh(*p_mirror, offset, true, snapshot);
	}
	if (snapshot.limited) {
		return "triangle_limit";
	}
	if (p_mirror && !snapshot.mirrors) {
		return "mirror_has_no_supported_triangles";
	}
	HashSet<ObjectID> captured;
	if (p_mirror) {
		captured.insert(p_mirror->get_instance_id());
	}
	for (int i = 0; i < p_meshes.size(); ++i) {
		Object *obj = p_meshes[i];
		MeshInstance3D *mesh = Object::cast_to<MeshInstance3D>(obj);
		if (!mesh || captured.has(mesh->get_instance_id()) || !mesh->is_inside_tree() || !mesh->is_visible_in_tree() || mesh->get_world_3d() != p_camera->get_world_3d() || !(mesh->get_layer_mask() & p_camera->get_cull_mask())) {
			continue;
		}
		captured.insert(mesh->get_instance_id());
		_snapshot_mesh(*mesh, offset, false, snapshot);
		if (snapshot.limited) {
			return "triangle_limit";
		}
	}
	if (snapshot.surfaces.is_empty()) {
		return "no_supported_triangles";
	}
	return String();
}

Dictionary _complete(Dictionary p_report, const char *p_backend, const String &p_reason, bool p_success = false) {
	p_report["effective_backend"] = p_backend;
	p_report["reason"] = p_reason;
	p_report["captured"] = p_success;
	return p_report;
}
} // namespace

void BrutoRTPreview::_bind_methods() {
	ClassDB::bind_method(D_METHOD("capabilities"), &BrutoRTPreview::capabilities);
	ClassDB::bind_method(D_METHOD("capture", "camera", "meshes", "mirror", "resolution", "backend", "allow_software_lab"), &BrutoRTPreview::capture, DEFVAL("auto"), DEFVAL(false));
}

Dictionary BrutoRTPreview::capabilities() const {
	const RenderingServer *rs = RenderingServer::get_singleton();
	const RD *rd = rs ? rs->get_rendering_device() : nullptr;
	const DisplayServer *display = DisplayServer::get_singleton();
	const bool has_window = display && display->get_name() != "headless";
	const String driver = rs ? rs->get_current_rendering_driver_name() : String();
	const RenderingDeviceEnums::DeviceType device_type = rd ? rd->get_device_type() : RenderingDeviceEnums::DEVICE_TYPE_OTHER;
	Dictionary result;
	result["has_raster"] = has_window;
	result["rd"] = rd != nullptr;
	result["driver"] = driver;
	result["adapter"] = rd ? rd->get_device_name() : String();
	result["device_type"] = int(device_type);
	result["physical_gpu_reported"] = device_type == RenderingDeviceEnums::DEVICE_TYPE_DISCRETE_GPU || device_type == RenderingDeviceEnums::DEVICE_TYPE_INTEGRATED_GPU;
	result["software_cpu_adapter"] = rd && device_type == RenderingDeviceEnums::DEVICE_TYPE_CPU;
	result["pipeline_advertised"] = rd && rd->has_feature(RD::SUPPORTS_RAYTRACING_PIPELINE);
	result["buffer_device_address"] = rd && rd->has_feature(RD::SUPPORTS_BUFFER_DEVICE_ADDRESS);
	result["interactive_composition"] = false;
	const bool vk_rt = driver == "vulkan" && bool(result["pipeline_advertised"]) && bool(result["buffer_device_address"]);
	result["gpu_path_tracing"] = vk_rt && bool(result["physical_gpu_reported"]);
	result["software_lab_rt"] = vk_rt && bool(result["software_cpu_adapter"]);
	result["offline_path_supported"] = true;
	result["async_cpu_path"] = true;
	result["live_gpu_path_node_available"] = true;
	result["planar_reflection_node_available"] = true; // Separate opt-in node, never implicit scene-wide RT.
	result["path_scope"] = "bounded_static_triangle_snapshot";
	result["live_reflection_scope"] = "opt_in_single_planar_forward_plus";
	result["cpu_offline"] = true;
	return result;
}

Dictionary BrutoRTPreview::capture(Camera3D *p_camera, const TypedArray<MeshInstance3D> &p_meshes, MeshInstance3D *p_mirror, Vector2i p_resolution, const String &p_backend, bool p_allow_software_lab) const {
	if (!Thread::is_main_thread()) {
		return _complete(Dictionary(), "unavailable", "main_thread_required");
	}
	Dictionary report = capabilities();
	const bool has_raster = report["has_raster"];
	report["requested_backend"] = p_backend;
	if (p_backend == "raster" || p_backend == "auto") {
		return _complete(report, has_raster ? "raster" : "unavailable", has_raster ? (p_backend == "auto" ? "no_validated_interactive_frame_budget_or_composition" : "raster_viewport_left_unchanged") : "no_raster_device");
	}
	const bool path_auto = p_backend == "path_auto"; // Explicit snapshot request, not the live gameplay policy.
	const bool cpu = p_backend == "cpu" || (path_auto && !bool(report["gpu_path_tracing"]));
	const bool gpu_path = p_backend == "gpu_path" || (path_auto && !cpu);
	if (p_backend != "gpu" && !cpu && !gpu_path) {
		return _complete(report, "unavailable", "unknown_backend");
	}
	if (!cpu) {
		if (!bool(report["rd"]) || String(report["driver"]) != "vulkan" || !bool(report["pipeline_advertised"]) || !bool(report["buffer_device_address"])) {
			return _complete(report, "unavailable", "no_compatible_vulkan_rt_device");
		}
		if (!bool(report["physical_gpu_reported"]) && !(p_allow_software_lab && bool(report["software_cpu_adapter"]))) {
			return _complete(report, "unavailable", "physical_gpu_not_reported");
		}
	}
	if (p_resolution.x < 1 || p_resolution.y < 1 || p_resolution.x > 128 || p_resolution.y > 128 || p_resolution.x * p_resolution.y > MAX_PIXELS || p_meshes.size() > MAX_MESHES) {
		return _complete(report, "unavailable", "snapshot_limits");
	}
	Snapshot snapshot;
	const String failure = _freeze_scene(p_camera, p_meshes, p_mirror, p_resolution, !cpu && !gpu_path, snapshot);
	if (!failure.is_empty()) {
		return _complete(report, "unavailable", failure);
	}
	report["triangles"] = snapshot.surfaces.size();
	report["mirror_triangles"] = snapshot.mirrors;
	report["skipped_surfaces"] = snapshot.skipped_surfaces;
	if (cpu) {
		if (int64_t(snapshot.surfaces.size()) * p_resolution.x * p_resolution.y > 600000) {
			return _complete(report, "unavailable", "offline_cpu_work_limit");
		}
		CpuAccel accel(snapshot);
		report["image"] = _cpu_offline(snapshot, p_resolution, accel);
		report["cpu_acceleration"] = accel.uses_bvh() ? "median_bvh" : "cached_linear";
		report["cpu_triangle_tests"] = int64_t(accel.triangle_tests);
		report["cpu_box_tests"] = int64_t(accel.box_tests);
		report["cpu_traced_rays"] = int64_t(accel.rays);
		report["samples_per_pixel"] = 4;
		report["max_bounces"] = 3;
		return _complete(report, "cpu_offline_path_preview", "explicit_bounded_cpu_capture", true);
	}
	RD *local = RenderingServer::get_singleton()->create_local_rendering_device();
	if (!local) {
		return _complete(report, "unavailable", "local_device_creation_failed");
	}
	Vector<uint8_t> payload;
	const String error = _trace(local, snapshot, p_resolution, payload, gpu_path); // Owns local device and RIDs.
	if (!error.is_empty()) {
		return _complete(report, "unavailable", error);
	}
	Ref<Image> preview = Image::create_empty(p_resolution.x, p_resolution.y, false, Image::FORMAT_RGB8);
	if (gpu_path) {
		int secondary = 0;
		for (int i = 0; i < p_resolution.x * p_resolution.y; ++i) {
			float v[4];
			std::memcpy(v, payload.ptr() + i * sizeof(v), sizeof(v));
			if (!Math::is_finite(v[0]) || !Math::is_finite(v[1]) || !Math::is_finite(v[2]) || !(v[3] >= 1.f && v[3] <= 9.f)) {
				return _complete(report, "unavailable", "invalid_path_payload");
			}
			secondary += int(v[3]) - 1;
			preview->set_pixel(i % p_resolution.x, i / p_resolution.x, Color(v[0], v[1], v[2]).linear_to_srgb().clamp());
		}
		report["image"] = preview;
		report["secondary_surface_hits"] = secondary;
		report["samples_per_pixel"] = 4;
		report["max_bounces"] = 3;
		return _complete(report, bool(report["physical_gpu_reported"]) ? "gpu_vulkan_path_snapshot" : "software_vulkan_path_snapshot", "vulkan_iterative_diffuse_specular_path_capture", true);
	}
	Ref<Image> primary = Image::create_empty(p_resolution.x, p_resolution.y, false, Image::FORMAT_RGB8);
	PackedInt32Array first;
	PackedInt32Array reflected;
	first.resize(p_resolution.x * p_resolution.y);
	reflected.resize(first.size());
	int hits = 0;
	for (int i = 0; i < first.size(); ++i) {
		TraceResult r;
		std::memcpy(&r, payload.ptr() + i * sizeof(r), sizeof(r));
		if (r.wrote != 1234567 || r.first < -1 || r.first >= snapshot.surfaces.size() || r.reflected < -2 || r.reflected >= snapshot.surfaces.size()) {
			return _complete(report, "unavailable", "invalid_ray_payload");
		}
		const bool mirror = r.first >= 0 && snapshot.surfaces[r.first].mirror > 0.5f;
		if (mirror == (r.reflected == -2)) {
			return _complete(report, "unavailable", "invalid_reflection_branch");
		}
		first.set(i, r.first);
		reflected.set(i, r.reflected);
		const Color base = r.first == -1 ? BACKGROUND : (mirror ? MIRROR_BASE : snapshot.colors[r.first]);
		primary->set_pixel(i % p_resolution.x, i / p_resolution.x, base);
		preview->set_pixel(i % p_resolution.x, i / p_resolution.x, r.reflected < 0 ? base : snapshot.colors[r.reflected]);
		if (r.reflected >= 0) {
			++hits;
		}
	}
	report["image"] = preview;
	report["direct_image"] = primary;
	report["primary_primitive_ids"] = first;
	report["reflected_primitive_ids"] = reflected;
	report["reflected_hits"] = hits;
	return _complete(report, bool(report["software_cpu_adapter"]) ? "software_vulkan_rt_preview" : "gpu_vulkan_rt_preview", "explicit_validated_readback_not_live_composition", true);
}

namespace { std::atomic<int> cage_cpu_jobs{0}; }

struct CageOfflinePathJob::State {
	enum Phase { FAILED, QUEUED, RUNNING, DONE, CANCELED };
	Snapshot snapshot;
	Vector2i size;
	Vector<uint8_t> rgb;
	Thread worker;
	std::atomic<int> phase{FAILED};
	std::atomic<int> rows{0};
	std::atomic<bool> stop{false};
	String reason = "not_started"; // Main-thread errors only.
	static void render(void *p_user) {
		State *s = static_cast<State *>(p_user);
		s->phase.store(RUNNING);
		bool ok = false;
		if (!s->stop.load()) {
			CpuAccel bvh(s->snapshot, &s->stop);
			ok = _cpu_offline_pixels(s->snapshot, s->size, bvh, s->rgb.ptrw(), &s->stop, &s->rows);
		}
		cage_cpu_jobs.fetch_sub(1);
		s->phase.store(ok && !s->stop.load() ? DONE : CANCELED, std::memory_order_release);
	}
};

CageOfflinePathJob::CageOfflinePathJob() { state = memnew(State); }
CageOfflinePathJob::~CageOfflinePathJob() {
	state->stop.store(true);
	if (state->worker.is_started()) { state->worker.wait_to_finish(); }
	memdelete(state);
}
void CageOfflinePathJob::_bind_methods() {
	ClassDB::bind_method(D_METHOD("get_status"), &CageOfflinePathJob::get_status);
	ClassDB::bind_method(D_METHOD("get_image"), &CageOfflinePathJob::get_image);
	ClassDB::bind_method(D_METHOD("cancel"), &CageOfflinePathJob::cancel);
}
void CageOfflinePathJob::cancel() { state->stop.store(true); }
Dictionary CageOfflinePathJob::get_status() const {
	static const char *names[] = {"failed", "queued", "running", "done", "cancelled"};
	const int phase = state->phase.load(std::memory_order_acquire);
	Dictionary d;
	d["state"] = names[phase];
	d["reason"] = phase == State::FAILED ? state->reason : String(names[phase]);
	d["resolution"] = state->size;
	d["rows_completed"] = state->rows.load();
	d["triangles"] = state->snapshot.surfaces.size();
	d["samples_per_pixel"] = 4;
	d["max_bounces"] = 3;
	d["effective_backend"] = "cpu_offline_async";
	return d;
}
Ref<Image> CageOfflinePathJob::get_image() const {
	if (!Thread::is_main_thread() || state->phase.load(std::memory_order_acquire) != State::DONE) { return Ref<Image>(); }
	return Image::create_from_data(state->size.x, state->size.y, false, Image::FORMAT_RGB8, state->rgb);
}
void CageTraceService::_bind_methods() {
	ClassDB::bind_method(D_METHOD("begin_cpu_path_capture", "camera", "meshes", "mirror", "resolution"), &CageTraceService::begin_cpu_path_capture);
}
Ref<CageOfflinePathJob> CageTraceService::begin_cpu_path_capture(Camera3D *p_camera, const TypedArray<MeshInstance3D> &p_meshes, MeshInstance3D *p_mirror, Vector2i p_resolution) const {
	Ref<CageOfflinePathJob> job;
	job.instantiate();
	CageOfflinePathJob::State *s = job->state;
	if (!Thread::is_main_thread()) { s->reason = "main_thread_required"; return job; }
	if (p_meshes.size() > MAX_MESHES || p_resolution.x < 1 || p_resolution.y < 1 || p_resolution.x > 4096 || p_resolution.y > 4096 || int64_t(p_resolution.x) * p_resolution.y > 8294400) {
		s->reason = "async_capture_limits"; return job;
	}
	if (cage_cpu_jobs.load() >= 2) { s->reason = "async_capture_busy"; return job; }
	s->size = p_resolution;
	s->reason = _freeze_scene(p_camera, p_meshes, p_mirror, p_resolution, false, s->snapshot);
	if (!s->reason.is_empty()) { return job; }
	if (s->rgb.resize(p_resolution.x * p_resolution.y * 3) != OK) { s->reason = "allocation_failed"; return job; }
	s->phase.store(CageOfflinePathJob::State::QUEUED);
	cage_cpu_jobs.fetch_add(1);
	Thread::Settings settings;
	settings.priority = Thread::PRIORITY_LOW;
	s->worker.start(&CageOfflinePathJob::State::render, s, settings);
	if (!s->worker.is_started()) {
		cage_cpu_jobs.fetch_sub(1); s->reason = "worker_unavailable"; s->phase.store(CageOfflinePathJob::State::FAILED);
	}
	return job;
}
