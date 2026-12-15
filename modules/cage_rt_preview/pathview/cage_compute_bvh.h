// FreeCager GPU ray queries. One immutable std430 buffer, no device addresses.
// Header = node count, triangle offset (in uvec4), triangle count, layout version.
// Each preorder node uses 2 x uvec4: min.xyz / subtree escape index,
// max.xyz / (leaf size << 29 | first packed triangle). Each triangle uses
// 3 x uvec4; its first .w retains the original authoring/material index.
#pragma once

#include "core/variant/variant.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace cage_compute_bvh {
struct Bounds {
	float lo[3] = { INFINITY, INFINITY, INFINITY };
	float hi[3] = { -INFINITY, -INFINITY, -INFINITY };
	void add(const float *p) {
		for (int k = 0; k < 3; ++k) {
			lo[k] = std::min(lo[k], p[k]);
			hi[k] = std::max(hi[k], p[k]);
		}
	}
};
struct Ref {
	Bounds bounds;
	float center[3];
	uint32_t id;
};
struct Node {
	float lo[3];
	uint32_t escape;
	float hi[3];
	uint32_t leaf;
};
static_assert(sizeof(Node) == 32, "std430 node stride");
struct Builder {
	Node *nodes;
	Ref *refs;
	uint32_t used = 0;
	void emit(uint32_t begin, uint32_t end) {
		Node &node = nodes[used++];
		Bounds bounds, centroids;
		for (uint32_t j = begin; j < end; ++j) {
			bounds.add(refs[j].bounds.lo);
			bounds.add(refs[j].bounds.hi);
			centroids.add(refs[j].center);
		}
		memcpy(node.lo, bounds.lo, sizeof(node.lo));
		memcpy(node.hi, bounds.hi, sizeof(node.hi));
		node.leaf = 0;
		const uint32_t count = end - begin;
		if (count <= 4) {
			node.leaf = (count << 29) | begin;
		} else {
			int k = 0;
			for (int i = 1; i < 3; ++i) {
				if (centroids.hi[i] - centroids.lo[i] > centroids.hi[k] - centroids.lo[k]) {
					k = i;
				}
			}
			const uint32_t mid = begin + count / 2;
			std::nth_element(refs + begin, refs + mid, refs + end, [k](const Ref &a, const Ref &b) {
				return a.center[k] < b.center[k] || (a.center[k] == b.center[k] && a.id < b.id);
			});
			emit(begin, mid);
			emit(mid, end);
		}
		node.escape = used;
	}
};
} // namespace cage_compute_bvh

inline PackedByteArray cage_build_compute_bvh(const PackedFloat32Array &vertices) {
	using cage_compute_bvh::Builder;
	using TriangleRef = cage_compute_bvh::Ref;
	using TreeNode = cage_compute_bvh::Node;
	// Limit matches the scene snapshot budget (393216 vertices).
	if (vertices.is_empty() || vertices.size() % 9 || vertices.size() > 131072 * 9) {
		return {};
	}
	const uint32_t count = vertices.size() / 9;
	Vector<TriangleRef> refs;
	Vector<TreeNode> nodes;
	if (refs.resize(count) != OK || nodes.resize(2 * count) != OK) {
		return {};
	}
	const float *v = vertices.ptr();
	TriangleRef *refs_w = refs.ptrw();
	TreeNode *nodes_w = nodes.ptrw();
	for (uint32_t i = 0; i < count; ++i) {
		TriangleRef &r = refs_w[i];
		r.id = i;
		const float *p = v + i * 9;
		for (int j = 0; j < 9; ++j) {
			if (!std::isfinite(p[j]) || std::abs(p[j]) > 1e8f) {
				return {};
			}
		}
		for (int j = 0; j < 3; ++j) {
			r.bounds.add(p + 3 * j);
		}
		for (int k = 0; k < 3; ++k) {
			r.center[k] = (p[k] + p[k + 3] + p[k + 6]) / 3.f;
		}
	}
	Builder builder{ nodes_w, refs_w };
	builder.emit(0, count);
	uint32_t header[4] = { builder.used, 1 + builder.used * 2, count, 1 };
	PackedByteArray output;
	if (output.resize((header[1] + count * 3) * 16) != OK) {
		return {};
	}
	uint8_t *dst = output.ptrw();
	memcpy(dst, header, 16);
	memcpy(dst + 16, nodes_w, builder.used * sizeof(TreeNode));
	dst += header[1] * 16;
	for (uint32_t j = 0; j < count; ++j) {
		const uint32_t id = refs_w[j].id;
		const float *p = v + 9 * id;
		for (int k = 0; k < 3; ++k) {
			memcpy(dst, p + 3 * k, 12);
			const uint32_t w = k == 0 ? id : 0;
			memcpy(dst + 12, &w, 4);
			dst += 16;
		}
	}
	return output;
}
