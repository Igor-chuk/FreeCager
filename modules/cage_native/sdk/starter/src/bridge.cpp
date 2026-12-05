// MIT. Editable minimal raw GDExtension binding; replace with your own bindings as needed.
#include "gdextension_interface.h"
#include <cstdint>
extern "C" int64_t cage_evaluate(int64_t, int64_t);
static GDExtensionInterfaceGetProcAddress get;
static GDExtensionClassLibraryPtr library;
template<class T> static T api(const char *n) { return reinterpret_cast<T>(get(n)); }
struct Name {
	void *v{};
	explicit Name(const char *n) { api<GDExtensionInterfaceStringNameNewWithLatin1Chars>("string_name_new_with_latin1_chars")(&v,n,0); }
	~Name() { api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&v); }
};
static void call(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt n,GDExtensionVariantPtr out,GDExtensionCallError *err) {
	if (n != 2) { err->error=n<2 ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS; err->expected=2; return; }
	int64_t a[2]{};
	for (int i=0;i<2;++i) {
		if(api<GDExtensionInterfaceVariantGetType>("variant_get_type")(args[i])!=GDEXTENSION_VARIANT_TYPE_INT) { err->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT; err->argument=i; err->expected=GDEXTENSION_VARIANT_TYPE_INT; return; }
		api<GDExtensionInterfaceGetVariantToTypeConstructor>("get_variant_to_type_constructor")(GDEXTENSION_VARIANT_TYPE_INT)(&a[i],const_cast<void *>(args[i]));
	}
	int64_t result=cage_evaluate(a[0],a[1]); api<GDExtensionInterfaceVariantDestroy>("variant_destroy")(out);
	api<GDExtensionInterfaceGetVariantFromTypeConstructor>("get_variant_from_type_constructor")(GDEXTENSION_VARIANT_TYPE_INT)(out,&result);
	err->error=GDEXTENSION_CALL_OK;
}
static void ptrcall(void *,void *,const GDExtensionConstTypePtr *args,GDExtensionTypePtr out) { *static_cast<int64_t *>(out)=cage_evaluate(*static_cast<const int64_t *>(args[0]),*static_cast<const int64_t *>(args[1])); }
static void init(void *,GDExtensionInitializationLevel level) {
	if (level!=GDEXTENSION_INITIALIZATION_SCENE) return;
	Name name(CAGE_CLASS), parent("Object"), method("evaluate"), empty(""), a("a"), b("b");
	GDExtensionClassCreationInfo6 type{}; type.is_abstract=1; type.is_exposed=1; type.free_instance_func=[](void *,void *){};
	api<GDExtensionInterfaceClassdbRegisterExtensionClass6>("classdb_register_extension_class6")(library,&name.v,&parent.v,&type);
	void *empty_str{}; api<GDExtensionInterfaceStringNewWithLatin1Chars>("string_new_with_latin1_chars")(&empty_str,"");
	GDExtensionPropertyInfo ret{}; ret.type=GDEXTENSION_VARIANT_TYPE_INT; ret.name=&empty.v; ret.class_name=&empty.v; ret.hint_string=&empty_str; ret.usage=6;
	GDExtensionPropertyInfo args[]={ret,ret}; args[0].name=&a.v; args[1].name=&b.v;
	GDExtensionClassMethodArgumentMetadata meta[]={GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64,GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64};
	GDExtensionClassMethodInfo m{}; m.name=&method.v; m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL|GDEXTENSION_METHOD_FLAG_STATIC; m.call_func=call; m.ptrcall_func=ptrcall; m.has_return_value=1; m.return_value_info=&ret; m.return_value_metadata=meta[0]; m.argument_count=2; m.arguments_info=args; m.arguments_metadata=meta;
	api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method")(library,&name.v,&m);
	api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING)(&empty_str);
}
static void fini(void *,GDExtensionInitializationLevel level) {
	if(level==GDEXTENSION_INITIALIZATION_SCENE) { Name name(CAGE_CLASS); api<GDExtensionInterfaceClassdbUnregisterExtensionClass>("classdb_unregister_extension_class")(library,&name.v); }
}
#if defined(_WIN32)
#define CAGE_EXPORT __declspec(dllexport)
#else
#define CAGE_EXPORT __attribute__((visibility("default")))
#endif
extern "C" CAGE_EXPORT GDExtensionBool cage_native_init(GDExtensionInterfaceGetProcAddress proc,GDExtensionClassLibraryPtr lib,GDExtensionInitialization *info) {
	get=proc; library=lib;
	if(!get("classdb_register_extension_class6")) return 0;
	info->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE; info->initialize=init; info->deinitialize=fini; info->userdata=nullptr; return 1;
}
