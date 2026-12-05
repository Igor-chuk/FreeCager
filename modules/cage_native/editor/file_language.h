// MIT. CAGE-authored source icons. Filenames/accessible labels remain intact.
#pragma once
#include "core/string/string_name.h"
namespace CageSourceLanguage {
inline StringName icon_for(const String &path) {
	const String ext=path.get_extension().to_lower();
	if(ext=="rs"){return SNAME("CageRustSource");}
	if(ext=="c"){return SNAME("CageCSource");}
	if(ext=="cpp"||ext=="hpp"||ext=="h"||ext=="cxx"||ext=="cc"||ext=="hxx"||ext=="hh"||ext=="inl"){return SNAME("CageCppSource");}
	return StringName();
}
inline String icon_or_resource(const String &type,const String &path) {
	if(type=="TextFile" || type.is_empty()){const StringName icon=icon_for(path);if(!String(icon).is_empty()){return icon;}}
	return type;
}
}
