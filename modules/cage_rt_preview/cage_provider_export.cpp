#ifdef TOOLS_ENABLED
#include "cage_render_bridge.h"
#include "core/config/project_settings.h"
#include "core/io/file_access.h"
#include "editor/export/editor_export.h"
#include "editor/export/editor_export_plugin.h"
namespace CageRenderBridge {
class ProviderExport final : public EditorExportPlugin {
	void _export_begin(const HashSet<String> &features, bool, const String &, int) override {
		if (!bool(GLOBAL_GET("rendering/cage/providers/enabled")) || !features.has("x86_64")) return;
		String os=features.has("windows")?"windows":features.has("linux")?"linux":"";
		if(os.is_empty()) return;
		String file=get_library(os), hash=get_hash(os);
		if(!valid_path(file,os)||!has_local_trust(file,hash)||FileAccess::get_sha256(file)!=hash) {
			WARN_PRINT("Render adapter not exported: no matching explicit local trust. The built-in renderer remains available.");return;
		}
		add_shared_object(file, {}, "render_providers");
	}
	String get_name() const override { return "FreeCager trusted render adapter"; }
};
static Ref<ProviderExport> plugin;
void setup_export() {
	if (plugin.is_null() && EditorExport::get_singleton()) {plugin.instantiate();EditorExport::get_singleton()->add_export_plugin(plugin);}
}
void finish_export() {
	// The editor destroys its scene children before module teardown. EditorExport
	// keeps a raw static singleton pointer; do not dereference it here.
	plugin.unref();
}
}
#endif
