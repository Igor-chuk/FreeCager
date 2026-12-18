#include "cage_final_renderer.h"

#include "pathview/cage_compute_bvh.h"

#include "core/crypto/crypto_core.h"
#include "core/io/dir_access.h"
#include "core/io/file_access.h"
#include "core/io/marshalls.h"
#include "core/object/class_db.h"
#include "core/object/worker_thread_pool.h"

#include <algorithm>
#include <cmath>

Dictionary cage_final_capture(Node *, Camera3D *, const Dictionary &);
namespace {
using V = Vector3;
using NodeBox = cage_compute_bvh::Node;
using Primitive = cage_compute_bvh::Ref;
constexpr float PI_F = 3.14159265359f;
constexpr float INF_T = 1e28f;
const V ONE(1, 1, 1);
V rgb(Color c) {
	return V(c.r, c.g, c.b);
}
V read3(const float *f) {
	return V(f[0], f[1], f[2]);
}
float luminance(V a) {
	return a.dot(V(.2126, .7152, .0722));
}
float sq(float a) {
	return a * a;
}
float peak(V v) {
	return MAX(v.x, MAX(v.y, v.z));
}
float power_weight(float a, float b) {
	if (a <= 0) {
		return 0;
	}
	return 1.f / (1.f + sq(b / a));
}
struct Sampler {
	uint64_t state;
	float draw() {
		uint64_t z = (state += 0x9e3779b97f4a7c15ULL);
		z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
		z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
		return float((z ^ (z >> 31)) >> 40) * (1.f / 16777216.f);
	}
};
V local_dir(V n, float phi, float z) {
	V u = (Math::abs(n.z) < .99f ? V(0, 0, 1) : V(1, 0, 0)).cross(n).normalized();
	return n * z + (u * std::cos(phi) + n.cross(u) * std::sin(phi)) * std::sqrt(MAX(0.f, 1.f - z * z));
}
struct Ray {
	V o, d, inv;
	Ray(V origin, V dir) : o(origin), d(dir) {
		for (int j = 0; j < 3; j++) {
			inv[j] = d[j] != 0 ? 1 / d[j] : 0;
		}
	}
	bool intersects(const NodeBox &box, float t) const {
		float low = 0;
		for (int j = 0; j < 3; j++) {
			if (!d[j]) {
				if (o[j] < box.lo[j] || o[j] > box.hi[j]) {
					return false;
				}
				continue;
			}
			float a = (box.lo[j] - o[j]) * inv[j], b = (box.hi[j] - o[j]) * inv[j];
			if (a > b) {
				std::swap(a, b);
			}
			low = MAX(low, a);
			t = MIN(t, b);
			if (low > t) {
				return false;
			}
		}
		return true;
	}
};
struct Tree {
	Vector<NodeBox> nodes;
	Vector<Primitive> refs;
	PackedFloat32Array xyz, deformed;
	void build() {
		if (refs.is_empty()) {
			return;
		}
		nodes.resize(2 * refs.size());
		cage_compute_bvh::Builder builder{ nodes.ptrw(), refs.ptrw() };
		builder.emit(0, refs.size());
		nodes.resize(builder.used);
	}
	template <class Visit>
	bool visit(const Ray &ray, const float &limit, Visit fn) const {
		const NodeBox *boxes = nodes.ptr();
		const Primitive *prim = refs.ptr();
		for (uint32_t i = 0; i < nodes.size();) {
			const NodeBox &box = boxes[i];
			if (!ray.intersects(box, limit)) {
				i = box.escape;
				continue;
			}
			++i;
			for (uint32_t k = 0; k < (box.leaf >> 29); k++) {
				if (fn(prim[(box.leaf & 0x1fffffff) + k].id)) {
					return true;
				}
			}
		}
		return false;
	}
};
struct Binding {
	Transform3D world, inv;
	int proto, offset, first = -1;
};
struct Hit {
	int id = -1, face = 0;
	float t = INF_T, u = 0, v = 0;
};
struct Emitter {
	int id, face;
	double cdf;
	float area, weight;
};
struct Surface {
	V n, gn, base, emission;
	float rough, metal, spec;
	bool mirror;
};
struct Pixel {
	double sum[3] = {}, mean = 0, m2 = 0;
	float normal[3] = {}, base[3] = {}, distance = 0;
	uint32_t n = 0, streak = 0, reserved = 0;
	float error() const { return n < 2 ? INF_T : std::sqrt(MAX(0., m2) / (double(n) * (n - 1))); }
	V color() const { return n ? V(sum[0] / n, sum[1] / n, sum[2] / n) : V(); }
};
// Cosine and isotropic GGX share one mixture PDF for sampling, evaluation
// and the reverse weight at an emitter hit.
struct BSDF {
	V n, view, base, f0;
	float a2, prob, nv, metal;
	BSDF(const Surface &s, V v) : n(s.n), view(v), base(s.base), metal(s.metal) {
		nv = MAX(.00001f, float(n.dot(view)));
		f0 = (ONE * (.16f * sq(s.spec))).lerp(base, metal);
		a2 = sq(MAX(.003f, sq(s.rough)));
		prob = metal >= .9999f ? 1.f : CLAMP(peak(f0), .15f, .85f);
	}
	V value(V l, float &pdf) const {
		pdf = 0;
		float nl = n.dot(l);
		if (nl <= 0) {
			return V();
		}
		V h = (l + view).normalized();
		float nh = MAX(0.f, float(n.dot(h))), vh = CLAMP(float(view.dot(h)), .00001f, 1.f);
		float D = a2 / (PI_F * sq(1 + (a2 - 1) * nh * nh));
		float visibility = .5f / (nl * std::sqrt(a2 + (1 - a2) * nv * nv) + nv * std::sqrt(a2 + (1 - a2) * nl * nl));
		V F = f0 + (ONE - f0) * std::pow(1 - vh, 5.f);
		pdf = prob * D * nh / (4 * vh) + (1 - prob) * nl / PI_F;
		return (F * (D * visibility) + (ONE - F) * base * ((1 - metal) / PI_F)) * nl;
	}
	V sample(Sampler &r) const {
		float u = r.draw(), p = r.draw() * 2 * PI_F;
		if (r.draw() >= prob) {
			return local_dir(n, p, std::sqrt(u));
		}
		V h = local_dir(n, p, std::sqrt((1 - u) / (1 + (a2 - 1) * u)));
		return h * (2 * h.dot(view)) - view;
	}
};
} //namespace

