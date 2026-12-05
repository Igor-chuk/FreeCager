// MIT. Plain, target-neutral GDExtension glue for a native scene behaviour.
// All Variant operations use the engine's ABI (including precision-independent vector axes).
#include "gdextension_interface.h"
#include "cage_behaviour.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <new>
static GDExtensionInterfaceGetProcAddress get;
static GDExtensionClassLibraryPtr lib;
template<class T> static T api(const char *name) {return reinterpret_cast<T>(get(name));}
static auto destroy_var=(GDExtensionInterfaceVariantDestroy)nullptr;
static auto type_of=(GDExtensionInterfaceVariantGetType)nullptr;
static auto named_get=(GDExtensionInterfaceVariantGetNamed)nullptr;
static auto named_set=(GDExtensionInterfaceVariantSetNamed)nullptr;
struct Name {
	void *v{};
	explicit Name(const char *s){api<GDExtensionInterfaceStringNameNewWithUtf8Chars>("string_name_new_with_utf8_chars")(&v,s);}
	~Name(){api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&v);}
};
struct V {
	// The engine's supported single/double Variant ABIs both fit inside this aligned storage.
	alignas(16) unsigned char storage[64]; bool live=false;
	V()=default; V(const V&)=delete; V& operator=(const V&)=delete;
	~V(){if(live) destroy_var(storage);}
	void load(GDExtensionVariantType t,void *value){api<GDExtensionInterfaceGetVariantFromTypeConstructor>("get_variant_from_type_constructor")(t)(storage,value);live=true;}
	void read(GDExtensionVariantType t,void *value) {api<GDExtensionInterfaceGetVariantToTypeConstructor>("get_variant_to_type_constructor")(t)(value,storage);}
};
static bool prop(void *obj,const char *k,V &v){Name name(k);GDExtensionBool ok=0;named_get(obj,&name.v,v.storage,&ok);v.live=true;return ok;}
static bool assign(void *obj,const char *k,V &v){Name name(k);GDExtensionBool ok=0;named_set(obj,&name.v,v.storage,&ok);return ok;}
static double read_num(void *obj,const char *k,double fallback){V v;if(!prop(obj,k,v))return fallback;auto t=type_of(v.storage);if(t==GDEXTENSION_VARIANT_TYPE_FLOAT){double d;v.read(t,&d);return d;}if(t==GDEXTENSION_VARIANT_TYPE_INT){int64_t n;v.read(t,&n);return static_cast<double>(n);}return fallback;}
static bool write_num(void *obj,const char *k,double d){V prev,v;if(!prop(obj,k,prev)||!std::isfinite(d))return false;auto t=type_of(prev.storage);if(t==GDEXTENSION_VARIANT_TYPE_INT){if(d>=9223372036854775808.0||d< -9223372036854775808.0)return false;int64_t n=static_cast<int64_t>(d);v.load(t,&n);}else if(t==GDEXTENSION_VARIANT_TYPE_FLOAT){v.load(t,&d);}else return false;return assign(obj,k,v);}
static bool read_flag(void *obj,const char *k,bool fallback){V v;if(!prop(obj,k,v)||type_of(v.storage)!=GDEXTENSION_VARIANT_TYPE_BOOL)return fallback;GDExtensionBool b=0;v.read(GDEXTENSION_VARIANT_TYPE_BOOL,&b);return b;}
static bool write_flag(void *obj,const char *k,bool val){V v;GDExtensionBool b=val;v.load(GDEXTENSION_VARIANT_TYPE_BOOL,&b);return assign(obj,k,v);}
static int64_t read_text(void *obj,const char *k,char *dest,int64_t capacity){V v;if(!prop(obj,k,v)||type_of(v.storage)!=GDEXTENSION_VARIANT_TYPE_STRING)return -1;void *str{};v.read(GDEXTENSION_VARIANT_TYPE_STRING,&str);auto n=api<GDExtensionInterfaceStringToUtf8Chars>("string_to_utf8_chars")(&str,dest,capacity);api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING)(&str);return n;}
static bool write_text(void *obj,const char *k,const char *s){V v;void *str{};api<GDExtensionInterfaceStringNewWithUtf8Chars>("string_new_with_utf8_chars")(&str,s);v.load(GDEXTENSION_VARIANT_TYPE_STRING,&str);api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING)(&str);return assign(obj,k,v);}
static bool move(void *obj,uint32_t axis,double delta){static const char *names[]={"x","y","z"};if(axis>2||!std::isfinite(delta))return false;V pos;if(!prop(obj,"position",pos))return false;auto t=type_of(pos.storage);if(t!=GDEXTENSION_VARIANT_TYPE_VECTOR3&&(t!=GDEXTENSION_VARIANT_TYPE_VECTOR2||axis>1))return false;auto n=read_num(pos.storage,names[axis],0);return write_num(pos.storage,names[axis],n+delta)&&assign(obj,"position",pos);}
static bool call_zero(void *obj,const char *s){Name n(s);V ret;GDExtensionCallError e{};api<GDExtensionInterfaceVariantCall>("variant_call")(obj,&n.v,nullptr,0,ret.storage,&e);ret.live=true;return e.error==GDEXTENSION_CALL_OK;}
static void dispatch(void *owner,int32_t phase,double dt){CageNode c{owner,read_num,write_num,read_flag,write_flag,read_text,write_text,move,call_zero};cage_node_tick(&c,phase,dt);}
static void call(void *,void *,const GDExtensionConstVariantPtr *args,GDExtensionInt n,GDExtensionVariantPtr,GDExtensionCallError *err){
	if(n!=3){err->error=n<3?GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS:GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS;err->expected=3;return;}
	const GDExtensionVariantType types[]={GDEXTENSION_VARIANT_TYPE_OBJECT,GDEXTENSION_VARIANT_TYPE_INT,GDEXTENSION_VARIANT_TYPE_FLOAT};
	for(int i=0;i<3;i++){if(type_of(args[i])!=types[i]){err->error=GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT;err->argument=i;err->expected=types[i];return;}}
	int64_t phase{};double dt{};auto cv=api<GDExtensionInterfaceGetVariantToTypeConstructor>("get_variant_to_type_constructor");
	cv(types[1])(&phase,const_cast<void *>(args[1]));cv(types[2])(&dt,const_cast<void *>(args[2]));
	dispatch(const_cast<void *>(args[0]),static_cast<int32_t>(phase),dt);err->error=GDEXTENSION_CALL_OK;
}
static void ptrcall(void *,void *,const GDExtensionConstTypePtr *args,GDExtensionTypePtr){void *object=*static_cast<void *const *>(args[0]);V v;v.load(GDEXTENSION_VARIANT_TYPE_OBJECT,&object);dispatch(v.storage,static_cast<int32_t>(*static_cast<const int64_t *>(args[1])),*static_cast<const double *>(args[2]));}
static void init(void *,GDExtensionInitializationLevel level){
	if(level!=GDEXTENSION_INITIALIZATION_SCENE)return;
	destroy_var=api<GDExtensionInterfaceVariantDestroy>("variant_destroy");type_of=api<GDExtensionInterfaceVariantGetType>("variant_get_type");named_get=api<GDExtensionInterfaceVariantGetNamed>("variant_get_named");named_set=api<GDExtensionInterfaceVariantSetNamed>("variant_set_named");
	Name name(CAGE_CLASS), parent("Object"), method("tick"), empty(""), owner("owner"), phase("phase"), delta("delta");
	GDExtensionClassCreationInfo6 type{};type.is_abstract=1;type.is_exposed=1;type.free_instance_func=[](void *,void *){};
	api<GDExtensionInterfaceClassdbRegisterExtensionClass6>("classdb_register_extension_class6")(lib,&name.v,&parent.v,&type);
	void *st{};api<GDExtensionInterfaceStringNewWithLatin1Chars>("string_new_with_latin1_chars")(&st,"");
	GDExtensionPropertyInfo a[3]{};for(auto &p:a){p.class_name=&empty.v;p.hint_string=&st;p.usage=6;}
	a[0].name=&owner.v;a[0].type=GDEXTENSION_VARIANT_TYPE_OBJECT;a[0].class_name=&parent.v;a[1].name=&phase.v;a[1].type=GDEXTENSION_VARIANT_TYPE_INT;a[2].name=&delta.v;a[2].type=GDEXTENSION_VARIANT_TYPE_FLOAT;
	GDExtensionClassMethodArgumentMetadata meta[]={GDEXTENSION_METHOD_ARGUMENT_METADATA_NONE,GDEXTENSION_METHOD_ARGUMENT_METADATA_INT_IS_INT64,GDEXTENSION_METHOD_ARGUMENT_METADATA_REAL_IS_DOUBLE};
	GDExtensionClassMethodInfo m{};m.name=&method.v;m.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL|GDEXTENSION_METHOD_FLAG_STATIC;m.call_func=call;m.ptrcall_func=ptrcall;m.argument_count=3;m.arguments_info=a;m.arguments_metadata=meta;
	api<GDExtensionInterfaceClassdbRegisterExtensionClassMethod>("classdb_register_extension_class_method")(lib,&name.v,&m);api<GDExtensionInterfaceVariantGetPtrDestructor>("variant_get_ptr_destructor")(GDEXTENSION_VARIANT_TYPE_STRING)(&st);
}
static void fini(void *,GDExtensionInitializationLevel level){if(level==GDEXTENSION_INITIALIZATION_SCENE){Name name(CAGE_CLASS);api<GDExtensionInterfaceClassdbUnregisterExtensionClass>("classdb_unregister_extension_class")(lib,&name.v);}}
#if defined(_WIN32)
#define CAGE_EXPORT __declspec(dllexport)
#else
#define CAGE_EXPORT __attribute__((visibility("default")))
#endif
extern "C" CAGE_EXPORT GDExtensionBool cage_native_init(GDExtensionInterfaceGetProcAddress proc,GDExtensionClassLibraryPtr library,GDExtensionInitialization *info){get=proc;lib=library;if(!get("classdb_register_extension_class6"))return 0;info->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;info->initialize=init;info->deinitialize=fini;info->userdata=nullptr;return 1;}
