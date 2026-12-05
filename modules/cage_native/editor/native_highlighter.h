// MIT. Lexical highlighting for native source; no project code or compiler is invoked.
#pragma once
#ifdef TOOLS_ENABLED
#include "editor/script/syntax_highlighters.h"
#include "core/templates/hash_set.h"
class CageNativeSyntaxHighlighter : public EditorSyntaxHighlighter {
	GDCLASS(CageNativeSyntaxHighlighter,EditorSyntaxHighlighter);
	struct Continuation { int depth=0; String raw_end; char32_t quote=0; bool line_comment=false; };
	bool rust=false;
	Vector<Continuation> starts;
	HashSet<String> key,types,flow;
	Color plain,keyword,control,type,comment,string,number,function,annotation,symbol;
	void invalidate(int from,int to);
	Continuation scan(const String &,Continuation,Dictionary *) const;
protected:
	static void _bind_methods(){}
public:
	void set_rust(bool enabled){rust=enabled;}
	virtual String _get_name()const override{return rust?"Rust":"C / C++";}
	virtual PackedStringArray _get_supported_languages()const override{return rust?PackedStringArray{"rs"}:PackedStringArray{"c","cc","cpp","cxx","h","hh","hpp","hxx","inl"};}
	virtual Ref<EditorSyntaxHighlighter> _create()const override {Ref<CageNativeSyntaxHighlighter> h;h.instantiate();h->set_rust(rust);return h;}
	virtual void _update_cache()override;
	virtual void _clear_highlighting_cache()override{starts.clear();starts.push_back(Continuation());}
	virtual Dictionary _get_line_syntax_highlighting_impl(int line)override;
};
#endif