struct CageFinalRenderer::Job {
	Tree top;
	Vector<Tree> meshes;
	Vector<Binding> objects;
	Vector<Emitter> emitters;
	double flux = 0;
	PackedFloat32Array rows, attrs, lights;
	PackedByteArray texels, digest;
	Dictionary stats;
	Transform3D camera;
	V sky, ground, ambient, fog;
	float density = 0;
	PackedFloat32Array panorama;
	Basis rotation;
	float sx = 0, sy = 0, zmin = 0, zmax = 0, aperture = 0, focus = 1, noise = 0;
	bool ortho = false, done = false;
	int w = 0, h = 0, depth = 0, limit = 0, tile = 0, pass = 0;
	uint32_t seed = 0;
	Vector<Pixel> pixels;
	Pixel *active = nullptr;
	bool parallel = true;
	const float *row(int i) const { return rows.ptr() + 40 * i; }
	const float *attr(const Hit &hit) const {
		const Binding &obj = objects[hit.id];
		const PackedFloat32Array &dynamic_attrs = meshes[obj.proto].deformed;
		return dynamic_attrs.is_empty() ? attrs.ptr() + 24 * (obj.offset + hit.face) : dynamic_attrs.ptr() + 24 * hit.face;
	}
	const float *tri(int id, int face) const { return meshes[objects[id].proto].xyz.ptr() + 9 * face; }
	bool setup(const Dictionary &data);
	Color lookup(const Hit &hit, bool mask) const;
	Surface surface(const Hit &hit, V direction) const;
	bool trace(const Ray &ray, Hit &hit, bool shadow = false, int layers = 0xfffff) const;
	V path(Ray ray, Sampler &r, Pixel &pixel) const;
	V environment(V dir, bool secondary = true) const {
		if (panorama.is_empty()) {
			if (secondary && peak(ambient) > 0) {
				return ambient;
			}
			return ground.lerp(sky, CLAMP(dir.y + .5f, 0.f, 1.f));
		}
		dir = rotation.xform(dir);
		float x = std::atan2(-dir.x, -dir.z) * (256 / PI_F) + 512;
		float y = std::acos(CLAMP(dir.y, -1.f, 1.f)) * (256 / PI_F);
		int ix = int(x), iy = int(y);
		auto get = [&](int u, int v) { return read3(panorama.ptr() + 3 * ((u % 512) + 512 * MIN(v, 255))); };
		return get(ix, iy).lerp(get(ix + 1, iy), x - ix).lerp(get(ix, iy + 1).lerp(get(ix + 1, iy + 1), x - ix), y - iy);
	}
	V direct(const Surface &s, const BSDF &b, V origin, int layers, Sampler &r, bool last) const;
	void sample(int x, int y);
	Ref<Image> image(const String &name) const;
	Error save(const String &path) const;
	Error load(const String &path);
};

