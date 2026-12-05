// SPDX-License-Identifier: MIT
#include "cage_physics_profiles.h"
#include "core/config/project_settings.h"
#include "core/object/class_db.h"
#include "servers/physics_3d/physics_server_3d.h"

void CagePhysicsProfiles::_bind_methods() {
	ClassDB::bind_static_method("CagePhysicsProfiles", D_METHOD("get_profile_ids"), &CagePhysicsProfiles::get_profile_ids);
	ClassDB::bind_static_method("CagePhysicsProfiles", D_METHOD("get_backends"), &CagePhysicsProfiles::get_backends);
	ClassDB::bind_static_method("CagePhysicsProfiles", D_METHOD("get_profile", "id"), &CagePhysicsProfiles::get_profile);
	ClassDB::bind_static_method("CagePhysicsProfiles", D_METHOD("apply_profile", "id", "backend", "save"), &CagePhysicsProfiles::apply_profile, DEFVAL(""), DEFVAL(false));
}
PackedStringArray CagePhysicsProfiles::get_profile_ids() {
	return { "standard", "responsive", "selective_lattice" };
}
PackedStringArray CagePhysicsProfiles::get_backends() {
	PackedStringArray result = { "DEFAULT" };
	PhysicsServer3DManager *m = PhysicsServer3DManager::get_singleton();
	if (m) {
		for (int i = 0; i < m->get_servers_count(); ++i) {
			result.push_back(m->get_server_name(i));
		}
	}
	return result;
}
Dictionary CagePhysicsProfiles::get_profile(const String &p_id) {
	Dictionary out;
	if (!get_profile_ids().has(p_id)) {
		return out;
	}
	bool responsive = p_id == "responsive";
	bool lattice = p_id == "selective_lattice";
	out["id"] = p_id;
	out["title"] = responsive ? "Responsive rigid bodies" : (lattice ? "Selective node-beam" : "Standard rigid bodies");
	out["description"] = responsive ? "120 world ticks/s. Faster collision sampling at a higher CPU cost." : (lattice ? "60 world ticks/s. Add CageLatticeBody3D only to objects that should deform; its local solver runs at 120 Hz." : "60 world ticks/s. Use ordinary rigid bodies.");
	out["ticks"] = responsive ? 120 : 60;
	out["max_steps"] = responsive ? 16 : 8;
	out["lattice"] = lattice;
	return out;
}
Error CagePhysicsProfiles::apply_profile(const String &p_id, const String &p_backend, bool p_save) {
	Dictionary profile = get_profile(p_id);
	if (profile.is_empty() || (!p_backend.is_empty() && !get_backends().has(p_backend))) {
		return ERR_INVALID_PARAMETER;
	}
	if (!Thread::is_main_thread()) {
		return ERR_UNAVAILABLE;
	}
	ProjectSettings *ps = ProjectSettings::get_singleton();
	const char *keys[] = { "physics/cage/profile", "physics/common/physics_ticks_per_second", "physics/common/max_physics_steps_per_frame", "physics/3d/physics_engine" };
	Variant values[] = { p_id, profile["ticks"], profile["max_steps"], p_backend };
	Variant previous[4];
	const int count = p_backend.is_empty() ? 3 : 4;
	for (int i = 0; i < count; ++i) {
		previous[i] = ps->has_setting(keys[i]) ? ps->get_setting(keys[i]) : Variant();
		ps->set_setting(keys[i], values[i]);
	}
	Error err = p_save ? ps->save() : OK;
	if (err != OK) {
		for (int i = 0; i < count; ++i) {
			ps->set_setting(keys[i], previous[i]);
		}
	}
	return err;
}
