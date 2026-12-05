// SPDX-License-Identifier: MIT
#include "cage_lattice_skin.h"
#include "cage_lattice_body.h"
#include "core/config/engine.h"
#include "core/object/callable_mp.h"
#include "core/object/class_db.h"
#include "core/os/time.h"

void CageLatticeSkin3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_source_mesh", "mesh"), &CageLatticeSkin3D::set_source_mesh);
	ClassDB::bind_method(D_METHOD("get_source_mesh"), &CageLatticeSkin3D::get_source_mesh);
	ClassDB::bind_method(D_METHOD("set_solver_path", "path"), &CageLatticeSkin3D::set_solver_path);
	ClassDB::bind_method(D_METHOD("get_solver_path"), &CageLatticeSkin3D::get_solver_path);
	ClassDB::bind_method(D_METHOD("get_bind_status"), &CageLatticeSkin3D::get_bind_status);
	ClassDB::bind_method(D_METHOD("get_bound_vertex_count"), &CageLatticeSkin3D::get_bound_vertex_count);
	ClassDB::bind_method(D_METHOD("get_skin_revisions"), &CageLatticeSkin3D::get_skin_revisions);
	ClassDB::bind_method(D_METHOD("get_last_update_usec"), &CageLatticeSkin3D::get_last_update_usec);
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "source_mesh", PROPERTY_HINT_RESOURCE_TYPE, "Mesh"), "set_source_mesh", "get_source_mesh");
	ADD_PROPERTY(PropertyInfo(Variant::NODE_PATH, "solver_path", PROPERTY_HINT_NODE_PATH_VALID_TYPES,"CageLatticeBody3D,BrutoDeformable3D"), "set_solver_path","get_solver_path");
}
void CageLatticeSkin3D::_restore_source() {
	if (get_mesh() != source) {
		set_mesh(source);
	}
	output.unref();
}
void CageLatticeSkin3D::_invalidate() {
	dirty = true; bound_vertices = 0;
	surfaces.clear(); previous.clear(); rest.clear();
	_restore_source();
}
void CageLatticeSkin3D::set_source_mesh(const Ref<Mesh> &p_mesh) {
	if (source == p_mesh) { return; }
	if (source.is_valid()) { source->disconnect_changed(callable_mp(this, &CageLatticeSkin3D::_invalidate)); }
	source = p_mesh;
	_invalidate();
	if (source.is_valid()) { source->connect_changed(callable_mp(this, &CageLatticeSkin3D::_invalidate)); }
}
void CageLatticeSkin3D::set_solver_path(const NodePath &p_path) {
	if (solver_path != p_path) { solver_path = p_path; _invalidate(); }
}
void CageLatticeSkin3D::_notification(int p_what) {
	if (p_what == NOTIFICATION_READY) {
		set_physics_process_internal(!Engine::get_singleton()->is_editor_hint());
	} else if (p_what == NOTIFICATION_INTERNAL_PHYSICS_PROCESS) {
		_update();
	} else if (p_what == NOTIFICATION_EXIT_TREE) {
		_invalidate();
	}
}
bool CageLatticeSkin3D::_bind(BrutoDeformable3D *p_solver,const Transform3D &p_xform) {
	surfaces.clear(); bound_vertices = 0; bound_solver = p_solver->get_instance_id();
	bound_asset = p_solver->get_asset()->get_instance_id();
	bind_transform = p_xform; previous.clear(); rest = p_solver->get_asset()->get_points();
	dirty = false;
	if (rest.size()<2 || rest.size()>64) { status = "Solver must have 2 to 64 points."; return false; }
	if (source->get_blend_shape_count() || source->get_surface_count()<1 || source->get_surface_count()>8) {
		status = "Requires 1 to 8 static surfaces without blend shapes."; return false;
	}
	int total = 0;
	for (int i=0; i<source->get_surface_count(); ++i) {
		auto fmt = source->surface_get_format(i);
		if (source->surface_get_primitive_type(i)!=Mesh::PRIMITIVE_TRIANGLES ||
				(uint64_t(fmt) & (uint64_t(Mesh::ARRAY_FORMAT_BONES)|uint64_t(Mesh::ARRAY_FORMAT_WEIGHTS)|uint64_t(Mesh::ARRAY_FORMAT_CUSTOM0)|uint64_t(Mesh::ARRAY_FORMAT_CUSTOM1)|uint64_t(Mesh::ARRAY_FORMAT_CUSTOM2)|uint64_t(Mesh::ARRAY_FORMAT_CUSTOM3)))) {
			status = "Unsupported surface: use static triangles without bones or custom channels."; return false;
		}
		Surface surf;
		surf.arrays = source->surface_get_arrays(i);
		if (surf.arrays.size()!=Mesh::ARRAY_MAX || surf.arrays[Mesh::ARRAY_VERTEX].get_type()!=Variant::PACKED_VECTOR3_ARRAY) {
			status = "No readable 3D vertex buffer (headless renderers may not expose it)."; return false;
		}
		surf.vertices = surf.arrays[Mesh::ARRAY_VERTEX];
		surf.indices = surf.arrays[Mesh::ARRAY_INDEX];
		const int n = surf.vertices.size();
		total += n;
		const int elems = surf.indices.is_empty() ? n : surf.indices.size();
		if (n<3 || total>8192 || elems<3 || elems%3 || elems>49152) { status="Unsupported mesh size/topology (8192 vertices total max)."; return false; }
		for (int idx: surf.indices) { if (idx<0 || idx>=n) { status="Triangle index out of bounds."; return false; } }
		surf.rest_normals.resize(n);
		Vector3 *gr = surf.rest_normals.ptrw();
		for (int e = 0; e < elems; e += 3) {
			const int a = surf.indices.is_empty() ? e : surf.indices[e];
			const int b = surf.indices.is_empty() ? e+1 : surf.indices[e+1];
			const int c = surf.indices.is_empty() ? e+2 : surf.indices[e+2];
			const Vector3 cross = (surf.vertices[c]-surf.vertices[a]).cross(surf.vertices[b]-surf.vertices[a]);
			gr[a] += cross; gr[b] += cross; gr[c] += cross;
		}
		for (int j = 0; j < n; ++j) { gr[j].normalize(); }
		surf.material = source->surface_get_material(i);
		surf.lods = source->surface_get_lods(i);
		surf.weights.resize(n);
		for (int v=0; v<n; ++v) {
			const Vector3 point = p_xform.xform(surf.vertices[v]);
			if (!point.is_finite()) { status = "Nonfinite input vertex."; return false; }
			real_t ds[4] = { (real_t)1e30,(real_t)1e30,(real_t)1e30,(real_t)1e30 };
			WeightSet &w = surf.weights[v];
			int kcount = MIN(4, int(rest.size()));
			for (int j=0;j<rest.size();++j) {
				const real_t d = point.distance_squared_to(rest[j]);
				for (int k=0;k<kcount;++k) {
					if (d<ds[k]) {
						for(int l=kcount-1;l>k;--l){ ds[l]=ds[l-1];w.index[l]=w.index[l-1]; }
						ds[k]=d; w.index[k]=j; break;
					}
				}
			}
			if (ds[0] < real_t(1e-10)) {
				w.weight[0]=1;
			} else {
				real_t sum=0;
				for(int k=0;k<kcount;++k){ w.weight[k]=1/MAX(ds[k],real_t(1e-10));sum+=w.weight[k];}
				for(int k=0;k<kcount;++k){ w.weight[k]/=sum; }
			}
		}
		surfaces.push_back(surf);
	}
	bound_vertices=total;
	previous=rest;
	status="Bound";
	return true;
}
void CageLatticeSkin3D::_update() {
	if (source.is_null() || !is_visible_in_tree()) { return; }
	Node *n = get_node_or_null(solver_path);
	BrutoDeformable3D *s = Object::cast_to<BrutoDeformable3D>(n);
	if (!s) {
		CageLatticeBody3D *b = Object::cast_to<CageLatticeBody3D>(n);
		if (b) { s=b->get_solver(); }
	}
	if (!s || s->get_asset().is_null() || s->get_activation_status()!=BrutoDeformable3D::ACTIVE) {
		status="Waiting for an active lattice (check path, solver budget and asset).";
		if (!dirty) { _invalidate(); }
		return;
	}
	const Transform3D st = s->get_global_transform();
	const Transform3D mt = get_global_transform();
	if (Math::is_zero_approx(st.basis.determinant()) || Math::is_zero_approx(mt.basis.determinant())) {
		status = "Singular transform."; _invalidate(); return;
	}
	const Transform3D t = st.affine_inverse() * mt;
	if (dirty || bound_solver!=s->get_instance_id() || bound_asset!=s->get_asset()->get_instance_id() || !t.is_equal_approx(bind_transform)) {
		_restore_source();
		if (!_bind(s,t)) { return; }
	}
	if (!bound_vertices) { return; }
	const PackedVector3Array current=s->get_deformed_points();
	if (current.size()!=rest.size()) { dirty=true; return; }
	bool moved=false;
	for(int i=0;i<current.size();++i){ if(current[i].distance_squared_to(previous[i])>real_t(1e-10)){moved=true;break;} }
	if(!moved){return;}
	const uint64_t start=Time::get_singleton()->get_ticks_usec();
	const Basis inv=t.basis.inverse();
	Vector3 delta[64];
	for(int i=0;i<current.size();++i){delta[i]=inv.xform(current[i]-rest[i]);}
	Ref<ArrayMesh> fresh; fresh.instantiate();
	for(const Surface &surf:surfaces) {
		Array out=surf.arrays.duplicate(false);
		PackedVector3Array p=surf.vertices;
		Vector3 *pp=p.ptrw();
		for(int j=0;j<p.size();++j){
			const WeightSet &w=surf.weights[j];
			for(int k=0;k<4;++k){pp[j]+=delta[w.index[k]]*w.weight[k];}
		}
		out[Mesh::ARRAY_VERTEX]=p;
		const PackedVector3Array authored=surf.arrays[Mesh::ARRAY_NORMAL];
		if(authored.size()==p.size()){
			PackedVector3Array normals; normals.resize(p.size());
			Vector3 *nn=normals.ptrw();
			const int elems=surf.indices.is_empty()?p.size():surf.indices.size();
			for(int e=0;e<elems;e+=3){
				const int a=surf.indices.is_empty()?e:surf.indices[e], b=surf.indices.is_empty()?e+1:surf.indices[e+1], c=surf.indices.is_empty()?e+2:surf.indices[e+2];
				const Vector3 cross=(p[c]-p[a]).cross(p[b]-p[a]);
				nn[a]+=cross;nn[b]+=cross;nn[c]+=cross;
			}
			for (int j=0; j<p.size(); ++j) {
				if (nn[j].is_zero_approx() || surf.rest_normals[j].is_zero_approx()) {
					nn[j]=authored[j];
				} else {
					// Rotate the artist's original normal, including bevel/seam shading,
					// by the local geometric change; do not smooth away authored edges.
					nn[j]=Quaternion(surf.rest_normals[j],nn[j].normalized()).xform(authored[j]).normalized();
				}
			}
			out[Mesh::ARRAY_NORMAL]=normals;
			PackedFloat32Array tangents=surf.arrays[Mesh::ARRAY_TANGENT];
			if(tangents.size()==4*p.size()){
				float *tt=tangents.ptrw();
				for(int j=0;j<p.size();++j){
					Vector3 tangent(tt[j*4],tt[j*4+1],tt[j*4+2]);
					tangent=tangent.slide(nn[j]).normalized();
					if(tangent.is_zero_approx()){tangent=nn[j].get_any_perpendicular();}
					tt[j*4]=tangent.x;tt[j*4+1]=tangent.y;tt[j*4+2]=tangent.z;
				}
				out[Mesh::ARRAY_TANGENT]=tangents;
			}
		}
		int index=fresh->get_surface_count();
		fresh->add_surface_from_arrays(Mesh::PRIMITIVE_TRIANGLES,out,TypedArray<Array>(),surf.lods);
		if(fresh->get_surface_count()!=index+1){status="Renderer rejected output surface; source restored."; bound_vertices=0;_restore_source();return;}
		fresh->surface_set_material(index,surf.material);
	}
	output=fresh;set_mesh(output);previous=current;++revisions;
	last_update_usec=Time::get_singleton()->get_ticks_usec()-start;
}
