// MIT-licensed Bruto experimental deformation module.
#include "cage_deformable_3d.h"

#include "core/config/engine.h"
#include "core/math/math_funcs.h"
#include "core/object/class_db.h"
#include "core/os/thread.h"

namespace {
constexpr real_t H = real_t(1.0 / 120.0);
constexpr real_t VELOCITY_LIMIT = 9;
constexpr double H_SECONDS = 1.0 / 120.0;
constexpr int MAX_SUBSTEPS_PER_NOTIFICATION = 4;
} // namespace

int BrutoDeformable3D::active_count = 0;

void BrutoDeformableAsset::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_points", "points"), &BrutoDeformableAsset::set_points);
	ClassDB::bind_method(D_METHOD("get_points"), &BrutoDeformableAsset::get_points);
	ClassDB::bind_method(D_METHOD("set_beam_indices", "indices"), &BrutoDeformableAsset::set_beam_indices);
	ClassDB::bind_method(D_METHOD("get_beam_indices"), &BrutoDeformableAsset::get_beam_indices);
	ClassDB::bind_method(D_METHOD("set_pinned_indices", "indices"), &BrutoDeformableAsset::set_pinned_indices);
	ClassDB::bind_method(D_METHOD("get_pinned_indices"), &BrutoDeformableAsset::get_pinned_indices);
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_VECTOR3_ARRAY, "points"), "set_points", "get_points");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_INT32_ARRAY, "beam_indices"), "set_beam_indices", "get_beam_indices");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_INT32_ARRAY, "pinned_indices"), "set_pinned_indices", "get_pinned_indices");
}

void BrutoDeformableAsset::set_points(const PackedVector3Array &p_points) {
	points = p_points;
	emit_changed();
}
PackedVector3Array BrutoDeformableAsset::get_points() const {
	return points;
}
void BrutoDeformableAsset::set_beam_indices(const PackedInt32Array &p_indices) {
	beam_indices = p_indices;
	emit_changed();
}
PackedInt32Array BrutoDeformableAsset::get_beam_indices() const {
	return beam_indices;
}
void BrutoDeformableAsset::set_pinned_indices(const PackedInt32Array &p_indices) {
	pinned_indices = p_indices;
	emit_changed();
}
PackedInt32Array BrutoDeformableAsset::get_pinned_indices() const {
	return pinned_indices;
}