bool CageFinalRenderer::Job::setup(const Dictionary &data) {
	Array points = data["points"], transforms = data["transforms"];
	rows = data["rows"];
	attrs = data["attributes"];
	lights = data["lights"];
	texels = data["texels"];
	digest = data["digest"];
	stats = data["stats"];
	panorama = data["panorama"];
	rotation = data["rotation"];
	ambient = rgb(data["ambient"]);
	fog = rgb(data["fog"]);
	density = data["density"];
	if (!panorama.is_empty() && panorama.size() != 512 * 256 * 3) {
		return false;
	}
	for (float sample : panorama) {
		if (!std::isfinite(sample)) {
			return false;
		}
	}
	sky = rgb(data["sky"]);
	ground = rgb(data["ground"]);
	camera = data["camera"];
	zmin = data["near"];
	zmax = data["far"];
	ortho = int(data["projection"]) == Camera3D::PROJECTION_ORTHOGONAL;
	float scale = ortho ? .5f * float(data["size"]) : std::tan(float(data["fov"]) * PI_F / 360.f);
	sx = sy = scale;
	if (int(data["aspect"]) == Camera3D::KEEP_HEIGHT) {
		sx *= float(w) / h;
	} else {
		sy *= float(h) / w;
	}
	if (rows.size() != 40 * transforms.size() || digest.size() != 32 || !sky.is_finite() || !ground.is_finite()) {
		return false;
	}
	// A declared displacement is frozen in local space exactly once per binding.
	// Keep the original instanced prototype when there is no displacement.
	Dictionary waves = data["waves"];
	Vector<int> mapping;
	mapping.resize(transforms.size());
	Vector<PackedFloat32Array> overrides;
	int dynamic_faces = 0, omitted = 0;
	for (int i = 0; i < transforms.size(); ++i) {
		const float *f = row(i);
		int proto = int(f[36]);
		mapping.write[i] = proto;
		if (!waves.has(i)) {
			continue;
		}
		PackedFloat32Array wave = waves[i], stream = points[proto];
		const int faces = stream.size() / 9;
		if (dynamic_faces + faces > 2000000) {
			++omitted;
			continue;
		}
		dynamic_faces += faces;
		Transform3D tx = transforms[i];
		const float *base = attrs.ptr() + 24 * int(f[6]);
		PackedFloat32Array adjusted;
		adjusted.resize(faces * 24);
		memcpy(adjusted.ptrw(), base, faces * 24 * sizeof(float));
		for (int j = 0; j < faces; j++) {
			float *v = stream.ptrw() + j * 9, *a = adjusted.ptrw() + j * 24;
			for (int k = 0; k < 3; ++k) {
				V local = read3(v + 3 * k), world = tx.xform(local);
				float uv_y = a[17 + 2 * k];
				V slope;
				for (int q = 0; q < wave.size(); q += 8) {
					const float *term = wave.ptr() + q;
					const bool local_space = term[7] < 0;
					const V point = local_space ? read3(v + 3 * k) : world;
					float theta = term[0] * point.x + term[1] * point.z + term[2];
					float factor = term[7] == 2 ? uv_y * uv_y : (term[7] == 1 ? uv_y : 1);
					local += read3(term + 3) * (factor * (std::sin(theta) - term[6] * std::cos(2 * theta)));
					if (term[4] != 0 && term[7] <= 0) {
						V gradient(term[0], 0, term[1]);
						slope += (local_space ? gradient : tx.basis.xform_inv(gradient)) * (term[4] * (std::cos(theta) + 2 * term[6] * std::sin(2 * theta)));
					}
				}
				if (!local.is_finite() || !slope.is_finite()) {
					return false;
				}
				for (int c = 0; c < 3; c++) {
					v[3 * k + c] = local[c];
				}
				if (!slope.is_zero_approx()) {
					V normal = V(-slope.x, 1, -slope.z).normalized();
					for (int c = 0; c < 3; c++) {
						a[4 + 4 * k + c] = normal[c];
					}
				}
			}
			V n = (read3(v + 3) - read3(v)).cross(read3(v + 6) - read3(v)).normalized();
			for (int c = 0; c < 3; c++) {
				a[c] = n[c];
			}
		}
		mapping.write[i] = points.size();
		points.append(stream);
		overrides.push_back(adjusted);
	}
	stats["wave_triangles"] = dynamic_faces;
	stats["wave_overflow"] = omitted;
	stats["wave_bindings"] = overrides.size();
	meshes.resize(points.size());
	Vector<AABB> bounds;
	for (int i = 0; i < points.size(); ++i) {
		Tree &m = meshes.write[i];
		m.xyz = points[i];
		int index = i - (points.size() - overrides.size());
		if (index >= 0) {
			m.deformed = overrides[index];
		}
		m.refs.resize(m.xyz.size() / 9);
		for (int j = 0; j < m.refs.size(); ++j) {
			Primitive &p = m.refs.write[j];
			p.id = j;
			const float *v = m.xyz.ptr() + 9 * j;
			for (int k = 0; k < 3; k++) {
				p.bounds.add(v + 3 * k);
				p.center[k] = (v[k] + v[k + 3] + v[k + 6]) / 3;
			}
		}
		m.build();
		if (m.nodes.is_empty()) {
			return false;
		}
		V lo = read3(m.nodes[0].lo), hi = read3(m.nodes[0].hi);
		bounds.push_back(AABB(lo, hi - lo));
	}
	objects.resize(transforms.size());
	top.refs.resize(transforms.size());
	for (int i = 0; i < transforms.size(); ++i) {
		Binding &o = objects.write[i];
		const float *f = row(i);
		o.world = transforms[i];
		o.inv = o.world.affine_inverse();
		o.proto = mapping[i];
		o.offset = int(f[6]);
		AABB box = o.world.xform(bounds[o.proto]).grow(.00002f);
		Primitive &p = top.refs.write[i];
		p.id = i;
		for (int k = 0; k < 3; ++k) {
			p.bounds.lo[k] = box.position[k];
			p.bounds.hi[k] = box.get_end()[k];
			p.center[k] = box.get_center()[k];
		}
		float intensity = luminance(read3(f + 12));
		if ((int(f[9]) & 128) != 0) {
			intensity += .125f;
		}
		if (intensity <= 0 || f[5] == 3) {
			continue;
		}
		const Tree &m = meshes[o.proto];
		// Unsampled lights remain visible to BSDF rays, with unit weight.
		if (emitters.size() + m.refs.size() > 2000000) {
			continue;
		}
		o.first = emitters.size();
		for (int j = 0; j < m.refs.size(); ++j) {
			const float *v = tri(i, j);
			V e1 = o.world.basis.xform(read3(v + 3) - read3(v)), e2 = o.world.basis.xform(read3(v + 6) - read3(v));
			float area = e1.cross(e2).length() * .5f;
			flux += area * intensity;
			emitters.push_back({ i, j, flux, area, intensity });
		}
	}
	top.build();
	stats["sampled_emitter_triangles"] = emitters.size();
	return pixels.resize(w * h) == OK;
}

