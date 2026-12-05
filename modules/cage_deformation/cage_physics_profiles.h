// SPDX-License-Identifier: MIT
#pragma once
#include "core/object/ref_counted.h"
#include "core/variant/dictionary.h"

class CagePhysicsProfiles : public RefCounted {
	GDCLASS(CagePhysicsProfiles, RefCounted);
protected:
	static void _bind_methods();
public:
	static PackedStringArray get_profile_ids();
	static PackedStringArray get_backends();
	static Dictionary get_profile(const String &p_id);
	static Error apply_profile(const String &p_id, const String &p_backend = "", bool p_save = false);
};