void BrutoDeformable3D::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_asset", "asset"), &BrutoDeformable3D::set_asset);
	ClassDB::bind_method(D_METHOD("get_asset"), &BrutoDeformable3D::get_asset);
	ClassDB::bind_method(D_METHOD("rebuild_from_asset"), &BrutoDeformable3D::rebuild_from_asset);
	ClassDB::bind_method(D_METHOD("reset_deformation"), &BrutoDeformable3D::reset_deformation);
	ClassDB::bind_method(D_METHOD("get_deformed_points"), &BrutoDeformable3D::get_deformed_points);
	ClassDB::bind_method(D_METHOD("get_rest_lengths"), &BrutoDeformable3D::get_rest_lengths);
	ClassDB::bind_method(D_METHOD("get_total_rest_change"), &BrutoDeformable3D::get_total_rest_change);

	ClassDB::bind_method(D_METHOD("set_enabled", "enabled"), &BrutoDeformable3D::set_enabled);
	ClassDB::bind_method(D_METHOD("is_enabled"), &BrutoDeformable3D::is_enabled);
	ClassDB::bind_method(D_METHOD("retry_activation"), &BrutoDeformable3D::retry_activation);
	ClassDB::bind_method(D_METHOD("get_activation_status"), &BrutoDeformable3D::get_activation_status);
	ClassDB::bind_static_method("BrutoDeformable3D", D_METHOD("get_active_count"), &BrutoDeformable3D::get_active_count);
	ClassDB::bind_method(D_METHOD("set_automatic_step", "enabled"), &BrutoDeformable3D::set_automatic_step);
	ClassDB::bind_method(D_METHOD("is_automatic_step"), &BrutoDeformable3D::is_automatic_step);
	ClassDB::bind_method(D_METHOD("set_plasticity", "enabled"), &BrutoDeformable3D::set_plasticity);
	ClassDB::bind_method(D_METHOD("is_plasticity_enabled"), &BrutoDeformable3D::is_plasticity_enabled);
	ClassDB::bind_method(D_METHOD("set_local_gravity", "gravity"), &BrutoDeformable3D::set_local_gravity);
	ClassDB::bind_method(D_METHOD("get_local_gravity"), &BrutoDeformable3D::get_local_gravity);
	ClassDB::bind_method(D_METHOD("set_use_local_floor", "enabled"), &BrutoDeformable3D::set_use_local_floor);
	ClassDB::bind_method(D_METHOD("has_local_floor"), &BrutoDeformable3D::has_local_floor);
	ClassDB::bind_method(D_METHOD("set_local_floor_height", "height"), &BrutoDeformable3D::set_local_floor_height);
	ClassDB::bind_method(D_METHOD("get_local_floor_height"), &BrutoDeformable3D::get_local_floor_height);

	ClassDB::bind_method(D_METHOD("apply_local_velocity_change", "point", "change"), &BrutoDeformable3D::apply_local_velocity_change);
	ClassDB::bind_method(D_METHOD("apply_local_contact_impulse", "position", "impulse", "effective_mass", "radius", "velocity_limit"), &BrutoDeformable3D::apply_local_contact_impulse, DEFVAL(1.0), DEFVAL(0.75), DEFVAL(9.0));
	ClassDB::bind_method(D_METHOD("step_fixed_tick"), &BrutoDeformable3D::step_fixed_tick);
	ClassDB::bind_method(D_METHOD("get_substep_count"), &BrutoDeformable3D::get_substep_count);
	ClassDB::bind_method(D_METHOD("get_recovery_count"), &BrutoDeformable3D::get_recovery_count);
	ClassDB::bind_method(D_METHOD("get_dropped_substep_count"), &BrutoDeformable3D::get_dropped_substep_count);

	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "asset", PROPERTY_HINT_RESOURCE_TYPE, "BrutoDeformableAsset"), "set_asset", "get_asset");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "enabled"), "set_enabled", "is_enabled");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "automatic_step"), "set_automatic_step", "is_automatic_step");
	ADD_GROUP("Material and Environment", "");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "plasticity"), "set_plasticity", "is_plasticity_enabled");
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR3, "local_gravity"), "set_local_gravity", "get_local_gravity");
	ADD_PROPERTY(PropertyInfo(Variant::BOOL, "use_local_floor"), "set_use_local_floor", "has_local_floor");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "local_floor_height", PROPERTY_HINT_RANGE, "-100,100,0.01,suffix:m"), "set_local_floor_height", "get_local_floor_height");

	BIND_ENUM_CONSTANT(DISABLED);
	BIND_ENUM_CONSTANT(NOT_IN_GAME_TREE);
	BIND_ENUM_CONSTANT(INVALID_ASSET);
	BIND_ENUM_CONSTANT(BUDGET_FULL);
	BIND_ENUM_CONSTANT(ACTIVE);
	BIND_CONSTANT(MAX_NODES);
	BIND_CONSTANT(MAX_BEAMS);
	BIND_CONSTANT(MAX_ACTIVE);
	BIND_CONSTANT(SUBSTEPS);
	BIND_CONSTANT(ITERATIONS);
}

void BrutoDeformable3D::set_asset(const Ref<BrutoDeformableAsset> &p_asset) {
	ERR_FAIL_COND(!Thread::is_main_thread());
	asset = p_asset;
	rebuild_from_asset();
}

Ref<BrutoDeformableAsset> BrutoDeformable3D::get_asset() const {
	return asset;
}

