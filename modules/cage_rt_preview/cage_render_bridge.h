#pragma once
#include "core/string/ustring.h"
#include "core/variant/dictionary.h"
#include "servers/rendering/renderer_rd/effects/fsr2.h"
class RenderSceneBuffersRD;
namespace CageRenderBridge {
String platform_suffix();
String get_library(const String &p_platform);
String get_hash(const String &p_platform);
bool valid_path(const String &p_path, const String &p_platform);
bool has_local_trust(const String &p_path, const String &p_sha);
#ifdef TOOLS_ENABLED
bool trust_for_editor(const String &p_path, const String &p_sha);
void setup_export();
void finish_export();
#endif
bool update_history(const Ref<RenderSceneBuffersRD> &p_buffers, const Transform3D &p_camera, const Projection &p_projection, uint64_t p_frame);
bool upscale(const Ref<RenderSceneBuffersRD> &p_buffers,RendererRD::FSR2Effect::Parameters &p_params, uint32_t p_view,uint64_t p_frame);
Dictionary status();
}
