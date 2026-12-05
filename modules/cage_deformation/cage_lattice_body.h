// SPDX-License-Identifier: MIT
#pragma once
#include "cage_deformable_3d.h"
#include "scene/3d/physics/rigid_body_3d.h"
#include "scene/resources/immediate_mesh.h"
#include "scene/resources/material.h"

// Canonical public names. Legacy serialized classes and assets stay registered.
class CageDeformableAsset : public BrutoDeformableAsset {
	GDCLASS(CageDeformableAsset, BrutoDeformableAsset);
protected:
	static void _bind_methods() {}
};
class CageDeformable3D : public BrutoDeformable3D {
	GDCLASS(CageDeformable3D, BrutoDeformable3D);
protected:
	static void _bind_methods() {}
};

class CageLatticeBody3D : public RigidBody3D {
	GDCLASS(CageLatticeBody3D, RigidBody3D);
	ObjectID solver_id, skin_id, core_id, proxy_ids[4];
	Ref<ImmediateMesh> surface;
	Ref<Material> skin_material;
	PackedVector3Array rest, previous;
	Vector3 size = Vector3(1.6f, 0.8f, 2.4f);
	bool plastic = true;
	bool builtin_skin = true;
	real_t threshold = 0.6f;
	uint64_t samples = 0, impacts = 0, revisions = 0;
	real_t max_proxy_travel = 0;
	real_t pending_magnitude = 0;
	Vector3 pending_position, pending_impulse;
	int cooldown = 0;
	double admission_retry = 0;
	void _create_members();
	void _configure();
	void _sync_skin_and_proxies(const PackedVector3Array &p_points);
protected:
	static void _bind_methods();
	void _notification(int p_what);
	void _body_state_changed(PhysicsDirectBodyState3D *p_state) override;
public:
	CageLatticeBody3D();
	void set_body_size(Vector3 p_size);
	Vector3 get_body_size() const { return size; }
	void set_plasticity(bool p_enabled);
	bool is_plasticity_enabled() const { return plastic; }
	void set_builtin_skin_visible(bool p_visible);
	bool is_builtin_skin_visible() const { return builtin_skin; }
	void set_skin_material(const Ref<Material> &p_material);
	Ref<Material> get_skin_material() const { return skin_material; }
	void set_impact_threshold(real_t p_threshold);
	real_t get_impact_threshold() const { return threshold; }
	BrutoDeformable3D *get_solver() const { return ObjectDB::get_instance<BrutoDeformable3D>(solver_id); }
	uint64_t get_contact_samples() const { return samples; }
	uint64_t get_applied_impacts() const { return impacts; }
	uint64_t get_skin_revisions() const { return revisions; }
	real_t get_peak_proxy_travel() const { return max_proxy_travel; }
};