bool BrutoDeformable3D::rebuild_from_asset() {
	ERR_FAIL_COND_V(!Thread::is_main_thread(), false);

	valid_asset = false;
	authored_rest_pose = true;
	rest_can_skip = true;
	lowest_free_initial_y = real_t(101); // Valid points lie within 100 meters of origin.
	points.clear();
	beams.clear();
	delta_credit = 0;
	substep_count = dropped_substeps = recoveries = 0;

	if (asset.is_valid()) {
		const PackedVector3Array authored_points = asset->get_points();
		const PackedInt32Array authored_beams = asset->get_beam_indices();
		const PackedInt32Array authored_pins = asset->get_pinned_indices();
		const int point_count = authored_points.size();
		const int beam_count = authored_beams.size() / 2;
		if (point_count >= 2 && point_count <= MAX_NODES && beam_count >= 1 && beam_count <= MAX_BEAMS &&
				authored_beams.size() % 2 == 0 && authored_pins.size() <= point_count) {
			bool good = true;
			uint64_t pinned_mask = 0;
			uint64_t seen[MAX_NODES] = {};
			for (int pin : authored_pins) {
				if (pin < 0 || pin >= point_count || (pinned_mask & (uint64_t(1) << pin))) {
					good = false;
					break;
				}
				pinned_mask |= uint64_t(1) << pin;
			}
			for (int i = 0; good && i < point_count; ++i) {
				const Vector3 v = authored_points[i];
				if (!v.is_finite() || v.length_squared() > 10000) {
					good = false;
					break;
				}
				const bool pinned = (pinned_mask & (uint64_t(1) << i)) != 0;
				points.push_back({ v, v, v, pinned });
				if (!pinned) {
					lowest_free_initial_y = MIN(lowest_free_initial_y, v.y);
					// Preserve the original solver normalization of IEEE signed zero.
					for (int axis = 0; axis < 3; ++axis) {
						rest_can_skip = rest_can_skip && !(v[axis] == 0 && std::signbit(v[axis]));
					}
				}
			}
			for (int j = 0; good && j < beam_count; ++j) {
				const int a = authored_beams[2 * j];
				const int b = authored_beams[2 * j + 1];
				if (a < 0 || b < 0 || a >= point_count || b >= point_count || a == b) {
					good = false;
					break;
				}
				const int lo = MIN(a, b);
				const uint64_t other = uint64_t(1) << MAX(a, b);
				const real_t length = points[a].initial.distance_to(points[b].initial);
				if ((seen[lo] & other) || length < real_t(0.01)) {
					good = false;
					break;
				}
				seen[lo] |= other;
				beams.push_back({ a, b, length, length });
			}
			valid_asset = good;
		}
	}
	if (!valid_asset) {
		points.clear();
		beams.clear();
	}
	_update_activation();
	return valid_asset;
}

void BrutoDeformable3D::_restore_pose() {
	authored_rest_pose = true;
	for (Point &p : points) {
		p.position = p.previous = p.initial;
	}
	for (Beam &b : beams) {
		b.rest = b.original_rest;
	}
}

void BrutoDeformable3D::reset_deformation() {
	ERR_MAIN_THREAD_GUARD;
	_restore_pose();
	substep_count = recoveries = dropped_substeps = 0;
	delta_credit = 0;
}

PackedVector3Array BrutoDeformable3D::get_deformed_points() const {
	ERR_MAIN_THREAD_GUARD_V(PackedVector3Array());
	PackedVector3Array result;
	result.resize(points.size());
	Vector3 *out = result.ptrw();
	for (uint32_t i = 0; i < points.size(); ++i) {
		out[i] = points[i].position;
	}
	return result;
}

PackedFloat32Array BrutoDeformable3D::get_rest_lengths() const {
	ERR_MAIN_THREAD_GUARD_V(PackedFloat32Array());
	PackedFloat32Array result;
	result.resize(beams.size());
	float *out = result.ptrw();
	for (uint32_t i = 0; i < beams.size(); ++i) {
		out[i] = beams[i].rest;
	}
	return result;
}

real_t BrutoDeformable3D::get_total_rest_change() const {
	ERR_MAIN_THREAD_GUARD_V(0);
	real_t total = 0;
	for (const Beam &b : beams) {
		total += Math::abs(b.rest - b.original_rest);
	}
	return total;
}

void BrutoDeformable3D::_release_activation() {
	if (admitted) {
		admitted = false;
		--active_count;
	}
	delta_credit = 0;
	set_physics_process_internal(false);
}

void BrutoDeformable3D::_update_activation() {
	if (!enabled || !is_inside_tree() || Engine::get_singleton()->is_editor_hint() || !valid_asset) {
		_release_activation();
		if (!enabled) {
			status = DISABLED;
		} else if (!is_inside_tree() || Engine::get_singleton()->is_editor_hint()) {
			status = NOT_IN_GAME_TREE;
		} else {
			status = INVALID_ASSET;
		}
		return;
	}
	if (!admitted) {
		if (active_count >= MAX_ACTIVE) {
			status = BUDGET_FULL;
			return;
		}
		admitted = true;
		++active_count;
	}
	status = ACTIVE;
	set_physics_process_internal(automatic_step);
}

