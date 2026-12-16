@tool
extends EditorPlugin
## Read-only observer of real UI. Used only in an isolated CI project.
## No editor commands, synthesized actions or scripted button presses.
var last = ""


func _enter_tree():
	var timer = Timer.new()
	timer.wait_time = 0.16
	timer.timeout.connect(_snapshot)
	add_child(timer)
	timer.start()


func _walk(node, items):
	if node is CanvasItem and not node.is_visible_in_tree() or node is Window and not node.visible:
		return
	var text = ""
	var enabled = false
	var version_button = false
	if node is Button:
		text = node.text
		enabled = not node.disabled
	elif node is Label:
		text = node.text
	elif node.get_class() == "EditorVersionButton":
		text = node.text
		version_button = true
	elif node is LineEdit and node.get_parent() is SpinBox:
		var parent = node.get_parent()
		var index = parent.get_index()
		if index > 0 and parent.get_parent().get_child(index - 1) is Label:
			text = "input:" + parent.get_parent().get_child(index - 1).text
			enabled = node.editable
	if text:
		var a = node.get_screen_position()
		var b = node.get_screen_transform() * node.size
		items.append(
			{
				"text": text,
				"enabled": enabled,
				"version_button": version_button,
				"rect": [a.x, a.y, b.x - a.x, b.y - a.y]
			}
		)
	for child in node.get_children(true):
		_walk(child, items)


func _snapshot():
	var items = []
	_walk(EditorInterface.get_base_control().get_tree().root, items)
	var message = JSON.stringify(items)
	if message == last:
		return
	last = message
	var file = FileAccess.open("res://.godot/release_layout.tmp", FileAccess.WRITE)
	if file:
		file.store_string(message)
		file.close()
		DirAccess.rename_absolute(
			"res://.godot/release_layout.tmp", "res://.godot/release_layout.json"
		)
