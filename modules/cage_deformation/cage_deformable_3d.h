// MIT-licensed Bruto experimental deformation module.
#pragma once

#include "core/io/resource.h"
#include "core/templates/local_vector.h"
#include "scene/3d/node_3d.h"

class BrutoDeformableAsset : public Resource {
	GDCLASS(BrutoDeformableAsset, Resource);

	PackedVector3Array points;
	PackedInt32Array beam_indices;
	PackedInt32Array pinned_indices;

protected:
	static void _bind_methods();

public:
	void set_points(const PackedVector3Array &p_points);
	PackedVector3Array get_points() const;
	void set_beam_indices(const PackedInt32Array &p_indices);
	PackedInt32Array get_beam_indices() const;
	void set_pinned_indices(const PackedInt32Array &p_indices);
	PackedInt32Array get_pinned_indices() const;
};

class BrutoDeformable3D : public Node3D {
	GDCLASS(BrutoDeformable3D, Node3D);

public:
	enum ActivationStatus {
		DISABLED,
		NOT_IN_GAME_TREE,
		INVALID_ASSET,
		BUDGET_FULL,
		ACTIVE,
	};

	static constexpr int MAX_NODES = 64;
	static constexpr int MAX_BEAMS = 256;
	static constexpr int MAX_ACTIVE = 4;
	static constexpr int SUBSTEPS = 2;
	static constexpr int ITERATIONS = 5;

private:
	struct Point {
		Vector3 initial;
		Vector3 position;
		Vector3 previous;
		bool pinned = false;
	};
	struct Beam {
		int a = 0;
		int b = 0;
		real_t original_rest = 0;
		real_t rest = 0;
	};

	Ref<BrutoDeformableAsset> asset;
	LocalVector<Point> points;
	LocalVector<Beam> beams;
	static int active_count;

	Vector3 local_gravity;
	real_t local_floor_height = 0;
	bool enabled = false;
	bool automatic_step = true;
	bool plasticity = false;
	bool use_local_floor = false;
	bool admitted = false;
	bool valid_asset = false;
	bool authored_rest_pose = true;
	bool rest_can_skip = true;
	real_t lowest_free_initial_y = 0;
	ActivationStatus status = DISABLED;
	uint64_t substep_count = 0;
	uint64_t recoveries = 0;
	double delta_credit = 0;
	uint64_t dropped_substeps = 0;

	void _substep();
	void _restore_pose();
	void _release_activation();
	void _update_activation();

protected:
	void _notification(int p_what);
	static void _bind_methods();

public:
	void set_asset(const Ref<BrutoDeformableAsset> &p_asset);
	Ref<BrutoDeformableAsset> get_asset() const;
	bool rebuild_from_asset();
	void reset_deformation();
	PackedVector3Array get_deformed_points() const;
	PackedFloat32Array get_rest_lengths() const;
	real_t get_total_rest_change() const;

	void set_enabled(bool p_enabled);
	bool is_enabled() const;
	void retry_activation();
	ActivationStatus get_activation_status() const;
	static int get_active_count();
	void set_automatic_step(bool p_automatic);
	bool is_automatic_step() const;
	void set_plasticity(bool p_plasticity);
	bool is_plasticity_enabled() const;
	void set_local_gravity(const Vector3 &p_gravity);
	Vector3 get_local_gravity() const;
	void set_use_local_floor(bool p_enabled);
	bool has_local_floor() const;
	void set_local_floor_height(real_t p_height);
	real_t get_local_floor_height() const;

	bool apply_local_velocity_change(int p_point, const Vector3 &p_change);
	// A single contact already expressed in solver-local metres and N*s.
	int apply_local_contact_impulse(const Vector3 &p_position, const Vector3 &p_impulse, real_t p_effective_mass, real_t p_radius, real_t p_velocity_limit);
	bool step_fixed_tick();
	uint64_t get_substep_count() const;
	uint64_t get_recovery_count() const;
	uint64_t get_dropped_substep_count() const;
};

VARIANT_ENUM_CAST(BrutoDeformable3D::ActivationStatus);
