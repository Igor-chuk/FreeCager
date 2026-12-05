// CAGE Native Sources, MIT. Tools only; no project hooks or startup compilation.
#include "register_types.h"
#ifdef TOOLS_ENABLED
#include "core/config/project_settings.h"
#include "core/io/file_access.h"
#include "core/io/dir_access.h"
#include "core/object/callable_mp.h"
#include "core/object/class_db.h"
#include "core/os/os.h"
#include "core/os/thread.h"
#include "core/string/translation_server.h"
#include "editor/plugins/editor_plugin.h"
#include "editor/gui/editor_file_dialog.h"
#include "editor/editor_interface.h"
#include "editor/script/script_editor_plugin.h"
#include "scene/gui/box_container.h"
#include "scene/gui/button.h"
#include "scene/gui/dialogs.h"
#include "scene/gui/label.h"
#include "scene/gui/line_edit.h"
#include "scene/gui/option_button.h"
#include "scene/gui/scroll_container.h"
#include "scene/gui/text_edit.h"
#include "servers/display/display_server.h"
#include "editor/gui/cage_dialog_bounds.h"
#include "embedded_sdk.inc"
class CageNativeEditorPlugin : public EditorPlugin {
	GDCLASS(CageNativeEditorPlugin,EditorPlugin);
	ConfirmationDialog *panel=nullptr, *trust=nullptr;
	OptionButton *action=nullptr, *target=nullptr;
	LineEdit *module=nullptr;
	TextEdit *log=nullptr; EditorFileDialog *source_picker=nullptr; Button *source_button=nullptr;
	String menu;
	Thread thread;
	SafeFlag done;
	struct Job { String python; String log_path; List<String> args; String output; int status=-1; Error error=FAILED; } job;
	Ref<FileAccess> sdk;
	Ref<FileAccess> output_file;
	String trn(const char *en,const char *ru) const { return TranslationServer::get_singleton()->get_tool_locale().begins_with("ru") ? String::utf8(ru) : String(en); }
	String op() const { static const char *names[]={"status","init","build","doctor","new-cpp","new-rust"}; return names[action->get_selected()]; }
	static void worker(void *user) {
		auto *self=static_cast<CageNativeEditorPlugin *>(user);
		// Do not use OS::execute's text pipe: the Unix implementation invokes a shell.
		self->job.error=OS::get_singleton()->execute(self->job.python,self->job.args,nullptr,&self->job.status);
		Ref<FileAccess> out=FileAccess::open(self->job.log_path,FileAccess::READ);
		if (out.is_valid()) {
			int64_t n=out->get_length();
			if(n>65536) out->seek(n-65536);
			Vector<uint8_t> bytes=out->get_buffer(MIN(n,int64_t(65536)));
			if(!bytes.is_empty()) self->job.output=String::utf8((const char *)bytes.ptr(),bytes.size());
		}
		self->done.set();
	}
	static void popup_visible(ConfirmationDialog *dialog, Size2i desired) {CageDialogBounds::show(dialog,desired);}
	void form_changed(int pick){
		if(!module||!target){return;}bool named=pick==4||pick==5;
		module->set_placeholder(named?trn("Class name, e.g. OceanSolver","Имя класса, например OceanSolver"):trn("Optional module ID (blank = all)","ID модуля (пусто = все)"));
		target->set_visible(pick==0||pick==2||pick==3);module->set_visible(named||pick==0||pick==2);
		if(named){log->set_text(trn("Enter your own class name. This creates editable source files and adds the module to this project, without compiling anything.","Введите собственное имя класса. Мастер создаст исходник и добавит модуль в проект без компиляции. После сборки класс доступен из Cager и GDScript."));module->grab_focus();}
	}
	void open_sources() {
		if(!DirAccess::dir_exists_absolute("res://native/src")) {
			log->set_text(trn("Create starter sources first, or place an existing module in native/src.","Сначала создайте шаблоны или поместите исходники в native/src."));return;
		}
		source_picker->set_current_dir("res://native/src");CageDialogBounds::show(source_picker,Size2i(920,580));
	}
	void open_source(const String &path) {
		const String ext=path.get_extension().to_lower();
		if(!path.begins_with("res://native/src/") || !(ext=="cpp"||ext=="rs"||ext=="h"||ext=="cxx"||ext=="cc"||ext=="hpp")) {return;}
		panel->hide();EditorInterface::get_singleton()->set_main_screen_editor("Script");ScriptEditor::get_singleton()->open_file(path);
	}
	void open() {
		const bool manifests=FileAccess::exists("res://native/cage-native.json") || DirAccess::dir_exists_absolute("res://native");
		if(!thread.is_started()) {action->select(manifests ? 0 : 1);
			log->set_text(manifests ? trn("Check what is already built. Build is always explicit; reopen after registration.","Проверьте состояние модулей. Сборка выполняется только по вашему запросу; после регистрации переоткройте проект.") : trn("Start here: create sample Rust and C++ source files in this project. Then select Build and register. Nothing is compiled now.","Начните здесь: создайте исходники Rust и C++ в проекте. Затем выберите «Собрать и зарегистрировать». Сейчас ничего не компилируется."));}
		form_changed(action->get_selected());popup_visible(panel,Size2i(640,475));
	}
	void submit() {
		if(thread.is_started()) return;
		if((op()=="new-cpp"||op()=="new-rust") && (module->get_text().strip_edges().is_empty()||ClassDB::class_exists(module->get_text().strip_edges()))) {log->set_text(trn("Enter a new class name that is not already registered.","Введите новое имя класса; оно не должно совпадать с уже зарегистрированным."));module->grab_focus();return;}
		if(op()=="build") { popup_visible(trust,Size2i(500,180)); return; }
		start();
	}
	void start() {
		if(thread.is_started()) return;
		String python=OS::get_singleton()->get_environment("CAGE_NATIVE_PYTHON");
		if(!python.is_empty() && !python.is_absolute_path()) {log->set_text(trn("CAGE_NATIVE_PYTHON must be an absolute path.","CAGE_NATIVE_PYTHON должен быть абсолютным путём."));return;}
		if(python.is_empty()) python=OS::get_singleton()->get_name()=="Windows" ? "python" : "python3";
		Error temp_error=OK;
		// READ_WRITE keeps a stable destination while atomic safe-save is enabled in the editor.
		sdk=FileAccess::create_temp(FileAccess::READ_WRITE,"cage-native-sdk","pyz",false,&temp_error);
		output_file=FileAccess::create_temp(FileAccess::READ_WRITE,"cage-native-log","txt",false,&temp_error);
		if(sdk.is_null() || output_file.is_null() || !sdk->store_buffer(cage_sdk,sizeof(cage_sdk))) {log->set_text(trn("Could not stage editor SDK.","Не удалось подготовить инструменты редактора."));sdk.unref();return;}
		String path=sdk->get_path_absolute();
#ifndef WINDOWS_ENABLED
		FileAccess::set_unix_permissions(path,0600);
		FileAccess::set_unix_permissions(output_file->get_path_absolute(),0600);
#endif
		sdk->close();
		job=Job(); job.python=python; job.log_path=output_file->get_path_absolute(); output_file->close();
		job.args.push_back("-I"); job.args.push_back(path); job.args.push_back(op());
		job.args.push_back("--editor-log"); job.args.push_back(job.log_path);
		job.args.push_back("--project"); job.args.push_back(ProjectSettings::get_singleton()->get_resource_path());
		job.args.push_back("--target"); job.args.push_back(target->get_item_text(target->get_selected()));
		if(!module->get_text().strip_edges().is_empty()) {job.args.push_back("--module"); job.args.push_back(module->get_text().strip_edges());}
		done.clear(); panel->get_ok_button()->set_disabled(true);
		log->set_text(trn("Running. The editor remains usable.","Выполняется. Редактор остаётся доступен."));
		thread.start(worker,this); set_process_internal(true);
	}
protected:
	static void _bind_methods() {}
	void _notification(int what) {
		if(what==NOTIFICATION_ENTER_TREE) {
			add_to_group("_cage_native_tool"); add_user_signal(MethodInfo("cage_open")); connect("cage_open", callable_mp(this, &CageNativeEditorPlugin::open));
			menu=trn("CAGE Native Sources…","CAGE: исходники Rust и C++…");
			panel=memnew(ConfirmationDialog); panel->set_title(menu); panel->set_hide_on_ok(false); add_child(panel);
			ScrollContainer *scroll=memnew(ScrollContainer);
			scroll->set_horizontal_scroll_mode(ScrollContainer::SCROLL_MODE_DISABLED);
			panel->add_child(scroll);
			VBoxContainer *box=memnew(VBoxContainer);
			box->set_h_size_flags(Control::SIZE_EXPAND_FILL);
			box->set_v_size_flags(Control::SIZE_EXPAND_FILL);
			scroll->add_child(box);
			// Autowrap before the first popup has an assigned width can report a
			// thousands-of-pixels minimum height. Fixed rows + horizontal ellipsis keep
			// the action bar on-screen at small sizes/high DPI.
			Label *help=memnew(Label); help->set_text_overrun_behavior(TextServer::OVERRUN_TRIM_ELLIPSIS);
			help->set_text(trn("Rust / C++ · Python 3 and a target compiler\nOpening a project never builds code. Reopen after building.", "Rust / C++ · Python 3 и целевой компилятор\nПри открытии сборки нет. После сборки переоткройте проект.")); help->set_tooltip_text(help->get_text()); box->add_child(help);
			action=memnew(OptionButton); action->add_item(trn("Check artifacts","Проверить сборки")); action->add_item(trn("Create Rust + C++ starter","Создать шаблоны Rust и C++")); action->add_item(trn("Build and register","Собрать и зарегистрировать")); action->add_item(trn("Check toolchain (no build)","Проверить компиляторы (без сборки)"));action->add_item(trn("Create my C++ class","Создать свой класс C++"));action->add_item(trn("Create my Rust class","Создать свой класс Rust")); action->connect("item_selected",callable_mp(this,&CageNativeEditorPlugin::form_changed));action->set_name("CageNativeAction");box->add_child(action);
			source_button=memnew(Button);source_button->set_name("CageNativeEditSources");source_button->set_text(trn("Open Rust / C++ source in the editor…","Открыть файл Rust / C++ в редакторе…"));box->add_child(source_button);source_button->connect("pressed",callable_mp(this,&CageNativeEditorPlugin::open_sources));
			source_picker=memnew(EditorFileDialog);source_picker->set_name("CageNativeSourcePicker");source_picker->set_access(FileDialog::ACCESS_RESOURCES);source_picker->set_file_mode(FileDialog::FILE_MODE_OPEN_FILE);source_picker->add_filter("*.rs,*.cpp,*.h,*.hpp,*.cc,*.cxx",trn("CAGE native source","Исходник CAGE"));source_picker->connect("file_selected",callable_mp(this,&CageNativeEditorPlugin::open_source));panel->add_child(source_picker);
			target=memnew(OptionButton); for(const char *s:{"host","linux.x86_64","linux.arm64","windows.x86_64","macos.x86_64","macos.arm64"}) target->add_item(s); box->add_child(target);
			module=memnew(LineEdit);module->set_name("CageNativeModuleName"); module->set_placeholder(trn("Optional module ID (blank = all)","ID модуля (пусто = все)")); box->add_child(module);
			log=memnew(TextEdit); log->set_custom_minimum_size(Size2(0,75)); log->set_editable(false); log->set_v_size_flags(Control::SIZE_EXPAND_FILL); box->add_child(log);
			panel->set_ok_button_text(trn("Run selected action","Выполнить")); panel->connect(SNAME("confirmed"),callable_mp(this,&CageNativeEditorPlugin::submit));
			trust=memnew(ConfirmationDialog); trust->set_title(trn("Build trusted native code?","Собрать доверенный нативный код?")); trust->set_text(trn("Native code can access your computer.\nOnly build sources you trust.\nRegister libraries for project and export?","Нативный код получает доступ к ПК.\nСобирайте только доверенный код.\nВключить библиотеки в проект и экспорт?")); panel->add_child(trust);
			trust->connect(SNAME("confirmed"),callable_mp(this,&CageNativeEditorPlugin::start)); add_tool_menu_item(menu,callable_mp(this,&CageNativeEditorPlugin::open));
		} else if(what==NOTIFICATION_INTERNAL_PROCESS && done.is_set()) {
			thread.wait_to_finish(); done.clear(); set_process_internal(false); sdk.unref(); output_file.unref();
			String h=job.error==OK ? (job.status==0 ? trn("Done.","Готово.") : vformat(trn("Action stopped (code %s). See the reason below.","Операция остановлена (код %s). Причина ниже."),job.status))+"\n" : trn("Could not start Python. Install Python 3 or configure CAGE_NATIVE_PYTHON.\n","Не удалось запустить Python. Установите Python 3 или задайте CAGE_NATIVE_PYTHON.\n");
			log->set_text(h+job.output); panel->get_ok_button()->set_disabled(false);
		} else if(what==NOTIFICATION_EXIT_TREE) {
			if(thread.is_started()) thread.wait_to_finish(); sdk.unref(); output_file.unref(); remove_tool_menu_item(menu);
		}
	}
};
#endif
void initialize_cage_native_module(ModuleInitializationLevel p_level) {
#ifdef TOOLS_ENABLED
	if(p_level==MODULE_INITIALIZATION_LEVEL_EDITOR) EditorPlugins::add_by_type<CageNativeEditorPlugin>();
#endif
}
void uninitialize_cage_native_module(ModuleInitializationLevel) {}