Color CageFinalRenderer::Job::lookup(const Hit &hit, bool mask) const {
	const float *f = row(hit.id), *a = attr(hit) + 16;
	float u = (a[0] * (1 - hit.u - hit.v) + a[2] * hit.u + a[4] * hit.v) * f[16] + f[18];
	float v = (a[1] * (1 - hit.u - hit.v) + a[3] * hit.u + a[5] * hit.v) * f[17] + f[19];
	int width = 128, height = 128;
	int off = 0;
	if (mask) {
		off = (int(f[38]) - 1) * 4;
		width = decode_uint32(texels.ptr() + off);
		height = decode_uint32(texels.ptr() + off + 4);
		off += 8;
	} else {
		off = int(f[15]) * 65536;
	}
	bool repeat = f[35] > .5f, nearest = mask && (int(f[9]) & 256);
	float x = (repeat ? u - std::floor(u) : CLAMP(u, 0.f, 1.f)) * width - (nearest ? 0.f : .5f);
	float y = (repeat ? v - std::floor(v) : CLAMP(v, 0.f, 1.f)) * height - (nearest ? 0.f : .5f);
	int ix = std::floor(x), iy = std::floor(y);
	auto fetch = [&](int i, int j) {
		i = repeat ? (i + width) % width : CLAMP(i, 0, width - 1);
		j = repeat ? (j + height) % height : CLAMP(j, 0, height - 1);
		const uint8_t *p = texels.ptr() + off + 4 * (j * width + i);
		Color c(p[0] / 255.f, p[1] / 255.f, p[2] / 255.f, p[3] / 255.f);
		return mask ? c : c.srgb_to_linear();
	};
	if (nearest) {
		return fetch(ix, iy);
	}
	return fetch(ix, iy).lerp(fetch(ix + 1, iy), x - ix).lerp(fetch(ix, iy + 1).lerp(fetch(ix + 1, iy + 1), x - ix), y - iy);
}

bool CageFinalRenderer::Job::trace(const Ray &ray, Hit &hit, bool shadow, int layers) const {
	top.visit(ray, hit.t, [&](int i) {
		const float *f = row(i);
		if (shadow ? (f[5] == 0 || !(int(f[4]) & layers)) : f[5] == 3) {
			return false;
		}
		const Binding &obj = objects[i];
		Ray local(obj.inv.basis.xform(ray.o - obj.world.origin), obj.inv.basis.xform(ray.d));
		return meshes[obj.proto].visit(local, hit.t, [&](int j) {
			const float *v = tri(i, j);
			V a = read3(v), e = read3(v + 3) - a, g = read3(v + 6) - a;
			V p = local.d.cross(g);
			float det = e.dot(p);
			if (std::abs(det) < 1e-14f) {
				return false;
			}
			V d = local.o - a;
			float u = d.dot(p) / det;
			if (u < 0 || u > 1) {
				return false;
			}
			V q = d.cross(e);
			float b = local.d.dot(q) / det;
			if (b < 0 || u + b > 1) {
				return false;
			}
			float t = g.dot(q) / det;
			if (!(t > .000001f && t < hit.t)) {
				return false;
			}
			Hit test{ i, j, t, u, b };
			if (f[38] > 0 && lookup(test, true).a < f[39]) {
				return false;
			}
			hit = test;
			return shadow;
		});
	});
	return hit.id >= 0;
}
Surface CageFinalRenderer::Job::surface(const Hit &hit, V direction) const {
	const float *f = row(hit.id), *a = attr(hit);
	int flags = int(f[9]);
	float w0 = 1 - hit.u - hit.v;
	auto color = [&](int k) {
		uint32_t c = uint32_t(a[k]);
		V v = read3(f + 32);
		if (flags & 16) {
			v *= V(c >> 16, (c >> 8) & 255, c & 255) / 255;
		}
		return flags & 32 ? rgb(Color(v.x, v.y, v.z).srgb_to_linear()) : v;
	};
	V base = read3(f) * (color(7) * w0 + color(11) * hit.u + color(15) * hit.v);
	if (f[15] >= 0) {
		base *= rgb(lookup(hit, false));
	}
	if (flags & 64) {
		base *= (.72f + .75f * lookup(hit, true).g) * (.75f + .25f * (a[17] * w0 + a[19] * hit.u + a[21] * hit.v));
	}
	V emission = read3(f + 12);
	if (flags & 1024) {
		emission *= base;
	}
	if (flags & 128) {
		emission += base * .125f;
	}
	const Basis &inv = objects[hit.id].inv.basis;
	V gn = inv.xform_inv(read3(a)).normalized();
	V n = inv.xform_inv(read3(a + 4) * w0 + read3(a + 8) * hit.u + read3(a + 12) * hit.v).normalized();
	if (gn.dot(direction) > 0) {
		gn = -gn;
	}
	if (n.dot(gn) < 0) {
		n = -n;
	}
	if (n.dot(direction) >= -.00001f) {
		n = gn;
	}
	return { n, gn, base.clamp(V(), ONE), emission, f[10], f[11], f[8], f[3] > .5f };
}