void BrutoDeformable3D::_notification(int p_what) {
	switch (p_what) {
		case NOTIFICATION_ENTER_TREE:
			_update_activation();
			break;
		case NOTIFICATION_EXIT_TREE:
			_release_activation();
			status = enabled ? NOT_IN_GAME_TREE : DISABLED;
			break;
		case NOTIFICATION_INTERNAL_PHYSICS_PROCESS: {
			if (!admitted || !automatic_step) {
				return;
			}
			const double delta = get_physics_process_delta_time();
			if (!Math::is_finite(delta) || delta <= 0.0) {
				return;
			}
			// Limit extreme time scales before conversion. Ordinary gameplay advances
			// in fixed 120 Hz increments, with at most four increments per notification.
			const double available = delta_credit + MIN(delta, 1.0);
			const int requested = int((available + 1e-8) / H_SECONDS);
			delta_credit = MAX(available - requested * H_SECONDS, 0.0);
			for (int i = 0; i < MIN(requested, MAX_SUBSTEPS_PER_NOTIFICATION); ++i) {
				_substep();
			}
			dropped_substeps += MAX(requested - MAX_SUBSTEPS_PER_NOTIFICATION, 0);
		} break;
	}
}

void BrutoDeformable3D::set_enabled(bool p_enabled) {
	ERR_FAIL_COND(!Thread::is_main_thread());
	enabled = p_enabled;
	_update_activation();
}

bool BrutoDeformable3D::is_enabled() const {
	return enabled;
}

void BrutoDeformable3D::retry_activation() {
	ERR_FAIL_COND(!Thread::is_main_thread());
	_update_activation();
}

BrutoDeformable3D::ActivationStatus BrutoDeformable3D::get_activation_status() const {
	return status;
}

int BrutoDeformable3D::get_active_count() {
	ERR_FAIL_COND_V(!Thread::is_main_thread(), 0);
	return active_count;
}

void BrutoDeformable3D::set_automatic_step(bool p_automatic) {
	ERR_MAIN_THREAD_GUARD;
	if (automatic_step != p_automatic) {
		automatic_step = p_automatic;
		delta_credit = 0;
		set_physics_process_internal(admitted && automatic_step);
	}
}

bool BrutoDeformable3D::is_automatic_step() const {
	return automatic_step;
}

void BrutoDeformable3D::set_plasticity(bool p_plasticity) {
	ERR_MAIN_THREAD_GUARD;
	plasticity = p_plasticity;
}
bool BrutoDeformable3D::is_plasticity_enabled() const {
	return plasticity;
}
void BrutoDeformable3D::set_local_gravity(const Vector3 &p_gravity) {
	ERR_MAIN_THREAD_GUARD;
	if (p_gravity.is_finite()) {
		local_gravity = p_gravity.clamp(Vector3(-80, -80, -80), Vector3(80, 80, 80)).limit_length(80);
	}
}
Vector3 BrutoDeformable3D::get_local_gravity() const {
	return local_gravity;
}
void BrutoDeformable3D::set_use_local_floor(bool p_enabled) {
	ERR_MAIN_THREAD_GUARD;
	use_local_floor = p_enabled;
}
bool BrutoDeformable3D::has_local_floor() const {
	return use_local_floor;
}
void BrutoDeformable3D::set_local_floor_height(real_t p_height) {
	ERR_MAIN_THREAD_GUARD;
	if (Math::is_finite(p_height)) {
		local_floor_height = CLAMP(p_height, real_t(-100), real_t(100));
	}
}
real_t BrutoDeformable3D::get_local_floor_height() const {
	return local_floor_height;
}

bool BrutoDeformable3D::apply_local_velocity_change(int p_point, const Vector3 &p_change) {
	ERR_MAIN_THREAD_GUARD_V(false);
	if (!admitted || !can_process() || p_point < 0 || p_point >= int(points.size()) ||
			points[p_point].pinned || !p_change.is_finite()) {
		return false;
	}
	const Vector3 vlimit(VELOCITY_LIMIT, VELOCITY_LIMIT, VELOCITY_LIMIT);
	const Vector3 bounded = p_change.clamp(-vlimit, vlimit).limit_length(VELOCITY_LIMIT);
	Point &p = points[p_point];
	const Vector3 current = (p.position - p.previous) / H;
	p.previous = p.position - (current + bounded).limit_length(VELOCITY_LIMIT) * H;
	authored_rest_pose = false;
	return true;
}

