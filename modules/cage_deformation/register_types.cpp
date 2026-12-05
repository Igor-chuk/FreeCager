#include "register_types.h"

#include "cage_deformable_3d.h"
#include "cage_lattice_body.h"
#include "cage_lattice_skin.h"
#include "cage_physics_profiles.h"
#include "core/object/class_db.h"
#ifdef TOOLS_ENABLED
#include "cage_physics_editor.h"
#endif

void initialize_cage_deformation_module(ModuleInitializationLevel p_level) {
	if (p_level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		GDREGISTER_CLASS(BrutoDeformableAsset);
		GDREGISTER_CLASS(BrutoDeformable3D);
		GDREGISTER_CLASS(CageDeformableAsset);
		GDREGISTER_CLASS(CageDeformable3D);
		GDREGISTER_CLASS(CageLatticeBody3D);
		GDREGISTER_CLASS(CageLatticeSkin3D);
		GDREGISTER_CLASS(CagePhysicsProfiles);
	}
#ifdef TOOLS_ENABLED
	if (p_level == MODULE_INITIALIZATION_LEVEL_EDITOR) {
		GDREGISTER_VIRTUAL_CLASS(CagePhysicsEditorPlugin);
		EditorPlugins::add_by_type<CagePhysicsEditorPlugin>();
	}
#endif
}

void uninitialize_cage_deformation_module(ModuleInitializationLevel p_level) {
}