V CageFinalRenderer::Job::direct(const Surface &s, const BSDF &b, V origin, int layers, Sampler &r, bool last) const {
	V sum;
	auto sample_light = [&](V dir, V radiance, float pdf, float length, float opacity, int mask, bool delta) {
		if (s.gn.dot(dir) <= 0 || pdf <= 0) {
			return;
		}
		float bsdf_pdf = 0;
		V value = b.value(dir, bsdf_pdf);
		if (peak(value) <= 0) {
			return;
		}
		Hit blocker;
		blocker.t = length;
		if (opacity > 0 && trace(Ray(origin, dir), blocker, true, mask)) {
			radiance *= 1 - opacity;
		}
		sum += radiance * value * ((delta || last ? 1.f : power_weight(pdf, bsdf_pdf)) / pdf);
	};
	for (int i = 0; i < lights.size(); i += 16) {
		const float *l = lights.ptr() + i;
		if (!(int(l[14]) & layers)) {
			continue;
		}
		V direction = -read3(l + 8), radiance = read3(l + 4);
		float length = INF_T;
		if (l[3] >= 0) {
			direction = read3(l) - origin;
			length = direction.length();
			if (length >= l[3] || length < 1e-6f) {
				continue;
			}
			direction /= length;
			radiance *= sq(1 - sq(sq(length / l[3]))) * std::pow(MAX(.01f, length), -l[7]);
			if (l[11] > -1) {
				float c = -direction.dot(read3(l + 8));
				if (c <= l[11]) {
					continue;
				}
				radiance *= 1 - std::pow(CLAMP((1 - c) / (1 - l[11]), 0.f, 1.f), l[12]);
			}
		}
		if (l[3] < 0 && l[7] > 0) {
			float phi = 2 * PI_F * r.draw();
			direction = local_dir(direction, phi, 1 - r.draw() * (1 - std::cos(l[7])));
		}
		sample_light(direction, radiance, 1, length, l[13], int(l[15]), true);
	}
	if (!panorama.is_empty() || peak(ambient) > 0 || peak(sky) > 0 || peak(ground) > 0) {
		float phi = 2 * PI_F * r.draw();
		V dir = local_dir(s.n, phi, r.draw());
		sample_light(dir, environment(dir), .5f / PI_F, INF_T, 1, 0xfffff, false);
	}
	if (flux > 0) {
		double choose = r.draw() * flux;
		const Emitter *e = std::upper_bound(emitters.ptr(), emitters.ptr() + emitters.size(), choose,
				[](double t, const Emitter &a) { return t < a.cdf; });
		if (e != emitters.ptr() + emitters.size()) {
			float q = std::sqrt(r.draw()), u = q * r.draw(), v = q - u;
			const float *p = tri(e->id, e->face);
			V point = objects[e->id].world.xform(read3(p) * (1 - q) + read3(p + 3) * u + read3(p + 6) * v);
			V dir = point - origin;
			float len = dir.length();
			if (len > .0002f) {
				dir /= len;
				Hit light{ e->id, e->face, len, u, v };
				const float *f = row(e->id);
				if (f[38] <= 0 || lookup(light, true).a >= f[39]) {
					Surface emitter = surface(light, dir);
					float c = -dir.dot(emitter.gn);
					if (c > 1e-7f) {
						sample_light(dir, emitter.emission, e->weight * len * len / (flux * c), len - MAX(.0001f, len * 1e-5f), 1, 0xfffff, false);
					}
				}
			}
		}
	}
	return sum;
}