int BrutoDeformable3D::apply_local_contact_impulse(const Vector3 &p_position, const Vector3 &p_impulse, real_t p_effective_mass, real_t p_radius, real_t p_velocity_limit) {
	ERR_MAIN_THREAD_GUARD_V(-1);
	if (!admitted || !can_process() || !p_position.is_finite() || !p_impulse.is_finite() ||
			!Math::is_finite(p_effective_mass) || p_effective_mass < real_t(0.001) ||
			!Math::is_finite(p_radius) || p_radius <= 0 || p_radius > 100 ||
			!Math::is_finite(p_velocity_limit) || p_velocity_limit <= 0 || p_velocity_limit > VELOCITY_LIMIT) {
		return -1;
	}
	const real_t j = p_impulse.length();
	if (!Math::is_finite(j) || j <= real_t(0.000001)) {
		return -1;
	}
	// Search is bounded by MAX_NODES. Exact ties retain the lower authored index.
	int best = -1;
	real_t nearest = p_radius * p_radius;
	for (uint32_t i = 0; i < points.size(); ++i) {
		if (points[i].pinned) {
			continue;
		}
		const real_t distance = points[i].position.distance_squared_to(p_position);
		if (distance < nearest || (best == -1 && distance == nearest)) {
			nearest = distance;
			best = int(i);
		}
	}
	if (best == -1) {
		return -1;
	}
	const Vector3 velocity = (p_impulse / j) * MIN(j / p_effective_mass, p_velocity_limit);
	return apply_local_velocity_change(best, velocity) ? best : -1;
}

bool BrutoDeformable3D::step_fixed_tick() {
	ERR_MAIN_THREAD_GUARD_V(false);
	if (!admitted || automatic_step || !can_process()) {
		return false;
	}
	for (int i = 0; i < SUBSTEPS; ++i) {
		_substep();
	}
	return true;
}

void BrutoDeformable3D::_substep() {
	++substep_count;
	// Only the untouched/reset pose is known to satisfy every constraint.
	// Keep full solving after any impulse/acceleration or penetrating floor.
	if (authored_rest_pose && rest_can_skip && local_gravity == Vector3() && (!use_local_floor || lowest_free_initial_y >= local_floor_height)) {
		return;
	}
	authored_rest_pose = false;
	for (Point &p : points) {
		if (!p.pinned) {
			const Vector3 now = p.position;
			p.position += ((now - p.previous) * real_t(0.993)).limit_length(VELOCITY_LIMIT * H) + local_gravity * (H * H);
			p.previous = now;
		}
	}
	// Evolve a rest length once per substep, not five times per projection pass.
	if (plasticity) {
		for (Beam &b : beams) {
			if (points[b.a].pinned && points[b.b].pinned) {
				continue;
			}
			const real_t yield_length = MAX(b.original_rest * real_t(0.030), real_t(0.006));
			const real_t strain = points[b.a].position.distance_to(points[b.b].position) - b.rest;
			if (Math::is_finite(strain) && Math::abs(strain) > yield_length) {
				b.rest = CLAMP(b.rest + SIGN(strain) * (Math::abs(strain) - yield_length) * real_t(0.45),
						b.original_rest * real_t(0.68), b.original_rest * real_t(1.32));
			}
		}
	}
	for (int i = 0; i < ITERATIONS; ++i) {
		for (const Beam &b : beams) {
			Point &a = points[b.a];
			Point &z = points[b.b];
			const int weight = int(!a.pinned) + int(!z.pinned);
			if (weight == 0) {
				continue;
			}
			const Vector3 sep = z.position - a.position;
			const real_t length = sep.length();
			if (length < real_t(0.000001) || !Math::is_finite(length)) {
				continue;
			}
			const Vector3 correction = sep * ((length - b.rest) * real_t(0.8) / (length * weight));
			if (!a.pinned) {
				a.position += correction;
			}
			if (!z.pinned) {
				z.position -= correction;
			}
		}
		if (use_local_floor) {
			for (Point &p : points) {
				if (!p.pinned && p.position.y < local_floor_height) {
					p.position.y = p.previous.y = local_floor_height;
				}
			}
		}
	}
	for (const Point &p : points) {
		if (!p.position.is_finite() || p.position.length_squared() > 40000) {
			_restore_pose();
			++recoveries;
			break;
		}
	}
}

uint64_t BrutoDeformable3D::get_substep_count() const {
	return substep_count;
}
uint64_t BrutoDeformable3D::get_recovery_count() const {
	return recoveries;
}
uint64_t BrutoDeformable3D::get_dropped_substep_count() const {
	return dropped_substeps;
}
