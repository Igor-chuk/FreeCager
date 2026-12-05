// SPDX-License-Identifier: MIT
#include "cage_lattice_body.h"
#include "core/config/engine.h"
#include "core/object/class_db.h"
#include "scene/3d/mesh_instance_3d.h"
#include "scene/3d/physics/collision_shape_3d.h"
#include "scene/resources/3d/box_shape_3d.h"
#include "scene/resources/3d/sphere_shape_3d.h"
#include "servers/physics_3d/physics_server_3d.h"

void CageLatticeBody3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_body_size", "size"), &CageLatticeBody3D::set_body_size);
	ClassDB::bind_method(D_METHOD("get_body_size"), &CageLatticeBody3D::get_body_size);
	ClassDB::bind_method(D_METHOD("set_plasticity", "enabled"), &CageLatticeBody3D::set_plasticity);
	ClassDB::bind_method(D_METHOD("is_plasticity_enabled"), &CageLatticeBody3D::is_plasticity_enabled);
	ClassDB::bind_method(D_METHOD("set_builtin_skin_visible", "visible"), &CageLatticeBody3D::set_builtin_skin_visible);
	ClassDB::bind_method(D_METHOD("is_builtin_skin_visible"), &CageLatticeBody3D::is_builtin_skin_visible);
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "builtin_skin_visible"), "set_builtin_skin_visible", "is_builtin_skin_visible");
	ClassDB::bind_method(D_METHOD("set_skin_material", "material"), &CageLatticeBody3D::set_skin_material);
	ClassDB::bind_method(D_METHOD("get_skin_material"), &CageLatticeBody3D::get_skin_material);
	ClassDB::bind_method(D_METHOD("set_impact_threshold", "newton_seconds"), &CageLatticeBody3D::set_impact_threshold);
	ClassDB::bind_method(D_METHOD("get_impact_threshold"), &CageLatticeBody3D::get_impact_threshold);
	ClassDB::bind_method(D_METHOD("get_solver"), &CageLatticeBody3D::get_solver);
	ClassDB::bind_method(D_METHOD("get_contact_samples"), &CageLatticeBody3D::get_contact_samples);
	ClassDB::bind_method(D_METHOD("get_applied_impacts"), &CageLatticeBody3D::get_applied_impacts);
	ClassDB::bind_method(D_METHOD("get_skin_revisions"), &CageLatticeBody3D::get_skin_revisions);
	ClassDB::bind_method(D_METHOD("get_peak_proxy_travel"), &CageLatticeBody3D::get_peak_proxy_travel);
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR3, "body_size", PROPERTY_HINT_NONE, "suffix:m"), "set_body_size", "get_body_size");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "plasticity"), "set_plasticity", "is_plasticity_enabled");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "impact_threshold", PROPERTY_HINT_RANGE, "0.05,100,0.05,suffix:Ns"), "set_impact_threshold", "get_impact_threshold");
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "skin_material", PROPERTY_HINT_RESOURCE_TYPE, "Material"), "set_skin_material", "get_skin_material");
}
CageLatticeBody3D::CageLatticeBody3D() {
	set_mass(4);
	set_max_contacts_reported(8);
}
void CageLatticeBody3D::set_body_size(Vector3 p_size) {
	if (!p_size.is_finite()) {
		return;
	}
	Vector3 bounded = p_size.clamp(Vector3(0.2, 0.2, 0.2), Vector3(10, 10, 10));
	if (bounded == size) {
		return;
	}
	size = bounded;
	if (get_solver()) {
		_configure();
	}
}
void CageLatticeBody3D::set_plasticity(bool p_enabled) {
	plastic = p_enabled;
	if (BrutoDeformable3D *s = get_solver()) {
		s->set_plasticity(plastic);
	}
}
void CageLatticeBody3D::set_builtin_skin_visible(bool p_visible) {
	builtin_skin = p_visible;
	if (MeshInstance3D *m = ObjectDB::get_instance<MeshInstance3D>(skin_id)) {
		m->set_visible(p_visible);
		previous.clear();
	}
}
void CageLatticeBody3D::set_skin_material(const Ref<Material> &p_material) {
	skin_material = p_material;
	if (MeshInstance3D *m = ObjectDB::get_instance<MeshInstance3D>(skin_id)) {
		m->set_material_override(skin_material);
	}
}
void CageLatticeBody3D::set_impact_threshold(real_t p_threshold) {
	if (Math::is_finite(p_threshold)) {
		threshold = CLAMP(p_threshold, real_t(0.05), real_t(100));
	}
}
void CageLatticeBody3D::_create_members() {
	BrutoDeformable3D *s = memnew(CageDeformable3D);
	solver_id = s->get_instance_id();
	s->set_name("Lattice");
	add_child(s, false, INTERNAL_MODE_BACK);
	CollisionShape3D *c = memnew(CollisionShape3D);
	core_id = c->get_instance_id();
	c->set_name("RigidCore");
	add_child(c, false, INTERNAL_MODE_BACK);
	for (int i = 0; i < 4; i++) {
		c = memnew(CollisionShape3D);
		proxy_ids[i] = c->get_instance_id();
		c->set_name(vformat("NoseProxy%d", i));
		add_child(c, false, INTERNAL_MODE_BACK);
	}
	MeshInstance3D *m = memnew(MeshInstance3D);
	skin_id = m->get_instance_id();
	m->set_name("LatticeSkin");
	surface.instantiate();
	m->set_mesh(surface);
	m->set_visible(builtin_skin);
	m->set_material_override(skin_material);
	add_child(m, false, INTERNAL_MODE_BACK);
	_configure();
}
void CageLatticeBody3D::_configure() {
	BrutoDeformable3D *s = get_solver();
	if (!s) {
		return;
	}
	const Vector3 h = size * 0.5;
	const real_t radius = MIN(h.x, MIN(h.y, h.z)) * 0.42;
	Ref<BoxShape3D> box;
	box.instantiate();
	box->set_size(Vector3(size.x, size.y, size.z * 0.72));
	CollisionShape3D *c = ObjectDB::get_instance<CollisionShape3D>(core_id);
	if (c) {
		c->set_position(Vector3(0, 0, -size.z * 0.14));
		c->set_shape(box);
	}
	Ref<SphereShape3D> sphere;
	sphere.instantiate();
	sphere->set_radius(radius);
	rest.clear();
	PackedInt32Array pins, beams;
	for (int i = 0; i < 8; ++i) {
		rest.push_back(Vector3(i & 1 ? h.x : -h.x, i & 2 ? h.y : -h.y, i & 4 ? h.z : -h.z));
		if (i < 4) {
			pins.push_back(i);
		} else if ((c = ObjectDB::get_instance<CollisionShape3D>(proxy_ids[i - 4]))) {
			c->set_shape(sphere);
		}
	}
	// The aft ring is attached to the rigid core. The bow ring can rack on
	// impact; restrained shear links prevent it folding flat under gravity.
	const int edges[][2] = { {0,1},{0,2},{1,3},{2,3}, {4,5},{4,6},{5,7},{6,7}, {0,4},{1,5},{2,6},{3,7}, {0,5},{3,6},{4,7} };
	for (const auto &edge : edges) {
		beams.push_back(edge[0]); beams.push_back(edge[1]);
	}
	Ref<CageDeformableAsset> a;
	a.instantiate();
	a->set_points(rest); a->set_pinned_indices(pins); a->set_beam_indices(beams);
	s->set_asset(a); s->set_plasticity(plastic); s->set_enabled(true);
	previous.clear();
	pending_magnitude = 0;
	_sync_skin_and_proxies(rest);
}
void CageLatticeBody3D::_sync_skin_and_proxies(const PackedVector3Array &p_points) {
	if (p_points.size() != 8 || rest.size() != 8 || surface.is_null()) {
		return;
	}
	bool dirty = previous.size() != 8;
	for (int i = 0; !dirty && i < 8; i++) {
		dirty = previous[i].distance_squared_to(p_points[i]) > real_t(0.0000000001);
	}
	if (!dirty) {
		return;
	}
	const real_t max_travel = MIN(size.x, MIN(size.y, size.z)) * 0.30;
	for (int i = 4; i < 8; ++i) {
		CollisionShape3D *c = ObjectDB::get_instance<CollisionShape3D>(proxy_ids[i - 4]);
		const Vector3 offset = (p_points[i] - rest[i]).limit_length(max_travel);
		if (c) {
			// Enclose the proxy sphere inside the undeformed outer planes:
			// a sphere centered on a visible corner creates a floating gap.
			const real_t r = MIN(size.x, MIN(size.y, size.z)) * real_t(0.21);
			const Vector3 inset(i & 1 ? -r : r, i & 2 ? -r : r, -r);
			c->set_position(rest[i] + inset + offset);
			max_proxy_travel = MAX(max_proxy_travel, offset.length());
		}
	}
	if (!builtin_skin) {
		previous = p_points;
		return;
	}
	// Clockwise front faces. UVs, hard normals and editable material; no
	// surface rebuild/upload for an unchanged skin or after the body rests.
	const int faces[6][4] = { {0,1,3,2}, {4,6,7,5}, {0,2,6,4}, {1,5,7,3}, {0,4,5,1}, {2,3,7,6} };
	const int order[6] = { 0,1,2,0,2,3 };
	const Vector2 uv[4] = { Vector2(0,0), Vector2(1,0), Vector2(1,1), Vector2(0,1) };
	surface->clear_surfaces();
	surface->surface_begin(Mesh::PRIMITIVE_TRIANGLES);
	for (const auto &face : faces) {
		for (int t = 0; t < 2; ++t) {
			const Vector3 &a = p_points[face[order[t*3]]], &b = p_points[face[order[t*3+1]]], &c = p_points[face[order[t*3+2]]];
			const Vector3 n = (c-a).cross(b-a).normalized();
			for (int k = 0; k < 3; ++k) {
				const int q = order[t*3+k];
				surface->surface_set_normal(n);
				surface->surface_set_uv(uv[q]);
				surface->surface_add_vertex(p_points[face[q]]);
			}
		}
	}
	surface->surface_end();
	previous = p_points;
	++revisions;
}
void CageLatticeBody3D::_body_state_changed(PhysicsDirectBodyState3D *p_state) {
	// Copy only bounded numeric data during the synchronous backend callback.
	// Keep intact the base class's scripting/monitoring/body synchronisation.
	if (!Engine::get_singleton()->is_editor_hint() && !cooldown) {
		const Transform3D tr = p_state->get_transform();
		if (tr.basis.get_scale().is_equal_approx(Vector3(1, 1, 1))) {
			const Basis inv = tr.basis.transposed();
			for (int i = 0; i < MIN(8, p_state->get_contact_count()); ++i) {
				++samples;
				const Vector3 p = p_state->get_contact_local_position(i);
				const Vector3 n = p_state->get_contact_local_normal(i).normalized();
				const real_t mag = Math::abs(n.dot(p_state->get_contact_impulse(i)));
				if (p.is_finite() && n.is_finite() && Math::is_finite(mag) && mag >= threshold && mag > pending_magnitude) {
					const Vector3 point = inv.xform(p - tr.origin);
					// Only the crushable front shell receives dents (not rear/core hits).
					if (point.z > size.z * 0.23) {
						pending_magnitude = mag; pending_position = point; pending_impulse = inv.xform(n) * mag;
					}
				}
			}
		}
	}
	RigidBody3D::_body_state_changed(p_state);
}
void CageLatticeBody3D::_notification(int p_what) {
	if (p_what == NOTIFICATION_READY) {
		if (!get_solver()) {
			_create_members();
		}
		set_physics_process_internal(!Engine::get_singleton()->is_editor_hint());
	} else if (p_what == NOTIFICATION_EXIT_TREE) {
		pending_magnitude = 0; cooldown = 0; admission_retry = 0;
	} else if (p_what == NOTIFICATION_INTERNAL_PHYSICS_PROCESS) {
		BrutoDeformable3D *s = get_solver();
		if (s && s->get_activation_status() == BrutoDeformable3D::BUDGET_FULL) {
			admission_retry -= get_physics_process_delta_time();
			if (admission_retry <= 0.0) {
				s->retry_activation();
				admission_retry = 0.25;
			}
		}
		if (!s || s->get_activation_status() != BrutoDeformable3D::ACTIVE) {
			pending_magnitude = 0;
			return;
		}
		if (cooldown > 0) { --cooldown; }
		if (pending_magnitude > 0) {
			const real_t radius = MIN(size.x, MIN(size.y, size.z)) * 0.72;
			if (s->apply_local_contact_impulse(pending_position, pending_impulse, MAX(real_t(0.05), get_mass() * 0.12), radius, 9.0) >= 0) {
				++impacts;
				cooldown = 3;
			}
			pending_magnitude = 0;
		}
		_sync_skin_and_proxies(s->get_deformed_points());
	}
}
