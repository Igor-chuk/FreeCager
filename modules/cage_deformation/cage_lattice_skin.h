// SPDX-License-Identifier: MIT
#pragma once
#include "cage_deformable_3d.h"
#include "scene/3d/mesh_instance_3d.h"

class CageLatticeSkin3D : public MeshInstance3D {
	GDCLASS(CageLatticeSkin3D, MeshInstance3D);
	struct WeightSet {
		uint8_t index[4] = {};
		real_t weight[4] = {};
	};
	struct Surface {
		Array arrays;
		PackedVector3Array vertices, rest_normals;
		PackedInt32Array indices;
		Ref<Material> material;
		Dictionary lods;
		LocalVector<WeightSet> weights;
	};
	LocalVector<Surface> surfaces;
	Ref<Mesh> source;
	Ref<ArrayMesh> output;
	NodePath solver_path = NodePath("..");
	ObjectID bound_solver, bound_asset;
	Transform3D bind_transform;
	PackedVector3Array rest, previous;
	bool dirty = true;
	String status = "No source mesh.";
	int bound_vertices = 0;
	uint64_t revisions = 0;
	double last_update_usec = 0;
	bool _bind(BrutoDeformable3D *p_solver, const Transform3D &p_xform);
	void _update();
	void _invalidate();
	void _restore_source();
protected:
	static void _bind_methods();
	void _notification(int p_what);
public:
	void set_source_mesh(const Ref<Mesh> &p_mesh);
	Ref<Mesh> get_source_mesh() const { return source; }
	void set_solver_path(const NodePath &p_path);
	NodePath get_solver_path() const { return solver_path; }
	String get_bind_status() const { return status; }
	int get_bound_vertex_count() const { return bound_vertices; }
	uint64_t get_skin_revisions() const { return revisions; }
	double get_last_update_usec() const { return last_update_usec; }
};