V CageFinalRenderer::Job::path(Ray ray, Sampler &r, Pixel &pixel) const {
	V total, beta = ONE;
	float previous = 0;
	for (int bounce = 0; bounce < depth; bounce++) {
		Hit hit;
		if (!bounce) {
			hit.t = (zmax - zmin) / MAX(.00001f, float(-camera.basis.get_column(2).dot(ray.d)));
		}
		if (!trace(ray, hit)) {
			total += beta * environment(ray.d, bounce != 0) * (previous > 0 ? power_weight(previous, .5f / PI_F) : 1.f);
			break;
		}
		// Exponential aerial perspective on the camera segment only.
		if (!bounce && density > 0) {
			float transmission = std::exp(-density * hit.t);
			total += fog * (1 - transmission);
			beta *= transmission;
		}
		Surface s = surface(hit, ray.d);
		V point = ray.o + ray.d * hit.t;
		float eps = MAX(.00002f, peak(point.abs()) * 1e-6f);
		V origin = point + s.gn * eps;
		if (!bounce) {
			for (int k = 0; k < 3; k++) {
				pixel.normal[k] += s.n[k];
				pixel.base[k] += s.base[k];
			}
			pixel.distance += hit.t;
		}
		float weight = 1;
		int first = objects[hit.id].first;
		if (previous > 0 && first >= 0 && flux > 0) {
			const Emitter &e = emitters[first + hit.face];
			weight = power_weight(previous, e.weight * hit.t * hit.t / (flux * MAX(.0000001f, float(-s.gn.dot(ray.d)))));
		}
		total += beta * s.emission * weight;
		if (s.mirror) {
			V d = ray.d - s.n * (2 * s.n.dot(ray.d));
			if (d.dot(s.gn) <= 0) {
				break;
			}
			ray = Ray(origin, d);
			previous = 0;
			continue;
		}
		BSDF bsdf(s, -ray.d);
		bool last = bounce + 1 == depth;
		total += beta * direct(s, bsdf, origin, int(row(hit.id)[4]), r, last);
		if (last) {
			break;
		}
		V d = bsdf.sample(r);
		if (d.dot(s.gn) <= 0) {
			break;
		}
		V value = bsdf.value(d, previous);
		if (previous <= 0) {
			break;
		}
		beta *= value / previous;
		if (bounce >= 2) {
			float survival = CLAMP(peak(beta), .05f, .95f);
			if (r.draw() > survival) {
				break;
			}
			beta /= survival;
		}
		ray = Ray(origin, d);
	}
	return total;
}
void CageFinalRenderer::Job::sample(int x, int y) {
	int id = x + y * w;
	Pixel &p = active[id];
	if (p.streak >= 2 || p.n >= uint32_t(limit)) {
		return;
	}
	Sampler rng{ (uint64_t(seed) * 0x9e3779b97f4a7c15ULL) ^ (uint64_t(id) << 32) ^ p.n };
	float u = ((x + rng.draw()) * 2 / w - 1) * sx, v = (1 - (y + rng.draw()) * 2 / h) * sy;
	V pos = ortho ? V(u, v, 0) : V(), dir = ortho ? V(0, 0, -1) : V(u, v, -1);
	if (!ortho && aperture > 0) {
		float theta = 2 * PI_F * rng.draw(), radius = aperture * std::sqrt(rng.draw());
		pos = V(std::cos(theta), std::sin(theta), 0) * radius;
		dir -= pos / focus;
	}
	V radiance = path(Ray(camera.xform(pos + dir * zmin), camera.basis.xform(dir).normalized()), rng, p);
	if (!radiance.is_finite()) {
		radiance = V();
	}
	++p.n;
	for (int k = 0; k < 3; ++k) {
		p.sum[k] += radiance[k];
	}
	double l = luminance(radiance), delta = l - p.mean;
	p.mean += delta / p.n;
	p.m2 += delta * (l - p.mean);
	if (noise > 0 && p.n >= 16 && !(p.n % 8)) {
		p.streak = p.error() <= noise * MAX(p.mean, .02) ? p.streak + 1 : 0;
	}
}

Ref<Image> CageFinalRenderer::Job::image(const String &name) const {
	if (name != "beauty" && name != "denoised" && name != "albedo" && name != "normal" && name != "depth" && name != "error" && name != "samples") {
		return {};
	}
	Vector<V> raw;
	raw.resize(w * h);
	for (int i = 0; i < w * h; ++i) {
		const Pixel &p = pixels[i];
		float n = MAX(1u, p.n);
		V c = p.color();
		if (name == "albedo") {
			c = read3(p.base) / n;
		}
		if (name == "normal") {
			c = read3(p.normal).normalized();
		}
		if (name == "depth") {
			c = ONE * (p.distance / n);
		}
		if (name == "error") {
			c = ONE * (p.n > 1 ? p.error() : 0.f);
		}
		if (name == "samples") {
			c = ONE * p.n;
		}
		raw.write[i] = c;
	}
	// Three à trous passes. The guides and the sample variance always come
	// from unfiltered observations. The linear estimator is never overwritten.
	if (name == "denoised") {
		Vector<V> out;
		out.resize(w * h);
		const float kernel[5] = { 1, 4, 6, 4, 1 };
		for (int stride = 1; stride <= 4; stride *= 2) {
			for (int y = 0; y < h; y++) {
				for (int x = 0; x < w; x++) {
					int i = y * w + x;
					const Pixel &p = pixels[i];
					V sum;
					float weights = 0;
					V n = read3(p.normal).normalized(), albedo = read3(p.base) / MAX(1u, p.n);
					float z = p.distance / MAX(1u, p.n);
					for (int j = -2; j <= 2; j++) {
						for (int k = -2; k <= 2; k++) {
							int u = x + k * stride, v = y + j * stride;
							if (u < 0 || v < 0 || u >= w || v >= h) {
								continue;
							}
							int t = v * w + u;
							const Pixel &q = pixels[t];
							if (!q.n || (p.distance == 0) != (q.distance == 0)) {
								continue;
							}
							float norm = z > 0 ? std::pow(CLAMP(float(n.dot(read3(q.normal).normalized())), 0.f, 1.f), 32.f) : 1;
							float dz = std::abs(z - q.distance / q.n) / (.0001f + .025f * z * stride);
							float da = (albedo - read3(q.base) / q.n).length_squared() * 18;
							float sigma = (p.n > 1 ? p.error() : .1f) + (q.n > 1 ? q.error() : .1f);
							float dl = std::abs(luminance(raw[i] - raw[t])) / (.005f + sigma * 1.8f / std::sqrt(float(stride)));
							float weight = kernel[j + 2] * kernel[k + 2] * norm * std::exp(-dz - da - dl);
							sum += raw[t] * weight;
							weights += weight;
						}
					}
					out.write[i] = weights > 0 ? sum / weights : raw[i];
				}
			}
			std::swap(out, raw);
		}
	}
	PackedByteArray bytes;
	bytes.resize(w * h * 12);
	for (int i = 0; i < w * h; ++i) {
		float rgb_values[3] = { float(raw[i].x), float(raw[i].y), float(raw[i].z) };
		memcpy(bytes.ptrw() + 12 * i, rgb_values, 12);
	}
	return Image::create_from_data(w, h, false, Image::FORMAT_RGBF, bytes);
}

