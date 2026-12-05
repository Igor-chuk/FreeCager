// SPDX-License-Identifier: MIT
#pragma once
#ifdef TOOLS_ENABLED
#include "editor/plugins/editor_plugin.h"
class ConfirmationDialog;
class OptionButton;
class Label;
class Button;
class CagePhysicsEditorPlugin : public EditorPlugin {
	GDCLASS(CagePhysicsEditorPlugin, EditorPlugin);
	ConfirmationDialog *dialog = nullptr;
	OptionButton *profile = nullptr, *backend = nullptr;
	Label *note = nullptr;
	Button *restore = nullptr;
	String entry;
	bool ru = false;
	Dictionary last_before, last_after;
	void _open();
	void _refresh(int p_index = -1);
	void _apply();
	void _restore();
protected:
	void _notification(int p_what);
public:
	String get_plugin_name() const override { return "CAGEPhysics"; }
};
#endif
