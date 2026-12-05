// MIT. Stateful lexical colouring for C, C++ and Rust in the normal Script workspace.
#include "native_highlighter.h"
#ifdef TOOLS_ENABLED
#include "editor/settings/editor_settings.h"
#include "core/object/callable_mp.h"
#include "scene/gui/text_edit.h"
static bool wi(char32_t c){return (c>='a'&&c<='z')||(c>='A'&&c<='Z')||c=='_'||c>=128;}
static bool digit(char32_t c){return c>='0'&&c<='9';}
static bool word(char32_t c){return wi(c)||digit(c);}
static char32_t at(const String &s,int k){return k>=0&&k<s.length()?s[k]:char32_t(0);}
static bool begins(const String &s,int i,const String &p){if(i<0||i+p.length()>s.length())return false;for(int j=0;j<p.length();j++)if(s[i+j]!=p[j])return false;return true;}
void CageNativeSyntaxHighlighter::_update_cache(){
	plain=EDITOR_GET("text_editor/theme/highlighting/text_color"); keyword=EDITOR_GET("text_editor/theme/highlighting/keyword_color");control=EDITOR_GET("text_editor/theme/highlighting/control_flow_keyword_color");type=EDITOR_GET("text_editor/theme/highlighting/base_type_color");comment=EDITOR_GET("text_editor/theme/highlighting/comment_color");string=EDITOR_GET("text_editor/theme/highlighting/string_color");number=EDITOR_GET("text_editor/theme/highlighting/number_color");function=EDITOR_GET("text_editor/theme/highlighting/function_color");annotation=EDITOR_GET("text_editor/theme/highlighting/gdscript/annotation_color");symbol=EDITOR_GET("text_editor/theme/highlighting/symbol_color");
	key.clear();types.clear();flow.clear();
	const String keys=rust?"as async await const crate dyn enum extern fn impl in let mod move mut pub ref self Self static struct super trait type unsafe use where abstract become box do final macro override priv try typeof unsized virtual yield true false union macro_rules":"alignas alignof asm auto class concept const consteval constexpr constinit const_cast decltype default delete dynamic_cast enum explicit export extern false friend inline mutable namespace new noexcept nullptr operator private protected public register reinterpret_cast requires sizeof static static_assert static_cast struct template this thread_local true typedef typename typeid union using virtual volatile _Alignas _Alignof _Atomic _Generic _Noreturn _Static_assert _Thread_local";
	const String ts=rust?"bool char str i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 Option Result String Vec Box Self Some None Ok Err CageNode CStr":"void bool char signed unsigned short int long float double wchar_t char8_t char16_t char32_t size_t ptrdiff_t intptr_t uintptr_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t std string vector array optional unique_ptr shared_ptr CageNode CagePhase";
	const String fs=rust?"break continue else for if loop match return while":"break case catch continue co_await co_return co_yield do else for goto if return switch throw try while";
	for(const String &w:keys.split(" ",false)){key.insert(w);}for(const String &w:ts.split(" ",false)){types.insert(w);}for(const String &w:fs.split(" ",false)){flow.insert(w);}
	if(text_edit && !text_edit->is_connected("lines_edited_from",callable_mp(this,&CageNativeSyntaxHighlighter::invalidate))){text_edit->connect("lines_edited_from",callable_mp(this,&CageNativeSyntaxHighlighter::invalidate));}
}
void CageNativeSyntaxHighlighter::invalidate(int a,int b){const int keep=MAX(0,MIN(a,b))+1;if(starts.size()>keep){starts.resize(keep);}}
Dictionary CageNativeSyntaxHighlighter::_get_line_syntax_highlighting_impl(int line){
	Dictionary out;if(!text_edit||line<0||line>=text_edit->get_line_count()){return out;}
	if(starts.is_empty()){starts.push_back(Continuation());}
	while(starts.size()<=line){int n=starts.size()-1;auto st=scan(text_edit->get_line_with_ime(n),starts[n],nullptr);starts.push_back(st);}
	auto result=scan(text_edit->get_line_with_ime(line),starts[line],&out);if(starts.size()==line+1){starts.push_back(result);}else{starts.set(line+1,result);}return out;
}
CageNativeSyntaxHighlighter::Continuation CageNativeSyntaxHighlighter::scan(const String &s,Continuation st,Dictionary *out)const{
	const int n=s.length();int i=0;bool leading=true,header=false,had=false;Color last;
	auto mark=[&](int pos,const Color &c){if(out && (!had||last!=c)){Dictionary map;map["color"]=c;(*out)[pos]=map;last=c;had=true;}};
	if(st.line_comment){mark(0,comment);st.line_comment=n>0&&s[n-1]=='\\';return st;}
	while(i<n){
		if(st.depth){mark(i,comment);while(i<n && st.depth){if(rust&&begins(s,i,"/*")){st.depth++;i+=2;}else if(begins(s,i,"*/")){st.depth--;i+=2;}else{i++;}}continue;}
		if(!st.raw_end.is_empty()){mark(i,string);int end=s.find(st.raw_end,i);if(end<0){i=n;continue;}i=end+st.raw_end.length();st.raw_end=String();continue;}
		if(st.quote){mark(i,string);while(i<n){char32_t c=s[i++];if(c=='\\'){if(i<n){i++;}continue;}if(c==st.quote){st.quote=0;break;}}continue;}
		const int start=i;char32_t c=s[i],next=at(s,i+1);
		if(c==' '||c=='\t'||c=='\r'){mark(i,plain);i++;continue;}
		if(c=='/'&&next=='/'){mark(i,comment);st.line_comment=!rust&&n>0&&s[n-1]=='\\';break;}
		if(c=='/'&&next=='*'){mark(i,comment);st.depth=1;i+=2;continue;}
		if(!rust&&leading&&c=='#'){i++;while(at(s,i)==' '||at(s,i)=='\t'){i++;}int w=i;while(wi(at(s,i))){i++;}auto directive=s.substr(w,i-w);header=directive=="include"||directive=="include_next"||directive=="import";mark(start,annotation);leading=false;continue;}
		leading=false;
		if(header && c=='<'){mark(i,string);while(i<n&&s[i]!='>'){i++;}if(i<n){i++;}header=false;continue;}
		header=false;
		// Rust r###"..."### / br / cr, including multiline and embedded quotes.
		if(rust && (c=='r'||((c=='b'||c=='c')&&next=='r'))){int r=i+(c!='r'),j=r+1;while(at(s,j)=='#'&&j-r<=255){j++;}if(at(s,j)=='"'){mark(i,string);st.raw_end="\""+String("#").repeat(j-r-1);i=j+1;continue;}}
		// C++ R"delimiter(...)delimiter", also u8R/uR/UR/LR.
		if(!rust){int r=i;if(begins(s,i,"u8R\"")){r+=2;}else if((c=='u'||c=='U'||c=='L')&&next=='R'){r++;}
			if(at(s,r)=='R'&&at(s,r+1)=='"'){int j=r+2;while(j<n&&j-(r+2)<=16&&s[j]!='('&&s[j]>32&&s[j]!='\\'&&s[j]!=')'){j++;}if(j<n&&j-(r+2)<=16&&s[j]=='('){mark(i,string);st.raw_end=")"+s.substr(r+2,j-(r+2))+"\"";i=j+1;continue;}}}
		if(rust&&c=='\''&&wi(next)&&at(s,i+2)!='\''){i+=2;while(word(at(s,i))){i++;}mark(start,type);continue;}
		int q=i;if(rust&&(c=='b'||c=='c')&&(next=='"'||next=='\'')){q++;}else if(!rust){if(begins(s,i,"u8\"")||begins(s,i,"u8'")){q+=2;}else if((c=='L'||c=='u'||c=='U')&&(next=='"'||next=='\'')){q++;}}
		if(at(s,q)=='"'||at(s,q)=='\''){mark(i,string);st.quote=s[q];i=q+1;continue;}
		if(digit(c)||(!rust&&c=='.'&&digit(next))){i++;while(i<n){c=s[i];char32_t prev=s[i-1];if(word(c)||(c=='.'&&at(s,i+1)!='.'&&prev!='.')||(!rust&&c=='\''&&word(at(s,i+1)))||((c=='+'||c=='-')&&(prev=='e'||prev=='E'||prev=='p'||prev=='P'))){i++;}else{break;}}mark(start,number);continue;}
		if(wi(c)){i++;while(word(at(s,i))){i++;}String tok=s.substr(start,i-start);int j=i;while(at(s,j)==' '||at(s,j)=='\t'){j++;}if(types.has(tok)){mark(start,type);}else if(flow.has(tok)){mark(start,control);}else if(key.has(tok)){mark(start,keyword);}else if(at(s,j)=='(' || (rust&&at(s,j)=='!')){mark(start,function);}else{mark(start,plain);}continue;}
		if(rust&&c=='#'&&(next=='['||next=='!')){mark(start,annotation);}else{mark(start,symbol);}i++;
	}
	if(!rust && st.quote && (n==0||s[n-1]!='\\')){st.quote=0;}return st;
}
#endif
