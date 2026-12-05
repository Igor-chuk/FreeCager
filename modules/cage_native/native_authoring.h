// MIT. Editor-only, explicit authoring of project-local source.
#pragma once
#include "core/string/ustring.h"
namespace CageNativeAuthoring {
String display(const char *p_en, const char *p_ru);
String binding_path(const String &p_source);
bool is_binding(const String &p_source);
Error create(const String &p_source, String &r_error, const String &p_header);
}