Error CageFinalRenderer::Job::save(const String &path) const {
	// Fixed little-endian v1 header, scene key, accumulation and payload hash.
	uint8_t header[64] = {};
	memcpy(header, "FCFILM01", 8);
	memcpy(header + 8, digest.ptr(), 32);
	encode_uint32(tile, header + 40);
	encode_uint32(pass, header + 44);
	encode_uint32(done, header + 48);
	encode_uint32(w, header + 52);
	encode_uint32(h, header + 56);
	encode_uint32(sizeof(Pixel), header + 60);
	const uint8_t *src = reinterpret_cast<const uint8_t *>(pixels.ptr());
	size_t bytes = pixels.size() * sizeof(Pixel);
	uint8_t hash[32];
	CryptoCore::SHA256Context ctx;
	if (ctx.start() != OK || ctx.update(header, 64) != OK || ctx.update(src, bytes) != OK || ctx.finish(hash) != OK) {
		return FAILED;
	}
	String tmp = path + ".writing";
	Ref<FileAccess> f = FileAccess::open(tmp, FileAccess::WRITE);
	if (f.is_null()) {
		return ERR_CANT_CREATE;
	}
	if (!f->store_buffer(header, 64) || !f->store_buffer(src, bytes) || !f->store_buffer(hash, 32)) {
		return ERR_FILE_CANT_WRITE;
	}
	f->flush();
	if (f->get_error() != OK || f->get_position() != bytes + 96) {
		return ERR_FILE_CANT_WRITE;
	}
	f.unref();
	return DirAccess::rename_absolute(tmp, path);
}
Error CageFinalRenderer::Job::load(const String &path) {
	Ref<FileAccess> f = FileAccess::open(path, FileAccess::READ);
	if (f.is_null()) {
		return ERR_FILE_CANT_READ;
	}
	size_t bytes = pixels.size() * sizeof(Pixel);
	uint8_t header[64], hash[32], expected[32];
	if (f->get_length() != bytes + 96 || f->get_buffer(header, 64) != 64 || memcmp(header, "FCFILM01", 8) ||
			memcmp(header + 8, digest.ptr(), 32) || int(decode_uint32(header + 52)) != w || int(decode_uint32(header + 56)) != h ||
			decode_uint32(header + 60) != sizeof(Pixel)) {
		return ERR_INVALID_DATA;
	}
	Vector<Pixel> temp;
	if (temp.resize(pixels.size()) != OK) {
		return ERR_OUT_OF_MEMORY;
	}
	uint8_t *dst = reinterpret_cast<uint8_t *>(temp.ptrw());
	if (f->get_buffer(dst, bytes) != bytes || f->get_buffer(expected, 32) != 32) {
		return ERR_FILE_CORRUPT;
	}
	CryptoCore::SHA256Context ctx;
	if (ctx.start() != OK || ctx.update(header, 64) != OK || ctx.update(dst, bytes) != OK || ctx.finish(hash) != OK || memcmp(hash, expected, 32)) {
		return ERR_FILE_CORRUPT;
	}
	int t = decode_uint32(header + 40), p = decode_uint32(header + 44);
	if (t < 0 || t >= ((w + 7) / 8) * ((h + 7) / 8) || p < 0 || p > limit || decode_uint32(header + 48) > 1) {
		return ERR_FILE_CORRUPT;
	}
	for (const Pixel &s : temp) {
		if (s.n > uint32_t(limit) || s.streak > 2 || !std::isfinite(s.mean) || !std::isfinite(s.m2) || !s.color().is_finite()) {
			return ERR_FILE_CORRUPT;
		}
	}
	tile = t;
	pass = p;
	done = decode_uint32(header + 48) != 0;
	pixels = temp;
	return OK;
}
void CageFinalRenderer::_bind_methods() {
	ClassDB::bind_method(D_METHOD("begin", "root", "camera", "options"), &CageFinalRenderer::begin);
	ClassDB::bind_method(D_METHOD("step", "tiles"), &CageFinalRenderer::step, DEFVAL(1));
	ClassDB::bind_method(D_METHOD("get_status"), &CageFinalRenderer::get_status);
	ClassDB::bind_method(D_METHOD("get_image", "pass_name"), &CageFinalRenderer::get_image, DEFVAL("beauty"));
	ClassDB::bind_method(D_METHOD("save_exr", "path", "pass_name"), &CageFinalRenderer::save_exr, DEFVAL("beauty"));
	ClassDB::bind_method(D_METHOD("checkpoint", "path"), &CageFinalRenderer::checkpoint);
	ClassDB::bind_method(D_METHOD("resume", "path"), &CageFinalRenderer::resume);
}
Error CageFinalRenderer::begin(Node *root, Camera3D *camera, const Dictionary &options) {
	if (!root || !root->is_inside_tree() || !camera || !camera->is_inside_tree() || camera->get_projection() == Camera3D::PROJECTION_FRUSTUM) {
		return ERR_INVALID_PARAMETER;
	}
	Job *j = memnew(Job);
	j->w = options.get("width", 1920);
	j->h = options.get("height", 1080);
	j->depth = options.get("depth", 6);
	j->limit = options.get("samples", 256);
	j->parallel = options.get("parallel", true);
	j->noise = options.get("noise", .02f);
	j->seed = int64_t(options.get("seed", 7450));
	j->aperture = options.get("aperture", 0.f);
	j->focus = options.get("focus", 5.f);
	if (j->w < 1 || j->h < 1 || j->w > 16384 || j->h > 16384 || int64_t(j->w) * j->h > 33554432 || j->depth < 1 || j->depth > 64 || j->limit < 1 || j->limit > 1048576 ||
			!std::isfinite(j->aperture + j->noise + j->focus) || j->noise < 0 || j->aperture < 0 || j->focus <= 0) {
		memdelete(j);
		return ERR_INVALID_PARAMETER;
	}
	Dictionary packet = cage_final_capture(root, camera, options);
	if (packet.is_empty() || !j->setup(packet)) {
		memdelete(j);
		return ERR_INVALID_DATA;
	}
	if (job) {
		memdelete(job);
	}
	job = j;
	return OK;
}
bool CageFinalRenderer::step(int tiles) {
	if (!job) {
		return false;
	}
	Job &j = *job;
	int across = (j.w + 7) / 8, total = across * ((j.h + 7) / 8);
	j.active = j.pixels.ptrw();
	auto run = [](void *ctx, uint32_t offset) {
		Job &task = *static_cast<Job *>(ctx);
		int columns = (task.w + 7) / 8;
		int x0 = ((task.tile + offset) % columns) * 8, y0 = ((task.tile + offset) / columns) * 8;
		for (int y = y0; y < MIN(y0 + 8, task.h); ++y) {
			for (int x = x0; x < MIN(x0 + 8, task.w); ++x) {
				task.sample(x, y);
			}
		}
	};
	while (tiles > 0 && !j.done) {
		int batch = MIN(tiles, total - j.tile);
		WorkerThreadPool *pool = WorkerThreadPool::get_singleton();
		if (j.parallel && batch >= 8 && pool && pool->get_thread_count() > 1) {
			auto group = pool->add_native_group_task(run, &j, batch, MIN(batch, pool->get_thread_count()), false, "Final render tiles");
			pool->wait_for_group_task_completion(group);
		} else {
			for (int i = 0; i < batch; ++i) {
				run(&j, i);
			}
		}
		tiles -= batch;
		j.tile += batch;
		if (j.tile == total) {
			j.tile = 0;
			j.pass++;
			j.done = j.pass >= j.limit;
			if (!j.done && j.noise > 0 && j.pass >= 24 && !(j.pass % 8)) {
				j.done = true;
				for (const Pixel &p : j.pixels) {
					if (p.streak < 2) {
						j.done = false;
						break;
					}
				}
			}
		}
	}
	return j.done;
}
Dictionary CageFinalRenderer::get_status() const {
	if (!job) {
		return {};
	}
	Dictionary d = job->stats.duplicate();
	uint64_t samples = 0;
	double variance = 0;
	int converged = 0, observed = 0;
	for (const Pixel &p : job->pixels) {
		samples += p.n;
		if (p.streak >= 2) {
			converged++;
		}
		if (p.n > 1) {
			observed++;
			variance += sq(p.error());
		}
	}
	d["completed_passes"] = job->pass;
	d["tile"] = job->tile;
	d["done"] = job->done;
	d["linear_samples"] = int64_t(samples);
	d["converged_pixels"] = converged;
	d["rms_standard_error"] = observed ? std::sqrt(variance / observed) : -1.;
	d["accumulator_bytes"] = int64_t(job->pixels.size() * sizeof(Pixel));
	d["backend"] = "offline_cpu";
	d["fingerprint"] = String::hex_encode_buffer(job->digest.ptr(), 32);
	return d;
}
Ref<Image> CageFinalRenderer::get_image(const String &pass) const {
	return job ? job->image(pass) : Ref<Image>();
}
Error CageFinalRenderer::save_exr(const String &path, const String &pass) const {
	Ref<Image> image = get_image(pass);
	return image.is_valid() ? image->save_exr(path, false, false) : ERR_INVALID_PARAMETER;
}
Error CageFinalRenderer::checkpoint(const String &path) const {
	return job ? job->save(path) : ERR_UNCONFIGURED;
}
Error CageFinalRenderer::resume(const String &path) {
	return job ? job->load(path) : ERR_UNCONFIGURED;
}
CageFinalRenderer::~CageFinalRenderer() {
	if (job) {
		memdelete(job);
	}
}
